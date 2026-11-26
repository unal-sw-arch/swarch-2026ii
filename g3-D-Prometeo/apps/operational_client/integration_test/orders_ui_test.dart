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
/// an isolated real stack. It signs in through the actual login UI and checks
/// the seeded order customization, accounts/tip/change and filtered history.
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
    required this.parentItemId,
    required this.childItemId,
    required this.parentProductId,
    required this.childProductId,
    required this.ingredientId,
    required this.cashOrderId,
    required this.cardOrderId,
    required this.cashOrderTotal,
    required this.tip,
  });

  final int hallId;
  final String hallName;
  final int tableId;
  final int orderId;
  final int parentItemId;
  final int childItemId;
  final int parentProductId;
  final int childProductId;
  final int ingredientId;
  final int cashOrderId;
  final int cardOrderId;
  final int cashOrderTotal;
  final int tip;
}

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'Linux UI renders customized orders, accounts/tip/change and filters',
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
      expect(find.byKey(const ValueKey('client-logout')), findsOneWidget);
      expect(find.text('No se pudieron cargar tus salones.'), findsNothing);
      await _capture(tester, '01-operation-home');

      await _pumpUntil(
        tester,
        find.byKey(ValueKey('operation-hall-${seed.hallId}')),
        'seeded hall tile',
        timeout: const Duration(seconds: 60),
      );
      await _tapVisible(
        tester,
        find.byKey(ValueKey('operation-hall-${seed.hallId}')),
      );

      await _pumpUntil(
        tester,
        find.byKey(const ValueKey('operation-layout')),
        'rendered hall layout',
        timeout: const Duration(seconds: 60),
      );
      expect(
        find.byKey(ValueKey('layout-table-${seed.tableId}')),
        findsOneWidget,
      );
      expect(find.text(seed.hallName), findsWidgets);
      // El canvas visual alarga la vista; revela el panel de pedidos antes de
      // esperar sus filas lazily construidas.
      await _reveal(tester, find.byKey(const ValueKey('operation-orders')));
      await _pumpUntil(
        tester,
        find.byKey(ValueKey('order-total-${seed.orderId}')),
        'seeded order total',
        timeout: const Duration(seconds: 60),
      );
      expect(find.byKey(const ValueKey('operation-orders')), findsOneWidget);
      expect(
        _textOf(tester, find.byKey(ValueKey('order-total-${seed.orderId}'))),
        'Total: 8500',
      );

      // General note and customized child line rendered by the real UI.
      expect(
        _fieldText(tester, find.byKey(const ValueKey('order-note'))),
        'Nota general UI',
      );
      expect(
        find.byKey(ValueKey('order-parent-${seed.childItemId}')),
        findsOneWidget,
      );
      expect(
        _textOf(
          tester,
          find.byKey(
            ValueKey('order-item-spec-${seed.orderId}-${seed.childItemId}'),
          ),
        ),
        'Nota: Sin hielo UI',
      );
      expect(
        find.descendant(
          of: find.byKey(
            ValueKey('order-item-${seed.orderId}-${seed.childItemId}'),
          ),
          matching: find.text('Sin: ${seed.ingredientId}'),
        ),
        findsOneWidget,
      );

      // Grouped invoice keeps the parent first and the special child attached.
      await _pumpUntil(
        tester,
        find.byKey(ValueKey('order-invoice-${seed.orderId}')),
        'grouped invoice for the seeded order',
      );
      expect(
        _textOf(tester, find.byKey(const ValueKey('invoice-group-0'))),
        contains('2 × Café UI'),
      );
      final childGroup = _textOf(
        tester,
        find.byKey(const ValueKey('invoice-group-1')),
      );
      expect(childGroup, contains('1 × Extra UI'));
      expect(childGroup, contains('Sin hielo UI'));
      expect(childGroup, contains('sin ${seed.ingredientId}'));
      expect(childGroup, contains('hijo de #${seed.parentItemId}'));
      expect(
        _textOf(tester, find.byKey(ValueKey('invoice-total-${seed.orderId}'))),
        'Total factura: 8500',
      );
      await _capture(tester, '02-order-customized');

      // Undo delivery: the child starts at 1/1 and returns to 0/1.
      final undo = find.byKey(
        ValueKey('order-item-undo-delivery-${seed.childItemId}'),
      );
      await _pumpUntil(tester, undo, 'undo-delivery button of the child line');
      expect(
        _textOf(
          tester,
          find.byKey(
            ValueKey('order-delivered-${seed.orderId}-${seed.childItemId}'),
          ),
        ),
        '1/1',
      );
      await _tapVisible(tester, undo);
      await _pumpUntilText(
        tester,
        find.byKey(
          ValueKey('order-delivered-${seed.orderId}-${seed.childItemId}'),
        ),
        '0/1',
        'delivery undone',
      );
      await _pumpUntilGone(tester, undo, 'undo-delivery button after undo');
      await _capture(tester, '03-undo-delivery');

      // Accounts: create a products account through the real dialog, then pay it
      // with tip and cash change.
      final accountsButton = find.byKey(
        ValueKey('order-accounts-${seed.orderId}'),
      );
      await _pumpUntil(tester, accountsButton, 'accounts button');
      await _tapVisible(tester, accountsButton);
      await _pumpUntil(
        tester,
        find.byKey(const ValueKey('accounts-dialog')),
        'accounts dialog',
      );
      expect(find.byKey(const ValueKey('accounts-empty')), findsOneWidget);
      await _capture(tester, '04-accounts-empty');

      await _tapVisible(
        tester,
        find.byKey(const ValueKey('accounts-create-products')),
      );
      await _pumpUntil(
        tester,
        find.byKey(const ValueKey('account-create-products-dialog')),
        'products account dialog',
      );
      await tester.enterText(
        find.byKey(ValueKey('account-create-quantity-${seed.childItemId}')),
        '1',
      );
      await tester.pump();
      expect(
        _textOf(
          tester,
          find.byKey(const ValueKey('account-create-products-subtotal')),
        ),
        'Subtotal: 1500',
      );
      await _tapVisible(
        tester,
        find.byKey(const ValueKey('account-create-products-submit')),
      );
      await _pumpUntilGone(
        tester,
        find.byKey(const ValueKey('account-create-products-dialog')),
        'products account dialog closed',
      );

      final account = await _waitForAccount(seed);
      final payAccount = find.byKey(ValueKey('account-pay-${account.id}'));
      await _pumpUntil(tester, payAccount, 'pay action of the new account');
      expect(
        _textOf(tester, find.byKey(ValueKey('account-subtotal-${account.id}'))),
        'Subtotal: 1500',
      );
      await _tapVisible(tester, payAccount);
      await _pumpUntil(
        tester,
        find.byKey(const ValueKey('account-pay-dialog')),
        'account payment dialog',
      );
      await tester.enterText(
        find.byKey(const ValueKey('account-pay-method')),
        'cash',
      );
      await tester.pump();
      await _tapVisible(
        tester,
        find.byKey(const ValueKey('payment-tip-amount-mode')),
      );
      await tester.enterText(
        find.byKey(const ValueKey('payment-tip-amount')),
        '${seed.tip}',
      );
      await tester.pump();
      final due = 1500 + seed.tip;
      expect(
        _textOf(tester, find.byKey(const ValueKey('account-pay-due'))),
        'Total a pagar: $due',
      );
      const tendered = 3000;
      await tester.enterText(
        find.byKey(const ValueKey('account-pay-tendered')),
        '$tendered',
      );
      await tester.pump();
      expect(
        _textOf(tester, find.byKey(const ValueKey('account-pay-change'))),
        'Cambio: ${tendered - due}',
      );
      await _capture(tester, '05-account-tip-change');
      await _tapVisible(
        tester,
        find.byKey(const ValueKey('account-pay-submit')),
      );
      await _pumpUntilGone(
        tester,
        find.byKey(const ValueKey('account-pay-dialog')),
        'account payment dialog closed',
      );
      await _pumpUntilText(
        tester,
        find.byKey(ValueKey('account-status-${account.id}')),
        'Pagada',
        'account marked as paid',
      );
      expect(
        _textOf(tester, find.byKey(ValueKey('account-tip-${account.id}'))),
        'Propina: ${seed.tip}',
      );
      await _capture(tester, '06-account-paid');

      await _tapVisible(tester, find.byKey(const ValueKey('accounts-close')));
      await _pumpUntilGone(
        tester,
        find.byKey(const ValueKey('accounts-dialog')),
        'accounts dialog closed',
      );
      await _pumpUntilText(
        tester,
        find.byKey(ValueKey('order-total-tip-${seed.orderId}')),
        'Propina: ${seed.tip}',
        'order tip updated after paying the account',
      );
      await _capture(tester, '07-order-tip');

      // History with time and method filters; the card order must be excluded.
      await _tapVisible(tester, find.byKey(const ValueKey('orders-history')));
      await _pumpUntil(
        tester,
        find.byKey(const ValueKey('orders-history-dialog')),
        'history dialog',
      );
      await _pumpUntil(
        tester,
        find.byKey(ValueKey('order-history-${seed.cashOrderId}')),
        'seeded closed cash order in history',
        timeout: const Duration(seconds: 60),
      );
      await tester.enterText(
        find.byKey(const ValueKey('history-from')),
        '00:00',
      );
      await tester.enterText(find.byKey(const ValueKey('history-to')), '23:59');
      await tester.enterText(
        find.byKey(const ValueKey('history-method')),
        'cash',
      );
      await _tapVisible(tester, find.byKey(const ValueKey('history-apply')));
      await _pumpUntilGone(
        tester,
        find.byKey(const ValueKey('orders-history-loading')),
        'history filter request finished',
      );
      await _pumpUntil(
        tester,
        find.byKey(ValueKey('order-history-${seed.cashOrderId}')),
        'cash order after filtering',
      );
      await _pumpUntilGone(
        tester,
        find.byKey(ValueKey('order-history-${seed.cardOrderId}')),
        'card order excluded by the cash filter',
      );
      expect(
        _textOf(
          tester,
          find.byKey(ValueKey('order-history-total-${seed.cashOrderId}')),
        ),
        contains('Total: ${seed.cashOrderTotal}'),
      );
      expect(
        _textOf(
          tester,
          find.byKey(ValueKey('invoice-group-history-${seed.cashOrderId}-0')),
        ),
        contains('1 × Café UI'),
      );
      final historyChild = _textOf(
        tester,
        find.byKey(ValueKey('invoice-group-history-${seed.cashOrderId}-1')),
      );
      expect(historyChild, contains('1 × Extra UI'));
      expect(historyChild, contains('Sin hielo historial'));
      await _capture(tester, '08-history-filtered');
      await _tapVisible(
        tester,
        find.byKey(const ValueKey('orders-history-close')),
      );
      await _pumpUntilGone(
        tester,
        find.byKey(const ValueKey('orders-history-dialog')),
        'history dialog closed',
      );

      await _tapVisible(tester, find.byKey(const ValueKey('client-logout')));
      await _pumpUntil(
        tester,
        find.byKey(const ValueKey('username-field')),
        'login screen after logout',
        timeout: const Duration(seconds: 60),
      );
    },
    skip: !_enabled,
    timeout: const Timeout(Duration(minutes: 8)),
  );
}

/// Seeds the real stack through HTTPS. Admin owns catalog/hall setup; the
/// waiter owns operation orders. Customized lines and split accounts are created
/// with `OperationApi`, not by writing to PostgreSQL.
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
  final waiterApi = OperationApi(token: waiter.token, identity: waiterIdentity);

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
    {'identifier': 'UI1', 'x': 40, 'y': 60, 'width': 120, 'height': 80},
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
  final categoryId =
      (category['category'] as Map<String, dynamic>)['id'] as int;
  final specialCategory = await _call(
    adminIdentity,
    admin.token,
    'POST',
    '/api/v1/catalog/admin/menus/$menuId/categories',
    {'name': 'Especiales UI', 'isSpecial': true},
  );
  final specialCategoryId =
      (specialCategory['category'] as Map<String, dynamic>)['id'] as int;
  final ingredientCategory = await _call(
    adminIdentity,
    admin.token,
    'POST',
    '/api/v1/catalog/admin/ingredient-categories',
    {'name': 'Ingredientes UI $suffix'},
  );
  final ingredientCategoryId =
      (ingredientCategory['category'] as Map<String, dynamic>)['id'] as int;
  final ingredient = await _call(
    adminIdentity,
    admin.token,
    'POST',
    '/api/v1/catalog/admin/ingredients',
    {'name': 'Hielo UI $suffix', 'categoryId': ingredientCategoryId},
  );
  final ingredientId =
      (ingredient['ingredient'] as Map<String, dynamic>)['id'] as int;

  final product = await _call(
    adminIdentity,
    admin.token,
    'POST',
    '/api/v1/catalog/admin/menus/$menuId/products',
    {
      'name': 'Café UI',
      'description': 'Producto de aceptación UI',
      'value': 3500,
      'categoryId': categoryId,
      'ingredientIds': <int>[],
      'hallIds': <int>[],
    },
  );
  final productId = (product['product'] as Map<String, dynamic>)['id'] as int;
  final specialProduct = await _call(
    adminIdentity,
    admin.token,
    'POST',
    '/api/v1/catalog/admin/menus/$menuId/products',
    {
      'name': 'Extra UI',
      'description': 'Línea especial de aceptación UI',
      'value': 1500,
      'categoryId': specialCategoryId,
      'ingredientIds': [ingredientId],
      'hallIds': <int>[],
    },
  );
  final specialProductId =
      (specialProduct['product'] as Map<String, dynamic>)['id'] as int;

  await _call(
    adminIdentity,
    admin.token,
    'POST',
    '/api/v1/operation/halls/$hallId/employees',
    {'userId': waiterId},
  );

  // Operation only gets products from the AMQP catalog projection.
  await _waitFor(
    () async {
      final snapshot = await waiterApi.products(hallId);
      final parent = snapshot.products.where((item) => item.id == productId);
      final special = snapshot.products.where(
        (item) => item.id == specialProductId,
      );
      return parent.length == 1 &&
          special.length == 1 &&
          special.single.categorySpecial &&
          special.single.ingredients.any((item) => item.id == ingredientId);
    },
    'operation catalog projection received the customized products',
    timeout: const Duration(seconds: 40),
  );

  final order = await waiterApi.createTableOrder(hallId, tableId);
  final withLines = await waiterApi.addOrderItemsBatch(order.id, [
    OrderItemBatchEntry(productId: productId, quantity: 2),
    OrderItemBatchEntry(
      productId: specialProductId,
      quantity: 1,
      specifications: 'Sin hielo UI',
      removedIngredientIds: [ingredientId],
      parentIndex: 0,
    ),
  ], description: 'Nota general UI');
  expect(withLines.total, 8500);
  final parentItem = withLines.items.firstWhere(
    (item) => item.parentOrderItemId == null,
  );
  final childItem = withLines.items.firstWhere(
    (item) => item.parentOrderItemId == parentItem.id,
  );
  final delivered = await waiterApi.deliverOrderItem(order.id, childItem.id, 1);
  expect(
    delivered.items
        .firstWhere((item) => item.id == childItem.id)
        .deliveredQuantity,
    1,
  );

  // Closed cash order with tip/change for filtered history.
  final cash = await waiterApi.createExternalOrder(hallId, 'Historial UI');
  final cashLines = await waiterApi.addOrderItemsBatch(cash.id, [
    OrderItemBatchEntry(productId: productId, quantity: 1),
    OrderItemBatchEntry(
      productId: specialProductId,
      quantity: 1,
      specifications: 'Sin hielo historial',
      removedIngredientIds: [ingredientId],
      parentIndex: 0,
    ),
  ], description: 'Nota historial');
  final cashClosed = await waiterApi.payOrder(
    cash.id,
    'cash',
    cashLines.total,
    tip: 500,
    tendered: cashLines.total + 500 + 1000,
  );
  expect(cashClosed.status, OrderStatus.closed);
  expect(cashClosed.totalTip, 500);

  // A card order proves the method filter really excludes other methods.
  final card = await waiterApi.createExternalOrder(hallId, 'Historial tarjeta');
  final cardLines = await waiterApi.addOrderItem(card.id, productId, 1);
  final cardClosed = await waiterApi.payOrder(card.id, 'card', cardLines.total);
  expect(cardClosed.status, OrderStatus.closed);

  debugPrint(
    'Seeded hall=$hallId table=$tableId order=${order.id} '
    'parent=${parentItem.id} child=${childItem.id} cash=${cashClosed.id} '
    'card=${cardClosed.id}',
  );
  return _Seed(
    hallId: hallId,
    hallName: hallName,
    tableId: tableId,
    orderId: order.id,
    parentItemId: parentItem.id,
    childItemId: childItem.id,
    parentProductId: productId,
    childProductId: specialProductId,
    ingredientId: ingredientId,
    cashOrderId: cashClosed.id,
    cardOrderId: cardClosed.id,
    cashOrderTotal: cashLines.total,
    tip: 500,
  );
}

Future<OrderAccount> _waitForAccount(_Seed seed) async {
  final identity = IdentityClient(
    origin: identityOrigin(),
    clientName: 'operational',
    expectedRole: 'waiter',
    storage: _MemoryStorage(),
  );
  final session = await identity.login('daguilastro', '1234567890@Bc');
  final api = OperationApi(token: session.token, identity: identity);
  late OrderAccount account;
  await _waitFor(() async {
    final snapshot = await api.orders(seed.hallId);
    final order = snapshot.orders.firstWhere(
      (value) => value.id == seed.orderId,
    );
    final open = order.accounts.where(
      (value) => value.status == OrderAccountStatus.open,
    );
    if (open.isEmpty) return false;
    account = open.first;
    return true;
  }, 'the UI-created account is visible through the real API');
  return account;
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

Future<void> _reveal(WidgetTester tester, Finder finder) async {
  if (finder.evaluate().isNotEmpty) {
    await tester.ensureVisible(finder);
    await tester.pump(const Duration(milliseconds: 100));
    return;
  }
  final vertical = find.byWidgetPredicate(
    (widget) =>
        widget is Scrollable && widget.axisDirection == AxisDirection.down,
  );
  await tester.scrollUntilVisible(
    finder,
    280,
    scrollable: vertical.evaluate().isNotEmpty
        ? vertical.first
        : find.byType(Scrollable).first,
  );
  await tester.pump(const Duration(milliseconds: 100));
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

Future<void> _pumpUntilText(
  WidgetTester tester,
  Finder finder,
  String expected,
  String reason, {
  Duration timeout = const Duration(seconds: 30),
}) async {
  final deadline = DateTime.now().add(timeout);
  while (DateTime.now().isBefore(deadline)) {
    await tester.pump();
    if (finder.evaluate().isNotEmpty && _textOf(tester, finder) == expected) {
      return;
    }
    await Future<void>.delayed(const Duration(milliseconds: 120));
  }
  fail('Timed out waiting for $reason');
}

Future<void> _pumpUntilGone(
  WidgetTester tester,
  Finder finder,
  String reason, {
  Duration timeout = const Duration(seconds: 15),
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

String _textOf(WidgetTester tester, Finder finder) {
  final widget = tester.widget<Text>(finder);
  return widget.data ?? widget.textSpan?.toPlainText() ?? '';
}

String _fieldText(WidgetTester tester, Finder finder) =>
    tester.widget<TextField>(finder).controller?.text ?? '';

Future<void> _tapVisible(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pump(const Duration(milliseconds: 150));
  await tester.tap(finder, warnIfMissed: false);
  await tester.pump(const Duration(milliseconds: 150));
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
