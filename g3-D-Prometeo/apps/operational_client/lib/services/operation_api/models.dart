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
///
/// `amount` es la parte aplicada al total; `tip` se informa aparte y nunca
/// reduce lo pendiente. `tendered` es el efectivo entregado y `change` el
/// cambio devuelto. `accountId` identifica la cuenta dividida, si la hay.
class OrderPayment {
  const OrderPayment({
    required this.id,
    required this.method,
    required this.amount,
    required this.createdBy,
    required this.createdAt,
    this.accountId,
    this.tip = 0,
    this.tendered,
    this.change,
  });

  factory OrderPayment.fromJson(Map<String, dynamic> json) {
    final method = _stringField(json, 'method');
    if (method.trim().isEmpty || method.length > 40) throw _invalidResponse();
    final amount = _intField(json, 'amount');
    if (amount <= 0) throw _invalidResponse();
    final tip = json['tip'] == null ? 0 : _nonNegativeField(json, 'tip');
    final tendered = _nullablePositiveField(json, 'tendered');
    final change = json['change'] == null
        ? null
        : _nonNegativeField(json, 'change');
    if (tendered != null) {
      if (change == null || change != tendered - amount - tip) {
        throw _invalidResponse();
      }
    } else if (change != null && change != 0) {
      throw _invalidResponse();
    }
    return OrderPayment(
      id: _positiveField(json, 'id'),
      method: method,
      amount: amount,
      createdBy: _positiveField(json, 'createdBy'),
      createdAt: _dateTimeField(json, 'createdAt'),
      accountId: _nullablePositiveField(json, 'accountId'),
      tip: tip,
      tendered: tendered,
      change: change,
    );
  }

  final int id;
  final String method;
  final int amount;
  final int createdBy;
  final DateTime createdAt;
  final int? accountId;
  final int tip;
  final int? tendered;
  final int? change;
}

/// Tipo de cuenta dividida: líneas de producto o importe exacto.
enum OrderAccountKind {
  products('products'),
  amount('amount');

  const OrderAccountKind(this.wire);

  final String wire;

  static OrderAccountKind parse(Object? value) {
    for (final kind in values) {
      if (kind.wire == value) return kind;
    }
    throw _invalidResponse();
  }
}

enum OrderAccountStatus {
  open('open'),
  paid('paid');

  const OrderAccountStatus(this.wire);

  final String wire;

  static OrderAccountStatus parse(Object? value) {
    for (final status in values) {
      if (status.wire == value) return status;
    }
    throw _invalidResponse();
  }
}

/// Asignación de unidades enteras de una línea a una cuenta por productos.
class OrderAccountItem {
  const OrderAccountItem({required this.itemId, required this.quantity});

  factory OrderAccountItem.fromJson(Map<String, dynamic> json) {
    final quantity = _intField(json, 'quantity');
    if (quantity < 1 || quantity > 99) throw _invalidResponse();
    return OrderAccountItem(
      itemId: _positiveField(json, 'itemId'),
      quantity: quantity,
    );
  }

  final int itemId;
  final int quantity;
}

/// Cuenta dividida de un pedido.
///
/// Las cuentas por productos derivan su `subtotal` de `items`; las cuentas por
/// importe llevan `amount` y no tienen asignaciones. La propina pertenece al
/// pago y nunca se incluye en el subtotal.
class OrderAccount {
  const OrderAccount({
    required this.id,
    required this.kind,
    required this.amount,
    required this.items,
    required this.subtotal,
    required this.status,
    required this.paidAt,
  });

  factory OrderAccount.fromJson(Map<String, dynamic> json) {
    final kind = OrderAccountKind.parse(json['kind']);
    final items = List<OrderAccountItem>.unmodifiable(
      json['items'] == null
          ? const <OrderAccountItem>[]
          : _listField(
              json,
              'items',
            ).map((value) => OrderAccountItem.fromJson(_object(value))),
    );
    final itemIds = <int>{};
    for (final item in items) {
      if (!itemIds.add(item.itemId)) throw _invalidResponse();
    }
    final int? amount;
    if (kind == OrderAccountKind.amount) {
      amount = _positiveField(json, 'amount');
      if (items.isNotEmpty) throw _invalidResponse();
    } else {
      if (json['amount'] != null || items.isEmpty) throw _invalidResponse();
      amount = null;
    }
    return OrderAccount(
      id: _positiveField(json, 'id'),
      kind: kind,
      amount: amount,
      items: items,
      subtotal: _nonNegativeField(json, 'subtotal'),
      status: OrderAccountStatus.parse(json['status']),
      paidAt: _nullableDateTimeField(json, 'paidAt'),
    );
  }

  final int id;
  final OrderAccountKind kind;
  final int? amount;
  final List<OrderAccountItem> items;
  final int subtotal;
  final OrderAccountStatus status;
  final DateTime? paidAt;
}

/// Valida las cuentas de un pedido contra sus líneas.
///
/// Cada asignación debe referenciar una línea existente sin superar sus
/// unidades y el subtotal informado debe coincidir con el derivado.
List<OrderAccount> _parseAccounts(
  Map<String, dynamic> json,
  List<OrderItem> items,
) {
  final accounts = List<OrderAccount>.unmodifiable(
    json['accounts'] == null
        ? const <OrderAccount>[]
        : _listField(
            json,
            'accounts',
          ).map((value) => OrderAccount.fromJson(_object(value))),
  );
  final itemById = {for (final item in items) item.id: item};
  final accountIds = <int>{};
  final assigned = <int, int>{};
  for (final account in accounts) {
    if (!accountIds.add(account.id)) throw _invalidResponse();
    if (account.kind == OrderAccountKind.amount) continue;
    var subtotal = 0;
    for (final assignment in account.items) {
      final line = itemById[assignment.itemId];
      if (line == null) throw _invalidResponse();
      final quantity = (assigned[assignment.itemId] ?? 0) + assignment.quantity;
      if (quantity > line.quantity) throw _invalidResponse();
      assigned[assignment.itemId] = quantity;
      subtotal += line.unitValue * assignment.quantity;
    }
    if (subtotal != account.subtotal) throw _invalidResponse();
  }
  return accounts;
}

/// Pedido completo tal como lo devuelven el snapshot, los comandos y el evento.
///
/// `accountsTotal` es la suma de subtotales de las cuentas, `unassigned` lo que
/// aún no se asignó a ninguna cuenta y `totalTip` la suma de propinas de los
/// pagos. Los importes antiguos sin cuentas se interpretan como lista vacía,
/// `accountsTotal == 0`, `unassigned == total` y `totalTip` igual a la suma de
/// las propinas presentes.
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
    required this.accounts,
    required this.accountsTotal,
    required this.unassigned,
    required this.payments,
    required this.totalPaid,
    required this.remaining,
    required this.totalTip,
    this.description,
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
    _validateItemHierarchy(items);
    final total = _nonNegativeField(json, 'total');
    final computed = items.fold<int>(
      0,
      (sum, item) => sum + item.unitValue * item.quantity,
    );
    if (total != computed) throw _invalidResponse();
    final status = OrderStatus.parse(json['status']);
    final accounts = _parseAccounts(json, items);
    final computedAccountsTotal = accounts.fold<int>(
      0,
      (sum, account) => sum + account.subtotal,
    );
    final accountsTotal = json['accountsTotal'] == null
        ? computedAccountsTotal
        : _nonNegativeField(json, 'accountsTotal');
    if (accountsTotal != computedAccountsTotal) throw _invalidResponse();
    final unassigned = json['unassigned'] == null
        ? total - accountsTotal
        : _nonNegativeField(json, 'unassigned');
    if (unassigned < 0 || accountsTotal + unassigned != total) {
      throw _invalidResponse();
    }
    final payments = List<OrderPayment>.unmodifiable(
      _listField(
        json,
        'payments',
      ).map((value) => OrderPayment.fromJson(_object(value))),
    );
    final accountById = {for (final account in accounts) account.id: account};
    final paymentIds = <int>{};
    var paid = 0;
    var computedTip = 0;
    for (final payment in payments) {
      if (!paymentIds.add(payment.id)) throw _invalidResponse();
      paid += payment.amount;
      computedTip += payment.tip;
      final accountId = payment.accountId;
      if (accountId != null) {
        final account = accountById[accountId];
        if (account == null || account.subtotal != payment.amount) {
          throw _invalidResponse();
        }
      }
    }
    final totalPaid = _nonNegativeField(json, 'totalPaid');
    final remaining = _nonNegativeField(json, 'remaining');
    if (totalPaid != paid ||
        remaining != total - totalPaid ||
        (status == OrderStatus.closed && remaining != 0)) {
      throw _invalidResponse();
    }
    final totalTip = json['totalTip'] == null
        ? computedTip
        : _nonNegativeField(json, 'totalTip');
    if (totalTip != computedTip) throw _invalidResponse();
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
      accounts: accounts,
      accountsTotal: accountsTotal,
      unassigned: unassigned,
      payments: payments,
      totalPaid: totalPaid,
      remaining: remaining,
      totalTip: totalTip,
      description: _optionalNote(json, 'description'),
    );
  }

  final int id;
  final int hallId;
  final int? tableId;
  final bool external;
  final String? customerName;
  final String? description;
  final OrderStatus status;
  final int openedBy;
  final DateTime openedAt;
  final DateTime? closedAt;
  final List<OrderItem> items;
  final int total;
  final List<OrderAccount> accounts;
  final int accountsTotal;
  final int unassigned;
  final List<OrderPayment> payments;
  final int totalPaid;
  final int remaining;
  final int totalTip;

  int get deliveredQuantity =>
      items.fold(0, (sum, item) => sum + item.deliveredQuantity);

  int get pendingQuantity => items.fold(
    0,
    (sum, item) => sum + (item.quantity - item.deliveredQuantity),
  );

  /// Unidades de una línea ya asignadas a cuentas, pagadas o abiertas.
  int assignedQuantity(int itemId) => accounts.fold(
    0,
    (sum, account) =>
        sum +
        account.items
            .where((assignment) => assignment.itemId == itemId)
            .fold(0, (lines, assignment) => lines + assignment.quantity),
  );

  /// Propina registrada en los pagos de una cuenta concreta.
  int tipForAccount(int accountId) => payments
      .where((payment) => payment.accountId == accountId)
      .fold(0, (sum, payment) => sum + payment.tip);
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
    final quantity = _intField(json, 'quantity');
    final delivered = _nonNegativeField(json, 'deliveredQuantity');
    // El límite 1..99 pertenece al comando; una línea acumulada puede superarlo.
    if (quantity < 1 || delivered > quantity) {
      throw _invalidResponse();
    }
    final id = _positiveField(json, 'id');
    final parent = _nullablePositiveField(json, 'parentOrderItemId');
    if (parent == id) throw _invalidResponse();
    return OrderItem(
      id: id,
      productId: _positiveField(json, 'productId'),
      name: _stringField(json, 'name'),
      unitValue: _nonNegativeField(json, 'unitValue'),
      quantity: quantity,
      deliveredQuantity: delivered,
      specifications: _optionalNote(json, 'specifications'),
      parentOrderItemId: parent,
      removedIngredientIds: _positiveIdList(json, 'removedIngredientIds'),
      categoryName: _compatibleString(json, 'categoryName'),
      categorySpecial: _compatibleBool(json, 'categorySpecial'),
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

/// Ingrediente del catálogo que el producto permite retirar.
class ProductIngredient {
  const ProductIngredient({required this.id, required this.name});

  factory ProductIngredient.fromJson(Map<String, dynamic> json) =>
      ProductIngredient(
        id: _positiveField(json, 'id'),
        name: _stringField(json, 'name'),
      );

  final int id;
  final String name;
}

/// Producto activo disponible en un salón según la proyección de operación.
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

  factory HallProduct.fromJson(Map<String, dynamic> json) => HallProduct(
    id: _positiveField(json, 'id'),
    name: _stringField(json, 'name'),
    value: _nonNegativeField(json, 'value'),
    description: _optionalText(json, 'description'),
    categoryName: _compatibleString(json, 'categoryName'),
    categorySpecial: _compatibleBool(json, 'categorySpecial'),
    ingredients: List.unmodifiable(
      json['ingredients'] == null
          ? const <ProductIngredient>[]
          : _listField(
              json,
              'ingredients',
            ).map((value) => ProductIngredient.fromJson(_object(value))),
    ),
  );

  final int id;
  final String name;
  final int value;
  final String? description;
  final String categoryName;
  final bool categorySpecial;
  final List<ProductIngredient> ingredients;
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

/// Texto opcional sin límite de nota (descripción de producto).
String? _optionalText(Map<String, dynamic> json, String key) {
  final value = json[key];
  if (value == null) return null;
  if (value is! String) throw _invalidResponse();
  final text = value.trim();
  return text.isEmpty ? null : text;
}

/// Nota opcional de pedido o línea: máximo 1000 caracteres, recortada.
///
/// Un valor ausente o nulo es válido por compatibilidad; una nota en blanco se
/// normaliza a nulo.
String? _optionalNote(Map<String, dynamic> json, String key) {
  final value = json[key];
  if (value == null) return null;
  if (value is! String || value.length > 1000) throw _invalidResponse();
  final text = value.trim();
  if (text.isEmpty) return null;
  return text;
}

/// Lista de ids positivos sin duplicados; ausente o nula se interpreta vacía.
List<int> _positiveIdList(Map<String, dynamic> json, String key) {
  final value = json[key];
  if (value == null) return const [];
  if (value is! List) throw _invalidResponse();
  final ids = <int>{};
  for (final entry in value) {
    if (entry is! int || entry <= 0) throw _invalidResponse();
    if (!ids.add(entry)) throw _invalidResponse();
  }
  return List.unmodifiable(ids);
}

/// Campo de texto añadido en v1.3: los snapshots anteriores lo omiten.
String _compatibleString(Map<String, dynamic> json, String key) {
  final value = json[key];
  if (value == null) return '';
  if (value is! String) throw _invalidResponse();
  return value;
}

/// Campo booleano añadido en v1.3: los snapshots anteriores lo omiten.
bool _compatibleBool(Map<String, dynamic> json, String key) {
  final value = json[key];
  if (value == null) return false;
  if (value is! bool) throw _invalidResponse();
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
