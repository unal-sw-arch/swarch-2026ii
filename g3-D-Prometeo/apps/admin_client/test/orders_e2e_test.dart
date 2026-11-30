import 'dart:convert';

import 'package:device_auth/device_auth.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:restaurante_admin/features/operation_reads/parts/orders_controller.dart'
    as a;
import 'package:restaurante_admin/features/operation_reads/parts/realtime_controller.dart'
    as a;
import 'package:restaurante_admin/services/operation_api/operation_api.dart'
    as a;
import 'package:restaurante_admin/services/realtime_api/realtime_api.dart' as a;
import 'package:restaurante_operational/features/operation_reads/parts/orders_controller.dart'
    as o;
import 'package:restaurante_operational/features/operation_reads/parts/realtime_controller.dart'
    as o;
import 'package:restaurante_operational/services/operation_api/operation_api.dart'
    as o;
import 'package:restaurante_operational/services/realtime_api/realtime_api.dart'
    as o;

/// Opt-in real-stack E2E for orders v1: catalog event projection, two clients,
/// live order changes, lost-event recovery, transfer, close and table release.
const _enabled = bool.fromEnvironment('ORDERS_E2E');
const _realtimeOrigin = String.fromEnvironment('REALTIME_PUBLIC_ORIGIN');

class _MemoryStorage implements SessionStorage {
  String? value;
  @override
  Future<String?> read() async => value;
  @override
  Future<void> write(String value) async => this.value = value;
  @override
  Future<void> delete() async => value = null;
}

void main() {
  test(
    'real orders: catalog projection, two clients, outage recovery, transfer and close',
    () async {
      expect(_realtimeOrigin, startsWith('wss://'));
      final origin = identityOrigin();
      final adminIdentity = IdentityClient(
        origin: origin,
        clientName: 'admin',
        expectedRole: 'admin',
        storage: _MemoryStorage(),
      );
      final waiterIdentity = IdentityClient(
        origin: origin,
        clientName: 'operational',
        expectedRole: 'waiter',
        storage: _MemoryStorage(),
      );
      final adminSession = await adminIdentity.login('admin', 'admin');
      final waiterSession = await waiterIdentity.login(
        'daguilastro',
        '1234567890@Bc',
      );
      final waiterId = waiterSession.user['id'] as int;
      final adminApi = a.OperationApi(
        token: adminSession.token,
        identity: adminIdentity,
      );
      final waiterApi = o.OperationApi(
        token: waiterSession.token,
        identity: waiterIdentity,
      );
      final adminRealtime = a.RealtimeClient(
        identity: adminIdentity,
        origin: Uri.parse(_realtimeOrigin),
      );
      final waiterRealtime = o.RealtimeClient(
        identity: waiterIdentity,
        origin: Uri.parse(_realtimeOrigin),
      );

      late final a.OrdersController adminOrders;
      late final a.OperationRealtimeController adminRt;
      late final o.OrdersController waiterOrders;
      late final o.OperationRealtimeController waiterRt;

      adminOrders = a.OrdersController(
        api: adminApi,
        onState: () {},
        onSelectionLost: () {
          adminOrders.clear();
          adminRt.clearSelection();
        },
      );
      adminRt = a.OperationRealtimeController(
        token: adminSession.token,
        client: adminRealtime,
        onEvent: adminOrders.event,
        onSubscribed: (hallId, _, _) => adminOrders.subscribed(hallId),
        onDisconnected: adminOrders.disconnected,
        onAuthenticationRequired: adminOrders.authenticationRequired,
        onPermissionsUnavailable: adminOrders.permissionsUnavailable,
        onSelectionLost: () {
          adminOrders.clear();
          adminRt.clearSelection();
        },
      );
      waiterOrders = o.OrdersController(
        api: waiterApi,
        onSelectionLost: () {
          waiterOrders.revoke();
          waiterRt.clearSelection();
        },
      );
      waiterRt = o.OperationRealtimeController(
        token: waiterSession.token,
        client: waiterRealtime,
        onEvent: waiterOrders.event,
        onAcknowledged: (_, _, _) => waiterOrders.subscriptionConfirmed(),
        onPermissionsUnavailable: waiterOrders.permissionsUnavailable,
        onSelectionLost: waiterOrders.revoke,
        onState: () {
          if (waiterRt.connection != o.OperationRealtimeConnection.live) {
            waiterOrders.disconnected();
          }
          if (waiterRt.connection ==
              o.OperationRealtimeConnection.authenticationRequired) {
            waiterOrders.stop();
          }
        },
      );

      a.HallSummary? hall;
      try {
        hall = await adminApi.createHall(
          'Orders E2E ${DateTime.now().microsecondsSinceEpoch}',
        );
        final table = await _createTable(
          adminIdentity,
          adminSession.token,
          hall.id,
          'M1',
        );
        final secondTable = await _createTable(
          adminIdentity,
          adminSession.token,
          hall.id,
          'M2',
        );
        await adminApi.assignEmployee(hall.id, waiterId);

        final suffix = DateTime.now().microsecondsSinceEpoch;
        final menuId = await _createMenu(
          adminIdentity,
          adminSession.token,
          hall.id,
          'Orders menu $suffix',
        );
        final categoryId = await _createCategory(
          adminIdentity,
          adminSession.token,
          menuId,
          'Bebidas',
        );
        final productId = await _createProduct(
          adminIdentity,
          adminSession.token,
          menuId,
          categoryId,
          'Café $suffix',
        );

        // The catalog event must reach operation's projection before ordering.
        await _waitFor(
          () async => (await adminApi.products(
            hall!.id,
          )).products.any((item) => item.id == productId),
          'operation received the catalog product event',
          timeout: const Duration(seconds: 30),
        );

        adminOrders.select(hall.id);
        adminRt.select(hall.id);
        waiterOrders.open(hall.id);
        waiterRt.select(hall.id);
        await _waitFor(
          () async => adminOrders.live && waiterOrders.live,
          'both order controllers are live',
        );
        await _waitFor(
          () async =>
              adminOrders.products.any((item) => item.id == productId) &&
              waiterOrders.products.any((item) => item.id == productId),
          'both clients see the projected product',
        );

        final created = await adminOrders.createTableOrder(table);
        await _waitFor(
          () async =>
              waiterOrders.orders.any((order) => order.id == created.id),
          'waiter sees the created table order',
        );
        expect(created.tableId, table);
        expect(created.status, a.OperationOrderStatus.waiting);

        await adminOrders.addItem(created.id, productId, 2);
        await _waitFor(
          () async =>
              _waiterOrder(waiterOrders.orders, created.id).items.isNotEmpty,
          'waiter sees the added line',
        );
        await _waitFor(
          () async =>
              _adminOrder(adminOrders.orders, created.id).total == 7000 &&
              _waiterOrder(waiterOrders.orders, created.id).total == 7000,
          'both totals match',
        );

        await adminOrders.deliverAll(created.id);
        await _waitFor(
          () async =>
              _adminOrder(adminOrders.orders, created.id).status ==
                  a.OperationOrderStatus.eating &&
              _waiterOrder(waiterOrders.orders, created.id).status ==
                  o.OrderStatus.eating,
          'both clients see all units delivered',
        );

        final waiterAdded = await waiterApi.addOrderItem(
          created.id,
          productId,
          1,
        );
        waiterOrders.applyMutation(waiterAdded);
        await _waitFor(
          () async =>
              _adminOrder(adminOrders.orders, created.id).status ==
                  a.OperationOrderStatus.waiting &&
              _waiterOrder(waiterOrders.orders, created.id).status ==
                  o.OrderStatus.waiting &&
              _adminOrder(adminOrders.orders, created.id).total == 10500,
          'an added line returns both clients to waiting',
        );

        // Drop the admin transport; the waiter adds a line that the admin must
        // recover from the HTTPS snapshot after reconnecting.
        final versionBeforeOutage = adminOrders.ordersVersion;
        await adminRealtime.close(1006, 'orders outage');
        await _waitFor(
          () async => !adminRealtime.isConnected && !adminOrders.live,
          'admin order state left live',
        );
        await waiterApi.addOrderItem(created.id, productId, 2);
        await _waitFor(
          () async =>
              _waiterOrder(waiterOrders.orders, created.id).total == 17500,
          'waiter applied the lost line',
        );
        expect(adminOrders.ordersVersion, versionBeforeOutage);
        await _waitFor(
          () async =>
              adminRealtime.isConnected &&
              adminOrders.live &&
              _adminOrder(adminOrders.orders, created.id).total == 17500,
          'admin repaired the lost order event',
          timeout: const Duration(seconds: 25),
        );

        final moved = await adminOrders.transfer(created.id, secondTable);
        await _waitFor(
          () async =>
              _adminOrder(adminOrders.orders, created.id).tableId ==
                  secondTable &&
              _waiterOrder(waiterOrders.orders, created.id).tableId ==
                  secondTable,
          'both clients see the transfer',
        );
        expect(moved.tableId, secondTable);

        final external = await adminOrders.createExternalOrder('Mostrador');
        await _waitFor(
          () async => waiterOrders.orders.any(
            (order) => order.id == external.id && order.external,
          ),
          'waiter sees the external order',
        );
        await adminOrders.addItem(external.id, productId, 1);
        await _waitFor(
          () async =>
              _waiterOrder(waiterOrders.orders, external.id).total == 3500,
          'external order line reaches both totals',
        );
        await waiterApi.closeOrder(external.id, paymentMethod: 'cash');
        await _waitFor(
          () async =>
              !adminOrders.orders.any((order) => order.id == external.id) &&
              !waiterOrders.orders.any((order) => order.id == external.id),
          'external order closed and removed',
        );

        final partial = await adminOrders.payOrder(created.id, 'cash', 5000);
        expect(partial.totalPaid, 5000);
        expect(partial.remaining, 12500);
        await _waitFor(
          () async =>
              _adminOrder(adminOrders.orders, created.id).totalPaid == 5000 &&
              _waiterOrder(waiterOrders.orders, created.id).totalPaid == 5000,
          'both clients see the partial payment',
        );
        await expectLater(
          adminOrders.payOrder(created.id, 'cash', 20000),
          throwsA(
            isA<a.OperationApiException>().having(
              (error) => error.code,
              'code',
              'PAYMENT_EXCEEDS_TOTAL',
            ),
          ),
        );

        await waiterApi.closeOrder(created.id, paymentMethod: 'card');
        await _waitFor(
          () async =>
              !adminOrders.orders.any((order) => order.id == created.id) &&
              !waiterOrders.orders.any((order) => order.id == created.id),
          'table order closed and removed',
        );

        final empty = await adminOrders.createTableOrder(secondTable);
        await adminOrders.close(empty.id);
        await _waitFor(
          () async =>
              !adminOrders.orders.any((order) => order.id == empty.id) &&
              !waiterOrders.orders.any((order) => order.id == empty.id),
          'empty order closed and table released',
        );
        final reopened = await adminOrders.createTableOrder(secondTable);
        expect(reopened.id, isNot(created.id));
        expect(reopened.id, isNot(empty.id));
        expect(reopened.tableId, secondTable);
        await waiterApi.closeOrder(reopened.id, paymentMethod: 'cash');

        await adminOrders.history();
        await _waitFor(
          () async => adminOrders.historyOrders.any(
            (order) =>
                order.id == created.id &&
                order.totalPaid == 17500 &&
                order.remaining == 0 &&
                order.payments.length == 2,
          ),
          'history exposes the fully paid order and both payments',
        );

        final now = DateTime.now().toUtc();
        final date =
            '${now.year.toString().padLeft(4, '0')}-'
            '${now.month.toString().padLeft(2, '0')}-'
            '${now.day.toString().padLeft(2, '0')}';
        await _waitFor(
          () async {
            final response = await adminIdentity.authenticatedRequest(
              token: adminSession.token,
              method: 'GET',
              path: '/api/v1/reports/summary?hallId=${hall!.id}&date=$date',
            );
            if (response.statusCode != 200) return false;
            final body = jsonDecode(response.body) as Map<String, dynamic>;
            final products = body['topProducts'] as List<dynamic>;
            return (body['orders'] as int) >= 3 &&
                (body['total'] as int) >= 21000 &&
                products.any(
                  (value) =>
                      (value as Map<String, dynamic>)['productId'] == productId,
                );
          },
          'reports ingested the closed orders and exposes a summary',
          timeout: const Duration(seconds: 30),
        );

        final waiterClosed = waiterRealtime.closes
            .firstWhere((close) => close.code == 4401)
            .timeout(const Duration(seconds: 20));
        await waiterIdentity.logout(waiterSession.token);
        expect((await waiterClosed).code, 4401);
        final adminClosed = adminRealtime.closes
            .firstWhere((close) => close.code == 4401)
            .timeout(const Duration(seconds: 20));
        await adminIdentity.logout(adminSession.token);
        expect((await adminClosed).code, 4401);
      } finally {
        await adminRt.dispose();
        await waiterRt.dispose();
        adminOrders.dispose();
        waiterOrders.dispose();
        await adminRealtime.dispose();
        await waiterRealtime.dispose();
        try {
          await adminIdentity.logout(adminSession.token);
        } on Object {
          // Already logged out by the scenario.
        }
        try {
          await waiterIdentity.logout(waiterSession.token);
        } on Object {
          // Already logged out by the scenario.
        }
      }
    },
    skip: _enabled ? false : 'Opt-in real stack: --dart-define=ORDERS_E2E=true',
    timeout: const Timeout(Duration(minutes: 4)),
  );
}

a.OperationOrder _adminOrder(List<a.OperationOrder> orders, int id) =>
    orders.firstWhere((order) => order.id == id);

o.OperationOrder _waiterOrder(List<o.OperationOrder> orders, int id) =>
    orders.firstWhere((order) => order.id == id);

Future<int> _createMenu(
  IdentityClient identity,
  String token,
  int hallId,
  String name,
) async {
  final response = await identity.authenticatedRequest(
    token: token,
    method: 'POST',
    path: '/api/v1/catalog/admin/menus',
    body: {
      'name': name,
      'hallAssignments': [
        {'hallId': hallId, 'isPrimary': true},
      ],
    },
  );
  expect(response.statusCode, 201);
  final body = jsonDecode(response.body) as Map<String, dynamic>;
  return (body['menu'] as Map<String, dynamic>)['id'] as int;
}

Future<int> _createCategory(
  IdentityClient identity,
  String token,
  int menuId,
  String name,
) async {
  final response = await identity.authenticatedRequest(
    token: token,
    method: 'POST',
    path: '/api/v1/catalog/admin/menus/$menuId/categories',
    body: {'name': name},
  );
  expect(response.statusCode, 201);
  final body = jsonDecode(response.body) as Map<String, dynamic>;
  return (body['category'] as Map<String, dynamic>)['id'] as int;
}

Future<int> _createProduct(
  IdentityClient identity,
  String token,
  int menuId,
  int categoryId,
  String name,
) async {
  final response = await identity.authenticatedRequest(
    token: token,
    method: 'POST',
    path: '/api/v1/catalog/admin/menus/$menuId/products',
    body: {
      'name': name,
      'description': 'Producto de prueba',
      'value': 3500,
      'categoryId': categoryId,
      'ingredientIds': <int>[],
      'hallIds': <int>[],
    },
  );
  expect(response.statusCode, 201);
  final body = jsonDecode(response.body) as Map<String, dynamic>;
  return (body['product'] as Map<String, dynamic>)['id'] as int;
}

Future<int> _createTable(
  IdentityClient identity,
  String token,
  int hallId,
  String identifier,
) async {
  final response = await identity.authenticatedRequest(
    token: token,
    method: 'POST',
    path: '/api/v1/operation/halls/$hallId/tables',
    body: {'identifier': identifier, 'x': 1, 'y': 2, 'width': 10, 'height': 10},
  );
  expect(response.statusCode, 201);
  final body = jsonDecode(response.body) as Map<String, dynamic>;
  return body['id'] as int;
}

Future<void> _waitFor(
  Future<bool> Function() condition,
  String reason, {
  Duration timeout = const Duration(seconds: 20),
}) async {
  final deadline = DateTime.now().add(timeout);
  while (!await condition()) {
    if (DateTime.now().isAfter(deadline)) {
      fail('Timed out waiting for: $reason');
    }
    await Future<void>.delayed(const Duration(milliseconds: 100));
  }
}
