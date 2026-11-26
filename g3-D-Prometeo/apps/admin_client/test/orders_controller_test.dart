import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:restaurante_admin/features/operation_reads/parts/orders_controller.dart';
import 'package:restaurante_admin/features/operation_reads/parts/realtime_events.dart';
import 'package:restaurante_admin/services/operation_api/operation_api.dart';
import 'support/recovery_clock.dart';

Map<String, Object?> itemJson({
  int id = 11,
  int productId = 5,
  String name = 'Café',
  int unitValue = 3500,
  int quantity = 2,
  int deliveredQuantity = 1,
}) => {
  'id': id,
  'productId': productId,
  'name': name,
  'unitValue': unitValue,
  'quantity': quantity,
  'deliveredQuantity': deliveredQuantity,
};

Map<String, Object?> orderJson({
  int id = 7,
  int? tableId = 3,
  bool external = false,
  String? customerName,
  String status = 'waiting',
  List<Map<String, Object?>>? items,
  String? closedAt,
}) {
  final lines = items ?? [itemJson()];
  return {
    'id': id,
    'hallId': 7,
    'tableId': tableId,
    'external': external,
    'customerName': customerName,
    'status': status,
    'openedBy': 9,
    'openedAt': '2026-11-26T12:00:00Z',
    'closedAt': closedAt,
    'items': lines,
    'total': lines.fold<int>(
      0,
      (sum, item) =>
          sum + (item['unitValue']! as int) * (item['quantity']! as int),
    ),
  };
}

OperationOrder orderFrom(Map<String, Object?> json) =>
    OperationOrder.fromJson(Map<String, dynamic>.from(json));

OrderSnapshot snapshot(int version, List<Map<String, Object?>> orders) =>
    OrderSnapshot.fromJson({
      'hallId': 7,
      'ordersVersion': version,
      'orders': orders,
    });

HallProductSnapshot productSnapshot({
  int id = 5,
  String name = 'Café',
  int value = 3500,
}) => HallProductSnapshot.fromJson({
  'hallId': 7,
  'products': [
    {'id': id, 'name': name, 'value': value},
  ],
});

OperationRealtimeEvent event(
  String kind,
  int ordersVersion, {
  Map<String, Object?>? order,
  int? entityId,
}) => OperationRealtimeEvent(
  kind: kind,
  hallId: 7,
  layoutVersion: 1,
  permissionsVersion: 1,
  ordersVersion: ordersVersion,
  entityId: entityId,
  fields: order == null
      ? const {}
      : {'order': Map<String, dynamic>.from(order)},
);

class _Api extends OperationApi {
  _Api() : super(token: 'test');

  OrderSnapshot ordersSnapshot = snapshot(12, [orderJson()]);
  HallProductSnapshot productsSnapshot = productSnapshot();
  int ordersCalls = 0;
  int productsCalls = 0;
  Future<OrderSnapshot> Function(int)? readOrders;
  Future<HallProductSnapshot> Function(int)? readProducts;
  OperationApiException? readError;

  @override
  Future<OrderSnapshot> orders(int hallId) {
    ordersCalls++;
    final error = readError;
    if (error != null) return Future.error(error);
    return readOrders?.call(hallId) ?? Future.value(ordersSnapshot);
  }

  @override
  Future<HallProductSnapshot> products(int hallId) {
    productsCalls++;
    final error = readError;
    if (error != null) return Future.error(error);
    return readProducts?.call(hallId) ?? Future.value(productsSnapshot);
  }

  OperationOrder mutationResult = orderFrom(orderJson());
  OperationApiException? mutationError;
  int mutationCalls = 0;
  String? lastMutation;
  List<Object?> lastArgs = const [];

  Future<OperationOrder> _mutate(String name, List<Object?> args) async {
    mutationCalls++;
    lastMutation = name;
    lastArgs = args;
    final error = mutationError;
    if (error != null) throw error;
    return mutationResult;
  }

  @override
  Future<OperationOrder> createTableOrder(int hallId, int tableId) =>
      _mutate('createTableOrder', [hallId, tableId]);

  @override
  Future<OperationOrder> createExternalOrder(int hallId, [String? name]) =>
      _mutate('createExternalOrder', [hallId, name]);

  @override
  Future<OperationOrder> addOrderItem(
    int orderId,
    int productId,
    int quantity,
  ) => _mutate('addOrderItem', [orderId, productId, quantity]);

  @override
  Future<OperationOrder> updateOrderItemQuantity(
    int orderId,
    int itemId,
    int quantity,
  ) => _mutate('updateOrderItemQuantity', [orderId, itemId, quantity]);

  @override
  Future<OperationOrder> removeOrderItem(int orderId, int itemId) =>
      _mutate('removeOrderItem', [orderId, itemId]);

  @override
  Future<OperationOrder> deliverOrderItem(
    int orderId,
    int itemId,
    int quantity,
  ) => _mutate('deliverOrderItem', [orderId, itemId, quantity]);

  @override
  Future<OperationOrder> deliverAll(int orderId) =>
      _mutate('deliverAll', [orderId]);

  @override
  Future<OperationOrder> transferOrder(int orderId, int tableId) =>
      _mutate('transferOrder', [orderId, tableId]);

  @override
  Future<OperationOrder> closeOrder(int orderId, {String? paymentMethod}) =>
      _mutate('closeOrder', [orderId, paymentMethod]);
}

Future<void> _flush() async {
  for (var i = 0; i < 40; i++) {
    await Future<void>.value();
  }
}

void main() {
  late _Api api;
  late RecoveryTestClock clock;
  late OrdersController controller;
  late int lost;

  setUp(() {
    api = _Api();
    clock = RecoveryTestClock();
    lost = 0;
    controller = OrdersController(
      api: api,
      schedule: clock.schedule,
      onState: () {},
      onSelectionLost: () => lost++,
    );
  });

  tearDown(() => controller.dispose());

  test('loads orders and products, live only after subscribed reload', () async {
    controller.select(7);
    await _flush();
    expect(api.ordersCalls, 1);
    expect(api.productsCalls, 1);
    expect(controller.ordersVersion, 12);
    expect(controller.orders.single.id, 7);
    expect(controller.products.single.name, 'Café');
    expect(controller.syncing, isFalse);
    expect(controller.live, isFalse);

    controller.subscribed(7);
    await _flush();
    expect(api.ordersCalls, 2);
    expect(controller.live, isTrue);
  });

  test('applies a consecutive event and ignores duplicates and old ones',
      () async {
    controller.select(7);
    await _flush();
    await controller.reload();
    expect(api.ordersCalls, 2);

    final added = itemJson(id: 12, quantity: 1, deliveredQuantity: 0);
    controller.event(
      event(
        'order.item_added',
        13,
        entityId: 7,
        order: orderJson(items: [itemJson(), added]),
      ),
    );
    await _flush();
    expect(controller.ordersVersion, 13);
    expect(controller.orders.single.items, hasLength(2));
    expect(controller.orders.single.total, 10500);

    controller.event(
      event(
        'order.item_added',
        13,
        entityId: 7,
        order: orderJson(items: [itemJson(), added]),
      ),
    );
    controller.event(
      event(
        'order.item_added',
        12,
        entityId: 7,
        order: orderJson(items: [itemJson()]),
      ),
    );
    await _flush();
    expect(controller.ordersVersion, 13);
    expect(controller.orders.single.items, hasLength(2));
    expect(api.ordersCalls, 2);
  });

  test('a gap reloads the snapshot and converges', () async {
    controller.select(7);
    await _flush();
    api.ordersSnapshot = snapshot(15, [
      orderJson(items: [itemJson(quantity: 4, deliveredQuantity: 0)]),
    ]);

    controller.event(
      event(
        'order.item_added',
        15,
        entityId: 7,
        order: orderJson(items: [itemJson(quantity: 4)]),
      ),
    );
    await _flush();
    expect(api.ordersCalls, 2);
    expect(controller.ordersVersion, 15);
    expect(controller.orders.single.items.single.quantity, 4);
  });

  test('order.closed removes the order and bumps the version', () async {
    controller.select(7);
    await _flush();
    controller.event(event('order.closed', 13, entityId: 7));
    await _flush();
    expect(controller.ordersVersion, 13);
    expect(controller.orders, isEmpty);
    expect(api.ordersCalls, 1);
  });

  test('an incomplete order event repairs by snapshot', () async {
    controller.select(7);
    await _flush();
    controller.event(
      event(
        'order.item_added',
        13,
        entityId: 7,
        order: {'id': 7},
      ),
    );
    await _flush();
    expect(api.ordersCalls, 2);
    expect(controller.ordersVersion, 12);
  });

  test('polls every 30s with a single flight', () async {
    controller.select(7);
    await _flush();
    expect(api.ordersCalls, 1);

    clock.advance(29);
    await _flush();
    expect(api.ordersCalls, 1);

    final pending = Completer<OrderSnapshot>();
    api.readOrders = (_) => pending.future;
    clock.advance(1);
    await _flush();
    expect(api.ordersCalls, 2);
    clock.advance(30);
    clock.advance(30);
    await _flush();
    expect(api.ordersCalls, 2);
    expect(clock.active, 0);

    pending.complete(snapshot(14, [orderJson()]));
    await _flush();
    expect(controller.ordersVersion, 14);
    expect(clock.active, 1);
  });

  for (final status in [403, 404]) {
    test('$status clears orders and requests selection refresh', () async {
      controller.select(7);
      await _flush();
      api.readError = OperationApiException(
        status == 403 ? 'HALL_FORBIDDEN' : 'HALL_NOT_FOUND',
        statusCode: status,
      );
      await controller.reload();
      expect(controller.orders, isEmpty);
      expect(controller.products, isEmpty);
      expect(controller.ordersVersion, isNull);
      expect(lost, 1);
      expect(clock.active, 0);
    });
  }

  test('permissions unavailable hides data until subscribed and reload',
      () async {
    controller.select(7);
    await _flush();
    controller.subscribed(7);
    await _flush();
    expect(controller.live, isTrue);

    controller.permissionsUnavailable();
    expect(controller.orders, isEmpty);
    expect(controller.products, isEmpty);
    expect(controller.ordersVersion, isNull);
    expect(controller.live, isFalse);
    expect(controller.permissionsBlocked, isTrue);

    controller.event(
      event('order.item_added', 13, entityId: 7, order: orderJson()),
    );
    await _flush();
    expect(controller.orders, isEmpty);
    expect(api.ordersCalls, 2);

    controller.subscribed(7);
    await _flush();
    expect(controller.orders, hasLength(1));
    expect(controller.permissionsBlocked, isFalse);
    expect(controller.live, isTrue);
  });

  test('authentication stops polling and clears state', () async {
    controller.select(7);
    await _flush();
    controller.authenticationRequired();
    expect(controller.orders, isEmpty);
    expect(controller.live, isFalse);
    clock.advance(300);
    await _flush();
    expect(api.ordersCalls, 1);
    expect(clock.active, 0);
  });

  test('dispose cancels polling and fences a pending snapshot', () async {
    final pending = Completer<OrderSnapshot>();
    api.readOrders = (_) => pending.future;
    controller.select(7);
    await _flush();
    controller.dispose();
    pending.complete(snapshot(12, [orderJson()]));
    await _flush();
    expect(controller.orders, isEmpty);
    expect(clock.active, 0);
  });

  test('mutations reflect the response immediately without a reload', () async {
    controller.select(7);
    await _flush();
    api.mutationResult = orderFrom(
      orderJson(items: [itemJson(quantity: 3, deliveredQuantity: 0)]),
    );
    final order = await controller.addItem(7, 5, 3);
    expect(order.items.single.quantity, 3);
    expect(api.lastMutation, 'addOrderItem');
    expect(api.lastArgs, [7, 5, 3]);
    expect(controller.orders.single.items.single.quantity, 3);
    expect(controller.ordersVersion, 12);
    expect(api.ordersCalls, 1);

    api.mutationResult = orderFrom(
      orderJson(status: 'closed', closedAt: '2026-11-26T13:00:00Z'),
    );
    await controller.close(7);
    expect(controller.orders, isEmpty);
    expect(api.lastMutation, 'closeOrder');
  });

  test('mutation errors propagate and never change state', () async {
    controller.select(7);
    await _flush();
    api.mutationError = const OperationApiException(
      'ITEM_ALREADY_DELIVERED',
      statusCode: 409,
    );
    await expectLater(
      controller.removeItem(7, 11),
      throwsA(
        isA<OperationApiException>().having(
          (error) => error.code,
          'code',
          'ITEM_ALREADY_DELIVERED',
        ),
      ),
    );
    expect(controller.orders, hasLength(1));
  });
}
