part of 'operation_api.dart';

/// Estado del pedido tal como lo publica operación.
enum OperationOrderStatus { waiting, eating, closed }

/// Línea de pedido con su cantidad pedida y entregada.
///
/// `removedIngredientIds` solo contiene ingredientes que el producto traía.
/// Una línea especial (`categorySpecial`) cuelga de otra línea no especial del
/// mismo pedido mediante `parentOrderItemId`.
class OrderItem {
  const OrderItem({
    required this.id,
    required this.productId,
    required this.name,
    required this.unitValue,
    required this.quantity,
    required this.deliveredQuantity,
    this.specifications,
    this.parentOrderItemId,
    this.removedIngredientIds = const [],
    this.categoryName = '',
    this.categorySpecial = false,
  });

  factory OrderItem.fromJson(Map<String, dynamic> json) {
    final id = _positiveIntField(json, 'id');
    final productId = _positiveIntField(json, 'productId');
    final name = _nonEmptyStringField(json, 'name');
    final unitValue = _intField(json, 'unitValue');
    final quantity = _intField(json, 'quantity');
    final deliveredQuantity = _intField(json, 'deliveredQuantity');
    // El límite 1..99 pertenece al comando; una línea puede acumular más.
    if (unitValue < 0 ||
        quantity < 1 ||
        deliveredQuantity < 0 ||
        deliveredQuantity > quantity) {
      throw _invalidResponse();
    }
    final parent = _optionalPositiveInt(json['parentOrderItemId']);
    if (parent == id) throw _invalidResponse();
    return OrderItem(
      id: id,
      productId: productId,
      name: name,
      unitValue: unitValue,
      quantity: quantity,
      deliveredQuantity: deliveredQuantity,
      specifications: _optionalNote(json['specifications']),
      parentOrderItemId: parent,
      removedIngredientIds: _positiveIdList(json['removedIngredientIds']),
      categoryName: _compatibleString(json['categoryName']),
      categorySpecial: _compatibleBool(json['categorySpecial']),
    );
  }

  final int id;
  final int productId;
  final String name;
  final int unitValue;
  final int quantity;
  final int deliveredQuantity;
  final String? specifications;
  final int? parentOrderItemId;
  final List<int> removedIngredientIds;
  final String categoryName;
  final bool categorySpecial;

  int get pendingQuantity => quantity - deliveredQuantity;
}

/// Entrada del alta por lote. `parentIndex` apunta a una entrada anterior.
class OrderItemBatchEntry {
  const OrderItemBatchEntry({
    required this.productId,
    required this.quantity,
    this.specifications,
    this.removedIngredientIds = const [],
    this.parentIndex,
  });

  final int productId;
  final int quantity;
  final String? specifications;
  final List<int> removedIngredientIds;
  final int? parentIndex;
}

/// Verifica que la jerarquía padre/hijo sea coherente y sin ciclos.
void _validateItemHierarchy(List<OrderItem> items) {
  final byId = {for (final item in items) item.id: item};
  if (byId.length != items.length) throw _invalidResponse();
  for (final item in items) {
    final parentId = item.parentOrderItemId;
    if (item.categorySpecial && parentId == null) throw _invalidResponse();
    if (parentId == null) continue;
    final parent = byId[parentId];
    if (parent == null || parent.id == item.id || parent.categorySpecial) {
      throw _invalidResponse();
    }
    final seen = <int>{item.id};
    var current = parent;
    while (true) {
      if (!seen.add(current.id)) throw _invalidResponse();
      final next = current.parentOrderItemId;
      if (next == null) break;
      final ancestor = byId[next];
      if (ancestor == null) throw _invalidResponse();
      current = ancestor;
    }
  }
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
    this.description,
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
    _validateItemHierarchy(items);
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
      description: _optionalNote(json['description']),
    );
  }

  final int id;
  final int hallId;
  final int? tableId;
  final bool external;
  final String? customerName;
  final String? description;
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

/// Ingrediente del catálogo que el producto permite retirar.
class ProductIngredient {
  const ProductIngredient({required this.id, required this.name});

  factory ProductIngredient.fromJson(Map<String, dynamic> json) =>
      ProductIngredient(
        id: _positiveIntField(json, 'id'),
        name: _nonEmptyStringField(json, 'name'),
      );

  final int id;
  final String name;
}

/// Producto activo proyectado desde catálogo para un salón.
class HallProduct {
  const HallProduct({
    required this.id,
    required this.name,
    required this.value,
    this.description,
    this.categoryName = '',
    this.categorySpecial = false,
    this.ingredients = const [],
  });

  factory HallProduct.fromJson(Map<String, dynamic> json) {
    final id = _positiveIntField(json, 'id');
    final name = _nonEmptyStringField(json, 'name');
    final value = _intField(json, 'value');
    if (value < 0) throw _invalidResponse();
    return HallProduct(
      id: id,
      name: name,
      value: value,
      description: _optionalNote(json['description'], maxLength: 500),
      categoryName: _compatibleString(json['categoryName']),
      categorySpecial: _compatibleBool(json['categorySpecial']),
      ingredients: _productIngredients(json['ingredients']),
    );
  }

  final int id;
  final String name;
  final int value;
  final String? description;
  final String categoryName;
  final bool categorySpecial;
  final List<ProductIngredient> ingredients;
}

List<ProductIngredient> _productIngredients(Object? value) {
  if (value == null) return const [];
  if (value is! List) throw _invalidResponse();
  final ids = <int>{};
  final result = <ProductIngredient>[];
  for (final entry in value) {
    final ingredient = ProductIngredient.fromJson(_object(entry));
    if (!ids.add(ingredient.id)) throw _invalidResponse();
    result.add(ingredient);
  }
  return List.unmodifiable(result);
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

/// Nota opcional de pedido o línea: máximo 1000 caracteres, recortada.
///
/// Un valor ausente o nulo es válido por compatibilidad; una nota en blanco se
/// normaliza a nulo.
String? _optionalNote(Object? value, {int maxLength = 1000}) {
  if (value == null) return null;
  if (value is! String || value.length > maxLength) throw _invalidResponse();
  final text = value.trim();
  if (text.isEmpty) return null;
  return text;
}

/// Id opcional estrictamente positivo; ausente o nulo es válido.
int? _optionalPositiveInt(Object? value) {
  if (value == null) return null;
  if (value is! int || value <= 0) throw _invalidResponse();
  return value;
}

/// Lista de ids positivos sin duplicados; ausente o nula se interpreta vacía.
List<int> _positiveIdList(Object? value) {
  if (value == null) return const [];
  if (value is! List) throw _invalidResponse();
  final ids = <int>{};
  for (final entry in value) {
    if (entry is! int || entry <= 0) throw _invalidResponse();
    if (!ids.add(entry)) throw _invalidResponse();
  }
  return List.unmodifiable(ids);
}

/// Campo de texto añadido en P13: los snapshots anteriores lo omiten.
String _compatibleString(Object? value) {
  if (value == null) return '';
  if (value is! String) throw _invalidResponse();
  return value;
}

/// Campo booleano añadido en P13: los snapshots anteriores lo omiten.
bool _compatibleBool(Object? value) {
  if (value == null) return false;
  if (value is! bool) throw _invalidResponse();
  return value;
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
