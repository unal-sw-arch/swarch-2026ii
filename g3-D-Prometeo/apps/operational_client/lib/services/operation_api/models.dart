part of 'operation_api.dart';

class HallSummary {
  const HallSummary({
    required this.id,
    required this.name,
    required this.hidden,
  });

  factory HallSummary.fromJson(Map<String, dynamic> json) => HallSummary(
    id: _intField(json, 'id'),
    name: _stringField(json, 'name'),
    hidden: _boolField(json, 'hidden'),
  );

  final int id;
  final String name;
  final bool hidden;
}

class HallLayout {
  const HallLayout({
    required this.hall,
    required this.tables,
    required this.walls,
    required this.groups,
    required this.layoutVersion,
    required this.permissionsVersion,
  });

  factory HallLayout.fromJson(Map<String, dynamic> json) => HallLayout(
    layoutVersion: _positiveField(json, 'layoutVersion'),
    permissionsVersion: _positiveField(json, 'permissionsVersion'),
    hall: HallSummary.fromJson(_object(json['hall'])),
    tables: List.unmodifiable(
      _listField(
        json,
        'tables',
      ).map((value) => HallTable.fromJson(_object(value))),
    ),
    walls: List.unmodifiable(
      _listField(
        json,
        'walls',
      ).map((value) => HallWall.fromJson(_object(value))),
    ),
    groups: List.unmodifiable(
      _listField(
        json,
        'groups',
      ).map((value) => HallGroup.fromJson(_object(value))),
    ),
  );

  final HallSummary hall;
  final List<HallTable> tables;
  final List<HallWall> walls;
  final List<HallGroup> groups;
  final int layoutVersion;
  final int permissionsVersion;

  HallLayout withVersions(int layoutVersion, int permissionsVersion) =>
      HallLayout(
        hall: hall,
        tables: tables,
        walls: walls,
        groups: groups,
        layoutVersion: layoutVersion,
        permissionsVersion: permissionsVersion,
      );

  /// Reemplaza una mesa por id y conserva el resto del layout.
  HallLayout withTable(HallTable table) => HallLayout(
    layoutVersion: layoutVersion,
    permissionsVersion: permissionsVersion,
    hall: hall,
    tables: List.unmodifiable(
      tables.map((value) => value.id == table.id ? table : value),
    ),
    walls: walls,
    groups: groups,
  );

  /// Reemplaza una pared por id y conserva el resto del layout.
  HallLayout withWall(HallWall wall) => HallLayout(
    layoutVersion: layoutVersion,
    permissionsVersion: permissionsVersion,
    hall: hall,
    tables: tables,
    walls: List.unmodifiable(
      walls.map((value) => value.id == wall.id ? wall : value),
    ),
    groups: groups,
  );
}

class HallVersions {
  const HallVersions({
    required this.hallId,
    required this.layoutVersion,
    required this.permissionsVersion,
    required this.ordersVersion,
  });

  factory HallVersions.fromJson(Map<String, dynamic> json) => HallVersions(
    hallId: _positiveField(json, 'hallId'),
    layoutVersion: _positiveField(json, 'layoutVersion'),
    permissionsVersion: _positiveField(json, 'permissionsVersion'),
    ordersVersion: _positiveField(json, 'ordersVersion'),
  );

  final int hallId;
  final int layoutVersion;
  final int permissionsVersion;
  final int ordersVersion;
}

int _positiveField(Map<String, dynamic> json, String key) {
  final value = _intField(json, key);
  if (value <= 0) throw _invalidResponse();
  return value;
}

class HallTable {
  const HallTable({
    required this.id,
    required this.identifier,
    required this.x,
    required this.y,
    required this.width,
    required this.height,
    required this.rotation,
  });

  factory HallTable.fromJson(Map<String, dynamic> json) => HallTable(
    id: _intField(json, 'id'),
    identifier: _stringField(json, 'identifier'),
    x: _doubleField(json, 'x'),
    y: _doubleField(json, 'y'),
    width: _doubleField(json, 'width'),
    height: _doubleField(json, 'height'),
    rotation: _doubleField(json, 'rotation'),
  );

  final int id;
  final String identifier;
  final double x;
  final double y;
  final double width;
  final double height;
  final double rotation;
}

class HallWall {
  const HallWall({
    required this.id,
    required this.x,
    required this.y,
    required this.width,
    required this.height,
    required this.rotation,
  });

  factory HallWall.fromJson(Map<String, dynamic> json) => HallWall(
    id: _intField(json, 'id'),
    x: _doubleField(json, 'x'),
    y: _doubleField(json, 'y'),
    width: _doubleField(json, 'width'),
    height: _doubleField(json, 'height'),
    rotation: _doubleField(json, 'rotation'),
  );

  final int id;
  final double x;
  final double y;
  final double width;
  final double height;
  final double rotation;
}

/// Resultado 200 de un PATCH parcial de geometría de mesa.
class TableGeometryUpdate {
  const TableGeometryUpdate({required this.table, required this.layoutVersion});

  factory TableGeometryUpdate.fromJson(Map<String, dynamic> json) =>
      TableGeometryUpdate(
        table: HallTable.fromJson(_object(json['table'])),
        layoutVersion: _intField(json, 'layoutVersion'),
      );

  final HallTable table;
  final int layoutVersion;
}

/// Resultado 200 de un PATCH parcial de geometría de pared.
class WallGeometryUpdate {
  const WallGeometryUpdate({required this.wall, required this.layoutVersion});

  factory WallGeometryUpdate.fromJson(Map<String, dynamic> json) =>
      WallGeometryUpdate(
        wall: HallWall.fromJson(_object(json['wall'])),
        layoutVersion: _intField(json, 'layoutVersion'),
      );

  final HallWall wall;
  final int layoutVersion;
}

class HallGroup {
  const HallGroup({
    required this.id,
    required this.visibleIdentifier,
    required this.tableIds,
  });

  factory HallGroup.fromJson(Map<String, dynamic> json) => HallGroup(
    id: _intField(json, 'id'),
    visibleIdentifier: _stringField(json, 'visibleIdentifier'),
    tableIds: List.unmodifiable(
      _listField(json, 'tableIds').map((value) {
        if (value is! int) throw _invalidResponse();
        return value;
      }),
    ),
  );

  final int id;
  final String visibleIdentifier;
  final List<int> tableIds;
}

/// Estado de un pedido según el contrato de pedidos v1.
enum OrderStatus {
  waiting('waiting'),
  eating('eating'),
  closed('closed');

  const OrderStatus(this.wire);

  final String wire;

  static OrderStatus parse(Object? value) {
    for (final status in values) {
      if (status.wire == value) return status;
    }
    throw _invalidResponse();
  }
}

/// Snapshot de pedidos abiertos de un salón con su versión independiente.
class OrderSnapshot {
  const OrderSnapshot({
    required this.hallId,
    required this.ordersVersion,
    required this.orders,
  });

  factory OrderSnapshot.fromJson(Map<String, dynamic> json) => OrderSnapshot(
    hallId: _positiveField(json, 'hallId'),
    ordersVersion: _positiveField(json, 'ordersVersion'),
    orders: List.unmodifiable(
      _listField(
        json,
        'orders',
      ).map((value) => OperationOrder.fromJson(_object(value))),
    ),
  );

  final int hallId;
  final int ordersVersion;
  final List<OperationOrder> orders;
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
    final method = _stringField(json, 'method');
    if (method.trim().isEmpty || method.length > 40) throw _invalidResponse();
    final amount = _intField(json, 'amount');
    if (amount <= 0) throw _invalidResponse();
    return OrderPayment(
      id: _positiveField(json, 'id'),
      method: method,
      amount: amount,
      createdBy: _positiveField(json, 'createdBy'),
      createdAt: _dateTimeField(json, 'createdAt'),
    );
  }

  final int id;
  final String method;
  final int amount;
  final int createdBy;
  final DateTime createdAt;
}

/// Pedido completo tal como lo devuelven el snapshot, los comandos y el evento.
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
    final id = _positiveField(json, 'id');
    final hallId = _positiveField(json, 'hallId');
    final external = _boolField(json, 'external');
    final tableId = _nullablePositiveField(json, 'tableId');
    if (external ? tableId != null : tableId == null) {
      throw _invalidResponse();
    }
    final customerName = _nullableStringField(json, 'customerName');
    if (customerName != null &&
        (customerName.isEmpty || customerName.length > 80)) {
      throw _invalidResponse();
    }
    final items = List<OrderItem>.unmodifiable(
      _listField(
        json,
        'items',
      ).map((value) => OrderItem.fromJson(_object(value))),
    );
    final total = _nonNegativeField(json, 'total');
    final computed = items.fold<int>(
      0,
      (sum, item) => sum + item.unitValue * item.quantity,
    );
    if (total != computed) throw _invalidResponse();
    final status = OrderStatus.parse(json['status']);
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
    final totalPaid = _nonNegativeField(json, 'totalPaid');
    final remaining = _nonNegativeField(json, 'remaining');
    if (totalPaid != paid ||
        remaining != total - totalPaid ||
        (status == OrderStatus.closed && remaining != 0)) {
      throw _invalidResponse();
    }
    return OperationOrder(
      id: id,
      hallId: hallId,
      tableId: tableId,
      external: external,
      customerName: customerName,
      status: status,
      openedBy: _positiveField(json, 'openedBy'),
      openedAt: _dateTimeField(json, 'openedAt'),
      closedAt: _nullableDateTimeField(json, 'closedAt'),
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
  final OrderStatus status;
  final int openedBy;
  final DateTime openedAt;
  final DateTime? closedAt;
  final List<OrderItem> items;
  final int total;
  final List<OrderPayment> payments;
  final int totalPaid;
  final int remaining;

  int get deliveredQuantity =>
      items.fold(0, (sum, item) => sum + item.deliveredQuantity);

  int get pendingQuantity => items.fold(
    0,
    (sum, item) => sum + (item.quantity - item.deliveredQuantity),
  );
}

/// Pedidos cerrados recientes de un salón, ordenados por el servidor.
class OrderHistory {
  const OrderHistory({required this.hallId, required this.orders});

  factory OrderHistory.fromJson(Map<String, dynamic> json) {
    final hallId = _positiveField(json, 'hallId');
    final orders = List<OperationOrder>.unmodifiable(
      _listField(
        json,
        'orders',
      ).map((value) => OperationOrder.fromJson(_object(value))),
    );
    final ids = <int>{};
    for (final order in orders) {
      if (order.hallId != hallId ||
          order.status != OrderStatus.closed ||
          order.closedAt == null ||
          !ids.add(order.id)) {
        throw _invalidResponse();
      }
    }
    return OrderHistory(hallId: hallId, orders: orders);
  }

  final int hallId;
  final List<OperationOrder> orders;
}

/// Línea de pedido con la copia de nombre y valor del catálogo.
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
    final quantity = _intField(json, 'quantity');
    final delivered = _nonNegativeField(json, 'deliveredQuantity');
    // El límite 1..99 pertenece al comando; una línea acumulada puede superarlo.
    if (quantity < 1 || delivered > quantity) {
      throw _invalidResponse();
    }
    return OrderItem(
      id: _positiveField(json, 'id'),
      productId: _positiveField(json, 'productId'),
      name: _stringField(json, 'name'),
      unitValue: _nonNegativeField(json, 'unitValue'),
      quantity: quantity,
      deliveredQuantity: delivered,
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

/// Producto activo disponible en un salón según la proyección de operación.
class HallProduct {
  const HallProduct({
    required this.id,
    required this.name,
    required this.value,
  });

  factory HallProduct.fromJson(Map<String, dynamic> json) => HallProduct(
    id: _positiveField(json, 'id'),
    name: _stringField(json, 'name'),
    value: _nonNegativeField(json, 'value'),
  );

  final int id;
  final String name;
  final int value;
}

/// Productos disponibles en un salón.
///
/// El contrato solo fija la ruta y el filtro; el `hallId` de la respuesta se
/// valida si está presente y, si falta, se toma el salón solicitado.
class HallProductSnapshot {
  const HallProductSnapshot({required this.hallId, required this.products});

  factory HallProductSnapshot.fromJson(
    Map<String, dynamic> json, {
    required int hallId,
  }) {
    if (hallId <= 0) throw _invalidResponse();
    final returned = json['hallId'];
    if (returned != null && (returned is! int || returned != hallId)) {
      throw _invalidResponse();
    }
    return HallProductSnapshot(
      hallId: hallId,
      products: List.unmodifiable(
        _listField(
          json,
          'products',
        ).map((value) => HallProduct.fromJson(_object(value))),
      ),
    );
  }

  final int hallId;
  final List<HallProduct> products;
}

Map<String, dynamic> _object(Object? value) {
  if (value is! Map<String, dynamic>) throw _invalidResponse();
  return value;
}

List<Object?> _listField(Map<String, dynamic> json, String key) {
  final value = json[key];
  if (value is! List) throw _invalidResponse();
  return value;
}

int _intField(Map<String, dynamic> json, String key) {
  final value = json[key];
  if (value is! int) throw _invalidResponse();
  return value;
}

int _nonNegativeField(Map<String, dynamic> json, String key) {
  final value = _intField(json, key);
  if (value < 0) throw _invalidResponse();
  return value;
}

int? _nullablePositiveField(Map<String, dynamic> json, String key) {
  final value = json[key];
  if (value == null) return null;
  if (value is! int || value <= 0) throw _invalidResponse();
  return value;
}

String? _nullableStringField(Map<String, dynamic> json, String key) {
  final value = json[key];
  if (value == null) return null;
  if (value is! String) throw _invalidResponse();
  return value;
}

DateTime _dateTimeField(Map<String, dynamic> json, String key) {
  final value = _stringField(json, key);
  final parsed = DateTime.tryParse(value);
  if (parsed == null) throw _invalidResponse();
  return parsed;
}

DateTime? _nullableDateTimeField(Map<String, dynamic> json, String key) {
  final value = json[key];
  if (value == null) return null;
  if (value is! String) throw _invalidResponse();
  final parsed = DateTime.tryParse(value);
  if (parsed == null) throw _invalidResponse();
  return parsed;
}

double _doubleField(Map<String, dynamic> json, String key) {
  final value = json[key];
  if (value is! num) throw _invalidResponse();
  return value.toDouble();
}

String _stringField(Map<String, dynamic> json, String key) {
  final value = json[key];
  if (value is! String) throw _invalidResponse();
  return value;
}

bool _boolField(Map<String, dynamic> json, String key) {
  final value = json[key];
  if (value is! bool) throw _invalidResponse();
  return value;
}

OperationApiException _invalidResponse() =>
    const OperationApiException('INVALID_RESPONSE');
