import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:device_auth/device_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:restaurante_operational/main.dart' as app;
import 'package:restaurante_operational/services/client_session_store.dart';
import 'package:restaurante_operational/services/operation_api/operation_api.dart';

/// Opt-in Linux integration test that renders the real operational app against
/// an isolated real stack. It signs in through the actual login UI, opens the
/// operation view, and checks the seeded layout, order, payment and history.
const _enabled = bool.fromEnvironment('UI_E2E');
const _realtimeOrigin = String.fromEnvironment('REALTIME_PUBLIC_ORIGIN');
const _shotsDir = String.fromEnvironment(
  'UI_SHOTS_DIR',
  defaultValue: '/tmp/opencode/ui-operational/screens',
);

class _MemoryStorage implements SessionStorage {
  String? value;
  @override
  Future<String?> read() async => value;
  @override
  Future<void> write(String value) async => this.value = value;
  @override
  Future<void> delete() async => value = null;
}

class _Seed {
  const _Seed({
    required this.hallId,
    required this.hallName,
    required this.tableId,
    required this.orderId,
    required this.closedOrderId,
    required this.productId,
  });

  final int hallId;
  final String hallName;
  final int tableId;
  final int orderId;
  final int closedOrderId;
  final int productId;
}

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'Linux UI renders seeded layout, order, payment dialog and history',
    (tester) async {
      expect(_realtimeOrigin, startsWith('wss://'));
      Directory(_shotsDir).createSync(recursive: true);
      binding.platformDispatcher.localeTestValue = const Locale('es');
      addTearDown(binding.platformDispatcher.clearLocaleTestValue);
      // A previous run may have left an installation; never restore a stale one.
      await clientSessionStorage.delete();

      final seed = await _seedStack();

      app.main();
      await tester.pump();

      await _pumpUntil(
        tester,
        find.byKey(const ValueKey('username-field')),
        'login screen',
        timeout: const Duration(seconds: 60),
      );
      await _capture(tester, '00-login');

      final username = find.descendant(
        of: find.byKey(const ValueKey('username-field')),
        matching: find.byType(TextField),
      );
      final password = find.descendant(
        of: find.byKey(const ValueKey('password-field')),
        matching: find.byType(TextField),
      );
      await tester.enterText(username, 'daguilastro');
      await tester.enterText(password, '1234567890@Bc');
      await tester.tap(find.text('Ingresar'));
      await _pumpUntil(
        tester,
        find.byKey(const ValueKey('operation-home-view')),
        'operation landing after login',
        timeout: const Duration(seconds: 60),
      );
      await _pumpUntilGone(
        tester,
        find.byKey(const ValueKey('login-screen')),
        'login fade finished',
      );
      expect(find.byKey(const ValueKey('open-operation-reads')), findsNothing);
      expect(find.byKey(const ValueKey('client-logout')), findsOneWidget);
      expect(
        find.text('No se pudieron cargar tus salones.'),
        findsNothing,
      );
      await _capture(tester, '01-operation-home');

      await _pumpUntil(
        tester,
        find.byKey(ValueKey('operation-hall-${seed.hallId}')),
        'seeded hall tile',
        timeout: const Duration(seconds: 60),
      );
      await tester.ensureVisible(
        find.byKey(ValueKey('operation-hall-${seed.hallId}')),
      );
      await tester.tap(find.byKey(ValueKey('operation-hall-${seed.hallId}')));
      await tester.pump();

      await _pumpUntil(
        tester,
        find.byKey(const ValueKey('operation-layout')),
        'rendered hall layout',
        timeout: const Duration(seconds: 60),
      );
      await _pumpUntil(
        tester,
        find.byKey(ValueKey('order-total-${seed.orderId}')),
        'seeded order total',
        timeout: const Duration(seconds: 60),
      );
      expect(find.text(seed.hallName), findsWidgets);
      expect(find.byKey(const ValueKey('operation-orders')), findsOneWidget);
      expect(find.text('Pedidos'), findsWidgets);
      expect(
        find.byKey(ValueKey('operation-table-${seed.tableId}')),
        findsOneWidget,
      );
      final total = tester.widget<Text>(
        find.byKey(ValueKey('order-total-${seed.orderId}')),
      );
      expect(total.data, 'Total: 7000');
      await _capture(tester, '02-operation-selected');
      await tester.ensureVisible(
        find.byKey(ValueKey('order-pay-${seed.orderId}')),
      );
      await tester.pump();
      await _capture(tester, '03-orders-panel');

      await tester.tap(find.byKey(ValueKey('order-pay-${seed.orderId}')));
      await _pumpUntil(
        tester,
        find.byKey(const ValueKey('orders-pay-dialog')),
        'payment dialog',
      );
      expect(find.text('Cobrar pedido'), findsOneWidget);
      final payTotal = tester.widget<Text>(
        find.byKey(const ValueKey('orders-pay-total')),
      );
      final payRemaining = tester.widget<Text>(
        find.byKey(const ValueKey('orders-pay-remaining')),
      );
      expect(payTotal.data, 'Total: 7000');
      expect(payRemaining.data, 'Restante: 7000');
      expect(find.byKey(const ValueKey('orders-pay-method')), findsOneWidget);
      expect(find.byKey(const ValueKey('orders-pay-amount')), findsOneWidget);
      await _capture(tester, '04-pay-dialog');
      await tester.tap(find.byKey(const ValueKey('orders-pay-cancel')));
      await _pumpUntilGone(
        tester,
        find.byKey(const ValueKey('orders-pay-dialog')),
        'payment dialog closed',
      );

      await tester.ensureVisible(find.byKey(const ValueKey('orders-history')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('orders-history')));
      await _pumpUntil(
        tester,
        find.byKey(const ValueKey('orders-history-dialog')),
        'history dialog',
      );
      await _pumpUntil(
        tester,
        find.byKey(ValueKey('order-history-${seed.closedOrderId}')),
        'closed seeded order in history',
        timeout: const Duration(seconds: 60),
      );
      final historyTotal = tester.widget<Text>(
        find.byKey(ValueKey('order-history-total-${seed.closedOrderId}')),
      );
      expect(historyTotal.data, contains('Total: 3500'));
      await _capture(tester, '05-history');
      await tester.tap(find.byKey(const ValueKey('orders-history-close')));
      await _pumpUntilGone(
        tester,
        find.byKey(const ValueKey('orders-history-dialog')),
        'history dialog closed',
      );

      await tester.tap(find.byKey(const ValueKey('client-logout')));
      await _pumpUntil(
        tester,
        find.byKey(const ValueKey('username-field')),
        'login screen after logout',
        timeout: const Duration(seconds: 60),
      );
    },
    skip: !_enabled,
    timeout: const Timeout(Duration(minutes: 6)),
  );
}

/// Seeds a hall, table, catalog projection and two orders through the real
/// HTTP stack. Admin owns catalog/hall setup; the waiter owns operation orders.
Future<_Seed> _seedStack() async {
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
  final admin = await adminIdentity.login('admin', 'admin');
  final waiter = await waiterIdentity.login('daguilastro', '1234567890@Bc');
  final waiterId = waiter.user['id'] as int;
  final waiterApi = OperationApi(
    token: waiter.token,
    identity: waiterIdentity,
  );

  final suffix = DateTime.now().microsecondsSinceEpoch;
  final hallName = 'UI operación $suffix';
  final hall = await _call(
    adminIdentity,
    admin.token,
    'POST',
    '/api/v1/operation/halls',
    {'name': hallName},
  );
  final hallId = hall['id'] as int;
  final table = await _call(
    adminIdentity,
    admin.token,
    'POST',
    '/api/v1/operation/halls/$hallId/tables',
    {
      'identifier': 'UI1',
      'x': 40,
      'y': 60,
      'width': 120,
      'height': 80,
    },
  );
  final tableId = table['id'] as int;

  final menu = await _call(
    adminIdentity,
    admin.token,
    'POST',
    '/api/v1/catalog/admin/menus',
    {
      'name': 'Menú UI $suffix',
      'hallAssignments': [
        {'hallId': hallId, 'isPrimary': true},
      ],
    },
  );
  final menuId = (menu['menu'] as Map<String, dynamic>)['id'] as int;
  final category = await _call(
    adminIdentity,
    admin.token,
    'POST',
    '/api/v1/catalog/admin/menus/$menuId/categories',
    {'name': 'Bebidas UI'},
  );
  final categoryId = (category['category'] as Map<String, dynamic>)['id'] as int;
  final product = await _call(
    adminIdentity,
    admin.token,
    'POST',
    '/api/v1/catalog/admin/menus/$menuId/products',
    {
      'name': 'Café UI $suffix',
      'description': 'Producto de aceptación UI',
      'value': 3500,
      'categoryId': categoryId,
      'ingredientIds': <int>[],
      'hallIds': <int>[],
    },
  );
  final productId = (product['product'] as Map<String, dynamic>)['id'] as int;

  await _call(
    adminIdentity,
    admin.token,
    'POST',
    '/api/v1/operation/halls/$hallId/employees',
    {'userId': waiterId},
  );

  // Operation only gets products from the AMQP catalog projection.
  await _waitFor(
    () async => (await waiterApi.products(
      hallId,
    )).products.any((item) => item.id == productId),
    'operation catalog projection received the product',
    timeout: const Duration(seconds: 40),
  );

  final order = await waiterApi.createTableOrder(hallId, tableId);
  final withItem = await waiterApi.addOrderItem(order.id, productId, 2);
  expect(withItem.total, 7000);

  final external = await waiterApi.createExternalOrder(hallId, 'Historial UI');
  final externalWithItem = await waiterApi.addOrderItem(
    external.id,
    productId,
    1,
  );
  final closed = await waiterApi.payOrder(
    external.id,
    'cash',
    externalWithItem.total,
  );
  expect(closed.status, OrderStatus.closed);

  debugPrint(
    'Seeded hall=$hallId table=$tableId product=$productId '
    'order=${order.id} closed=${closed.id}',
  );
  return _Seed(
    hallId: hallId,
    hallName: hallName,
    tableId: tableId,
    orderId: order.id,
    closedOrderId: closed.id,
    productId: productId,
  );
}

Future<Map<String, dynamic>> _call(
  IdentityClient identity,
  String token,
  String method,
  String path,
  Map<String, Object?> body,
) async {
  final response = await identity.authenticatedRequest(
    token: token,
    method: method,
    path: path,
    body: body,
  );
  if (response.statusCode < 200 || response.statusCode >= 300) {
    fail('$method $path -> ${response.statusCode}: ${response.body}');
  }
  if (response.body.trim().isEmpty) return const {};
  final decoded = jsonDecode(response.body);
  return (decoded as Map).cast<String, dynamic>();
}

Future<void> _pumpUntil(
  WidgetTester tester,
  Finder finder,
  String reason, {
  Duration timeout = const Duration(seconds: 30),
}) async {
  final deadline = DateTime.now().add(timeout);
  while (DateTime.now().isBefore(deadline)) {
    await tester.pump();
    if (finder.evaluate().isNotEmpty) return;
    await Future<void>.delayed(const Duration(milliseconds: 120));
  }
  fail('Timed out waiting for $reason');
}

Future<void> _pumpUntilGone(
  WidgetTester tester,
  Finder finder,
  String reason, {
  Duration timeout = const Duration(seconds: 10),
}) async {
  final deadline = DateTime.now().add(timeout);
  while (DateTime.now().isBefore(deadline)) {
    await tester.pump();
    if (finder.evaluate().isEmpty) return;
    await Future<void>.delayed(const Duration(milliseconds: 120));
  }
  fail('Timed out waiting for $reason');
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
    await Future<void>.delayed(const Duration(milliseconds: 150));
  }
}

/// Captures the Flutter surface itself; OS compositors are not needed.
Future<void> _capture(WidgetTester tester, String name) async {
  final path = '$_shotsDir/$name.png';
  // Let route and dialog animations finish before grabbing the surface.
  await tester.pump(const Duration(milliseconds: 450));
  await Future<void>.delayed(const Duration(milliseconds: 80));
  try {
    final view = tester.binding.renderViews.first;
    final layer = view.debugLayer;
    if (layer is! OffsetLayer) return;
    final image = await layer.toImage(view.paintBounds);
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    if (data == null) return;
    await File(path).writeAsBytes(data.buffer.asUint8List());
  } on Object catch (error) {
    debugPrint('Screenshot $name failed: $error');
  }
}
