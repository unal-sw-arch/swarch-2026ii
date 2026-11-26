import 'dart:convert';
import 'dart:io';

import 'package:device_auth/device_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:restaurante_admin/main.dart' as app;
import 'package:restaurante_admin/services/operation_api/operation_api.dart';

/// Renderizada en Linux real contra un stack real aislado.
///
/// La prueba siembra un salón, una mesa, un producto, un pedido abierto y un
/// pedido cerrado con `IdentityClient` (almacenamiento en memoria) y
/// `OperationApi`; después arranca `main()`, inicia sesión y recorre la UI.
const _enabled = bool.fromEnvironment('UI_E2E');
const _shotDir = String.fromEnvironment('UI_SHOT_DIR');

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
    required this.productId,
    required this.openOrderId,
    required this.openTotal,
    required this.historyOrderId,
    required this.historyTotal,
  });

  final int hallId;
  final String hallName;
  final int tableId;
  final int productId;
  final int openOrderId;
  final int openTotal;
  final int historyOrderId;
  final int historyTotal;
}

Future<_Seed> _seed() async {
  final identity = IdentityClient(
    origin: identityOrigin(),
    clientName: 'admin',
    expectedRole: 'admin',
    storage: _MemoryStorage(),
  );
  final session = await identity.login('admin', 'admin');
  final api = OperationApi(token: session.token, identity: identity);
  try {
    final suffix = DateTime.now().millisecondsSinceEpoch;
    final hall = await api.createHall('UI $suffix');
    final tableId = await _createTable(identity, session.token, hall.id);
    final menuId = await _createMenu(identity, session.token, hall.id);
    final categoryId = await _createCategory(
      identity,
      session.token,
      menuId,
    );
    final productId = await _createProduct(
      identity,
      session.token,
      menuId,
      categoryId,
      'Café $suffix',
    );

    // La proyección de catálogo llega por RabbitMQ; esperar antes de pedir.
    await _waitFor(
      () async => (await api.products(hall.id)).products.any(
        (product) => product.id == productId,
      ),
      'operation projected the seeded product',
      timeout: const Duration(seconds: 40),
    );

    final openOrder = await api.createTableOrder(hall.id, tableId);
    final withItems = await api.addOrderItem(openOrder.id, productId, 2);
    expect(withItems.total, 7000);

    // Pedido cerrado para que el historial tenga datos reales.
    final external = await api.createExternalOrder(hall.id, 'Mostrador UI');
    final externalWithItems = await api.addOrderItem(
      external.id,
      productId,
      1,
    );
    await api.closeOrder(external.id, paymentMethod: 'card');
    await _waitFor(
      () async => (await api.orderHistory(hall.id)).orders.any(
        (order) => order.id == external.id,
      ),
      'history exposes the seeded closed order',
      timeout: const Duration(seconds: 30),
    );

    final seed = _Seed(
      hallId: hall.id,
      hallName: hall.name,
      tableId: tableId,
      productId: productId,
      openOrderId: openOrder.id,
      openTotal: withItems.total,
      historyOrderId: external.id,
      historyTotal: externalWithItems.total,
    );
    await _writeSeed(seed);
    return seed;
  } finally {
    try {
      await identity.logout(session.token);
    } on Object {
      // La sesión de siembra no condiciona la sesión de la UI.
    }
  }
}

Future<int> _createTable(
  IdentityClient identity,
  String token,
  int hallId,
) async {
  final response = await identity.authenticatedRequest(
    token: token,
    method: 'POST',
    path: '/api/v1/operation/halls/$hallId/tables',
    body: {
      'identifier': 'M1',
      'x': 40,
      'y': 60,
      'width': 120,
      'height': 80,
    },
  );
  expect(response.statusCode, 201, reason: response.body);
  return (jsonDecode(response.body) as Map<String, dynamic>)['id'] as int;
}

Future<int> _createMenu(
  IdentityClient identity,
  String token,
  int hallId,
) async {
  final response = await identity.authenticatedRequest(
    token: token,
    method: 'POST',
    path: '/api/v1/catalog/admin/menus',
    body: {
      'name': 'Carta UI ${DateTime.now().millisecondsSinceEpoch}',
      'hallAssignments': [
        {'hallId': hallId, 'isPrimary': true},
      ],
    },
  );
  expect(response.statusCode, 201, reason: response.body);
  final body = jsonDecode(response.body) as Map<String, dynamic>;
  return (body['menu'] as Map<String, dynamic>)['id'] as int;
}

Future<int> _createCategory(
  IdentityClient identity,
  String token,
  int menuId,
) async {
  final response = await identity.authenticatedRequest(
    token: token,
    method: 'POST',
    path: '/api/v1/catalog/admin/menus/$menuId/categories',
    body: {'name': 'Bebidas'},
  );
  expect(response.statusCode, 201, reason: response.body);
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
      'description': 'Producto de prueba UI',
      'value': 3500,
      'categoryId': categoryId,
      'ingredientIds': <int>[],
      'hallIds': <int>[],
    },
  );
  expect(response.statusCode, 201, reason: response.body);
  final body = jsonDecode(response.body) as Map<String, dynamic>;
  return (body['product'] as Map<String, dynamic>)['id'] as int;
}

Future<void> _writeSeed(_Seed seed) async {
  if (_shotDir.isEmpty) return;
  try {
    await Directory(_shotDir).create(recursive: true);
    await File('$_shotDir/seed.json').writeAsString(
      const JsonEncoder.withIndent('  ').convert({
        'hallId': seed.hallId,
        'hallName': seed.hallName,
        'tableId': seed.tableId,
        'productId': seed.productId,
        'openOrderId': seed.openOrderId,
        'openTotal': seed.openTotal,
        'historyOrderId': seed.historyOrderId,
        'historyTotal': seed.historyTotal,
      }),
    );
  } on FileSystemException {
    // El informe no depende del marcador; el harness conserva la evidencia.
  }
}

/// Pide una captura al harness externo y espera a que el PNG aparezca.
Future<void> _requestShot(String name) async {
  if (_shotDir.isEmpty) return;
  try {
    final directory = Directory(_shotDir);
    await directory.create(recursive: true);
    await File('$_shotDir/request').writeAsString(name);
    final target = File('$_shotDir/$name.png');
    final deadline = DateTime.now().add(const Duration(seconds: 15));
    while (!await target.exists()) {
      if (DateTime.now().isAfter(deadline)) return;
      await Future<void>.delayed(const Duration(milliseconds: 200));
    }
  } on FileSystemException {
    // Sin captura; la prueba de renderizado sigue siendo válida.
  }
}

Future<void> _waitForFinder(
  WidgetTester tester,
  Finder finder, {
  Duration timeout = const Duration(seconds: 30),
  String? reason,
}) async {
  final deadline = DateTime.now().add(timeout);
  while (finder.evaluate().isEmpty) {
    if (DateTime.now().isAfter(deadline)) {
      fail('Timed out waiting for ${reason ?? finder.toString()}');
    }
    await tester.pump(const Duration(milliseconds: 100));
    await Future<void>.delayed(const Duration(milliseconds: 100));
  }
}

Future<void> _pumpUntilGone(
  WidgetTester tester,
  Finder finder, {
  Duration timeout = const Duration(seconds: 20),
}) async {
  final deadline = DateTime.now().add(timeout);
  while (finder.evaluate().isNotEmpty) {
    if (DateTime.now().isAfter(deadline)) {
      fail('Timed out waiting for ${finder.toString()} to disappear');
    }
    await tester.pump(const Duration(milliseconds: 100));
    await Future<void>.delayed(const Duration(milliseconds: 100));
  }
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

Future<void> _reveal(WidgetTester tester, Finder finder) async {
  if (finder.evaluate().isNotEmpty) {
    await tester.ensureVisible(finder);
    await tester.pump(const Duration(milliseconds: 100));
    return;
  }
  await tester.scrollUntilVisible(
    finder,
    280,
    scrollable: find.byType(Scrollable).first,
  );
  await tester.pump(const Duration(milliseconds: 100));
}

Future<void> _tap(WidgetTester tester, Finder finder, {String? label}) async {
  await _reveal(tester, finder);
  await tester.tap(finder, warnIfMissed: false);
  await tester.pump(const Duration(milliseconds: 150));
  if (label != null) {
    debugPrint('UI-E2E tapped $label');
  }
}

Finder _textEither(String spanish, String english) {
  final es = find.text(spanish);
  if (es.evaluate().isNotEmpty) return es;
  return find.text(english);
}

String _textOf(WidgetTester tester, Finder finder) {
  final widget = tester.widget<Text>(finder);
  return widget.data ?? widget.textSpan?.toPlainText() ?? '';
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'renders layout, orders, payment dialog and history on Linux',
    (tester) async {
      final seed = await _seed();
      debugPrint(
        'UI-E2E seeded hall=${seed.hallId} order=${seed.openOrderId} '
        'history=${seed.historyOrderId}',
      );

      app.main();
      await _waitForFinder(
        tester,
        find.byKey(const ValueKey('username-field')),
        timeout: const Duration(seconds: 70),
        reason: 'the real login page after splash health checks',
      );

      await tester.enterText(
        find.byKey(const ValueKey('username-field')),
        'admin',
      );
      await tester.enterText(
        find.byKey(const ValueKey('password-field')),
        'admin',
      );
      await tester.pump(const Duration(milliseconds: 100));
      await _tap(tester, find.byType(FilledButton), label: 'login submit');
      await _waitForFinder(
        tester,
        find.byKey(const ValueKey('admin-dashboard')),
        timeout: const Duration(seconds: 45),
        reason: 'the dashboard after real login',
      );

      await _tap(
        tester,
        _textEither('Operación', 'Operation'),
        label: 'operation section',
      );
      await _waitForFinder(
        tester,
        find.byKey(ValueKey('operation-hall-${seed.hallId}')),
        timeout: const Duration(seconds: 30),
        reason: 'the seeded hall in the real hall list',
      );
      await _tap(
        tester,
        find.byKey(ValueKey('operation-hall-${seed.hallId}')),
        label: 'seeded hall',
      );

      await _waitForFinder(
        tester,
        find.byKey(const ValueKey('operation-layout')),
        timeout: const Duration(seconds: 30),
        reason: 'the rendered layout',
      );
      expect(find.byKey(const ValueKey('operation-layout')), findsOneWidget);
      expect(
        find.byKey(ValueKey('operation-table-${seed.tableId}')),
        findsOneWidget,
      );

      final panel = find.byKey(const ValueKey('orders-panel'));
      await _reveal(tester, panel);
      expect(panel, findsOneWidget);
      expect(find.text('Pedidos'), findsOneWidget);

      final orderCard = find.byKey(ValueKey('orders-order-${seed.openOrderId}'));
      await _reveal(tester, orderCard);
      expect(orderCard, findsOneWidget);
      final totalFinder = find.byKey(
        ValueKey('orders-total-${seed.openOrderId}'),
      );
      expect(totalFinder, findsOneWidget);
      expect(_textOf(tester, totalFinder), contains('\$7 000'));
      await _requestShot('orders-panel');

      await _tap(
        tester,
        find.byKey(ValueKey('orders-pay-${seed.openOrderId}')),
        label: 'payment dialog',
      );
      await _waitForFinder(
        tester,
        find.byKey(const ValueKey('orders-payment-dialog')),
        timeout: const Duration(seconds: 15),
        reason: 'the real payment dialog',
      );
      expect(
        _textOf(
          tester,
          find.byKey(const ValueKey('orders-payment-remaining')),
        ),
        contains('\$7 000'),
      );
      await _requestShot('payment-dialog');
      await _tap(
        tester,
        find.byKey(const ValueKey('orders-payment-cancel')),
        label: 'payment cancel',
      );
      await _pumpUntilGone(
        tester,
        find.byKey(const ValueKey('orders-payment-dialog')),
      );

      await _tap(
        tester,
        find.byKey(const ValueKey('orders-history-button')),
        label: 'history dialog',
      );
      await _waitForFinder(
        tester,
        find.byKey(const ValueKey('orders-history-dialog')),
        timeout: const Duration(seconds: 20),
        reason: 'the real history dialog',
      );
      final historyOrder = find.byKey(
        ValueKey('orders-history-order-${seed.historyOrderId}'),
      );
      await _waitForFinder(
        tester,
        historyOrder,
        timeout: const Duration(seconds: 20),
        reason: 'the seeded closed order in history',
      );
      final historyTotal = find.byKey(
        ValueKey('orders-history-total-${seed.historyOrderId}'),
      );
      expect(historyTotal, findsOneWidget);
      expect(_textOf(tester, historyTotal), contains('\$3 500'));
      await _requestShot('history-dialog');
      await _tap(
        tester,
        find.byKey(const ValueKey('orders-history-close')),
        label: 'history close',
      );

      debugPrint('UI-E2E passed on the Linux device');
    },
    skip: !_enabled,
    timeout: const Timeout(Duration(minutes: 8)),
  );
}
