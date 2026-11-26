part of 'operation_api.dart';

/// Estado del pedido tal como lo publica operación.
enum OperationOrderStatus { waiting, eating, closed }

/// Línea de pedido con su cantidad pedida y entregada.
class OrderItem {
  const OrderItem({
    required this.id,
    required this.productId,
    required this.name,
    required this.unitValue,
    required this.quantity,
    required this.deliveredQuantity,
  });

  factory OrderItem.fromJson(Map<String, dynamic> json) {
    final id = _positiveIntField(json, 'id');
    final productId = _positiveIntField(json, 'productId');
    final name = _nonEmptyStringField(json, 'name');
    final unitValue = _intField(json, 'unitValue');
    final quantity = _intField(json, 'quantity');
    final deliveredQuantity = _intField(json, 'deliveredQuantity');
    if (unitValue < 0 ||
        quantity < 1 ||
        quantity > 99 ||
        deliveredQuantity < 0 ||
        deliveredQuantity > quantity) {
      throw _invalidResponse();
    }
    return OrderItem(
      id: id,
      productId: productId,
      name: name,
      unitValue: unitValue,
      quantity: quantity,
      deliveredQuantity: deliveredQuantity,
    );
  }

  final int id;
  final int productId;
  final String name;
  final int unitValue;
  final int quantity;
  final int deliveredQuantity;

  int get pendingQuantity => quantity - deliveredQuantity;
}

/// Pago registrado sobre un pedido.
class OrderPayment {
  const OrderPayment({
    required this.id,
    required this.method,
    required this.amount,
    required this.createdBy,
    required this.createdAt,
  });

  factory OrderPayment.fromJson(Map<String, dynamic> json) {
    final id = _positiveIntField(json, 'id');
    final method = _nonEmptyStringField(json, 'method');
    if (method.length > 40) throw _invalidResponse();
    final amount = _intField(json, 'amount');
    final createdBy = _positiveIntField(json, 'createdBy');
    final createdAt = _dateField(json, 'createdAt');
    if (amount <= 0) throw _invalidResponse();
    return OrderPayment(
      id: id,
      method: method,
      amount: amount,
      createdBy: createdBy,
      createdAt: createdAt,
    );
  }

  final int id;
  final String method;
  final int amount;
  final int createdBy;
  final DateTime createdAt;
}

/// Pedido abierto o recién cerrado del salón.
class OperationOrder {
  const OperationOrder({
    required this.id,
    required this.hallId,
    required this.tableId,
    required this.external,
    required this.customerName,
    required this.status,
    required this.openedBy,
    required this.openedAt,
    required this.closedAt,
    required this.items,
    required this.total,
    required this.payments,
    required this.totalPaid,
    required this.remaining,
  });

  factory OperationOrder.fromJson(Map<String, dynamic> json) {
    final id = _positiveIntField(json, 'id');
    final hallId = _positiveIntField(json, 'hallId');
    final external = _boolField(json, 'external');
    final tableIdValue = json['tableId'];
    final tableId = tableIdValue == null
        ? null
        : (tableIdValue is int && tableIdValue > 0
              ? tableIdValue
              : throw _invalidResponse());
    if (external != (tableId == null)) throw _invalidResponse();
    final customerName = _optionalName(json['customerName'], maxLength: 80);
    final status = _statusField(json['status']);
    final openedBy = _positiveIntField(json, 'openedBy');
    final openedAt = _dateField(json, 'openedAt');
    final closedAt = _optionalDate(json['closedAt']);
    if ((status == OperationOrderStatus.closed) != (closedAt != null)) {
      throw _invalidResponse();
    }
    final items = List<OrderItem>.unmodifiable(
      _listField(
        json,
        'items',
      ).map((value) => OrderItem.fromJson(_object(value))),
    );
    final ids = <int>{};
    for (final item in items) {
      if (!ids.add(item.id)) throw _invalidResponse();
    }
    final total = _intField(json, 'total');
    final expectedTotal = items.fold<int>(
      0,
      (sum, item) => sum + item.unitValue * item.quantity,
    );
    if (total < 0 || total != expectedTotal) throw _invalidResponse();
    final payments = List<OrderPayment>.unmodifiable(
      _listField(
        json,
        'payments',
      ).map((value) => OrderPayment.fromJson(_object(value))),
    );
    final paymentIds = <int>{};
    var paid = 0;
    for (final payment in payments) {
      if (!paymentIds.add(payment.id)) throw _invalidResponse();
      paid += payment.amount;
    }
    final totalPaid = _intField(json, 'totalPaid');
    final remaining = _intField(json, 'remaining');
    if (totalPaid < 0 ||
        totalPaid != paid ||
        remaining < 0 ||
        remaining != total - totalPaid ||
        (status == OperationOrderStatus.closed && remaining != 0)) {
      throw _invalidResponse();
    }
    return OperationOrder(
      id: id,
      hallId: hallId,
      tableId: tableId,
      external: external,
      customerName: customerName,
      status: status,
      openedBy: openedBy,
      openedAt: openedAt,
      closedAt: closedAt,
      items: items,
      total: total,
      payments: payments,
      totalPaid: totalPaid,
      remaining: remaining,
    );
  }

  final int id;
  final int hallId;
  final int? tableId;
  final bool external;
  final String? customerName;
  final OperationOrderStatus status;
  final int openedBy;
  final DateTime openedAt;
  final DateTime? closedAt;
  final List<OrderItem> items;
  final int total;
  final List<OrderPayment> payments;
  final int totalPaid;
  final int remaining;

  bool get isClosed => status == OperationOrderStatus.closed;
  bool get isWaiting => status == OperationOrderStatus.waiting;
  bool get isPaid => remaining == 0;
}

/// Snapshot versionado de pedidos abiertos de un salón.
class OrderSnapshot {
  const OrderSnapshot({
    required this.hallId,
    required this.ordersVersion,
    required this.orders,
  });

  factory OrderSnapshot.fromJson(Map<String, dynamic> json) {
    final hallId = _positiveIntField(json, 'hallId');
    final ordersVersion = _positiveVersion(json, 'ordersVersion');
    final orders = List<OperationOrder>.unmodifiable(
      _listField(
        json,
        'orders',
      ).map((value) => OperationOrder.fromJson(_object(value))),
    );
    final ids = <int>{};
    for (final order in orders) {
      if (order.hallId != hallId || order.isClosed || !ids.add(order.id)) {
        throw _invalidResponse();
      }
    }
    return OrderSnapshot(
      hallId: hallId,
      ordersVersion: ordersVersion,
      orders: orders,
    );
  }

  final int hallId;
  final int ordersVersion;
  final List<OperationOrder> orders;
}

/// Conteo por estado de los pedidos de un salón.
class OrderHistorySummary {
  const OrderHistorySummary({
    required this.hallId,
    required this.waiting,
    required this.eating,
    required this.closed,
  });

  factory OrderHistorySummary.fromJson(Map<String, dynamic> json) =>
      OrderHistorySummary(
        hallId: _positiveIntField(json, 'hallId'),
        waiting: _nonNegativeIntField(json, 'waiting'),
        eating: _nonNegativeIntField(json, 'eating'),
        closed: _nonNegativeIntField(json, 'closed'),
      );

  final int hallId;
  final int waiting;
  final int eating;
  final int closed;
}

/// Historial de pedidos de un salón, ordenado por el servidor.
///
/// El contrato permite filtrar por estado; con `all` puede contener pedidos
/// abiertos. `orderHistory` conserva la lectura histórica de solo cerrados.
class OrderHistory {
  const OrderHistory({required this.hallId, required this.orders});

  factory OrderHistory.fromJson(Map<String, dynamic> json) {
    final hallId = _positiveIntField(json, 'hallId');
    final orders = List<OperationOrder>.unmodifiable(
      _listField(
        json,
        'orders',
      ).map((value) => OperationOrder.fromJson(_object(value))),
    );
    final ids = <int>{};
    for (final order in orders) {
      if (order.hallId != hallId || !ids.add(order.id)) {
        throw _invalidResponse();
      }
    }
    return OrderHistory(hallId: hallId, orders: orders);
  }

  final int hallId;
  final List<OperationOrder> orders;
}

/// Producto activo proyectado desde catálogo para un salón.
class HallProduct {
  const HallProduct({
    required this.id,
    required this.name,
    required this.value,
  });

  factory HallProduct.fromJson(Map<String, dynamic> json) {
    final id = _positiveIntField(json, 'id');
    final name = _nonEmptyStringField(json, 'name');
    final value = _intField(json, 'value');
    if (value < 0) throw _invalidResponse();
    return HallProduct(id: id, name: name, value: value);
  }

  final int id;
  final String name;
  final int value;
}

/// Snapshot de catálogo disponible en un salón.
class HallProductSnapshot {
  const HallProductSnapshot({required this.hallId, required this.products});

  factory HallProductSnapshot.fromJson(Map<String, dynamic> json) {
    final hallId = _positiveIntField(json, 'hallId');
    final products = List<HallProduct>.unmodifiable(
      _listField(
        json,
        'products',
      ).map((value) => HallProduct.fromJson(_object(value))),
    );
    final ids = <int>{};
    for (final product in products) {
      if (!ids.add(product.id)) throw _invalidResponse();
    }
    return HallProductSnapshot(hallId: hallId, products: products);
  }

  final int hallId;
  final List<HallProduct> products;
}

int _positiveIntField(Map<String, dynamic> json, String key) {
  final value = _intField(json, key);
  if (value <= 0) throw _invalidResponse();
  return value;
}

int _nonNegativeIntField(Map<String, dynamic> json, String key) {
  final value = _intField(json, key);
  if (value < 0) throw _invalidResponse();
  return value;
}

String _nonEmptyStringField(Map<String, dynamic> json, String key) {
  final value = _stringField(json, key);
  if (value.trim().isEmpty) throw _invalidResponse();
  return value;
}

String? _optionalName(Object? value, {required int maxLength}) {
  if (value == null) return null;
  if (value is! String || value.trim().isEmpty || value.length > maxLength) {
    throw _invalidResponse();
  }
  return value;
}

DateTime _dateField(Map<String, dynamic> json, String key) {
  final value = json[key];
  final parsed = value is String ? DateTime.tryParse(value) : null;
  if (parsed == null) throw _invalidResponse();
  return parsed;
}

DateTime? _optionalDate(Object? value) {
  if (value == null) return null;
  final parsed = value is String ? DateTime.tryParse(value) : null;
  if (parsed == null) throw _invalidResponse();
  return parsed;
}

OperationOrderStatus _statusField(Object? value) => switch (value) {
  'waiting' => OperationOrderStatus.waiting,
  'eating' => OperationOrderStatus.eating,
  'closed' => OperationOrderStatus.closed,
  _ => throw _invalidResponse(),
};
