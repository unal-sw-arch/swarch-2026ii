import 'package:flutter/material.dart';
import 'package:flutter/gestures.dart';
import 'package:device_auth/device_auth.dart';
import 'package:http/testing.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:restaurante_operational/features/operation_reads/operation_halls_view.dart';
import 'package:restaurante_operational/services/operation_api/operation_api.dart';
import 'package:restaurante_operational/services/realtime_api/realtime_api.dart';

class _Storage implements SessionStorage {
  @override
  Future<String?> read() async => null;
  @override
  Future<void> write(String value) async {}
  @override
  Future<void> delete() async {}
}

class _OfflineIdentity extends IdentityClient {
  _OfflineIdentity()
    : super(
        origin: Uri.parse('https://example.test'),
        clientName: 'operational',
        expectedRole: 'waiter',
        storage: _Storage(),
        httpClient: MockClient(
          (_) async => throw StateError('No HTTP in widget tests'),
        ),
      );
  @override
  Future<Map<String, String>> authenticationHeaders({
    required String token,
    required String method,
    required Uri uri,
  }) async => {};
}

class _FakeOperationApi extends OperationApi {
  _FakeOperationApi({
    this.hallsResult = const [],
    this.layouts = const {},
    this.hallsFailuresRemaining = 0,
    this.layoutFailuresRemaining = 0,
    this.tableFailuresRemaining = 0,
    this.wallFailuresRemaining = 0,
    this.tableError = const OperationApiException('HTTP_503', statusCode: 503),
    this.wallError = const OperationApiException('HTTP_503', statusCode: 503),
    this.openOrders = const [],
    this.hallProducts = const [],
    this.historyOrders = const [],
  }) : super(token: 'test-token');

  final List<HallSummary> hallsResult;
  final Map<int, HallLayout> layouts;
  int hallsFailuresRemaining;
  int layoutFailuresRemaining;
  int tableFailuresRemaining;
  int wallFailuresRemaining;
  OperationApiException tableError;
  OperationApiException wallError;
  int hallsCalls = 0;
  int layoutCalls = 0;
  int tableUpdateCalls = 0;
  int wallUpdateCalls = 0;
  int? lastHallId;
  int? lastTableId;
  int? lastWallId;
  double? lastX;
  double? lastY;
  double? lastWidth;
  double? lastHeight;
  double? lastRotation;
  int? lastVersion;
  int ordersVersion = 1;
  List<OperationOrder> openOrders;
  List<HallProduct> hallProducts;
  int ordersCalls = 0;
  int productsCalls = 0;
  int tableOrderCalls = 0;
  int externalOrderCalls = 0;
  int addItemCalls = 0;
  int quantityUpdateCalls = 0;
  int batchCalls = 0;
  int noteUpdateCalls = 0;
  int undoDeliveryCalls = 0;
  int? lastUndoItemId;
  String? lastNote;
  String? lastSpecifications;
  List<int> lastRemovedIngredientIds = const [];
  int? lastParentItemId;
  List<OrderItemBatchEntry> lastBatchItems = const [];
  String? lastBatchDescription;
  OperationApiException? undoError;
  OperationApiException? noteError;
  int removeItemCalls = 0;
  int deliverItemCalls = 0;
  int deliverAllCalls = 0;
  int transferCalls = 0;
  int payCalls = 0;
  String? lastPayMethod;
  int? lastPayAmount;
  int? lastPayTip;
  int? lastPayTendered;
  OperationApiException? payError;
  int createProductsAccountCalls = 0;
  int createAmountAccountCalls = 0;
  int deleteAccountCalls = 0;
  int payAccountCalls = 0;
  List<OrderAccountItem> lastAccountItems = const [];
  int? lastAccountAmount;
  int? lastDeletedAccountId;
  int? lastPaidAccountId;
  String? lastAccountPayMethod;
  int? lastAccountPayTip;
  int? lastAccountPayTendered;
  OperationApiException? accountError;
  int historyCalls = 0;
  int lastHistoryLimit = 0;
  List<OperationOrder> historyOrders;
  OperationApiException? historyError;
  int? lastQuantity;
  OperationApiException? ordersError;
  OperationApiException? quantityError;
  OperationApiException? removeError;

  @override
  Future<OrderSnapshot> orders(int hallId) async {
    ordersCalls++;
    if (ordersError != null) throw ordersError!;
    return OrderSnapshot(
      hallId: hallId,
      ordersVersion: ordersVersion,
      orders: List.unmodifiable(openOrders),
    );
  }

  @override
  Future<HallProductSnapshot> products(int hallId) async {
    productsCalls++;
    return HallProductSnapshot(
      hallId: hallId,
      products: List.unmodifiable(hallProducts),
    );
  }

  void _setOrder(OperationOrder order) {
    openOrders = [
      for (final value in openOrders)
        if (value.id != order.id) value,
      if (order.status != OrderStatus.closed) order,
    ];
    ordersVersion++;
  }

  @override
  Future<OperationOrder> createTableOrder(int hallId, int tableId) async {
    tableOrderCalls++;
    final existing = openOrders.where(
      (order) => order.tableId == tableId && !order.external,
    );
    if (existing.isNotEmpty) return existing.first;
    final order = _order(
      id: openOrders.length + 100,
      hallId: hallId,
      tableId: tableId,
    );
    _setOrder(order);
    return order;
  }

  @override
  Future<OperationOrder> createExternalOrder(int hallId, String? name) async {
    externalOrderCalls++;
    final order = _order(
      id: openOrders.length + 200,
      hallId: hallId,
      external: true,
      customerName: name,
    );
    _setOrder(order);
    return order;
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
    addItemCalls++;
    lastSpecifications = specifications;
    lastRemovedIngredientIds = removedIngredientIds;
    lastParentItemId = parentItemId;
    final order = openOrders.firstWhere((value) => value.id == orderId);
    final product = hallProducts.firstWhere((value) => value.id == productId);
    final item = OrderItem(
      id: order.items.length + 1,
      productId: productId,
      name: product.name,
      unitValue: product.value,
      quantity: quantity,
      deliveredQuantity: 0,
      specifications: specifications,
      parentOrderItemId: parentItemId,
      removedIngredientIds: removedIngredientIds,
      categoryName: product.categoryName,
      categorySpecial: product.categorySpecial,
    );
    final updated = _copy(
      order,
      items: [
        for (final value in order.items)
          if (value.id != item.id) value,
        item,
      ],
    );
    _setOrder(updated);
    return updated;
  }

  @override
  Future<OperationOrder> addOrderItemsBatch(
    int orderId,
    List<OrderItemBatchEntry> items, {
    String? description,
    bool clearDescription = false,
  }) async {
    batchCalls++;
    lastBatchItems = List.unmodifiable(items);
    lastBatchDescription = description;
    final order = openOrders.firstWhere((value) => value.id == orderId);
    final added = <OrderItem>[];
    for (var index = 0; index < items.length; index++) {
      final entry = items[index];
      final product = hallProducts.firstWhere(
        (value) => value.id == entry.productId,
      );
      final parent = entry.parentIndex == null
          ? null
          : added[entry.parentIndex!];
      added.add(
        OrderItem(
          id: order.items.length + added.length + 1,
          productId: product.id,
          name: product.name,
          unitValue: product.value,
          quantity: entry.quantity,
          deliveredQuantity: 0,
          specifications: entry.specifications,
          parentOrderItemId: parent?.id,
          removedIngredientIds: entry.removedIngredientIds,
          categoryName: product.categoryName,
          categorySpecial: product.categorySpecial,
        ),
      );
    }
    final updated = _copy(
      order,
      description: description,
      clearDescription: clearDescription,
      items: [...order.items, ...added],
    );
    _setOrder(updated);
    return updated;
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
    quantityUpdateCalls++;
    lastQuantity = quantity;
    lastSpecifications = specifications;
    lastRemovedIngredientIds = removedIngredientIds ?? const [];
    lastParentItemId = parentItemId;
    if (quantityError != null) {
      final failure = quantityError!;
      quantityError = null;
      throw failure;
    }
    final order = openOrders.firstWhere((value) => value.id == orderId);
    final updated = _copy(
      order,
      items: [
        for (final item in order.items)
          if (item.id == itemId)
            OrderItem(
              id: item.id,
              productId: item.productId,
              name: item.name,
              unitValue: item.unitValue,
              quantity: quantity ?? item.quantity,
              deliveredQuantity: item.deliveredQuantity,
              specifications: clearSpecifications
                  ? null
                  : (specifications ?? item.specifications),
              parentOrderItemId: clearParent
                  ? null
                  : (parentItemId ?? item.parentOrderItemId),
              removedIngredientIds:
                  removedIngredientIds ?? item.removedIngredientIds,
              categoryName: item.categoryName,
              categorySpecial: item.categorySpecial,
            )
          else
            item,
      ],
    );
    _setOrder(updated);
    return updated;
  }

  @override
  Future<OperationOrder> undoDelivery(int orderId, int itemId) async {
    undoDeliveryCalls++;
    lastUndoItemId = itemId;
    if (undoError != null) {
      final failure = undoError!;
      undoError = null;
      throw failure;
    }
    final order = openOrders.firstWhere((value) => value.id == orderId);
    final updated = _copy(
      order,
      items: [
        for (final item in order.items)
          if (item.id == itemId)
            OrderItem(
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
          else
            item,
      ],
    );
    _setOrder(updated);
    return updated;
  }

  @override
  Future<OperationOrder> updateOrderDescription(
    int orderId,
    String? description,
  ) async {
    noteUpdateCalls++;
    lastNote = description;
    if (noteError != null) {
      final failure = noteError!;
      noteError = null;
      throw failure;
    }
    final order = openOrders.firstWhere((value) => value.id == orderId);
    final updated = _copy(
      order,
      description: description,
      clearDescription: description == null,
    );
    _setOrder(updated);
    return updated;
  }

  @override
  Future<OperationOrder> updateOrderItemQuantity(
    int orderId,
    int itemId,
    int quantity,
  ) async {
    quantityUpdateCalls++;
    lastQuantity = quantity;
    if (quantityError != null) {
      final failure = quantityError!;
      quantityError = null;
      throw failure;
    }
    final order = openOrders.firstWhere((value) => value.id == orderId);
    final updated = _copy(
      order,
      items: [
        for (final item in order.items)
          if (item.id == itemId)
            OrderItem(
              id: item.id,
              productId: item.productId,
              name: item.name,
              unitValue: item.unitValue,
              quantity: quantity,
              deliveredQuantity: item.deliveredQuantity,
            )
          else
            item,
      ],
    );
    _setOrder(updated);
    return updated;
  }

  @override
  Future<OperationOrder> removeOrderItem(int orderId, int itemId) async {
    removeItemCalls++;
    if (removeError != null) {
      final failure = removeError!;
      removeError = null;
      throw failure;
    }
    final order = openOrders.firstWhere((value) => value.id == orderId);
    final updated = _copy(
      order,
      items: [
        for (final item in order.items)
          if (item.id != itemId) item,
      ],
    );
    _setOrder(updated);
    return updated;
  }

  @override
  Future<OperationOrder> deliverOrderItem(
    int orderId,
    int itemId,
    int quantity,
  ) async {
    deliverItemCalls++;
    final order = openOrders.firstWhere((value) => value.id == orderId);
    final updated = _copy(
      order,
      items: [
        for (final item in order.items)
          if (item.id == itemId)
            OrderItem(
              id: item.id,
              productId: item.productId,
              name: item.name,
              unitValue: item.unitValue,
              quantity: item.quantity,
              deliveredQuantity: item.deliveredQuantity + quantity,
            )
          else
            item,
      ],
    );
    _setOrder(updated.withStatus(updated.pendingQuantity == 0));
    return updated.withStatus(updated.pendingQuantity == 0);
  }

  @override
  Future<OperationOrder> deliverAll(int orderId) async {
    deliverAllCalls++;
    final order = openOrders.firstWhere((value) => value.id == orderId);
    final updated = _copy(
      order,
      items: [
        for (final item in order.items)
          OrderItem(
            id: item.id,
            productId: item.productId,
            name: item.name,
            unitValue: item.unitValue,
            quantity: item.quantity,
            deliveredQuantity: item.quantity,
          ),
      ],
    );
    final eating = updated.withStatus(true);
    _setOrder(eating);
    return eating;
  }

  @override
  Future<OperationOrder> transferOrder(int orderId, int tableId) async {
    transferCalls++;
    final order = openOrders.firstWhere((value) => value.id == orderId);
    final updated = _copy(order, tableId: tableId, external: false);
    _setOrder(updated);
    return updated;
  }

  DateTime? lastHistoryFrom;
  DateTime? lastHistoryTo;
  String? lastHistoryMethod;

  @override
  Future<OrderHistory> orderHistory(
    int hallId, {
    int limit = 50,
    DateTime? from,
    DateTime? to,
    String? paymentMethod,
  }) async {
    historyCalls++;
    lastHistoryLimit = limit;
    lastHistoryFrom = from;
    lastHistoryTo = to;
    lastHistoryMethod = paymentMethod;
    if (historyError != null) throw historyError!;
    return OrderHistory(
      hallId: hallId,
      orders: List.unmodifiable(historyOrders),
    );
  }

  @override
  Future<OperationOrder> payOrder(
    int orderId,
    String method,
    int amount, {
    int tip = 0,
    int? tendered,
  }) async {
    payCalls++;
    lastPayMethod = method;
    lastPayAmount = amount;
    lastPayTip = tip;
    lastPayTendered = tendered;
    if (payError != null) {
      final failure = payError!;
      payError = null;
      throw failure;
    }
    final order = openOrders.firstWhere((value) => value.id == orderId);
    final payment = OrderPayment(
      id: order.payments.length + 1,
      method: method,
      amount: amount,
      createdBy: 7,
      createdAt: DateTime.utc(2026, 11, 25, 12, 30),
      tip: tip,
      tendered: tendered,
      change: tendered == null ? null : tendered - amount - tip,
    );
    final payments = [...order.payments, payment];
    final paid = payments.fold(0, (sum, value) => sum + value.amount);
    final closed = paid >= order.total;
    final updated = _copy(
      order,
      payments: payments,
      status: closed ? OrderStatus.closed : order.status,
      closedAt: closed ? DateTime.utc(2026, 11, 25, 13) : order.closedAt,
    );
    _setOrder(updated);
    return updated;
  }

  int _assignmentSubtotal(OperationOrder order, List<OrderAccountItem> items) {
    var subtotal = 0;
    for (final assignment in items) {
      final line = order.items.firstWhere(
        (item) => item.id == assignment.itemId,
      );
      subtotal += line.unitValue * assignment.quantity;
    }
    return subtotal;
  }

  int _nextAccountId(OperationOrder order) =>
      order.accounts.fold(
        0,
        (max, account) => account.id > max ? account.id : max,
      ) +
      1;

  @override
  Future<OperationOrder> createOrderAccount(
    int orderId, {
    required OrderAccountKind kind,
    List<OrderAccountItem> items = const [],
    int? amount,
  }) async {
    if (kind == OrderAccountKind.products) {
      createProductsAccountCalls++;
      lastAccountItems = List.unmodifiable(items);
    } else {
      createAmountAccountCalls++;
      lastAccountAmount = amount;
    }
    if (accountError != null) {
      final failure = accountError!;
      accountError = null;
      throw failure;
    }
    final order = openOrders.firstWhere((value) => value.id == orderId);
    final account = OrderAccount(
      id: _nextAccountId(order),
      kind: kind,
      amount: kind == OrderAccountKind.amount ? amount : null,
      items: kind == OrderAccountKind.products
          ? List.unmodifiable(items)
          : const [],
      subtotal: kind == OrderAccountKind.amount
          ? amount!
          : _assignmentSubtotal(order, items),
      status: OrderAccountStatus.open,
      paidAt: null,
    );
    final updated = _copy(order, accounts: [...order.accounts, account]);
    _setOrder(updated);
    return updated;
  }

  @override
  Future<OperationOrder> deleteOrderAccount(int orderId, int accountId) async {
    deleteAccountCalls++;
    lastDeletedAccountId = accountId;
    if (accountError != null) {
      final failure = accountError!;
      accountError = null;
      throw failure;
    }
    final order = openOrders.firstWhere((value) => value.id == orderId);
    final updated = _copy(
      order,
      accounts: [
        for (final account in order.accounts)
          if (account.id != accountId) account,
      ],
    );
    _setOrder(updated);
    return updated;
  }

  @override
  Future<OperationOrder> payOrderAccount(
    int orderId,
    int accountId,
    String method, {
    int tip = 0,
    int? tendered,
  }) async {
    payAccountCalls++;
    lastPaidAccountId = accountId;
    lastAccountPayMethod = method;
    lastAccountPayTip = tip;
    lastAccountPayTendered = tendered;
    if (accountError != null) {
      final failure = accountError!;
      accountError = null;
      throw failure;
    }
    final order = openOrders.firstWhere((value) => value.id == orderId);
    final account = order.accounts.firstWhere((value) => value.id == accountId);
    final payment = OrderPayment(
      id: order.payments.length + 1,
      method: method,
      amount: account.subtotal,
      createdBy: 7,
      createdAt: DateTime.utc(2026, 11, 25, 12, 30),
      accountId: account.id,
      tip: tip,
      tendered: tendered,
      change: tendered == null ? null : tendered - account.subtotal - tip,
    );
    final payments = [...order.payments, payment];
    final accounts = [
      for (final value in order.accounts)
        if (value.id == accountId)
          OrderAccount(
            id: value.id,
            kind: value.kind,
            amount: value.amount,
            items: value.items,
            subtotal: value.subtotal,
            status: OrderAccountStatus.paid,
            paidAt: DateTime.utc(2026, 11, 25, 13),
          )
        else
          value,
    ];
    final paid = payments.fold(0, (sum, value) => sum + value.amount);
    final closed =
        accounts.every((value) => value.status == OrderAccountStatus.paid) &&
        paid >= order.total;
    final updated = _copy(
      order,
      accounts: accounts,
      payments: payments,
      status: closed ? OrderStatus.closed : order.status,
      closedAt: closed ? DateTime.utc(2026, 11, 25, 13) : order.closedAt,
    );
    _setOrder(updated);
    return updated;
  }

  OperationOrder _order({
    required int id,
    required int hallId,
    int? tableId,
    bool external = false,
    String? customerName,
    List<OrderItem> items = const [],
  }) {
    final total = items.fold(
      0,
      (sum, item) => sum + item.unitValue * item.quantity,
    );
    return OperationOrder(
      id: id,
      hallId: hallId,
      tableId: tableId,
      external: external,
      customerName: customerName,
      status: OrderStatus.waiting,
      openedBy: 7,
      openedAt: DateTime.utc(2026, 11, 25, 12),
      closedAt: null,
      items: items,
      total: total,
      accounts: const [],
      accountsTotal: 0,
      unassigned: total,
      payments: const [],
      totalPaid: 0,
      remaining: total,
      totalTip: 0,
    );
  }

  OperationOrder _copy(
    OperationOrder order, {
    int? tableId,
    bool? external,
    List<OrderItem>? items,
    List<OrderAccount>? accounts,
    List<OrderPayment>? payments,
    OrderStatus? status,
    DateTime? closedAt,
    String? description,
    bool clearDescription = false,
  }) {
    final nextItems = items ?? order.items;
    final nextAccounts = accounts ?? order.accounts;
    final nextPayments = payments ?? order.payments;
    final total = nextItems.fold(
      0,
      (sum, item) => sum + item.unitValue * item.quantity,
    );
    final accountsTotal = nextAccounts.fold(
      0,
      (sum, account) => sum + account.subtotal,
    );
    final totalPaid = nextPayments.fold(
      0,
      (sum, payment) => sum + payment.amount,
    );
    final totalTip = nextPayments.fold(0, (sum, payment) => sum + payment.tip);
    return OperationOrder(
      id: order.id,
      hallId: order.hallId,
      tableId: tableId ?? order.tableId,
      external: external ?? order.external,
      customerName: order.customerName,
      description: clearDescription ? null : (description ?? order.description),
      status: status ?? order.status,
      openedBy: order.openedBy,
      openedAt: order.openedAt,
      closedAt: closedAt ?? order.closedAt,
      items: List.unmodifiable(nextItems),
      total: total,
      accounts: List.unmodifiable(nextAccounts),
      accountsTotal: accountsTotal,
      unassigned: total - accountsTotal,
      payments: List.unmodifiable(nextPayments),
      totalPaid: totalPaid,
      remaining: total - totalPaid,
      totalTip: totalTip,
    );
  }

  @override
  Future<List<HallSummary>> halls() async {
    hallsCalls++;
    if (hallsFailuresRemaining > 0) {
      hallsFailuresRemaining--;
      throw const OperationApiException('HTTP_503', statusCode: 503);
    }
    return hallsResult;
  }

  @override
  Future<HallLayout> layout(int hallId) async {
    layoutCalls++;
    if (layoutFailuresRemaining > 0) {
      layoutFailuresRemaining--;
      throw const OperationApiException('INVALID_RESPONSE');
    }
    return layouts[hallId]!;
  }

  @override
  Future<HallVersions> versions(int hallId) async => HallVersions(
    hallId: hallId,
    layoutVersion: layouts[hallId]!.layoutVersion,
    permissionsVersion: layouts[hallId]!.permissionsVersion,
    ordersVersion: 1,
  );

  void _record(
    int hallId, {
    required double? x,
    required double? y,
    required double? width,
    required double? height,
    required double? rotation,
    required int? version,
  }) {
    lastHallId = hallId;
    lastX = x;
    lastY = y;
    lastWidth = width;
    lastHeight = height;
    lastRotation = rotation;
    lastVersion = version;
  }

  @override
  Future<TableGeometryUpdate> updateTableGeometry(
    int hallId,
    int tableId, {
    double? x,
    double? y,
    double? width,
    double? height,
    double? rotation,
    int? version,
  }) async {
    tableUpdateCalls++;
    lastTableId = tableId;
    _record(
      hallId,
      x: x,
      y: y,
      width: width,
      height: height,
      rotation: rotation,
      version: version,
    );
    if (tableFailuresRemaining > 0) {
      tableFailuresRemaining--;
      throw tableError;
    }
    final base = layouts[hallId]!.tables.firstWhere(
      (table) => table.id == tableId,
    );
    return TableGeometryUpdate(
      table: HallTable(
        id: base.id,
        identifier: base.identifier,
        x: x ?? base.x,
        y: y ?? base.y,
        width: width ?? base.width,
        height: height ?? base.height,
        rotation: rotation ?? base.rotation,
      ),
      layoutVersion: 5,
    );
  }

  @override
  Future<WallGeometryUpdate> updateWallGeometry(
    int hallId,
    int wallId, {
    double? x,
    double? y,
    double? width,
    double? height,
    double? rotation,
    int? version,
  }) async {
    wallUpdateCalls++;
    lastWallId = wallId;
    _record(
      hallId,
      x: x,
      y: y,
      width: width,
      height: height,
      rotation: rotation,
      version: version,
    );
    if (wallFailuresRemaining > 0) {
      wallFailuresRemaining--;
      throw wallError;
    }
    final base = layouts[hallId]!.walls.firstWhere((wall) => wall.id == wallId);
    return WallGeometryUpdate(
      wall: HallWall(
        id: base.id,
        x: x ?? base.x,
        y: y ?? base.y,
        width: width ?? base.width,
        height: height ?? base.height,
        rotation: rotation ?? base.rotation,
      ),
      layoutVersion: 5,
    );
  }
}

extension on OperationOrder {
  OperationOrder withStatus(bool eating) => OperationOrder(
    id: id,
    hallId: hallId,
    tableId: tableId,
    external: external,
    customerName: customerName,
    status: eating ? OrderStatus.eating : OrderStatus.waiting,
    openedBy: openedBy,
    openedAt: openedAt,
    closedAt: closedAt,
    items: items,
    total: total,
    accounts: accounts,
    accountsTotal: accountsTotal,
    unassigned: unassigned,
    payments: payments,
    totalPaid: totalPaid,
    remaining: remaining,
    totalTip: totalTip,
  );
}

HallSummary _hall(int id, String name, {bool hidden = false}) =>
    HallSummary(id: id, name: name, hidden: hidden);

HallLayout _layout() => HallLayout(
  layoutVersion: 4,
  permissionsVersion: 1,
  hall: _hall(7, 'Salón principal'),
  tables: const [
    HallTable(
      id: 11,
      identifier: 'M1',
      x: 10,
      y: 20.5,
      width: 80,
      height: 60,
      rotation: 90,
    ),
  ],
  walls: const [
    HallWall(id: 5, x: 0, y: 0, width: 200, height: 10, rotation: 0),
  ],
  groups: const [
    HallGroup(id: 3, visibleIdentifier: 'G1', tableIds: [11, 12]),
  ],
);

HallLayout _layoutWithTwoTables() => HallLayout(
  layoutVersion: 4,
  permissionsVersion: 1,
  hall: _hall(7, 'Salón principal'),
  tables: const [
    HallTable(
      id: 11,
      identifier: 'M1',
      x: 10,
      y: 20.5,
      width: 30,
      height: 40,
      rotation: 90,
    ),
    HallTable(
      id: 12,
      identifier: 'M2',
      x: 50,
      y: 20.5,
      width: 30,
      height: 40,
      rotation: 0,
    ),
  ],
  walls: const [],
  groups: const [],
);

HallLayout _layoutForCanvas({int hallId = 7}) => HallLayout(
  layoutVersion: 4,
  permissionsVersion: 1,
  hall: _hall(hallId, 'Salón principal'),
  tables: const [
    HallTable(
      id: 11,
      identifier: 'M1',
      x: 20,
      y: 30,
      width: 80,
      height: 60,
      rotation: 0,
    ),
    HallTable(
      id: 12,
      identifier: 'M2',
      x: 140,
      y: 30,
      width: 80,
      height: 60,
      rotation: 0,
    ),
    HallTable(
      id: 13,
      identifier: 'M3',
      x: 260,
      y: 30,
      width: 80,
      height: 60,
      rotation: 0,
    ),
  ],
  walls: const [],
  groups: const [],
);

OperationOrder _openOrderOn(int tableId, OrderStatus status) => OperationOrder(
  id: 100 + tableId,
  hallId: 7,
  tableId: tableId,
  external: false,
  customerName: null,
  status: status,
  openedBy: 7,
  openedAt: DateTime.utc(2026, 11, 25, 12),
  closedAt: null,
  items: const [],
  total: 0,
  accounts: const [],
  accountsTotal: 0,
  unassigned: 0,
  payments: const [],
  totalPaid: 0,
  remaining: 0,
  totalTip: 0,
);

OperationOrder _externalOrder(int id) => OperationOrder(
  id: id,
  hallId: 7,
  tableId: null,
  external: true,
  customerName: 'Mostrador',
  status: OrderStatus.waiting,
  openedBy: 7,
  openedAt: DateTime.utc(2026, 11, 25, 12),
  closedAt: null,
  items: const [],
  total: 0,
  accounts: const [],
  accountsTotal: 0,
  unassigned: 0,
  payments: const [],
  totalPaid: 0,
  remaining: 0,
  totalTip: 0,
);

OperationOrder _openOrder({int delivered = 0}) => OperationOrder(
  id: 100,
  hallId: 7,
  tableId: 11,
  external: false,
  customerName: null,
  status: OrderStatus.waiting,
  openedBy: 7,
  openedAt: DateTime.utc(2026, 11, 25, 12),
  closedAt: null,
  items: [
    OrderItem(
      id: 1,
      productId: 5,
      name: 'Café',
      unitValue: 3500,
      quantity: 2,
      deliveredQuantity: delivered,
    ),
  ],
  total: 7000,
  accounts: const [],
  accountsTotal: 0,
  unassigned: 7000,
  payments: const [],
  totalPaid: 0,
  remaining: 7000,
  totalTip: 0,
);

HallProduct _product({
  int id = 5,
  String name = 'Café',
  int value = 3500,
  String? description,
  String categoryName = 'Bebidas',
  bool categorySpecial = false,
  List<ProductIngredient> ingredients = const [],
}) => HallProduct(
  id: id,
  name: name,
  value: value,
  description: description,
  categoryName: categoryName,
  categorySpecial: categorySpecial,
  ingredients: ingredients,
);

OperationOrder _orderWithLines(
  List<OrderItem> items, {
  int id = 100,
  OrderStatus status = OrderStatus.waiting,
}) {
  final total = items.fold<int>(
    0,
    (sum, item) => sum + item.unitValue * item.quantity,
  );
  return OperationOrder(
    id: id,
    hallId: 7,
    tableId: 11,
    external: false,
    customerName: null,
    status: status,
    openedBy: 7,
    openedAt: DateTime.utc(2026, 11, 25, 12),
    closedAt: status == OrderStatus.closed
        ? DateTime.utc(2026, 11, 25, 13)
        : null,
    items: items,
    total: total,
    accounts: const [],
    accountsTotal: 0,
    unassigned: status == OrderStatus.closed ? 0 : total,
    payments: const [],
    totalPaid: 0,
    remaining: total,
    totalTip: 0,
  );
}

List<OrderItem> _parentChildOrder() => const [
  OrderItem(
    id: 1,
    productId: 5,
    name: 'Café',
    unitValue: 3500,
    quantity: 2,
    deliveredQuantity: 1,
  ),
  OrderItem(
    id: 2,
    productId: 5,
    name: 'Café',
    unitValue: 3500,
    quantity: 1,
    deliveredQuantity: 0,
  ),
  OrderItem(
    id: 3,
    productId: 6,
    name: 'Extra',
    unitValue: 500,
    quantity: 1,
    deliveredQuantity: 0,
    parentOrderItemId: 1,
    categorySpecial: true,
  ),
];

OperationOrder _orderWithAccount() => OperationOrder(
  id: 100,
  hallId: 7,
  tableId: 11,
  external: false,
  customerName: null,
  status: OrderStatus.waiting,
  openedBy: 7,
  openedAt: DateTime.utc(2026, 11, 25, 12),
  closedAt: null,
  items: const [
    OrderItem(
      id: 1,
      productId: 5,
      name: 'Café',
      unitValue: 3500,
      quantity: 2,
      deliveredQuantity: 0,
    ),
  ],
  total: 7000,
  accounts: const [
    OrderAccount(
      id: 4,
      kind: OrderAccountKind.products,
      amount: null,
      items: [OrderAccountItem(itemId: 1, quantity: 1)],
      subtotal: 3500,
      status: OrderAccountStatus.open,
      paidAt: null,
    ),
  ],
  accountsTotal: 3500,
  unassigned: 3500,
  payments: const [],
  totalPaid: 0,
  remaining: 7000,
  totalTip: 0,
);

Future<void> _pump(WidgetTester tester, _FakeOperationApi api) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: OperationHallsView(
          token: 'test-token',
          spanish: true,
          api: api,
          realtime: RealtimeClient(
            identity: _OfflineIdentity(),
            connector: (_, _, _) async => throw StateError('Offline fixture'),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('shows the empty state when the API returns no halls', (
    tester,
  ) async {
    final api = _FakeOperationApi();
    await _pump(tester, api);

    expect(api.hallsCalls, 1);
    expect(find.text('No hay salones disponibles.'), findsOneWidget);
    expect(api.layoutCalls, 0);
  });

  testWidgets('lists halls and marks hidden ones', (tester) async {
    final api = _FakeOperationApi(
      hallsResult: [_hall(1, 'Terraza'), _hall(2, 'Almacén', hidden: true)],
    );
    await _pump(tester, api);

    expect(find.text('Terraza'), findsOneWidget);
    expect(find.text('Almacén'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('operation-hall-hidden-2')),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('operation-hall-hidden-1')), findsNothing);
    expect(find.text('Oculto'), findsOneWidget);
    expect(api.layoutCalls, 0);
  });

  testWidgets('shows the selected hall layout with tables, walls and groups', (
    tester,
  ) async {
    final api = _FakeOperationApi(
      hallsResult: [_hall(7, 'Salón principal')],
      layouts: {7: _layout()},
    );
    await _pump(tester, api);

    await tester.tap(find.byKey(const ValueKey('operation-hall-7')));
    await tester.pumpAndSettle();

    expect(api.layoutCalls, 1);
    expect(find.byKey(const ValueKey('operation-layout')), findsOneWidget);
    expect(find.text('Salón principal'), findsWidgets);
    expect(find.text('ID: 7'), findsOneWidget);
    expect(find.byKey(const ValueKey('hall-layout-canvas')), findsOneWidget);
    expect(find.byKey(const ValueKey('layout-table-11')), findsOneWidget);
    expect(find.byKey(const ValueKey('layout-wall-5')), findsOneWidget);
    expect(find.text('Mesas (1)'), findsNothing);
    expect(find.text('Paredes (1)'), findsNothing);
    expect(find.text('Grupos (1)'), findsNothing);
    expect(
      find.byKey(const ValueKey('operation-bottom-order')),
      findsOneWidget,
    );
  });

  testWidgets('shows a retryable error when halls fail', (tester) async {
    final api = _FakeOperationApi(
      hallsResult: [_hall(1, 'Terraza')],
      hallsFailuresRemaining: 1,
    );
    await _pump(tester, api);

    expect(find.text('No se pudieron cargar los salones.'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('operation-halls-retry')));
    await tester.pumpAndSettle();

    expect(api.hallsCalls, 2);
    expect(find.text('Terraza'), findsOneWidget);
    expect(find.text('No se pudieron cargar los salones.'), findsNothing);
  });

  testWidgets('shows a retryable error when the layout fails', (tester) async {
    final api = _FakeOperationApi(
      hallsResult: [_hall(7, 'Salón principal')],
      layouts: {7: _layout()},
      layoutFailuresRemaining: 2,
    );
    await _pump(tester, api);

    await tester.tap(find.byKey(const ValueKey('operation-hall-7')));
    await tester.pumpAndSettle();

    expect(
      find.text('No se pudo sincronizar el salón. Reintenta.'),
      findsWidgets,
    );
    expect(find.byKey(const ValueKey('operation-layout')), findsNothing);

    await tester.tap(find.byKey(const ValueKey('operation-layout-retry')));
    await tester.pumpAndSettle();

    expect(api.layoutCalls, 3);
    expect(find.byKey(const ValueKey('operation-layout')), findsOneWidget);
    expect(find.textContaining('M1'), findsWidgets);
  });

  testWidgets('un 403 al mover una mesa revoca la selección y avisa', (
    tester,
  ) async {
    final api = _FakeOperationApi(
      hallsResult: [_hall(7, 'Salón principal')],
      layouts: {7: _layoutForCanvas()},
      tableFailuresRemaining: 1,
      tableError: const OperationApiException(
        'HALL_FORBIDDEN',
        statusCode: 403,
      ),
    );
    await _pumpTall(tester, api);
    await _selectHall(tester, 7);
    await tester.tap(find.byKey(const ValueKey('operation-bottom-move')));
    await tester.pumpAndSettle();

    await tester.drag(
      find.byKey(const ValueKey('layout-table-11')),
      const Offset(0, 40),
      kind: PointerDeviceKind.mouse,
    );
    await tester.pumpAndSettle();

    expect(api.tableUpdateCalls, 1);
    expect(find.byKey(const ValueKey('operation-layout')), findsNothing);
    expect(find.byKey(const ValueKey('operation-bottom-bar')), findsNothing);
    expect(api.hallsCalls, 2);
  });

  testWidgets(
    'un 404 al mover una mesa muestra el error y conserva el layout',
    (tester) async {
      final api = _FakeOperationApi(
        hallsResult: [_hall(7, 'Salón principal')],
        layouts: {7: _layoutForCanvas()},
        tableFailuresRemaining: 1,
        tableError: const OperationApiException(
          'TABLE_NOT_FOUND',
          statusCode: 404,
        ),
      );
      await _pumpTall(tester, api);
      await _selectHall(tester, 7);
      await tester.tap(find.byKey(const ValueKey('operation-bottom-move')));
      await tester.pumpAndSettle();

      await tester.drag(
        find.byKey(const ValueKey('layout-table-11')),
        const Offset(0, 40),
        kind: PointerDeviceKind.mouse,
      );
      await tester.pumpAndSettle();

      expect(api.tableUpdateCalls, 1);
      expect(find.text('La mesa ya no existe en este salón.'), findsOneWidget);
      expect(find.byKey(const ValueKey('operation-layout')), findsOneWidget);
    },
  );

  testWidgets('creates a table order and adds a product', (tester) async {
    final api = _FakeOperationApi(
      hallsResult: [_hall(7, 'Salón principal')],
      layouts: {7: _layout()},
      hallProducts: const [HallProduct(id: 5, name: 'Café', value: 3500)],
    );
    await _pumpTall(tester, api);
    await _selectHall(tester, 7);

    await tester.tap(find.byKey(const ValueKey('layout-table-11')));
    await tester.pumpAndSettle();

    expect(api.tableOrderCalls, 1);
    expect(
      find.byKey(const ValueKey('orders-products-dialog')),
      findsOneWidget,
    );
    await tester.enterText(find.byKey(const ValueKey('orders-quantity')), '2');
    await _tapKey(tester, 'orders-add-submit');

    expect(api.addItemCalls, 1);
    expect(find.byKey(const ValueKey('orders-products-dialog')), findsNothing);
    await _scrollToOrders(tester);
    expect(find.byKey(const ValueKey('operation-orders')), findsOneWidget);
    expect(find.byKey(const ValueKey('order-card-100')), findsOneWidget);
    expect(find.textContaining('Café · 2 × 3500'), findsOneWidget);
    expect(find.text('0/2'), findsOneWidget);
    expect(find.byKey(const ValueKey('order-total-100')), findsOneWidget);
    expect(find.text('Total: 7000'), findsOneWidget);
  });

  testWidgets('creates an external order with an optional name', (
    tester,
  ) async {
    final api = _FakeOperationApi(
      hallsResult: [_hall(7, 'Salón principal')],
      layouts: {7: _layout()},
      hallProducts: const [HallProduct(id: 5, name: 'Café', value: 3500)],
    );
    await _pump(tester, api);
    await _selectHall(tester, 7);
    await _scrollToOrders(tester);

    await _tapKey(tester, 'orders-external');
    await tester.enterText(
      find.byKey(const ValueKey('orders-external-name')),
      'Mostrador',
    );
    await _tapKey(tester, 'orders-external-submit');

    expect(api.externalOrderCalls, 1);
    expect(
      find.byKey(const ValueKey('orders-products-dialog')),
      findsOneWidget,
    );
    await _tapKey(tester, 'orders-products-cancel');
    expect(find.textContaining('Externo · Mostrador'), findsOneWidget);
  });

  testWidgets('delivers all units of an open order', (tester) async {
    final api = _FakeOperationApi(
      hallsResult: [_hall(7, 'Salón principal')],
      layouts: {7: _layout()},
      openOrders: [_openOrder()],
    );
    await _pump(tester, api);
    await _selectHall(tester, 7);
    await _scrollToOrders(tester);

    expect(find.text('0/2'), findsOneWidget);
    await _tapKey(tester, 'order-deliver-all-100');

    expect(api.deliverAllCalls, 1);
    expect(find.text('2/2'), findsOneWidget);
    expect(find.text('Servido'), findsOneWidget);
    expect(find.byKey(const ValueKey('order-deliver-all-100')), findsNothing);
  });

  testWidgets('delivers a single unit', (tester) async {
    final api = _FakeOperationApi(
      hallsResult: [_hall(7, 'Salón principal')],
      layouts: {7: _layout()},
      openOrders: [_openOrder()],
    );
    await _pump(tester, api);
    await _selectHall(tester, 7);
    await _scrollToOrders(tester);

    await _tapKey(tester, 'order-deliver-100-1');

    expect(api.deliverItemCalls, 1);
    expect(find.text('1/2'), findsOneWidget);
    expect(find.text('Pendiente'), findsOneWidget);
  });

  testWidgets('charges the remaining amount and closes the order', (
    tester,
  ) async {
    final api = _FakeOperationApi(
      hallsResult: [_hall(7, 'Salón principal')],
      layouts: {7: _layout()},
      openOrders: [_openOrder()],
    );
    await _pump(tester, api);
    await _selectHall(tester, 7);
    await _scrollToOrders(tester);

    await _tapKey(tester, 'order-pay-100');
    expect(find.byKey(const ValueKey('orders-pay-dialog')), findsOneWidget);
    expect(
      tester.widget<Text>(find.byKey(const ValueKey('orders-pay-total'))).data,
      'Total: 7000',
    );
    expect(
      tester.widget<Text>(find.byKey(const ValueKey('orders-pay-paid'))).data,
      'Pagado: 0',
    );
    expect(
      tester
          .widget<Text>(find.byKey(const ValueKey('orders-pay-remaining')))
          .data,
      'Restante: 7000',
    );
    await tester.enterText(
      find.byKey(const ValueKey('orders-pay-method')),
      'cash',
    );
    await _tapKey(tester, 'orders-pay-submit');

    expect(api.payCalls, 1);
    expect(api.lastPayMethod, 'cash');
    expect(api.lastPayAmount, 7000);
    expect(find.byKey(const ValueKey('order-card-100')), findsNothing);
    expect(find.text('No hay pedidos abiertos.'), findsOneWidget);
  });

  testWidgets('a partial payment keeps the order open with its balance', (
    tester,
  ) async {
    final api = _FakeOperationApi(
      hallsResult: [_hall(7, 'Salón principal')],
      layouts: {7: _layout()},
      openOrders: [_openOrder()],
    );
    await _pump(tester, api);
    await _selectHall(tester, 7);
    await _scrollToOrders(tester);

    await _tapKey(tester, 'order-pay-100');
    await tester.enterText(
      find.byKey(const ValueKey('orders-pay-method')),
      'card',
    );
    await tester.enterText(
      find.byKey(const ValueKey('orders-pay-amount')),
      '3000',
    );
    await _tapKey(tester, 'orders-pay-submit');

    expect(api.payCalls, 1);
    expect(api.lastPayAmount, 3000);
    expect(find.byKey(const ValueKey('order-card-100')), findsOneWidget);
    expect(find.text('Pagado: 3000'), findsOneWidget);
    expect(find.text('Restante: 4000'), findsOneWidget);
    expect(find.byKey(const ValueKey('order-payment-100-1')), findsOneWidget);
    expect(find.text('card · 3000'), findsOneWidget);
  });

  testWidgets('payment validates method, amount and remaining locally', (
    tester,
  ) async {
    final api = _FakeOperationApi(
      hallsResult: [_hall(7, 'Salón principal')],
      layouts: {7: _layout()},
      openOrders: [_openOrder()],
    );
    await _pump(tester, api);
    await _selectHall(tester, 7);
    await _scrollToOrders(tester);

    await _tapKey(tester, 'order-pay-100');
    await _tapKey(tester, 'orders-pay-submit');
    expect(find.text('El método de pago es obligatorio.'), findsOneWidget);
    expect(api.payCalls, 0);

    await tester.enterText(
      find.byKey(const ValueKey('orders-pay-method')),
      'cash',
    );
    await tester.enterText(
      find.byKey(const ValueKey('orders-pay-amount')),
      '0',
    );
    await _tapKey(tester, 'orders-pay-submit');
    expect(find.text('Introduce un importe entero positivo.'), findsOneWidget);
    expect(api.payCalls, 0);

    await tester.enterText(
      find.byKey(const ValueKey('orders-pay-amount')),
      '8000',
    );
    await _tapKey(tester, 'orders-pay-submit');
    expect(
      find.text('El importe no puede superar el restante (7000).'),
      findsOneWidget,
    );
    expect(api.payCalls, 0);
    expect(find.byKey(const ValueKey('orders-pay-dialog')), findsOneWidget);
  });

  testWidgets('payment shows backend errors and allows retrying', (
    tester,
  ) async {
    final api = _FakeOperationApi(
      hallsResult: [_hall(7, 'Salón principal')],
      layouts: {7: _layout()},
      openOrders: [_openOrder()],
    );
    await _pump(tester, api);
    await _selectHall(tester, 7);
    await _scrollToOrders(tester);

    api.payError = const OperationApiException('ORDER_CLOSED', statusCode: 409);
    await _tapKey(tester, 'order-pay-100');
    await tester.enterText(
      find.byKey(const ValueKey('orders-pay-method')),
      'cash',
    );
    await _tapKey(tester, 'orders-pay-submit');
    expect(find.text('El pedido ya está cobrado y cerrado.'), findsOneWidget);
    expect(api.payCalls, 1);
    expect(find.byKey(const ValueKey('orders-pay-dialog')), findsOneWidget);

    api.payError = const OperationApiException(
      'PAYMENT_EXCEEDS_TOTAL',
      statusCode: 422,
    );
    await _tapKey(tester, 'orders-pay-submit');
    expect(
      find.text('El importe supera lo que queda por pagar.'),
      findsOneWidget,
    );
    expect(api.payCalls, 2);
    expect(find.byKey(const ValueKey('orders-pay-dialog')), findsOneWidget);

    await _tapKey(tester, 'orders-pay-submit');
    expect(api.payCalls, 3);
    expect(find.byKey(const ValueKey('orders-pay-dialog')), findsNothing);
    expect(find.byKey(const ValueKey('order-card-100')), findsNothing);
  });

  testWidgets('shows accounts totals and locks lines and direct charge', (
    tester,
  ) async {
    final api = _FakeOperationApi(
      hallsResult: [_hall(7, 'Salón principal')],
      layouts: {7: _layout()},
      openOrders: [_orderWithAccount()],
    );
    await _pump(tester, api);
    await _selectHall(tester, 7);
    await _scrollToOrders(tester);

    expect(find.text('Cuentas: 3500'), findsOneWidget);
    expect(find.text('Sin asignar: 3500'), findsOneWidget);
    expect(find.text('Propina: 0'), findsOneWidget);
    expect(find.byKey(const ValueKey('order-account-100-4')), findsOneWidget);
    expect(find.textContaining('Cuenta #4 · Productos · 3500'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('order-accounts-locked-100')),
      findsOneWidget,
    );
    expect(
      tester
          .widget<FilledButton>(find.byKey(const ValueKey('order-pay-100')))
          .onPressed,
      isNull,
    );
    expect(
      tester
          .widget<OutlinedButton>(find.byKey(const ValueKey('order-add-100')))
          .onPressed,
      isNull,
    );
    expect(
      tester
          .widget<IconButton>(find.byKey(const ValueKey('order-edit-100-1')))
          .onPressed,
      isNull,
    );
    expect(
      tester
          .widget<IconButton>(find.byKey(const ValueKey('order-remove-100-1')))
          .onPressed,
      isNull,
    );
    expect(
      tester
          .widget<OutlinedButton>(
            find.byKey(const ValueKey('order-accounts-100')),
          )
          .onPressed,
      isNotNull,
    );
  });

  testWidgets('creates a product account from whole units', (tester) async {
    final api = _FakeOperationApi(
      hallsResult: [_hall(7, 'Salón principal')],
      layouts: {7: _layout()},
      openOrders: [_openOrder()],
    );
    await _pump(tester, api);
    await _selectHall(tester, 7);
    await _scrollToOrders(tester);

    await _tapKey(tester, 'order-accounts-100');
    expect(find.byKey(const ValueKey('accounts-dialog')), findsOneWidget);
    expect(find.byKey(const ValueKey('accounts-empty')), findsOneWidget);

    await _tapKey(tester, 'accounts-create-products');
    expect(
      find.byKey(const ValueKey('account-create-products-dialog')),
      findsOneWidget,
    );
    expect(
      tester
          .widget<FilledButton>(
            find.byKey(const ValueKey('account-create-products-submit')),
          )
          .onPressed,
      isNull,
    );
    await tester.enterText(
      find.byKey(const ValueKey('account-create-quantity-1')),
      '1',
    );
    await tester.pump();
    await _tapKey(tester, 'account-create-products-submit');

    expect(api.createProductsAccountCalls, 1);
    expect(api.lastAccountItems.single.itemId, 1);
    expect(api.lastAccountItems.single.quantity, 1);
    expect(
      find.byKey(const ValueKey('account-create-products-dialog')),
      findsNothing,
    );
    expect(find.byKey(const ValueKey('account-row-1')), findsOneWidget);
    expect(
      tester
          .widget<Text>(find.byKey(const ValueKey('account-subtotal-1')))
          .data,
      'Subtotal: 3500',
    );
    expect(
      tester
          .widget<Text>(find.byKey(const ValueKey('accounts-unassigned')))
          .data,
      'Sin asignar: 3500',
    );

    await _tapKey(tester, 'accounts-close');
    expect(find.byKey(const ValueKey('order-account-100-1')), findsOneWidget);
  });

  testWidgets('creates an amount account and validates the unassigned limit', (
    tester,
  ) async {
    final api = _FakeOperationApi(
      hallsResult: [_hall(7, 'Salón principal')],
      layouts: {7: _layout()},
      openOrders: [_orderWithAccount()],
    );
    await _pump(tester, api);
    await _selectHall(tester, 7);
    await _scrollToOrders(tester);

    await _tapKey(tester, 'order-accounts-100');
    await _tapKey(tester, 'accounts-create-amount');
    expect(
      find.byKey(const ValueKey('account-create-amount-dialog')),
      findsOneWidget,
    );
    expect(
      tester
          .widget<Text>(
            find.byKey(const ValueKey('account-create-amount-unassigned')),
          )
          .data,
      'Sin asignar: 3500',
    );

    await tester.enterText(
      find.byKey(const ValueKey('account-create-amount-value')),
      '4000',
    );
    await _tapKey(tester, 'account-create-amount-submit');
    expect(
      find.text('El importe no puede superar lo no asignado (3500).'),
      findsOneWidget,
    );
    expect(api.createAmountAccountCalls, 0);

    await tester.enterText(
      find.byKey(const ValueKey('account-create-amount-value')),
      '1500',
    );
    await _tapKey(tester, 'account-create-amount-submit');
    expect(api.createAmountAccountCalls, 1);
    expect(api.lastAccountAmount, 1500);
    expect(find.byKey(const ValueKey('account-row-5')), findsOneWidget);
    expect(
      tester
          .widget<Text>(find.byKey(const ValueKey('accounts-unassigned')))
          .data,
      'Sin asignar: 2000',
    );
  });

  testWidgets('pays an account with percentage tip and cash change', (
    tester,
  ) async {
    final api = _FakeOperationApi(
      hallsResult: [_hall(7, 'Salón principal')],
      layouts: {7: _layout()},
      openOrders: [_orderWithAccount()],
    );
    await _pump(tester, api);
    await _selectHall(tester, 7);
    await _scrollToOrders(tester);

    await _tapKey(tester, 'order-accounts-100');
    await _tapKey(tester, 'account-pay-4');
    expect(find.byKey(const ValueKey('account-pay-dialog')), findsOneWidget);
    expect(
      tester
          .widget<Text>(find.byKey(const ValueKey('account-pay-subtotal')))
          .data,
      'Subtotal: 3500',
    );

    await tester.enterText(
      find.byKey(const ValueKey('account-pay-method')),
      'cash',
    );
    await tester.pump();
    await _tapKey(tester, 'payment-tip-percent-mode');
    await tester.enterText(
      find.byKey(const ValueKey('payment-tip-percent')),
      '10',
    );
    await tester.pump();
    expect(find.text('Propina: 350'), findsOneWidget);
    expect(find.text('Total a pagar: 3850'), findsOneWidget);

    await tester.enterText(
      find.byKey(const ValueKey('account-pay-tendered')),
      '5000',
    );
    await tester.pump();
    expect(find.text('Cambio: 1150'), findsOneWidget);

    await _tapKey(tester, 'account-pay-submit');
    expect(api.payAccountCalls, 1);
    expect(api.lastPaidAccountId, 4);
    expect(api.lastAccountPayMethod, 'cash');
    expect(api.lastAccountPayTip, 350);
    expect(api.lastAccountPayTendered, 5000);
    expect(find.byKey(const ValueKey('account-pay-dialog')), findsNothing);
    expect(find.byKey(const ValueKey('account-status-4')), findsOneWidget);
    expect(find.text('Pagada'), findsOneWidget);
  });

  testWidgets('rejects cash tendered below the account due locally', (
    tester,
  ) async {
    final api = _FakeOperationApi(
      hallsResult: [_hall(7, 'Salón principal')],
      layouts: {7: _layout()},
      openOrders: [_orderWithAccount()],
    );
    await _pump(tester, api);
    await _selectHall(tester, 7);
    await _scrollToOrders(tester);

    await _tapKey(tester, 'order-accounts-100');
    await _tapKey(tester, 'account-pay-4');
    await tester.enterText(
      find.byKey(const ValueKey('account-pay-method')),
      'cash',
    );
    await tester.pump();
    await tester.enterText(
      find.byKey(const ValueKey('account-pay-tendered')),
      '1000',
    );
    await _tapKey(tester, 'account-pay-submit');

    expect(
      find.text(
        'El efectivo entregado no puede ser menor que la cuenta más la '
        'propina (3500).',
      ),
      findsOneWidget,
    );
    expect(api.payAccountCalls, 0);
    expect(find.byKey(const ValueKey('account-pay-dialog')), findsOneWidget);
  });

  testWidgets('shows account errors and keeps the dialog for retrying', (
    tester,
  ) async {
    final api = _FakeOperationApi(
      hallsResult: [_hall(7, 'Salón principal')],
      layouts: {7: _layout()},
      openOrders: [_orderWithAccount()],
    );
    await _pump(tester, api);
    await _selectHall(tester, 7);
    await _scrollToOrders(tester);

    api.accountError = const OperationApiException(
      'ACCOUNT_PAID',
      statusCode: 409,
    );
    await _tapKey(tester, 'order-accounts-100');
    await _tapKey(tester, 'account-pay-4');
    await tester.enterText(
      find.byKey(const ValueKey('account-pay-method')),
      'card',
    );
    await _tapKey(tester, 'account-pay-submit');

    expect(find.text('La cuenta ya está pagada.'), findsOneWidget);
    expect(api.payAccountCalls, 1);
    expect(find.byKey(const ValueKey('account-pay-dialog')), findsOneWidget);

    await _tapKey(tester, 'account-pay-submit');
    expect(api.payAccountCalls, 2);
    expect(find.byKey(const ValueKey('account-pay-dialog')), findsNothing);
    expect(find.text('Pagada'), findsOneWidget);
  });

  testWidgets('deletes an open account after confirmation', (tester) async {
    final api = _FakeOperationApi(
      hallsResult: [_hall(7, 'Salón principal')],
      layouts: {7: _layout()},
      openOrders: [_orderWithAccount()],
    );
    await _pump(tester, api);
    await _selectHall(tester, 7);
    await _scrollToOrders(tester);

    await _tapKey(tester, 'order-accounts-100');
    await _tapKey(tester, 'account-delete-4');
    expect(find.byKey(const ValueKey('account-delete-dialog')), findsOneWidget);
    await _tapKey(tester, 'account-delete-confirm');

    expect(api.deleteAccountCalls, 1);
    expect(api.lastDeletedAccountId, 4);
    expect(find.byKey(const ValueKey('account-row-4')), findsNothing);
    expect(find.byKey(const ValueKey('accounts-empty')), findsOneWidget);
    expect(
      tester
          .widget<Text>(find.byKey(const ValueKey('accounts-unassigned')))
          .data,
      'Sin asignar: 7000',
    );
  });

  testWidgets('direct payment sends a manual tip and cash change', (
    tester,
  ) async {
    final api = _FakeOperationApi(
      hallsResult: [_hall(7, 'Salón principal')],
      layouts: {7: _layout()},
      openOrders: [_openOrder()],
    );
    await _pump(tester, api);
    await _selectHall(tester, 7);
    await _scrollToOrders(tester);

    await _tapKey(tester, 'order-pay-100');
    await tester.enterText(
      find.byKey(const ValueKey('orders-pay-method')),
      'cash',
    );
    await tester.pump();
    await _tapKey(tester, 'payment-tip-amount-mode');
    await tester.enterText(
      find.byKey(const ValueKey('payment-tip-amount')),
      '200',
    );
    await tester.enterText(
      find.byKey(const ValueKey('orders-pay-tendered')),
      '7500',
    );
    await tester.pump();
    expect(find.text('Cambio: 300'), findsOneWidget);

    await _tapKey(tester, 'orders-pay-submit');
    expect(api.payCalls, 1);
    expect(api.lastPayAmount, 7000);
    expect(api.lastPayTip, 200);
    expect(api.lastPayTendered, 7500);
  });

  testWidgets('shows recent closed orders with totals and payments', (
    tester,
  ) async {
    final closed = OperationOrder(
      id: 90,
      hallId: 7,
      tableId: 11,
      external: false,
      customerName: null,
      status: OrderStatus.closed,
      openedBy: 7,
      openedAt: DateTime.utc(2026, 11, 25, 12),
      closedAt: DateTime.utc(2026, 11, 25, 13),
      items: const [
        OrderItem(
          id: 1,
          productId: 5,
          name: 'Café',
          unitValue: 3500,
          quantity: 2,
          deliveredQuantity: 2,
        ),
      ],
      total: 7000,
      accounts: const [],
      accountsTotal: 0,
      unassigned: 0,
      payments: [
        OrderPayment(
          id: 4,
          method: 'cash',
          amount: 7000,
          createdBy: 7,
          createdAt: DateTime.utc(2026, 11, 25, 13),
        ),
      ],
      totalPaid: 7000,
      remaining: 0,
      totalTip: 0,
    );
    final api = _FakeOperationApi(
      hallsResult: [_hall(7, 'Salón principal')],
      layouts: {7: _layout()},
      historyOrders: [closed],
    );
    await _pump(tester, api);
    await _selectHall(tester, 7);
    await _scrollToOrders(tester);

    await _tapKey(tester, 'orders-history');

    expect(api.historyCalls, 1);
    expect(api.lastHistoryLimit, 50);
    expect(find.byKey(const ValueKey('orders-history-dialog')), findsOneWidget);
    expect(find.byKey(const ValueKey('order-history-90')), findsOneWidget);
    expect(find.text('Mesa M1 · #90'), findsOneWidget);
    expect(find.text('Total: 7000 · Pagado: 7000'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('order-history-payment-90-4')),
      findsOneWidget,
    );
    expect(find.text('cash · 7000'), findsOneWidget);
  });

  testWidgets('history shows backend errors and retries', (tester) async {
    final api = _FakeOperationApi(
      hallsResult: [_hall(7, 'Salón principal')],
      layouts: {7: _layout()},
    );
    api.historyError = const OperationApiException('HTTP_503', statusCode: 503);
    await _pump(tester, api);
    await _selectHall(tester, 7);
    await _scrollToOrders(tester);

    await _tapKey(tester, 'orders-history');
    expect(api.historyCalls, 1);
    expect(
      find.text('El servicio no está disponible. Inténtalo de nuevo.'),
      findsOneWidget,
    );

    api.historyError = null;
    await _tapKey(tester, 'orders-history-retry');
    expect(api.historyCalls, 2);
    expect(find.text('No hay pedidos cerrados recientes.'), findsOneWidget);
  });

  testWidgets('changes a line quantity with local and backend validation', (
    tester,
  ) async {
    final api = _FakeOperationApi(
      hallsResult: [_hall(7, 'Salón principal')],
      layouts: {7: _layout()},
      openOrders: [_openOrder(delivered: 2)],
    );
    await _pump(tester, api);
    await _selectHall(tester, 7);
    await _scrollToOrders(tester);

    await _tapKey(tester, 'order-edit-100-1');
    expect(
      find.byKey(const ValueKey('orders-quantity-dialog')),
      findsOneWidget,
    );
    expect(
      tester
          .widget<TextField>(find.byKey(const ValueKey('orders-quantity-edit')))
          .controller!
          .text,
      '2',
    );

    await tester.enterText(
      find.byKey(const ValueKey('orders-quantity-edit')),
      '0',
    );
    await _tapKey(tester, 'orders-quantity-submit');
    expect(find.text('La cantidad debe estar entre 1 y 99.'), findsOneWidget);
    expect(api.quantityUpdateCalls, 0);

    await tester.enterText(
      find.byKey(const ValueKey('orders-quantity-edit')),
      '1',
    );
    await _tapKey(tester, 'orders-quantity-submit');
    expect(
      find.text(
        'La cantidad no puede ser menor que las unidades entregadas (2).',
      ),
      findsOneWidget,
    );
    expect(api.quantityUpdateCalls, 0);

    api.quantityError = const OperationApiException(
      'ITEM_ALREADY_DELIVERED',
      statusCode: 409,
    );
    await tester.enterText(
      find.byKey(const ValueKey('orders-quantity-edit')),
      '3',
    );
    await _tapKey(tester, 'orders-quantity-submit');
    expect(find.text('La línea ya tiene unidades entregadas.'), findsOneWidget);
    expect(api.quantityUpdateCalls, 1);

    await _tapKey(tester, 'orders-quantity-submit');
    await tester.pumpAndSettle();
    expect(api.quantityUpdateCalls, 2);
    expect(api.lastQuantity, 3);
    expect(find.byKey(const ValueKey('orders-quantity-dialog')), findsNothing);
    expect(find.textContaining('Café · 3 × 3500'), findsOneWidget);
    expect(find.text('2/3'), findsOneWidget);
    expect(find.text('Total: 10500'), findsOneWidget);
  });

  testWidgets('removes a line showing backend errors before retrying', (
    tester,
  ) async {
    final api = _FakeOperationApi(
      hallsResult: [_hall(7, 'Salón principal')],
      layouts: {7: _layout()},
      openOrders: [_openOrder()],
    );
    await _pump(tester, api);
    await _selectHall(tester, 7);
    await _scrollToOrders(tester);

    api.removeError = const OperationApiException(
      'ITEM_ALREADY_DELIVERED',
      statusCode: 409,
    );
    await _tapKey(tester, 'order-remove-100-1');
    expect(find.byKey(const ValueKey('orders-remove-dialog')), findsOneWidget);
    await _tapKey(tester, 'orders-remove-submit');
    expect(find.text('La línea ya tiene unidades entregadas.'), findsOneWidget);
    expect(api.removeItemCalls, 1);

    await _tapKey(tester, 'orders-remove-submit');
    await tester.pumpAndSettle();
    expect(api.removeItemCalls, 2);
    expect(find.byKey(const ValueKey('orders-remove-dialog')), findsNothing);
    expect(find.byKey(const ValueKey('order-item-100-1')), findsNothing);
    expect(find.text('Total: 0'), findsOneWidget);
  });

  testWidgets('transfers an order to a free table', (tester) async {
    final api = _FakeOperationApi(
      hallsResult: [_hall(7, 'Salón principal')],
      layouts: {7: _layoutWithTwoTables()},
      openOrders: [_openOrder()],
    );
    await _pump(tester, api);
    await _selectHall(tester, 7);
    await _scrollToOrders(tester);

    await _tapKey(tester, 'order-transfer-100');
    expect(
      find.byKey(const ValueKey('orders-transfer-table-12')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('orders-transfer-table-11')),
      findsNothing,
    );
    await _tapKey(tester, 'orders-transfer-submit');

    expect(api.transferCalls, 1);
    expect(find.textContaining('Mesa M2'), findsOneWidget);
  });

  testWidgets('orders 403 clears the selection and the orders panel', (
    tester,
  ) async {
    final api = _FakeOperationApi(
      hallsResult: [_hall(7, 'Salón principal')],
      layouts: {7: _layout()},
      openOrders: [_openOrder()],
    );
    await _pump(tester, api);
    await _selectHall(tester, 7);
    await _scrollToOrders(tester);
    expect(find.byKey(const ValueKey('order-card-100')), findsOneWidget);

    api.ordersError = const OperationApiException(
      'HALL_FORBIDDEN',
      statusCode: 403,
    );
    await _selectHall(tester, 7);

    expect(find.byKey(const ValueKey('operation-orders')), findsNothing);
    expect(find.byKey(const ValueKey('order-card-100')), findsNothing);
    expect(
      find.text('El salón ya no está disponible. Se ha cerrado la selección.'),
      findsOneWidget,
    );
    expect(api.hallsCalls, 2);
  });

  testWidgets('arrastrar una pared en modo Mover la persiste', (tester) async {
    final api = _FakeOperationApi(
      hallsResult: [_hall(7, 'Salón principal')],
      layouts: {7: _layout()},
    );
    await _pumpTall(tester, api);
    await _selectHall(tester, 7);
    await tester.tap(find.byKey(const ValueKey('operation-bottom-move')));
    await tester.pumpAndSettle();

    await tester.drag(
      find.byKey(const ValueKey('layout-wall-5')),
      const Offset(0, 40),
      kind: PointerDeviceKind.mouse,
    );
    await tester.pumpAndSettle();

    expect(api.wallUpdateCalls, 1);
    expect(api.lastWallId, 5);
    expect(api.lastY, greaterThan(0));
    expect(api.lastVersion, 4);
    expect(api.layoutCalls, 1);
  });

  testWidgets('un error al mover una pared muestra el mensaje', (tester) async {
    final api = _FakeOperationApi(
      hallsResult: [_hall(7, 'Salón principal')],
      layouts: {7: _layout()},
      wallFailuresRemaining: 1,
      wallError: const OperationApiException('WALL_NOT_FOUND', statusCode: 404),
    );
    await _pumpTall(tester, api);
    await _selectHall(tester, 7);
    await tester.tap(find.byKey(const ValueKey('operation-bottom-move')));
    await tester.pumpAndSettle();

    await tester.drag(
      find.byKey(const ValueKey('layout-wall-5')),
      const Offset(0, 40),
      kind: PointerDeviceKind.mouse,
    );
    await tester.pumpAndSettle();

    expect(api.wallUpdateCalls, 1);
    expect(find.text('La pared ya no existe.'), findsOneWidget);
    expect(find.byKey(const ValueKey('operation-layout')), findsOneWidget);
  });

  testWidgets('edits the general order note from the panel', (tester) async {
    final api = _FakeOperationApi(
      hallsResult: [_hall(7, 'Salón principal')],
      layouts: {7: _layout()},
      openOrders: [_openOrder()],
    );
    await _pump(tester, api);
    await _selectHall(tester, 7);
    await _scrollToOrders(tester);

    await tester.enterText(
      find.byKey(const ValueKey('order-note')),
      '  Junto a la ventana  ',
    );
    await _tapKey(tester, 'order-note-save');

    expect(api.noteUpdateCalls, 1);
    expect(api.lastNote, 'Junto a la ventana');
    expect(
      tester
          .widget<TextField>(find.byKey(const ValueKey('order-note')))
          .controller!
          .text,
      'Junto a la ventana',
    );
  });

  testWidgets('adds a line with note and only the product ingredients', (
    tester,
  ) async {
    final api = _FakeOperationApi(
      hallsResult: [_hall(7, 'Salón principal')],
      layouts: {7: _layout()},
      openOrders: [_openOrder()],
      hallProducts: [
        _product(
          id: 5,
          name: 'Café',
          description: 'Café de origen',
          categoryName: 'Bebidas',
          ingredients: const [
            ProductIngredient(id: 2, name: 'Leche'),
            ProductIngredient(id: 3, name: 'Azúcar'),
          ],
        ),
      ],
    );
    await _pump(tester, api);
    await _selectHall(tester, 7);
    await _scrollToOrders(tester);

    await _tapKey(tester, 'order-add-100');
    expect(
      find.byKey(const ValueKey('orders-products-dialog')),
      findsOneWidget,
    );
    expect(find.text('Café de origen'), findsOneWidget);
    expect(find.text('Categoría: Bebidas'), findsOneWidget);

    await tester.enterText(
      find.byKey(const ValueKey('order-item-note-new')),
      'Sin sal',
    );
    await tester.enterText(find.byKey(const ValueKey('orders-quantity')), '2');
    await tester.tap(find.byKey(const ValueKey('order-ingredient-5-2')));
    await tester.pump();
    await _tapKey(tester, 'orders-add-submit');

    expect(api.addItemCalls, 1);
    expect(api.lastSpecifications, 'Sin sal');
    expect(api.lastRemovedIngredientIds, [2]);
    expect(api.lastParentItemId, isNull);
    expect(find.byKey(const ValueKey('orders-products-dialog')), findsNothing);
  });

  testWidgets('requires a parent for a special product', (tester) async {
    final api = _FakeOperationApi(
      hallsResult: [_hall(7, 'Salón principal')],
      layouts: {7: _layout()},
      openOrders: [_openOrder()],
      hallProducts: [
        _product(id: 5, name: 'Café'),
        _product(id: 6, name: 'Extra queso', categorySpecial: true),
      ],
    );
    await _pump(tester, api);
    await _selectHall(tester, 7);
    await _scrollToOrders(tester);

    await _tapKey(tester, 'order-add-100');
    await tester.tap(find.byKey(const ValueKey('orders-product-6')));
    await tester.pump();
    await _tapKey(tester, 'orders-add-submit');

    expect(
      find.text('Un producto especial debe colgar de una línea padre.'),
      findsOneWidget,
    );
    expect(api.addItemCalls, 0);
  });

  testWidgets('composer keeps a local draft, undoes and submits a batch', (
    tester,
  ) async {
    final api = _FakeOperationApi(
      hallsResult: [_hall(7, 'Salón principal')],
      layouts: {7: _layout()},
      openOrders: [_openOrder()],
      hallProducts: [_product(id: 5, name: 'Café')],
    );
    await _pump(tester, api);
    await _selectHall(tester, 7);
    await _scrollToOrders(tester);

    await _tapKey(tester, 'order-add-batch');
    expect(find.byKey(const ValueKey('order-composer')), findsOneWidget);
    await tester.enterText(
      find.byKey(const ValueKey('order-composer-note')),
      'Ventana',
    );

    await _tapKey(tester, 'order-composer-add-line');
    expect(find.byKey(const ValueKey('order-composer-line-0')), findsOneWidget);
    await _tapKey(tester, 'order-composer-add-line');
    expect(find.byKey(const ValueKey('order-composer-line-1')), findsOneWidget);

    await _tapKey(tester, 'order-composer-undo');
    expect(find.byKey(const ValueKey('order-composer-line-1')), findsNothing);
    expect(find.byKey(const ValueKey('order-composer-line-0')), findsOneWidget);

    await _tapKey(tester, 'order-composer-submit');
    expect(api.batchCalls, 1);
    expect(api.lastBatchDescription, 'Ventana');
    expect(api.lastBatchItems, hasLength(1));
    expect(api.lastBatchItems.single.productId, 5);
    expect(api.lastBatchItems.single.quantity, 1);
    expect(find.byKey(const ValueKey('order-composer')), findsNothing);
  });

  testWidgets('undoes one delivered unit and refreshes the snapshot', (
    tester,
  ) async {
    final api = _FakeOperationApi(
      hallsResult: [_hall(7, 'Salón principal')],
      layouts: {7: _layout()},
      openOrders: [_openOrder(delivered: 1)],
    );
    await _pump(tester, api);
    await _selectHall(tester, 7);
    await _scrollToOrders(tester);

    expect(find.text('1/2'), findsOneWidget);
    await _tapKey(tester, 'order-item-undo-delivery-1');

    expect(api.undoDeliveryCalls, 1);
    expect(api.lastUndoItemId, 1);
    expect(api.ordersCalls, greaterThan(1));
    expect(find.text('0/2'), findsOneWidget);
  });

  testWidgets('shows grouped invoice and indents child lines', (tester) async {
    final api = _FakeOperationApi(
      hallsResult: [_hall(7, 'Salón principal')],
      layouts: {7: _layout()},
      openOrders: [_orderWithLines(_parentChildOrder())],
    );
    await _pump(tester, api);
    await _selectHall(tester, 7);
    await _scrollToOrders(tester);

    expect(find.byKey(const ValueKey('order-parent-3')), findsOneWidget);
    expect(find.byKey(const ValueKey('invoice-group-0')), findsOneWidget);
    expect(find.byKey(const ValueKey('invoice-group-1')), findsOneWidget);
    expect(find.text('3 × Café · 10500'), findsOneWidget);
    expect(find.text('1 × Extra · 500 · hijo de #1'), findsOneWidget);
    expect(find.text('Total factura: 11000'), findsOneWidget);
  });

  testWidgets('history filters send UTC bounds, method and grouped sales', (
    tester,
  ) async {
    final closed = _orderWithLines(
      _parentChildOrder(),
      id: 90,
      status: OrderStatus.closed,
    );
    final api = _FakeOperationApi(
      hallsResult: [_hall(7, 'Salón principal')],
      layouts: {7: _layout()},
      historyOrders: [closed],
    );
    await _pump(tester, api);
    await _selectHall(tester, 7);
    await _scrollToOrders(tester);

    await _tapKey(tester, 'orders-history');
    await tester.enterText(
      find.byKey(const ValueKey('history-from')),
      '2026-11-26T08:00',
    );
    await tester.enterText(
      find.byKey(const ValueKey('history-to')),
      '2026-11-26T16:00',
    );
    await tester.enterText(
      find.byKey(const ValueKey('history-method')),
      'cash',
    );
    await _tapKey(tester, 'history-apply');

    expect(api.lastHistoryMethod, 'cash');
    expect(api.lastHistoryFrom, DateTime(2026, 11, 26, 8));
    expect(api.lastHistoryTo, DateTime(2026, 11, 26, 16));
    expect(
      find.byKey(const ValueKey('invoice-group-history-90-0')),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('history-total')), findsOneWidget);
    expect(find.text('Total historial: 11000'), findsOneWidget);
  });

  testWidgets('translates ITEM_HAS_CHILDREN and ITEM_NOT_DELIVERED', (
    tester,
  ) async {
    final api = _FakeOperationApi(
      hallsResult: [_hall(7, 'Salón principal')],
      layouts: {7: _layout()},
      openOrders: [_orderWithLines(_parentChildOrder())],
    );
    await _pump(tester, api);
    await _selectHall(tester, 7);
    await _scrollToOrders(tester);

    api.removeError = const OperationApiException(
      'ITEM_HAS_CHILDREN',
      statusCode: 409,
    );
    await _tapKey(tester, 'order-remove-100-1');
    await _tapKey(tester, 'orders-remove-submit');
    expect(
      find.text('Quita primero las líneas hijas de este producto especial.'),
      findsOneWidget,
    );

    api.undoError = const OperationApiException(
      'ITEM_NOT_DELIVERED',
      statusCode: 409,
    );
    await _tapKey(tester, 'orders-remove-cancel');
    await _tapKey(tester, 'order-item-undo-delivery-1');
    expect(
      find.text('La línea no tiene unidades entregadas que deshacer.'),
      findsOneWidget,
    );
  });

  group('canvas visual integrado', () {
    testWidgets('renderiza mesas con color por estado y libre', (tester) async {
      final api = _FakeOperationApi(
        hallsResult: [_hall(7, 'Salón principal')],
        layouts: {7: _layoutForCanvas()},
        openOrders: [
          _openOrderOn(11, OrderStatus.waiting),
          _openOrderOn(12, OrderStatus.eating),
        ],
      );
      await _pumpTall(tester, api);
      await _selectHall(tester, 7);

      expect(find.byKey(const ValueKey('hall-layout-canvas')), findsOneWidget);
      for (final id in [11, 12, 13]) {
        expect(find.byKey(ValueKey('layout-table-$id')), findsOneWidget);
      }
      expect(_tableColor(tester, 11), const Color(0xFFFFF1B8));
      expect(_tableColor(tester, 12), const Color(0xFFDDF1D9));
      expect(_tableColor(tester, 13), const Color(0xFFF7F6F4));
      expect(
        find.byKey(const ValueKey('operation-bottom-bar')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('operation-layout-edit-mode')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('operation-layout-tap-hint')),
        findsOneWidget,
      );
    });

    testWidgets('toca una mesa en modo normal y abre su pedido', (
      tester,
    ) async {
      final api = _FakeOperationApi(
        hallsResult: [_hall(7, 'Salón principal')],
        layouts: {7: _layoutForCanvas()},
      );
      await _pumpTall(tester, api);
      await _selectHall(tester, 7);

      await tester.tap(find.byKey(const ValueKey('layout-table-11')));
      await tester.pumpAndSettle();

      expect(api.tableOrderCalls, 1);
    });

    testWidgets('modo edición arrastra y redimensiona guardando al soltar', (
      tester,
    ) async {
      final api = _FakeOperationApi(
        hallsResult: [_hall(7, 'Salón principal')],
        layouts: {7: _layoutForCanvas()},
      );
      await _pumpTall(tester, api);
      await _selectHall(tester, 7);

      await tester.tap(
        find.byKey(const ValueKey('operation-layout-edit-mode')),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('operation-layout-autosave-hint')),
        findsOneWidget,
      );

      await tester.tap(find.byKey(const ValueKey('layout-table-11')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('layout-resize-11')), findsOneWidget);

      await tester.drag(
        find.byKey(const ValueKey('layout-resize-11')),
        const Offset(40, 20),
      );
      await tester.pumpAndSettle();

      expect(api.tableUpdateCalls, 1);
      expect(api.lastTableId, 11);
      expect(api.lastWidth, 120);
      expect(api.lastHeight, 80);
      expect(api.lastRotation, 0);
      expect(api.lastVersion, 4);

      await tester.drag(
        find.byKey(const ValueKey('layout-table-11')),
        const Offset(0, 40),
        kind: PointerDeviceKind.mouse,
      );
      await tester.pumpAndSettle();

      expect(api.tableUpdateCalls, 2);
      expect(api.lastTableId, 11);
      expect(api.lastY, greaterThan(30));
    });

    testWidgets('sin canManageStructure no ofrece crear, borrar ni agrupar', (
      tester,
    ) async {
      final api = _FakeOperationApi(
        hallsResult: [_hall(7, 'Salón principal')],
        layouts: {7: _layoutForCanvas()},
      );
      await _pumpTall(tester, api);
      await _selectHall(tester, 7);
      await tester.tap(
        find.byKey(const ValueKey('operation-layout-edit-mode')),
      );
      await tester.pumpAndSettle();

      for (final key in [
        'layout-add-table',
        'layout-add-wall',
        'layout-group',
        'layout-ungroup',
        'layout-delete',
        'layout-copy',
        'layout-paste',
      ]) {
        expect(find.byKey(ValueKey(key)), findsNothing, reason: key);
      }
      for (final key in [
        'layout-zoom-in',
        'layout-zoom-out',
        'layout-center',
        'layout-rotate-canvas',
      ]) {
        expect(find.byKey(ValueKey(key)), findsOneWidget, reason: key);
      }
    });

    testWidgets('un error de API revierte la mesa y muestra el mensaje', (
      tester,
    ) async {
      final api = _FakeOperationApi(
        hallsResult: [_hall(7, 'Salón principal')],
        layouts: {7: _layoutForCanvas()},
        tableFailuresRemaining: 1,
      );
      await _pumpTall(tester, api);
      await _selectHall(tester, 7);
      await tester.tap(
        find.byKey(const ValueKey('operation-layout-edit-mode')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('layout-table-11')));
      await tester.pumpAndSettle();

      final before = tester.getTopLeft(
        find.byKey(const ValueKey('layout-table-11')),
      );
      await tester.drag(
        find.byKey(const ValueKey('layout-table-11')),
        const Offset(40, 40),
        kind: PointerDeviceKind.mouse,
      );
      await tester.pumpAndSettle();

      expect(api.tableUpdateCalls, 1);
      expect(
        find.text('El servicio no está disponible. Inténtalo de nuevo.'),
        findsOneWidget,
      );
      final after = tester.getTopLeft(
        find.byKey(const ValueKey('layout-table-11')),
      );
      expect(after.dx, moreOrLessEquals(before.dx, epsilon: 0.5));
      expect(after.dy, moreOrLessEquals(before.dy, epsilon: 0.5));
    });
  });

  group('barra inferior de modos', () {
    testWidgets('solo aparece con layout y arranca en Pedido', (tester) async {
      final api = _FakeOperationApi(
        hallsResult: [_hall(7, 'Salón principal')],
        layouts: {7: _layoutForCanvas()},
      );
      await _pumpTall(tester, api);

      expect(find.byKey(const ValueKey('operation-bottom-bar')), findsNothing);

      await _selectHall(tester, 7);

      expect(
        find.byKey(const ValueKey('operation-bottom-bar')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('operation-bottom-order')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('operation-bottom-move')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('operation-bottom-bill')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('operation-layout-tap-hint')),
        findsOneWidget,
      );

      await tester.tap(find.byKey(const ValueKey('layout-table-11')));
      await tester.pumpAndSettle();
      expect(api.tableOrderCalls, 1);
    });

    testWidgets('Mover mesas permite geometría y no abre el pedido', (
      tester,
    ) async {
      final api = _FakeOperationApi(
        hallsResult: [_hall(7, 'Salón principal')],
        layouts: {7: _layoutForCanvas()},
      );
      await _pumpTall(tester, api);
      await _selectHall(tester, 7);

      await tester.tap(find.byKey(const ValueKey('operation-bottom-move')));
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('operation-layout-autosave-hint')),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const ValueKey('layout-table-11')));
      await tester.pumpAndSettle();

      expect(api.tableOrderCalls, 0);
      expect(find.byKey(const ValueKey('layout-resize-11')), findsOneWidget);
      expect(find.byKey(const ValueKey('layout-rotate-11')), findsOneWidget);
    });

    testWidgets('Cobrar abre el pago del pedido abierto de la mesa', (
      tester,
    ) async {
      final api = _FakeOperationApi(
        hallsResult: [_hall(7, 'Salón principal')],
        layouts: {7: _layoutForCanvas()},
        openOrders: [_openOrder()],
      );
      await _pumpTall(tester, api);
      await _selectHall(tester, 7);

      await tester.tap(find.byKey(const ValueKey('operation-bottom-bill')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('operation-layout-bill-hint')),
        findsOneWidget,
      );

      await tester.tap(find.byKey(const ValueKey('layout-table-11')));
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('orders-pay-dialog')), findsOneWidget);
      expect(api.tableOrderCalls, 0);
    });

    testWidgets('Cobrar avisa cuando la mesa no tiene pedido abierto', (
      tester,
    ) async {
      final api = _FakeOperationApi(
        hallsResult: [_hall(7, 'Salón principal')],
        layouts: {7: _layoutForCanvas()},
      );
      await _pumpTall(tester, api);
      await _selectHall(tester, 7);
      await tester.tap(find.byKey(const ValueKey('operation-bottom-bill')));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('layout-table-11')));
      await tester.pumpAndSettle();

      expect(find.text('La mesa M1 no tiene pedido abierto.'), findsOneWidget);
      expect(find.byKey(const ValueKey('orders-pay-dialog')), findsNothing);
      expect(api.tableOrderCalls, 0);
    });

    testWidgets('al cambiar de salón vuelve a Pedido', (tester) async {
      final api = _FakeOperationApi(
        hallsResult: [_hall(7, 'Salón principal'), _hall(8, 'Terraza')],
        layouts: {7: _layoutForCanvas(), 8: _layoutForCanvas(hallId: 8)},
      );
      await _pumpTall(tester, api);
      await _selectHall(tester, 7);
      await tester.tap(find.byKey(const ValueKey('operation-bottom-move')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('operation-layout-autosave-hint')),
        findsOneWidget,
      );

      await _selectHall(tester, 8);

      expect(
        find.byKey(const ValueKey('operation-layout-tap-hint')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('operation-layout-autosave-hint')),
        findsNothing,
      );
      await tester.tap(find.byKey(const ValueKey('layout-table-11')));
      await tester.pumpAndSettle();
      expect(api.tableOrderCalls, 1);
    });
  });

  group('acciones flotantes del canvas', () {
    testWidgets('Historial abre el diálogo de pedidos cerrados', (
      tester,
    ) async {
      final api = _FakeOperationApi(
        hallsResult: [_hall(7, 'Salón principal')],
        layouts: {7: _layoutForCanvas()},
      );
      await _pumpTall(tester, api);
      await _selectHall(tester, 7);

      await tester.tap(find.byKey(const ValueKey('canvas-history')));
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('orders-history-dialog')),
        findsOneWidget,
      );
      expect(api.historyCalls, greaterThanOrEqualTo(1));
      await _tapKey(tester, 'orders-history-close');
    });

    testWidgets('Filtrar abre el historial con Desde enfocado', (tester) async {
      final api = _FakeOperationApi(
        hallsResult: [_hall(7, 'Salón principal')],
        layouts: {7: _layoutForCanvas()},
      );
      await _pumpTall(tester, api);
      await _selectHall(tester, 7);

      await tester.tap(find.byKey(const ValueKey('canvas-history-filter')));
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('orders-history-dialog')),
        findsOneWidget,
      );
      final from = tester.widget<TextField>(
        find.byKey(const ValueKey('history-from')),
      );
      expect(from.autofocus, isTrue);
      await _tapKey(tester, 'orders-history-close');
    });

    testWidgets(
      'Pedido sin mesa abre el alta de pedido externo y muestra badge',
      (tester) async {
        final api = _FakeOperationApi(
          hallsResult: [_hall(7, 'Salón principal')],
          layouts: {7: _layoutForCanvas()},
          openOrders: [_externalOrder(500)],
        );
        await _pumpTall(tester, api);
        await _selectHall(tester, 7);

        final badge = tester.widget<Badge>(
          find.byKey(const ValueKey('canvas-external-order-badge')),
        );
        expect(badge.isLabelVisible, isTrue);

        await tester.tap(find.byKey(const ValueKey('canvas-external-order')));
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('orders-external-dialog')),
          findsOneWidget,
        );
        expect(api.externalOrderCalls, 0);
      },
    );
  });
}

Future<void> _pumpTall(WidgetTester tester, _FakeOperationApi api) async {
  tester.view.physicalSize = const Size(1100, 1800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await _pump(tester, api);
}

Color? _tableColor(WidgetTester tester, int id) {
  final container = tester.widget<AnimatedContainer>(
    find.descendant(
      of: find.byKey(ValueKey('layout-table-$id')),
      matching: find.byType(AnimatedContainer),
    ),
  );
  return (container.decoration as BoxDecoration).color;
}

Future<void> _selectHall(WidgetTester tester, int id) async {
  final finder = find.byKey(ValueKey('operation-hall-$id'));
  await tester.scrollUntilVisible(
    finder,
    -300,
    scrollable: find.byType(Scrollable).first,
  );
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

Future<void> _scrollToOrders(WidgetTester tester) async {
  await tester.scrollUntilVisible(
    find.byKey(const ValueKey('operation-orders')),
    300,
    scrollable: find.byType(Scrollable).first,
  );
  await tester.pumpAndSettle();
}

Future<void> _tapKey(WidgetTester tester, String key) async {
  final finder = find.byKey(ValueKey(key));
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}
