import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:restaurante_operational/features/operation_reads/parts/orders_controller.dart';
import 'package:restaurante_operational/features/operation_reads/parts/realtime_events.dart';
import 'package:restaurante_operational/services/operation_api/operation_api.dart';
import 'support/manual_scheduler.dart';

class FakeOrdersApi extends OperationApi {
  FakeOrdersApi() : super(token: 'fake');

  final orderRequests = <Completer<OrderSnapshot>>[];
  final productRequests = <Completer<HallProductSnapshot>>[];
  final historyRequests = <Completer<OrderHistory>>[];
  int orderCalls = 0;
  int productCalls = 0;
  int historyCalls = 0;
  int lastHistoryLimit = 0;
  DateTime? lastHistoryFrom;
  DateTime? lastHistoryTo;
  String? lastHistoryMethod;

  @override
  Future<OrderSnapshot> orders(int hallId) {
    orderCalls++;
    final request = Completer<OrderSnapshot>();
    orderRequests.add(request);
    return request.future;
  }

  @override
  Future<HallProductSnapshot> products(int hallId) {
    productCalls++;
    final request = Completer<HallProductSnapshot>();
    productRequests.add(request);
    return request.future;
  }

  @override
  Future<OrderHistory> orderHistory(
    int hallId, {
    int limit = 50,
    DateTime? from,
    DateTime? to,
    String? paymentMethod,
  }) {
    historyCalls++;
    lastHistoryLimit = limit;
    lastHistoryFrom = from;
    lastHistoryTo = to;
    lastHistoryMethod = paymentMethod;
    final request = Completer<OrderHistory>();
    historyRequests.add(request);
    return request.future;
  }
}

Map<String, Object?> paymentMap({
  int id = 31,
  String method = 'cash',
  int amount = 3000,
}) => {
  'id': id,
  'method': method,
  'amount': amount,
  'createdBy': 7,
  'createdAt': '2026-11-26T12:30:00Z',
};

Map<String, Object?> orderMap({
  int id = 1,
  int tableId = 11,
  bool external = false,
  String? customerName,
  String status = 'waiting',
  int quantity = 2,
  int delivered = 0,
  String? closedAt,
  List<Map<String, Object?>> payments = const [],
}) {
  final total = 3500 * quantity;
  final totalPaid = payments.fold<int>(
    0,
    (sum, payment) => sum + (payment['amount']! as int),
  );
  return {
    'id': id,
    'hallId': 1,
    'tableId': tableId,
    'external': external,
    'customerName': customerName,
    'status': status,
    'openedBy': 7,
    'openedAt': '2026-11-26T12:00:00Z',
    'closedAt': closedAt,
    'items': [
      {
        'id': id * 10,
        'productId': 5,
        'name': 'Café',
        'unitValue': 3500,
        'quantity': quantity,
        'deliveredQuantity': delivered,
      },
    ],
    'total': total,
    'payments': payments,
    'totalPaid': totalPaid,
    'remaining': total - totalPaid,
  };
}

OperationOrder order({
  int id = 1,
  int tableId = 11,
  bool external = false,
  String? customerName,
  String status = 'waiting',
  int quantity = 2,
  int delivered = 0,
  String? closedAt,
  List<Map<String, Object?>> payments = const [],
}) => OperationOrder.fromJson(
  Map<String, dynamic>.from(
    orderMap(
      id: id,
      tableId: tableId,
      external: external,
      customerName: customerName,
      status: status,
      quantity: quantity,
      delivered: delivered,
      closedAt: closedAt,
      payments: payments,
    ),
  ),
);

OperationRealtimeEvent orderEvent(
  String kind,
  int version,
  OperationOrder value,
) => OperationRealtimeEvent(
  kind: kind,
  hallId: 1,
  layoutVersion: 1,
  permissionsVersion: 1,
  ordersVersion: version,
  entityId: value.id,
  fields: {
    'order': orderMap(
      id: value.id,
      tableId: value.tableId ?? 11,
      external: value.external,
      customerName: value.customerName,
      status: value.status.wire,
      quantity: value.items.single.quantity,
      delivered: value.items.single.deliveredQuantity,
      closedAt: value.closedAt?.toIso8601String(),
      payments: [
        for (final payment in value.payments)
          paymentMap(
            id: payment.id,
            method: payment.method,
            amount: payment.amount,
          ),
      ],
    ),
  },
);

Future<void> completeSnapshot(
  FakeOrdersApi api,
  OrderSnapshot snapshot, {
  List<HallProduct> products = const [],
}) async {
  api.orderRequests.last.complete(snapshot);
  await flushTasks();
  api.productRequests.last.complete(
    HallProductSnapshot(hallId: snapshot.hallId, products: products),
  );
  await flushTasks();
}

OrderSnapshot snapshot(
  int version, {
  int hallId = 1,
  List<OperationOrder> orders = const [],
}) => OrderSnapshot(hallId: hallId, ordersVersion: version, orders: orders);

void main() {
  test('loads the HTTPS snapshot and subscription refreshes it', () async {
    final api = FakeOrdersApi();
    final controller = OrdersController(api: api);
    addTearDown(controller.dispose);

    controller.open(1);
    expect(api.orderCalls, 1);
    await completeSnapshot(
      api,
      snapshot(3, orders: [order()]),
      products: const [HallProduct(id: 5, name: 'Café', value: 3500)],
    );

    expect(controller.hallId, 1);
    expect(controller.ordersVersion, 3);
    expect(controller.orders.single.id, 1);
    expect(controller.products.single.name, 'Café');
    expect(controller.syncing, isFalse);
    expect(controller.error, isNull);
    expect(controller.live, isFalse);

    controller.subscriptionConfirmed();
    expect(api.orderCalls, 2);
    await completeSnapshot(
      api,
      snapshot(3, orders: [order()]),
      products: const [HallProduct(id: 5, name: 'Café', value: 3500)],
    );
    expect(controller.live, isTrue);
  });

  test(
    'applies only the consecutive complete event and ignores duplicates',
    () async {
      final api = FakeOrdersApi();
      final controller = OrdersController(api: api);
      addTearDown(controller.dispose);
      controller.open(1);
      await completeSnapshot(api, snapshot(3, orders: [order()]));

      final delivered = order(quantity: 2, delivered: 1);
      controller.event(orderEvent('order.delivered', 4, delivered));
      expect(controller.ordersVersion, 4);
      expect(controller.orders.single.items.single.deliveredQuantity, 1);

      controller.event(orderEvent('order.delivered', 4, order(delivered: 0)));
      expect(controller.ordersVersion, 4);
      expect(controller.orders.single.items.single.deliveredQuantity, 1);

      controller.event(orderEvent('order.delivered', 3, order()));
      expect(controller.ordersVersion, 4);
      expect(api.orderCalls, 1);
    },
  );

  test(
    'a version gap reloads the snapshot instead of applying the event',
    () async {
      final api = FakeOrdersApi();
      final controller = OrdersController(api: api);
      addTearDown(controller.dispose);
      controller.open(1);
      await completeSnapshot(api, snapshot(1, orders: [order()]));

      controller.event(orderEvent('order.item_added', 3, order(quantity: 4)));
      expect(controller.ordersVersion, 1);
      expect(api.orderCalls, 2);

      await completeSnapshot(api, snapshot(3, orders: [order(quantity: 4)]));
      expect(controller.ordersVersion, 3);
      expect(controller.orders.single.items.single.quantity, 4);
    },
  );

  test('order.closed removes the order and advances the version', () async {
    final api = FakeOrdersApi();
    final controller = OrdersController(api: api);
    addTearDown(controller.dispose);
    controller.open(1);
    await completeSnapshot(api, snapshot(1, orders: [order()]));

    controller.event(
      const OperationRealtimeEvent(
        kind: 'order.closed',
        hallId: 1,
        layoutVersion: 1,
        permissionsVersion: 1,
        ordersVersion: 2,
        entityId: 1,
      ),
    );

    expect(controller.orders, isEmpty);
    expect(controller.ordersVersion, 2);
    expect(api.orderCalls, 1);
  });

  test('a malformed consecutive event repairs by snapshot', () async {
    final api = FakeOrdersApi();
    final controller = OrdersController(api: api);
    addTearDown(controller.dispose);
    controller.open(1);
    await completeSnapshot(api, snapshot(1, orders: [order()]));

    controller.event(
      const OperationRealtimeEvent(
        kind: 'order.item_added',
        hallId: 1,
        layoutVersion: 1,
        permissionsVersion: 1,
        ordersVersion: 2,
        entityId: 1,
        fields: {'order': 'incomplete'},
      ),
    );
    expect(api.orderCalls, 2);
    expect(controller.ordersVersion, 1);

    await completeSnapshot(api, snapshot(2, orders: [order()]));
    expect(controller.ordersVersion, 2);
  });

  test('polls every 30 seconds and stops on clear', () async {
    final clock = ManualScheduler();
    final api = FakeOrdersApi();
    final controller = OrdersController(api: api, schedule: clock.schedule);
    addTearDown(controller.dispose);
    controller.open(1);
    await completeSnapshot(api, snapshot(1));

    await clock.advance(const Duration(seconds: 29));
    expect(api.orderCalls, 1);
    await clock.advance(const Duration(seconds: 1));
    expect(api.orderCalls, 2);
    await completeSnapshot(api, snapshot(1));

    controller.clear();
    final calls = api.orderCalls;
    await clock.advance(const Duration(minutes: 2));
    expect(api.orderCalls, calls);
    expect(clock.activeCount, 0);
  });

  test('403 and 404 clear state and notify the selection loss', () async {
    for (final status in [403, 404]) {
      final api = FakeOrdersApi();
      var lost = 0;
      final controller = OrdersController(
        api: api,
        onSelectionLost: () => lost++,
      );
      controller.open(1);
      api.orderRequests.last.completeError(
        OperationApiException('HALL_FORBIDDEN', statusCode: status),
      );
      await flushTasks();
      expect(controller.hallId, isNull);
      expect(controller.orders, isEmpty);
      expect(controller.ordersVersion, 0);
      expect(lost, 1);
      controller.dispose();
    }
  });

  test('401 stops polling without clearing the selection', () async {
    final clock = ManualScheduler();
    final api = FakeOrdersApi();
    final controller = OrdersController(api: api, schedule: clock.schedule);
    addTearDown(controller.dispose);
    controller.open(1);
    api.orderRequests.last.completeError(
      const OperationApiException('INVALID_SESSION', statusCode: 401),
    );
    await flushTasks();
    expect(controller.hallId, 1);
    expect(controller.syncing, isFalse);
    final calls = api.orderCalls;
    await clock.advance(const Duration(minutes: 2));
    expect(api.orderCalls, calls);
  });

  test('stop cancels polling while keeping the last visible state', () async {
    final clock = ManualScheduler();
    final api = FakeOrdersApi();
    final controller = OrdersController(api: api, schedule: clock.schedule);
    addTearDown(controller.dispose);
    controller.open(1);
    await completeSnapshot(api, snapshot(2, orders: [order()]));

    controller.stop();
    expect(controller.hallId, 1);
    expect(controller.orders, hasLength(1));
    final calls = api.orderCalls;
    await clock.advance(const Duration(minutes: 2));
    expect(api.orderCalls, calls);
    expect(clock.activeCount, 0);
  });

  test('PERMISSIONS_UNAVAILABLE hides data until a new subscription', () async {
    final api = FakeOrdersApi();
    final controller = OrdersController(api: api);
    addTearDown(controller.dispose);
    controller.open(1);
    await completeSnapshot(
      api,
      snapshot(1, orders: [order()]),
      products: const [HallProduct(id: 5, name: 'Café', value: 3500)],
    );
    controller.subscriptionConfirmed();
    await completeSnapshot(
      api,
      snapshot(1, orders: [order()]),
      products: const [HallProduct(id: 5, name: 'Café', value: 3500)],
    );
    expect(controller.live, isTrue);

    controller.permissionsUnavailable();
    expect(controller.visible, isFalse);
    expect(controller.orders, isEmpty);
    expect(controller.products, isEmpty);

    controller.event(orderEvent('order.item_added', 2, order(quantity: 3)));
    expect(controller.orders, isEmpty);

    controller.subscriptionConfirmed();
    expect(controller.visible, isTrue);
    await completeSnapshot(
      api,
      snapshot(2, orders: [order(quantity: 3)]),
      products: const [HallProduct(id: 5, name: 'Café', value: 3500)],
    );
    expect(controller.orders.single.items.single.quantity, 3);
    expect(controller.live, isTrue);
  });

  test(
    'a mutation response is visible without advancing the version',
    () async {
      final api = FakeOrdersApi();
      final controller = OrdersController(api: api);
      addTearDown(controller.dispose);
      controller.open(1);
      await completeSnapshot(api, snapshot(4, orders: [order()]));

      controller.applyMutation(order(delivered: 2));
      expect(controller.orders.single.items.single.deliveredQuantity, 2);
      expect(controller.ordersVersion, 4);

      controller.applyMutation(
        order(
          status: 'closed',
          closedAt: '2026-11-26T13:00:00Z',
          payments: [paymentMap(amount: 7000)],
        ),
      );
      expect(controller.orders, isEmpty);
      expect(controller.ordersVersion, 4);
    },
  );

  test('a same-version snapshot does not revert a local mutation', () async {
    final api = FakeOrdersApi();
    final controller = OrdersController(api: api);
    addTearDown(controller.dispose);
    controller.open(1);
    await completeSnapshot(api, snapshot(4, orders: [order()]));

    controller.applyMutation(order(delivered: 2));
    expect(controller.orders.single.items.single.deliveredQuantity, 2);

    unawaited(controller.refresh());
    await flushTasks();
    await completeSnapshot(api, snapshot(4, orders: [order()]));
    expect(controller.ordersVersion, 4);
    expect(controller.orders.single.items.single.deliveredQuantity, 2);

    controller.event(orderEvent('order.delivered', 5, order(delivered: 2)));
    expect(controller.ordersVersion, 5);
    expect(controller.orders.single.items.single.deliveredQuantity, 2);
  });

  test('applies a consecutive partial payment without closing', () async {
    final api = FakeOrdersApi();
    final controller = OrdersController(api: api);
    addTearDown(controller.dispose);
    controller.open(1);
    await completeSnapshot(api, snapshot(4, orders: [order()]));

    final partiallyPaid = order(
      payments: [paymentMap(id: 31, method: 'card', amount: 3000)],
    );
    controller.event(orderEvent('order.payment_added', 5, partiallyPaid));

    expect(controller.ordersVersion, 5);
    expect(controller.orders.single.status, OrderStatus.waiting);
    expect(controller.orders.single.totalPaid, 3000);
    expect(controller.orders.single.remaining, 4000);
    expect(controller.orders.single.payments.single.method, 'card');
    expect(api.orderCalls, 1);
  });

  test('a consecutive close after full payment removes the order', () async {
    final api = FakeOrdersApi();
    final controller = OrdersController(api: api);
    addTearDown(controller.dispose);
    controller.open(1);
    await completeSnapshot(api, snapshot(4, orders: [order()]));

    controller.event(
      orderEvent(
        'order.closed',
        5,
        order(
          status: 'closed',
          closedAt: '2026-11-26T13:00:00Z',
          payments: [paymentMap(amount: 7000)],
        ),
      ),
    );

    expect(controller.ordersVersion, 5);
    expect(controller.orders, isEmpty);
    expect(api.orderCalls, 1);
  });

  test('loads history on demand and sorts newest first', () async {
    final api = FakeOrdersApi();
    final controller = OrdersController(api: api);
    addTearDown(controller.dispose);
    controller.open(1);
    await completeSnapshot(api, snapshot(1, orders: [order()]));
    expect(controller.historyOrders, isEmpty);
    expect(controller.historyLoading, isFalse);

    unawaited(controller.history(limit: 25));
    expect(api.historyCalls, 1);
    expect(api.lastHistoryLimit, 25);
    expect(controller.historyLoading, isTrue);

    api.historyRequests.last.complete(
      OrderHistory(
        hallId: 1,
        orders: [
          order(
            id: 2,
            status: 'closed',
            closedAt: '2026-11-26T12:00:00Z',
            payments: [paymentMap(amount: 7000)],
          ),
          order(
            id: 3,
            status: 'closed',
            closedAt: '2026-11-26T13:00:00Z',
            payments: [paymentMap(amount: 7000)],
          ),
        ],
      ),
    );
    await flushTasks();

    expect(controller.historyLoading, isFalse);
    expect(controller.historyError, isNull);
    expect(controller.historyOrders.map((value) => value.id), [3, 2]);
    expect(controller.historyOrders.first.remaining, 0);
    expect(controller.ordersVersion, 1);
  });

  test('history errors are visible without replacing open orders', () async {
    final api = FakeOrdersApi();
    final controller = OrdersController(api: api);
    addTearDown(controller.dispose);
    controller.open(1);
    await completeSnapshot(api, snapshot(2, orders: [order()]));

    unawaited(controller.history());
    api.historyRequests.last.completeError(
      const OperationApiException('HTTP_503', statusCode: 503),
    );
    await flushTasks();

    expect(controller.historyError, isA<OperationApiException>());
    expect(controller.historyLoading, isFalse);
    expect(controller.orders, hasLength(1));
    expect(controller.ordersVersion, 2);
    expect(controller.error, isNull);
  });

  test(
    'history ignores responses from a previous selection and clears',
    () async {
      final api = FakeOrdersApi();
      final controller = OrdersController(api: api);
      addTearDown(controller.dispose);
      controller.open(1);
      await completeSnapshot(api, snapshot(1, orders: [order()]));

      unawaited(controller.history());
      final stale = api.historyRequests.last;
      controller.clear();
      expect(controller.historyOrders, isEmpty);
      expect(controller.historyLoading, isFalse);

      stale.complete(
        OrderHistory(
          hallId: 1,
          orders: [
            order(
              id: 9,
              status: 'closed',
              closedAt: '2026-11-26T13:00:00Z',
              payments: [paymentMap(amount: 7000)],
            ),
          ],
        ),
      );
      await flushTasks();
      expect(controller.historyOrders, isEmpty);
    },
  );

  test('permissionsUnavailable hides and clears history', () async {
    final api = FakeOrdersApi();
    final controller = OrdersController(api: api);
    addTearDown(controller.dispose);
    controller.open(1);
    await completeSnapshot(api, snapshot(1, orders: [order()]));
    unawaited(controller.history());
    api.historyRequests.last.complete(
      OrderHistory(
        hallId: 1,
        orders: [
          order(
            id: 9,
            status: 'closed',
            closedAt: '2026-11-26T13:00:00Z',
            payments: [paymentMap(amount: 7000)],
          ),
        ],
      ),
    );
    await flushTasks();
    expect(controller.historyOrders, hasLength(1));

    controller.permissionsUnavailable();
    expect(controller.historyOrders, isEmpty);
    expect(controller.historyError, isNull);
    expect(controller.historyLoading, isFalse);
  });

  test('delayed results after dispose are discarded', () async {
    final clock = ManualScheduler();
    final api = FakeOrdersApi();
    final controller = OrdersController(api: api, schedule: clock.schedule);
    var notices = 0;
    controller.addListener(() => notices++);
    controller.open(1);
    controller.dispose();
    final before = notices;

    api.orderRequests.single.complete(snapshot(9, orders: [order(id: 9)]));
    await flushTasks();
    expect(api.productRequests, isEmpty);
    expect(notices, before);
    expect(controller.orders, isEmpty);
    expect(clock.activeCount, 0);
  });
}
