import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:restaurante_admin/features/operation_reads/parts/orders_controller.dart';
import 'package:restaurante_admin/features/operation_reads/parts/orders_panel.dart';
import 'package:restaurante_admin/services/operation_api/operation_api.dart';

HallSummary _hall(int id) =>
    HallSummary(id: id, name: 'Salón $id', hidden: false);

HallLayout _layout() => HallLayout(
  layoutVersion: 4,
  permissionsVersion: 2,
  hall: _hall(7),
  tables: const [
    HallTable(
      id: 11,
      identifier: 'M1',
      x: 10,
      y: 20,
      width: 30,
      height: 40,
      rotation: 0,
    ),
    HallTable(
      id: 12,
      identifier: 'M2',
      x: 60,
      y: 20,
      width: 30,
      height: 40,
      rotation: 0,
    ),
  ],
  walls: const [],
  groups: const [],
);

HallProductSnapshot _products() => HallProductSnapshot.fromJson({
  'hallId': 7,
  'products': [
    {'id': 5, 'name': 'Café', 'value': 3500},
    {'id': 6, 'name': 'Té', 'value': 2500},
  ],
});

List<OrderItem> _items({int quantity = 2, int delivered = 0}) => [
  OrderItem(
    id: 11,
    productId: 5,
    name: 'Café',
    unitValue: 3500,
    quantity: quantity,
    deliveredQuantity: delivered,
  ),
];

OperationOrder _order({
  int id = 7,
  int? tableId = 11,
  bool external = false,
  String? customerName,
  OperationOrderStatus status = OperationOrderStatus.waiting,
  List<OrderItem>? items,
  DateTime? closedAt,
  List<OrderPayment>? payments,
  int? totalPaid,
  int? remaining,
}) {
  final lines = items ?? _items();
  final total = lines.fold<int>(
    0,
    (sum, item) => sum + item.unitValue * item.quantity,
  );
  final paymentLines = payments ?? const <OrderPayment>[];
  final paid =
      totalPaid ??
      paymentLines.fold<int>(0, (sum, payment) => sum + payment.amount);
  return OperationOrder(
    id: id,
    hallId: 7,
    tableId: tableId,
    external: external,
    customerName: customerName,
    status: status,
    openedBy: 9,
    openedAt: DateTime.utc(2026, 11, 26, 12),
    closedAt: closedAt,
    items: lines,
    total: total,
    payments: paymentLines,
    totalPaid: paid,
    remaining: remaining ?? total - paid,
  );
}

class _FakeOperationApi extends OperationApi {
  _FakeOperationApi({required this.hallsResult, required this.layouts})
    : super(token: 'test-token');

  final List<HallSummary> hallsResult;
  final Map<int, HallLayout> layouts;
  OrderSnapshot ordersSnapshot = const OrderSnapshot(
    hallId: 7,
    ordersVersion: 1,
    orders: [],
  );
  HallProductSnapshot productSnapshot = _products();
  OperationApiException? ordersError;
  OperationApiException? itemMutationError;
  OperationApiException? paymentError;
  OperationApiException? historyError;
  OperationApiException? closeError;
  OrderHistory historyResult = OrderHistory.fromJson({
    'hallId': 7,
    'orders': <Object>[],
  });
  int historyCalls = 0;
  int _paymentId = 30;
  String? lastMutation;
  List<Object?> lastArgs = const [];
  int mutationCalls = 0;
  int hallsCalls = 0;

  @override
  Future<List<HallSummary>> halls() async {
    hallsCalls++;
    return hallsResult;
  }

  @override
  Future<HallLayout> layout(int hallId) async => layouts[hallId]!;

  @override
  Future<HallVersions> versions(int hallId) async => HallVersions(
    hallId: hallId,
    layoutVersion: layouts[hallId]!.layoutVersion,
    permissionsVersion: layouts[hallId]!.permissionsVersion,
    ordersVersion: ordersSnapshot.ordersVersion,
  );

  @override
  Future<OrderSnapshot> orders(int hallId) async {
    final error = ordersError;
    if (error != null) throw error;
    return ordersSnapshot;
  }

  @override
  Future<HallProductSnapshot> products(int hallId) async => productSnapshot;

  @override
  Future<OrderHistory> orderHistory(
    int hallId, {
    int limit = 50,
    DateTime? from,
    DateTime? to,
    String? paymentMethod,
  }) async {
    historyCalls++;
    historyFrom = from;
    historyTo = to;
    historyMethod = paymentMethod;
    final error = historyError;
    if (error != null) throw error;
    return historyResult;
  }

  DateTime? historyFrom;
  DateTime? historyTo;
  String? historyMethod;

  Future<OperationOrder> _write(String name, List<Object?> args) async {
    mutationCalls++;
    lastMutation = name;
    lastArgs = args;
    throw StateError('not configured: $name');
  }

  @override
  Future<OperationOrder> createTableOrder(int hallId, int tableId) async {
    mutationCalls++;
    lastMutation = 'createTableOrder';
    lastArgs = [hallId, tableId];
    return _order(tableId: tableId);
  }

  @override
  Future<OperationOrder> createExternalOrder(int hallId, [String? name]) async {
    mutationCalls++;
    lastMutation = 'createExternalOrder';
    lastArgs = [hallId, name];
    return _order(tableId: null, external: true, customerName: name);
  }

  @override
  Future<OperationOrder> addOrderItem(
    int orderId,
    int productId,
    int quantity, {
    String? specifications,
    List<int> removedIngredientIds = const [],
    int? parentItemId,
  }) async {
    mutationCalls++;
    lastMutation = 'addOrderItem';
    lastArgs = [
      orderId,
      productId,
      quantity,
      specifications,
      removedIngredientIds,
      parentItemId,
    ];
    return _order(
      id: orderId,
      items: [
        ..._items(),
        OrderItem(
          id: 12,
          productId: productId,
          name: productId == 6 ? 'Té' : 'Café',
          unitValue: productId == 6 ? 2500 : 3500,
          quantity: quantity,
          deliveredQuantity: 0,
        ),
      ],
    );
  }

  @override
  Future<OperationOrder> deliverAll(int orderId) async {
    mutationCalls++;
    lastMutation = 'deliverAll';
    lastArgs = [orderId];
    return _order(
      id: orderId,
      status: OperationOrderStatus.eating,
      items: _items(delivered: 2),
    );
  }

  @override
  Future<OperationOrder> closeOrder(
    int orderId, {
    String? paymentMethod,
  }) async {
    mutationCalls++;
    lastMutation = 'closeOrder';
    lastArgs = [orderId, paymentMethod];
    final error = closeError;
    if (error != null) throw error;
    final base = _baseOrder(orderId);
    return _order(
      id: orderId,
      tableId: base.tableId,
      external: base.external,
      customerName: base.customerName,
      status: OperationOrderStatus.closed,
      closedAt: DateTime.utc(2026, 11, 26, 13),
      items: base.items,
      payments: [
        OrderPayment(
          id: _paymentId++,
          method: paymentMethod ?? 'cash',
          amount: base.remaining,
          createdBy: 9,
          createdAt: DateTime.utc(2026, 11, 26, 13),
        ),
      ],
    );
  }

  @override
  Future<OperationOrder> payOrder(
    int orderId,
    String method,
    int amount,
  ) async {
    mutationCalls++;
    lastMutation = 'payOrder';
    lastArgs = [orderId, method, amount];
    final error = paymentError;
    if (error != null) throw error;
    final base = _baseOrder(orderId);
    final payments = [
      ...base.payments,
      OrderPayment(
        id: _paymentId++,
        method: method,
        amount: amount,
        createdBy: 9,
        createdAt: DateTime.utc(2026, 11, 26, 13),
      ),
    ];
    final paid = payments.fold(0, (sum, payment) => sum + payment.amount);
    final closed = paid >= base.total;
    return _order(
      id: base.id,
      tableId: base.tableId,
      external: base.external,
      customerName: base.customerName,
      status: closed ? OperationOrderStatus.closed : base.status,
      closedAt: closed ? DateTime.utc(2026, 11, 26, 13) : null,
      items: base.items,
      payments: payments,
    );
  }

  @override
  Future<OperationOrder> deliverOrderItem(
    int orderId,
    int itemId,
    int quantity,
  ) => _write('deliverOrderItem', [orderId, itemId, quantity]);

  @override
  Future<OperationOrder> transferOrder(int orderId, int tableId) =>
      _write('transferOrder', [orderId, tableId]);

  OperationOrder _baseOrder(int orderId) {
    for (final order in ordersSnapshot.orders) {
      if (order.id == orderId) return order;
    }
    return _order(id: orderId);
  }

  OperationOrder _copyOrder(
    OperationOrder base, {
    required List<OrderItem> items,
  }) => _order(
    id: base.id,
    tableId: base.tableId,
    external: base.external,
    customerName: base.customerName,
    status: base.status,
    items: items,
    closedAt: base.closedAt,
  );

  @override
  Future<OperationOrder> removeOrderItem(int orderId, int itemId) async {
    mutationCalls++;
    lastMutation = 'removeOrderItem';
    lastArgs = [orderId, itemId];
    final error = itemMutationError;
    if (error != null) throw error;
    final base = _baseOrder(orderId);
    return _copyOrder(
      base,
      items: [
        for (final item in base.items)
          if (item.id != itemId) item,
      ],
    );
  }

  @override
  Future<OperationOrder> updateOrderItem(
    int orderId,
    int itemId, {
    int? quantity,
    String? specifications,
    bool clearSpecifications = false,
    List<int>? removedIngredientIds,
    int? parentItemId,
    bool clearParent = false,
  }) async {
    mutationCalls++;
    lastMutation = 'updateOrderItem';
    lastArgs = [
      orderId,
      itemId,
      quantity,
      specifications,
      clearSpecifications,
      removedIngredientIds,
      parentItemId,
      clearParent,
    ];
    final error = itemMutationError;
    if (error != null) throw error;
    final base = _baseOrder(orderId);
    return _copyOrder(
      base,
      items: [
        for (final item in base.items)
          item.id == itemId
              ? OrderItem(
                  id: item.id,
                  productId: item.productId,
                  name: item.name,
                  unitValue: item.unitValue,
                  quantity: quantity ?? item.quantity,
                  deliveredQuantity: item.deliveredQuantity,
                  specifications: clearSpecifications
                      ? null
                      : specifications ?? item.specifications,
                  parentOrderItemId: clearParent
                      ? null
                      : parentItemId ?? item.parentOrderItemId,
                  removedIngredientIds:
                      removedIngredientIds ?? item.removedIngredientIds,
                  categoryName: item.categoryName,
                  categorySpecial: item.categorySpecial,
                )
              : item,
      ],
    );
  }

  @override
  Future<OperationOrder> addOrderItemsBatch(
    int orderId,
    List<OrderItemBatchEntry> items, {
    String? description,
  }) async {
    mutationCalls++;
    lastMutation = 'addOrderItemsBatch';
    lastArgs = [orderId, items, description];
    final base = _baseOrder(orderId);
    var nextId = 100;
    return _order(
      id: base.id,
      tableId: base.tableId,
      external: base.external,
      customerName: base.customerName,
      status: base.status,
      items: [
        ...base.items,
        for (final entry in items)
          OrderItem(
            id: nextId++,
            productId: entry.productId,
            name: 'Producto ${entry.productId}',
            unitValue: 1000,
            quantity: entry.quantity,
            deliveredQuantity: 0,
          ),
      ],
    );
  }

  @override
  Future<OperationOrder> updateOrderDescription(
    int orderId,
    String? description,
  ) async {
    mutationCalls++;
    lastMutation = 'updateOrderDescription';
    lastArgs = [orderId, description];
    final base = _baseOrder(orderId);
    return OperationOrder(
      id: base.id,
      hallId: base.hallId,
      tableId: base.tableId,
      external: base.external,
      customerName: base.customerName,
      status: base.status,
      openedBy: base.openedBy,
      openedAt: base.openedAt,
      closedAt: base.closedAt,
      items: base.items,
      total: base.total,
      payments: base.payments,
      totalPaid: base.totalPaid,
      remaining: base.remaining,
      description: description == null || description.isEmpty
          ? null
          : description,
    );
  }

  @override
  Future<OperationOrder> undoDelivery(int orderId, int itemId) async {
    mutationCalls++;
    lastMutation = 'undoDelivery';
    lastArgs = [orderId, itemId];
    final base = _baseOrder(orderId);
    return _copyOrder(
      base,
      items: [
        for (final item in base.items)
          item.id == itemId
              ? OrderItem(
                  id: item.id,
                  productId: item.productId,
                  name: item.name,
                  unitValue: item.unitValue,
                  quantity: item.quantity,
                  deliveredQuantity: item.deliveredQuantity - 1,
                  specifications: item.specifications,
                  parentOrderItemId: item.parentOrderItemId,
                  removedIngredientIds: item.removedIngredientIds,
                  categoryName: item.categoryName,
                  categorySpecial: item.categorySpecial,
                )
              : item,
      ],
    );
  }
}

Future<void> _pump(WidgetTester tester, _FakeOperationApi api) async {
  await tester.pumpWidget(_OrdersHarness(api: api));
  await tester.pumpAndSettle();
}

/// Monta el panel de pedidos del salón 7 como lo hacía el editor antes de
/// separar el lienzo a pantalla completa.
class _OrdersHarness extends StatefulWidget {
  const _OrdersHarness({required this.api, super.key});

  final _FakeOperationApi api;

  @override
  State<_OrdersHarness> createState() => _OrdersHarnessState();
}

class _OrdersHarnessState extends State<_OrdersHarness> {
  late final OrdersController _controller = OrdersController(
    api: widget.api,
    onState: () {
      if (mounted) setState(() {});
    },
    onSelectionLost: () {
      if (!mounted) return;
      setState(() {
        _lost = true;
        _controller.clear();
      });
    },
  );

  bool _lost = false;

  OrdersController get controller => _controller;

  @override
  void initState() {
    super.initState();
    _controller.select(7);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      home: Scaffold(
        body: _lost
            ? const Text(
                'El salón ya no está disponible. Se ha cerrado la selección.',
              )
            : SingleChildScrollView(
                padding: const EdgeInsets.all(16),
                child: OrdersPanel(
                  spanish: true,
                  controller: _controller,
                  tables: _layout().tables,
                ),
              ),
      ),
    );
  }
}

Future<void> _reveal(WidgetTester tester, String key) async {
  await tester.scrollUntilVisible(
    find.byKey(ValueKey(key)),
    300,
    scrollable: find.byType(Scrollable).first,
  );
  await tester.pumpAndSettle();
}

Future<void> _tap(WidgetTester tester, String key) async {
  final finder = find.byKey(ValueKey(key));
  if (finder.evaluate().isEmpty) await _reveal(tester, key);
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('creates a table order and shows it on the panel', (
    tester,
  ) async {
    final api = _FakeOperationApi(
      hallsResult: [_hall(7)],
      layouts: {7: _layout()},
    );
    final harness = GlobalKey<_OrdersHarnessState>();
    await tester.pumpWidget(_OrdersHarness(key: harness, api: api));
    await tester.pumpAndSettle();

    await _reveal(tester, 'orders-panel');
    expect(find.byKey(const ValueKey('orders-panel')), findsOneWidget);
    expect(find.text('No hay pedidos abiertos.'), findsOneWidget);

    await harness.currentState!.controller.createTableOrder(11);
    await tester.pumpAndSettle();

    expect(api.lastMutation, 'createTableOrder');
    expect(api.lastArgs, [7, 11]);
    await _reveal(tester, 'orders-order-7');
    expect(find.byKey(const ValueKey('orders-order-7')), findsOneWidget);
    expect(find.text('Mesa M1'), findsOneWidget);
    expect(find.textContaining('\$7 000'), findsWidgets);
  });

  testWidgets('adds a product with quantity 1..99', (tester) async {
    final api = _FakeOperationApi(
      hallsResult: [_hall(7)],
      layouts: {7: _layout()},
    );
    api.ordersSnapshot = OrderSnapshot(
      hallId: 7,
      ordersVersion: 1,
      orders: [_order()],
    );
    await _pump(tester, api);

    await _tap(tester, 'orders-add-item-7');
    expect(find.byKey(const ValueKey('orders-product-dialog')), findsOneWidget);

    await tester.enterText(
      find.byKey(const ValueKey('orders-quantity-field')),
      '0',
    );
    await _tap(tester, 'orders-product-submit');
    expect(
      find.text('La cantidad debe ser un entero entre 1 y 99.'),
      findsOneWidget,
    );
    expect(api.mutationCalls, 0);

    await tester.enterText(
      find.byKey(const ValueKey('orders-quantity-field')),
      '2',
    );
    await _tap(tester, 'orders-product-submit');
    expect(api.lastMutation, 'addOrderItem');
    expect(api.lastArgs, [7, 5, 2, null, [], null]);
    expect(find.byKey(const ValueKey('orders-product-dialog')), findsNothing);
    expect(find.textContaining('Té'), findsNothing);
    expect(find.textContaining('2 ×'), findsWidgets);
  });

  testWidgets('delivers all units and closes the order', (tester) async {
    final api = _FakeOperationApi(
      hallsResult: [_hall(7)],
      layouts: {7: _layout()},
    );
    api.ordersSnapshot = OrderSnapshot(
      hallId: 7,
      ordersVersion: 1,
      orders: [_order()],
    );
    await _pump(tester, api);

    await _reveal(tester, 'orders-order-7');
    await _tap(tester, 'orders-deliver-all-7');
    expect(api.lastMutation, 'deliverAll');
    expect(api.lastArgs, [7]);
    expect(find.textContaining('2/2 entregado'), findsOneWidget);

    await _tap(tester, 'orders-close-7');
    expect(find.byKey(const ValueKey('orders-close-dialog')), findsOneWidget);
    await _tap(tester, 'orders-close-submit');

    expect(api.lastMutation, 'closeOrder');
    expect(api.lastArgs, [7, null]);
    expect(find.byKey(const ValueKey('orders-order-7')), findsNothing);
    await _reveal(tester, 'orders-panel');
    expect(find.text('No hay pedidos abiertos.'), findsOneWidget);
  });

  testWidgets('creates an external order with an optional name', (
    tester,
  ) async {
    final api = _FakeOperationApi(
      hallsResult: [_hall(7)],
      layouts: {7: _layout()},
    );
    await _pump(tester, api);

    await _reveal(tester, 'orders-external-button');
    await _tap(tester, 'orders-external-button');
    await tester.enterText(
      find.byKey(const ValueKey('orders-external-name')),
      'Mostrador',
    );
    await _tap(tester, 'orders-external-submit');

    expect(api.lastMutation, 'createExternalOrder');
    expect(api.lastArgs, [7, 'Mostrador']);
    await _reveal(tester, 'orders-order-7');
    expect(find.text('Externo · Mostrador'), findsOneWidget);
  });

  testWidgets('losing the selection clears orders and the panel', (
    tester,
  ) async {
    final api = _FakeOperationApi(
      hallsResult: [_hall(7)],
      layouts: {7: _layout()},
    );
    api.ordersSnapshot = OrderSnapshot(
      hallId: 7,
      ordersVersion: 1,
      orders: [_order()],
    );
    await _pump(tester, api);
    await _reveal(tester, 'orders-order-7');
    expect(find.byKey(const ValueKey('orders-order-7')), findsOneWidget);

    api.ordersError = const OperationApiException(
      'HALL_NOT_FOUND',
      statusCode: 404,
    );
    await tester.pump(const Duration(seconds: 30));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('orders-panel')), findsNothing);
    expect(find.byKey(const ValueKey('orders-order-7')), findsNothing);
    expect(
      find.text('El salón ya no está disponible. Se ha cerrado la selección.'),
      findsOneWidget,
    );
  });

  testWidgets('edits a line quantity with local and backend validation', (
    tester,
  ) async {
    final api = _FakeOperationApi(
      hallsResult: [_hall(7)],
      layouts: {7: _layout()},
    );
    api.ordersSnapshot = OrderSnapshot(
      hallId: 7,
      ordersVersion: 1,
      orders: [
        _order(
          items: [
            const OrderItem(
              id: 11,
              productId: 5,
              name: 'Café',
              unitValue: 3500,
              quantity: 3,
              deliveredQuantity: 2,
            ),
          ],
        ),
      ],
    );
    await _pump(tester, api);
    await _reveal(tester, 'orders-edit-item-7-11');
    await _tap(tester, 'orders-edit-item-7-11');

    expect(
      find.byKey(const ValueKey('orders-edit-item-dialog')),
      findsOneWidget,
    );

    await tester.enterText(
      find.byKey(const ValueKey('orders-edit-quantity')),
      '0',
    );
    await _tap(tester, 'orders-edit-quantity-submit');
    expect(
      find.text('La cantidad debe ser un entero entre 1 y 99.'),
      findsOneWidget,
    );
    expect(api.mutationCalls, 0);

    await tester.enterText(
      find.byKey(const ValueKey('orders-edit-quantity')),
      '1',
    );
    await _tap(tester, 'orders-edit-quantity-submit');
    expect(
      find.textContaining(
        'La cantidad no puede ser menor que las unidades entregadas (2).',
      ),
      findsOneWidget,
    );
    expect(api.mutationCalls, 0);

    api.itemMutationError = const OperationApiException(
      'ITEM_ALREADY_DELIVERED',
      statusCode: 409,
    );
    await tester.enterText(
      find.byKey(const ValueKey('orders-edit-quantity')),
      '3',
    );
    await _tap(tester, 'orders-edit-quantity-submit');
    expect(find.text('La línea ya tiene unidades entregadas.'), findsOneWidget);
    expect(api.lastMutation, 'updateOrderItem');
    expect(api.lastArgs, [7, 11, 3, null, true, [], null, true]);
    expect(
      find.byKey(const ValueKey('orders-edit-item-dialog')),
      findsOneWidget,
    );

    api.itemMutationError = null;
    await _tap(tester, 'orders-edit-quantity-submit');
    expect(find.byKey(const ValueKey('orders-edit-item-dialog')), findsNothing);
    await _reveal(tester, 'orders-order-7');
    expect(find.textContaining('3 ×'), findsWidgets);
    expect(find.textContaining('2/3 entregado'), findsOneWidget);
    expect(find.textContaining('\$10 500'), findsWidgets);
  });

  testWidgets('removes a line with delivered units guard and backend errors', (
    tester,
  ) async {
    final api = _FakeOperationApi(
      hallsResult: [_hall(7)],
      layouts: {7: _layout()},
    );
    api.ordersSnapshot = OrderSnapshot(
      hallId: 7,
      ordersVersion: 1,
      orders: [
        _order(
          items: const [
            OrderItem(
              id: 11,
              productId: 5,
              name: 'Café',
              unitValue: 3500,
              quantity: 2,
              deliveredQuantity: 0,
            ),
            OrderItem(
              id: 12,
              productId: 6,
              name: 'Té',
              unitValue: 2500,
              quantity: 1,
              deliveredQuantity: 1,
            ),
          ],
        ),
      ],
    );
    await _pump(tester, api);
    await _reveal(tester, 'orders-remove-item-7-12');
    await _tap(tester, 'orders-remove-item-7-12');

    expect(
      find.text('No se puede quitar una línea con unidades entregadas.'),
      findsOneWidget,
    );
    expect(api.mutationCalls, 0);

    api.itemMutationError = const OperationApiException(
      'ITEM_NOT_FOUND',
      statusCode: 404,
    );
    await _tap(tester, 'orders-remove-item-7-11');
    expect(find.text('La línea ya no existe en el pedido.'), findsOneWidget);
    expect(api.lastMutation, 'removeOrderItem');
    expect(api.lastArgs, [7, 11]);
    expect(find.byKey(const ValueKey('orders-item-7-11')), findsOneWidget);
    expect(find.byKey(const ValueKey('orders-item-7-12')), findsOneWidget);

    api.itemMutationError = null;
    await _tap(tester, 'orders-remove-item-7-11');
    expect(find.byKey(const ValueKey('orders-item-7-11')), findsNothing);
    expect(find.byKey(const ValueKey('orders-item-7-12')), findsOneWidget);
  });

  testWidgets('registers a partial payment and shows the new balance', (
    tester,
  ) async {
    final api = _FakeOperationApi(
      hallsResult: [_hall(7)],
      layouts: {7: _layout()},
    );
    api.ordersSnapshot = OrderSnapshot(
      hallId: 7,
      ordersVersion: 1,
      orders: [_order()],
    );
    await _pump(tester, api);
    await _reveal(tester, 'orders-order-7');

    expect(find.textContaining('Restante: \$7 000'), findsOneWidget);
    await _tap(tester, 'orders-pay-7');
    expect(find.byKey(const ValueKey('orders-payment-dialog')), findsOneWidget);
    expect(
      find.byKey(const ValueKey('orders-payment-remaining')),
      findsOneWidget,
    );

    await tester.enterText(
      find.byKey(const ValueKey('orders-payment-method-field')),
      'cash',
    );
    await tester.enterText(
      find.byKey(const ValueKey('orders-payment-amount-field')),
      '3500',
    );
    await _tap(tester, 'orders-payment-submit');

    expect(api.lastMutation, 'payOrder');
    expect(api.lastArgs, [7, 'cash', 3500]);
    expect(find.byKey(const ValueKey('orders-payment-dialog')), findsNothing);
    await _reveal(tester, 'orders-order-7');
    expect(find.textContaining('Pagado: \$3 500'), findsOneWidget);
    expect(find.textContaining('Restante: \$3 500'), findsOneWidget);
    expect(find.byKey(const ValueKey('orders-payment-7-30')), findsOneWidget);
    expect(find.textContaining('Pago · cash · \$3 500'), findsOneWidget);
  });

  testWidgets('shows overpayment and required-method errors from the backend', (
    tester,
  ) async {
    final api = _FakeOperationApi(
      hallsResult: [_hall(7)],
      layouts: {7: _layout()},
    );
    api.ordersSnapshot = OrderSnapshot(
      hallId: 7,
      ordersVersion: 1,
      orders: [_order()],
    );
    await _pump(tester, api);
    await _reveal(tester, 'orders-order-7');

    api.paymentError = const OperationApiException(
      'PAYMENT_EXCEEDS_TOTAL',
      statusCode: 422,
    );
    await _tap(tester, 'orders-pay-7');
    await tester.enterText(
      find.byKey(const ValueKey('orders-payment-method-field')),
      'cash',
    );
    await tester.enterText(
      find.byKey(const ValueKey('orders-payment-amount-field')),
      '9000',
    );
    await _tap(tester, 'orders-payment-submit');
    expect(
      find.text('El importe supera lo pendiente del pedido.'),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('orders-payment-dialog')), findsOneWidget);
    await _tap(tester, 'orders-payment-cancel');

    api.paymentError = null;
    await _tap(tester, 'orders-close-7');
    api.closeError = const OperationApiException(
      'PAYMENT_METHOD_REQUIRED',
      statusCode: 422,
    );
    await _tap(tester, 'orders-close-submit');
    expect(
      find.text('El medio de pago es obligatorio si queda pendiente.'),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('orders-close-dialog')), findsOneWidget);
  });

  testWidgets('requires a method and a positive integer amount locally', (
    tester,
  ) async {
    final api = _FakeOperationApi(
      hallsResult: [_hall(7)],
      layouts: {7: _layout()},
    );
    api.ordersSnapshot = OrderSnapshot(
      hallId: 7,
      ordersVersion: 1,
      orders: [_order()],
    );
    await _pump(tester, api);
    await _reveal(tester, 'orders-order-7');
    await _tap(tester, 'orders-pay-7');

    await _tap(tester, 'orders-payment-submit');
    expect(
      find.text('El medio de pago es obligatorio (1..40 caracteres).'),
      findsOneWidget,
    );
    expect(api.mutationCalls, 0);

    await tester.enterText(
      find.byKey(const ValueKey('orders-payment-method-field')),
      'cash',
    );
    await tester.enterText(
      find.byKey(const ValueKey('orders-payment-amount-field')),
      '0',
    );
    await _tap(tester, 'orders-payment-submit');
    expect(
      find.text('El importe debe ser un entero positivo.'),
      findsOneWidget,
    );
    expect(api.mutationCalls, 0);
  });

  testWidgets('opens the recent history with totals and payments', (
    tester,
  ) async {
    final api = _FakeOperationApi(
      hallsResult: [_hall(7)],
      layouts: {7: _layout()},
    );
    api.historyResult = OrderHistory.fromJson({
      'hallId': 7,
      'orders': [
        {
          'id': 8,
          'hallId': 7,
          'tableId': 11,
          'external': false,
          'customerName': null,
          'status': 'closed',
          'openedBy': 9,
          'openedAt': '2026-11-26T12:00:00Z',
          'closedAt': '2026-11-26T13:00:00Z',
          'items': [
            {
              'id': 21,
              'productId': 6,
              'name': 'Té',
              'unitValue': 2500,
              'quantity': 2,
              'deliveredQuantity': 2,
            },
          ],
          'total': 5000,
          'payments': [
            {
              'id': 41,
              'method': 'card',
              'amount': 5000,
              'createdBy': 9,
              'createdAt': '2026-11-26T13:00:00Z',
            },
          ],
          'totalPaid': 5000,
          'remaining': 0,
        },
      ],
    });
    await _pump(tester, api);

    await _tap(tester, 'orders-history-button');

    expect(api.historyCalls, 1);
    expect(find.byKey(const ValueKey('orders-history-dialog')), findsOneWidget);
    expect(
      find.byKey(const ValueKey('orders-history-order-8')),
      findsOneWidget,
    );
    expect(find.text('Mesa M1'), findsOneWidget);
    expect(find.textContaining('Total: \$5 000'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('orders-history-payment-8-41')),
      findsOneWidget,
    );
    expect(find.textContaining('card · \$5 000'), findsOneWidget);
  });

  testWidgets('shows a history load error and retries on demand', (
    tester,
  ) async {
    final api = _FakeOperationApi(
      hallsResult: [_hall(7)],
      layouts: {7: _layout()},
    );
    api.historyError = const OperationApiException(
      'HALL_FORBIDDEN',
      statusCode: 403,
    );
    await _pump(tester, api);

    await _tap(tester, 'orders-history-button');
    expect(find.byKey(const ValueKey('orders-history-error')), findsOneWidget);
    expect(
      find.text('No tienes permiso para operar en este salón.'),
      findsOneWidget,
    );

    api.historyError = null;
    await _tap(tester, 'orders-history-retry');
    expect(api.historyCalls, 2);
    expect(find.text('No hay pedidos cerrados recientes.'), findsOneWidget);
  });

  testWidgets('batch composer drafts, undoes and sends parent indexes', (
    tester,
  ) async {
    final api = _FakeOperationApi(
      hallsResult: [_hall(7)],
      layouts: {7: _layout()},
    );
    api.ordersSnapshot = OrderSnapshot(
      hallId: 7,
      ordersVersion: 1,
      orders: [_order()],
    );
    api.productSnapshot = HallProductSnapshot.fromJson({
      'hallId': 7,
      'products': [
        {'id': 5, 'name': 'Café', 'value': 3500},
        {'id': 6, 'name': 'Té', 'value': 2500},
        {
          'id': 7,
          'name': 'Extra',
          'value': 500,
          'categoryName': 'Adiciones',
          'categorySpecial': true,
        },
      ],
    });
    await _pump(tester, api);

    await _tap(tester, 'order-add-batch');
    expect(find.byKey(const ValueKey('order-composer')), findsOneWidget);

    await _tap(tester, 'order-composer-add-line');
    expect(find.byKey(const ValueKey('order-composer-line-0')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('order-composer-product')));
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('Extra').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('order-composer-parent')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Café · 1').last);
    await tester.pumpAndSettle();
    await _tap(tester, 'order-composer-add-line');
    expect(find.byKey(const ValueKey('order-composer-line-1')), findsOneWidget);

    await _tap(tester, 'order-composer-undo');
    expect(find.byKey(const ValueKey('order-composer-line-1')), findsNothing);

    await tester.tap(find.byKey(const ValueKey('order-composer-parent')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Café · 1').last);
    await tester.pumpAndSettle();
    await _tap(tester, 'order-composer-add-line');
    await _tap(tester, 'order-composer-submit');

    expect(api.lastMutation, 'addOrderItemsBatch');
    final args = api.lastArgs;
    expect(args[0], 7);
    expect(args[2], '');
    final entries = args[1]! as List<OrderItemBatchEntry>;
    expect(entries, hasLength(2));
    expect(entries.first.productId, 5);
    expect(entries.first.parentIndex, isNull);
    expect(entries.last.productId, 7);
    expect(entries.last.parentIndex, 0);
  });

  testWidgets('edits the order note and undoes a delivery', (tester) async {
    final api = _FakeOperationApi(
      hallsResult: [_hall(7)],
      layouts: {7: _layout()},
    );
    api.ordersSnapshot = OrderSnapshot(
      hallId: 7,
      ordersVersion: 1,
      orders: [_order(items: _items(quantity: 2, delivered: 1))],
    );
    await _pump(tester, api);
    await _reveal(tester, 'order-note');

    await tester.enterText(
      find.byKey(const ValueKey('order-note')),
      'Mesa para dos',
    );
    await _tap(tester, 'order-note-save');
    expect(api.lastMutation, 'updateOrderDescription');
    expect(api.lastArgs, [7, 'Mesa para dos']);
    final noteField = tester.widget<TextField>(
      find.byKey(const ValueKey('order-note')),
    );
    expect(noteField.controller!.text, 'Mesa para dos');

    await _tap(tester, 'order-item-undo-delivery-11');
    expect(api.lastMutation, 'undoDelivery');
    expect(api.lastArgs, [7, 11]);
    await _reveal(tester, 'orders-order-7');
    expect(find.textContaining('0/2 entregado'), findsOneWidget);
  });

  testWidgets('invoice groups identical lines and separates notes', (
    tester,
  ) async {
    final api = _FakeOperationApi(
      hallsResult: [_hall(7)],
      layouts: {7: _layout()},
    );
    api.ordersSnapshot = OrderSnapshot(
      hallId: 7,
      ordersVersion: 1,
      orders: [
        _order(
          items: [
            const OrderItem(
              id: 11,
              productId: 5,
              name: 'Café',
              unitValue: 3500,
              quantity: 1,
              deliveredQuantity: 0,
            ),
            const OrderItem(
              id: 12,
              productId: 5,
              name: 'Café',
              unitValue: 3500,
              quantity: 2,
              deliveredQuantity: 0,
            ),
            const OrderItem(
              id: 13,
              productId: 5,
              name: 'Café',
              unitValue: 3500,
              quantity: 1,
              deliveredQuantity: 0,
              specifications: 'Sin azúcar',
            ),
          ],
        ),
      ],
    );
    await _pump(tester, api);
    await _reveal(tester, 'orders-order-7');

    expect(find.byKey(const ValueKey('order-invoice-7')), findsOneWidget);
    expect(find.byKey(const ValueKey('invoice-group-0')), findsOneWidget);
    expect(find.byKey(const ValueKey('invoice-group-1')), findsOneWidget);
    expect(find.textContaining('3 × Café'), findsOneWidget);
    expect(find.textContaining('1 × Café'), findsOneWidget);
    expect(find.textContaining('Sin azúcar'), findsWidgets);
    expect(find.byKey(const ValueKey('invoice-total-7')), findsOneWidget);
  });

  testWidgets('daily history filters by hours and method and groups invoice', (
    tester,
  ) async {
    final api = _FakeOperationApi(
      hallsResult: [_hall(7)],
      layouts: {7: _layout()},
    );
    api.historyResult = OrderHistory(
      hallId: 7,
      orders: [
        _order(
          id: 8,
          status: OperationOrderStatus.closed,
          closedAt: DateTime.utc(2026, 11, 26, 13),
          items: [
            const OrderItem(
              id: 21,
              productId: 6,
              name: 'Té',
              unitValue: 2500,
              quantity: 2,
              deliveredQuantity: 2,
            ),
            const OrderItem(
              id: 22,
              productId: 6,
              name: 'Té',
              unitValue: 2500,
              quantity: 1,
              deliveredQuantity: 1,
            ),
          ],
          payments: [
            OrderPayment(
              id: 41,
              method: 'cash',
              amount: 7500,
              createdBy: 9,
              createdAt: DateTime.utc(2026, 11, 26, 13),
            ),
          ],
        ),
      ],
    );
    await _pump(tester, api);

    await _tap(tester, 'orders-history-button');
    expect(find.byKey(const ValueKey('history-from')), findsOneWidget);
    expect(find.byKey(const ValueKey('history-to')), findsOneWidget);
    expect(find.byKey(const ValueKey('history-method')), findsOneWidget);
    expect(
      find.byKey(const ValueKey('invoice-group-history-8-0')),
      findsOneWidget,
    );
    expect(find.textContaining('3 × Té'), findsOneWidget);

    await tester.enterText(find.byKey(const ValueKey('history-from')), '8');
    await tester.enterText(find.byKey(const ValueKey('history-to')), '10');
    await tester.enterText(
      find.byKey(const ValueKey('history-method')),
      'cash',
    );
    await _tap(tester, 'history-apply');

    expect(api.historyMethod, 'cash');
    expect(api.historyFrom, isNotNull);
    expect(api.historyTo, isNotNull);
    expect(api.historyFrom!.hour, 8);
    expect(api.historyTo!.hour, 10);
  });

  testWidgets('edits line note, removed ingredients and special parent', (
    tester,
  ) async {
    final api = _FakeOperationApi(
      hallsResult: [_hall(7)],
      layouts: {7: _layout()},
    );
    api.productSnapshot = HallProductSnapshot.fromJson({
      'hallId': 7,
      'products': [
        {
          'id': 5,
          'name': 'Café',
          'value': 3500,
          'categoryName': 'Bebidas',
          'ingredients': [
            {'id': 2, 'name': 'Leche'},
          ],
        },
        {
          'id': 7,
          'name': 'Extra',
          'value': 500,
          'categoryName': 'Adiciones',
          'categorySpecial': true,
          'ingredients': [
            {'id': 9, 'name': 'Sal'},
          ],
        },
      ],
    });
    api.ordersSnapshot = OrderSnapshot(
      hallId: 7,
      ordersVersion: 1,
      orders: [
        _order(
          items: const [
            OrderItem(
              id: 11,
              productId: 5,
              name: 'Café',
              unitValue: 3500,
              quantity: 2,
              deliveredQuantity: 0,
              categoryName: 'Bebidas',
            ),
            OrderItem(
              id: 12,
              productId: 7,
              name: 'Extra',
              unitValue: 500,
              quantity: 1,
              deliveredQuantity: 0,
              parentOrderItemId: 11,
              categoryName: 'Adiciones',
              categorySpecial: true,
            ),
          ],
        ),
      ],
    );
    await _pump(tester, api);
    await _reveal(tester, 'orders-edit-item-7-12');
    await _tap(tester, 'orders-edit-item-7-12');

    expect(find.byKey(const ValueKey('order-parent-12')), findsWidgets);
    await tester.enterText(
      find.byKey(const ValueKey('order-item-note-12')),
      'Sin sal',
    );
    await _tap(tester, 'order-ingredient-7-9');
    await _tap(tester, 'orders-edit-quantity-submit');

    expect(api.lastMutation, 'updateOrderItem');
    expect(api.lastArgs, [
      7,
      12,
      1,
      'Sin sal',
      false,
      [9],
      11,
      false,
    ]);
  });
}
