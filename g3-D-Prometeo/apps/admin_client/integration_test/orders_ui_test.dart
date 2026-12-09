import 'dart:convert';
import 'dart:io';

import 'package:device_auth/device_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:restaurante_admin/main.dart' as app;
import 'package:restaurante_admin/services/operation_api/operation_api.dart';
import 'package:restaurante_admin/services/reports_api/reports_api.dart';

/// Renderizada en Linux real contra un stack real aislado.
///
/// La prueba siembra salón, mesa, catálogo con categoría especial e ingrediente,
/// un pedido personalizado y una venta cerrada con propina; después arranca
/// `main()`, inicia sesión y recorre Operación, la gestión estructural y
/// Reportes.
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
  _Seed({
    required this.hallId,
    required this.hallName,
    required this.tableId,
    required this.parentProductId,
    required this.childProductId,
    required this.ingredientId,
    required this.openOrderId,
    required this.parentItemId,
    required this.childItemId,
    required this.closedOrderId,
    required this.closedTotal,
    required this.tip,
    required this.api,
    required this.reports,
  });

  final int hallId;
  final String hallName;
  final int tableId;
  final int parentProductId;
  final int childProductId;
  final int ingredientId;
  final int openOrderId;
  final int parentItemId;
  final int childItemId;
  final int closedOrderId;
  final int closedTotal;
  final int tip;
  final OperationApi api;
  final ReportsApi reports;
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
  final reports = ReportsApi(token: session.token, identity: identity);
  final suffix = DateTime.now().millisecondsSinceEpoch;
  final hall = await api.createHall('UI $suffix');
  final table = await api.createTable(
    hall.id,
    identifier: 'M1',
    x: 40,
    y: 60,
    width: 120,
    height: 80,
  );
  final menu = await _call(
    identity,
    session.token,
    'POST',
    '/api/v1/catalog/admin/menus',
    {
      'name': 'Carta UI $suffix',
      'hallAssignments': [
        {'hallId': hall.id, 'isPrimary': true},
      ],
    },
  );
  final menuId = (menu['menu'] as Map<String, dynamic>)['id'] as int;
  final category = await _call(
    identity,
    session.token,
    'POST',
    '/api/v1/catalog/admin/menus/$menuId/categories',
    {'name': 'Bebidas'},
  );
  final categoryId =
      (category['category'] as Map<String, dynamic>)['id'] as int;
  final specialCategory = await _call(
    identity,
    session.token,
    'POST',
    '/api/v1/catalog/admin/menus/$menuId/categories',
    {'name': 'Especiales', 'isSpecial': true},
  );
  final specialCategoryId =
      (specialCategory['category'] as Map<String, dynamic>)['id'] as int;
  final ingredientCategory = await _call(
    identity,
    session.token,
    'POST',
    '/api/v1/catalog/admin/ingredient-categories',
    {'name': 'Ingredientes UI $suffix'},
  );
  final ingredientCategoryId =
      (ingredientCategory['category'] as Map<String, dynamic>)['id'] as int;
  final ingredient = await _call(
    identity,
    session.token,
    'POST',
    '/api/v1/catalog/admin/ingredients',
    {'name': 'Hielo admin $suffix', 'categoryId': ingredientCategoryId},
  );
  final ingredientId =
      (ingredient['ingredient'] as Map<String, dynamic>)['id'] as int;
  final product = await _call(
    identity,
    session.token,
    'POST',
    '/api/v1/catalog/admin/menus/$menuId/products',
    {
      'name': 'Café admin',
      'description': 'Producto de aceptación UI',
      'value': 3500,
      'categoryId': categoryId,
      'ingredientIds': <int>[],
      'hallIds': <int>[],
    },
  );
  final parentProductId =
      (product['product'] as Map<String, dynamic>)['id'] as int;
  final specialProduct = await _call(
    identity,
    session.token,
    'POST',
    '/api/v1/catalog/admin/menus/$menuId/products',
    {
      'name': 'Extra admin',
      'description': 'Línea especial de aceptación UI',
      'value': 1500,
      'categoryId': specialCategoryId,
      'ingredientIds': [ingredientId],
      'hallIds': <int>[],
    },
  );
  final childProductId =
      (specialProduct['product'] as Map<String, dynamic>)['id'] as int;

  // La proyección de catálogo llega por RabbitMQ; esperar antes de pedir.
  await _waitFor(
    () async {
      final snapshot = await api.products(hall.id);
      final parent = snapshot.products.where(
        (item) => item.id == parentProductId,
      );
      final child = snapshot.products.where(
        (item) => item.id == childProductId,
      );
      return parent.length == 1 &&
          child.length == 1 &&
          child.single.categorySpecial &&
          child.single.ingredients.any((item) => item.id == ingredientId);
    },
    'operation projected the customized products',
    timeout: const Duration(seconds: 40),
  );

  final openOrder = await api.createTableOrder(hall.id, table.id);
  final withLines = await api.addOrderItemsBatch(openOrder.id, [
    OrderItemBatchEntry(productId: parentProductId, quantity: 1),
    OrderItemBatchEntry(
      productId: childProductId,
      quantity: 1,
      specifications: 'Sin hielo admin',
      removedIngredientIds: [ingredientId],
      parentIndex: 0,
    ),
  ], description: 'Nota general admin');
  expect(withLines.total, 5000);
  final parentItem = withLines.items.firstWhere(
    (item) => item.parentOrderItemId == null,
  );
  final childItem = withLines.items.firstWhere(
    (item) => item.parentOrderItemId == parentItem.id,
  );
  expect(childItem.removedIngredientIds, [ingredientId]);
  await api.deliverOrderItem(openOrder.id, childItem.id, 1);

  // Una venta cerrada con propina para Reportes y el historial operativo.
  final closed = await api.createExternalOrder(hall.id, 'Mostrador UI');
  final closedLines = await api.addOrderItemsBatch(closed.id, [
    OrderItemBatchEntry(productId: parentProductId, quantity: 1),
    OrderItemBatchEntry(
      productId: childProductId,
      quantity: 1,
      specifications: 'Sin hielo reportes',
      removedIngredientIds: [ingredientId],
      parentIndex: 0,
    ),
  ]);
  const tip = 700;
  final paid = await _call(
    identity,
    session.token,
    'POST',
    '/api/v1/operation/orders/${closed.id}/payments',
    {
      'method': 'cash',
      'amount': closedLines.total,
      'tip': tip,
      'tendered': closedLines.total + tip + 1500,
    },
  );
  final paidOrder = paid['order'] as Map<String, dynamic>;
  expect(paidOrder['status'], 'closed');
  expect(paidOrder['totalTip'], tip);

  // El consumidor de reportes debe haber proyectado la propina antes de la UI.
  await _waitFor(
    () async {
      try {
        final sales = await reports.sales(hallId: hall.id, limit: 50);
        return sales.sales.any(
          (sale) => sale.orderId == closed.id && sale.tip == tip,
        );
      } on Object {
        return false;
      }
    },
    'reports projected the closed order with its tip',
    timeout: const Duration(seconds: 60),
  );
  final closedAt = DateTime.parse(paidOrder['closedAt'] as String).toUtc();
  final summary = await reports.summary(
    hallId: hall.id,
    date: _dayText(closedAt),
  );
  expect(summary.tip, tip, reason: 'summary tip must stay separate from total');
  expect(summary.total, closedLines.total);

  final seed = _Seed(
    hallId: hall.id,
    hallName: hall.name,
    tableId: table.id,
    parentProductId: parentProductId,
    childProductId: childProductId,
    ingredientId: ingredientId,
    openOrderId: openOrder.id,
    parentItemId: parentItem.id,
    childItemId: childItem.id,
    closedOrderId: closed.id,
    closedTotal: closedLines.total,
    tip: tip,
    api: api,
    reports: reports,
  );
  await _writeSeed(seed);
  return seed;
}

String _dayText(DateTime value) {
  final utc = value.toUtc();
  return '${utc.year.toString().padLeft(4, '0')}-'
      '${utc.month.toString().padLeft(2, '0')}-'
      '${utc.day.toString().padLeft(2, '0')}';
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

Future<void> _writeSeed(_Seed seed) async {
  if (_shotDir.isEmpty) return;
  try {
    await Directory(_shotDir).create(recursive: true);
    await File('$_shotDir/seed.json').writeAsString(
      const JsonEncoder.withIndent('  ').convert({
        'hallId': seed.hallId,
        'hallName': seed.hallName,
        'tableId': seed.tableId,
        'parentProductId': seed.parentProductId,
        'childProductId': seed.childProductId,
        'ingredientId': seed.ingredientId,
        'openOrderId': seed.openOrderId,
        'parentItemId': seed.parentItemId,
        'childItemId': seed.childItemId,
        'closedOrderId': seed.closedOrderId,
        'closedTotal': seed.closedTotal,
        'tip': seed.tip,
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

String _fieldText(WidgetTester tester, Finder finder) =>
    tester.widget<TextField>(finder).controller?.text ?? '';

Future<HallTable> _waitForTable(
  OperationApi api,
  int hallId,
  String identifier,
) async {
  late HallTable table;
  await _waitFor(() async {
    final layout = await api.layout(hallId);
    final matches = layout.tables.where(
      (value) => value.identifier == identifier,
    );
    if (matches.isEmpty) return false;
    table = matches.first;
    return true;
  }, 'table $identifier in the real layout');
  return table;
}

Future<HallGroup> _waitForGroup(
  OperationApi api,
  int hallId,
  String identifier,
) async {
  late HallGroup group;
  await _waitFor(() async {
    final layout = await api.layout(hallId);
    final matches = layout.groups.where(
      (value) => value.visibleIdentifier == identifier,
    );
    if (matches.isEmpty) return false;
    group = matches.first;
    return true;
  }, 'group $identifier in the real layout');
  return group;
}

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'renders structural management, customized operation and reports with tip',
    (tester) async {
      binding.platformDispatcher.localeTestValue = const Locale('es');
      addTearDown(binding.platformDispatcher.clearLocaleTestValue);
      final seed = await _seed();
      debugPrint(
        'UI-E2E seeded hall=${seed.hallId} order=${seed.openOrderId} '
        'closed=${seed.closedOrderId} tip=${seed.tip}',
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
      expect(
        find.byKey(ValueKey('operation-table-${seed.tableId}')),
        findsOneWidget,
      );

      await _requestShot('operation-selected');
      final ordersPanel = find.byKey(const ValueKey('orders-panel'));
      await _reveal(tester, ordersPanel);
      expect(ordersPanel, findsOneWidget);

      // Operation view of the customized order: general note, indented child,
      // line note, removed ingredient and grouped invoice.
      final orderCard = find.byKey(
        ValueKey('orders-order-${seed.openOrderId}'),
      );
      await _waitForFinder(
        tester,
        orderCard,
        timeout: const Duration(seconds: 30),
        reason: 'the customized open order',
      );
      await _reveal(tester, orderCard);
      expect(
        _fieldText(tester, find.byKey(const ValueKey('order-note'))),
        'Nota general admin',
      );
      await _waitForFinder(
        tester,
        find.byKey(ValueKey('order-parent-${seed.childItemId}')),
        reason: 'the indented special child line',
      );
      expect(
        _textOf(
          tester,
          find.byKey(ValueKey('order-item-note-text-${seed.childItemId}')),
        ),
        'Sin hielo admin',
      );
      expect(
        find.descendant(
          of: find.byKey(
            ValueKey('orders-item-${seed.openOrderId}-${seed.childItemId}'),
          ),
          matching: find.textContaining(
            'Sin ingredientes: #${seed.ingredientId}',
          ),
        ),
        findsOneWidget,
      );
      await _waitForFinder(
        tester,
        find.byKey(ValueKey('order-invoice-${seed.openOrderId}')),
        reason: 'the grouped invoice',
      );
      expect(
        _textOf(tester, find.byKey(const ValueKey('invoice-group-0'))),
        contains('1 × Café admin'),
      );
      final childGroup = _textOf(
        tester,
        find.byKey(const ValueKey('invoice-group-1')),
      );
      expect(childGroup, contains('1 × Extra admin'));
      expect(childGroup, contains('Sin hielo admin'));
      expect(childGroup, contains('hijo de #${seed.parentItemId}'));
      await _requestShot('operation-customized-order');

      // Structural management: create and delete a table through the real UI.
      await _tap(
        tester,
        find.byKey(const ValueKey('operation-create-table')),
        label: 'create table',
      );
      await _waitForFinder(
        tester,
        find.byKey(const ValueKey('structure-table-dialog')),
        reason: 'new table dialog',
      );
      await tester.enterText(
        find.byKey(const ValueKey('structure-table-identifier')),
        'N1',
      );
      await tester.pump(const Duration(milliseconds: 100));
      await _tap(
        tester,
        find.byKey(const ValueKey('structure-table-submit')),
        label: 'submit new table',
      );
      await _pumpUntilGone(
        tester,
        find.byKey(const ValueKey('structure-table-dialog')),
      );
      final createdTable = await _waitForTable(seed.api, seed.hallId, 'N1');
      await _waitForFinder(
        tester,
        find.byKey(ValueKey('operation-table-${createdTable.id}')),
        timeout: const Duration(seconds: 30),
        reason: 'the newly created table in the layout',
      );
      await _requestShot('operation-table-created');
      await _tap(
        tester,
        find.byKey(ValueKey('operation-table-delete-${createdTable.id}')),
        label: 'delete created table',
      );
      await _waitForFinder(
        tester,
        find.byKey(const ValueKey('structure-delete-dialog')),
        reason: 'delete confirmation dialog',
      );
      await _tap(
        tester,
        find.byKey(
          ValueKey('operation-table-delete-confirm-${createdTable.id}'),
        ),
        label: 'confirm table deletion',
      );
      await _pumpUntilGone(
        tester,
        find.byKey(ValueKey('operation-table-${createdTable.id}')),
        timeout: const Duration(seconds: 30),
      );
      await _requestShot('operation-table-deleted');

      // Structural management: create and delete an empty group.
      await _tap(
        tester,
        find.byKey(const ValueKey('operation-create-group')),
        label: 'create group',
      );
      await _waitForFinder(
        tester,
        find.byKey(const ValueKey('structure-group-dialog')),
        reason: 'new group dialog',
      );
      await tester.enterText(
        find.byKey(const ValueKey('structure-group-identifier')),
        'G1',
      );
      await tester.pump(const Duration(milliseconds: 100));
      await _tap(
        tester,
        find.byKey(const ValueKey('structure-group-submit')),
        label: 'submit new group',
      );
      await _pumpUntilGone(
        tester,
        find.byKey(const ValueKey('structure-group-dialog')),
      );
      final createdGroup = await _waitForGroup(seed.api, seed.hallId, 'G1');
      await _waitForFinder(
        tester,
        find.byKey(ValueKey('operation-group-${createdGroup.id}')),
        timeout: const Duration(seconds: 30),
        reason: 'the newly created group in the layout',
      );
      await _requestShot('operation-group-created');
      await _tap(
        tester,
        find.byKey(ValueKey('operation-group-delete-${createdGroup.id}')),
        label: 'delete created group',
      );
      await _waitForFinder(
        tester,
        find.byKey(const ValueKey('structure-delete-dialog')),
        reason: 'group delete confirmation dialog',
      );
      await _tap(
        tester,
        find.byKey(
          ValueKey('operation-group-delete-confirm-${createdGroup.id}'),
        ),
        label: 'confirm group deletion',
      );
      await _pumpUntilGone(
        tester,
        find.byKey(ValueKey('operation-group-${createdGroup.id}')),
        timeout: const Duration(seconds: 30),
      );
      await _requestShot('operation-group-deleted');

      // Reports with tip: the summary card and the closed sale keep it separate.
      await _tap(
        tester,
        _textEither('Reportes', 'Reports'),
        label: 'reports section',
      );
      await _waitForFinder(
        tester,
        find.byKey(const ValueKey('reports-summary')),
        timeout: const Duration(seconds: 60),
        reason: 'the real reports summary',
      );
      final saleTile = find.byKey(
        ValueKey('reports-sale-${seed.closedOrderId}'),
      );
      await _waitForFinder(
        tester,
        saleTile,
        timeout: const Duration(seconds: 30),
        reason: 'the closed sale in reports',
      );
      final tipCard = find.byKey(const ValueKey('reports-summary-tip'));
      expect(tipCard, findsOneWidget);
      expect(
        find.descendant(of: tipCard, matching: find.text('\$700')),
        findsOneWidget,
      );
      final totalCard = find.byKey(const ValueKey('reports-summary-total'));
      expect(
        find.descendant(of: totalCard, matching: find.text('\$5 000')),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: saleTile,
          matching: find.textContaining('Propina: \$700'),
        ),
        findsOneWidget,
      );
      await _requestShot('reports-tip');

      debugPrint('UI-E2E passed on the Linux device');
    },
    skip: !_enabled,
    timeout: const Timeout(Duration(minutes: 10)),
  );
}
