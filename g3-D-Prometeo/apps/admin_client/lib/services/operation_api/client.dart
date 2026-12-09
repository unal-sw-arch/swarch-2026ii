part of 'operation_api.dart';

/// Lecturas de operación autenticadas con la sesión DPoP de la instalación.
///
/// `token` es el token vigente del cliente administrativo y `identity` permite
/// inyectar el transporte en pruebas; por defecto se usa la instancia única de
/// `adminIdentity`, sin crear otra sesión ni otro DPoP.
class OperationApi {
  OperationApi({required this.token, IdentityClient? identity})
    : identity = identity ?? adminIdentity;

  final String token;
  final IdentityClient identity;

  Future<List<HallSummary>> halls() async {
    final body = await _get('/api/v1/operation/halls');
    return List.unmodifiable(
      _listField(
        body,
        'halls',
      ).map((value) => HallSummary.fromJson(_object(value))),
    );
  }

  Future<HallLayout> layout(int hallId) async =>
      HallLayout.fromJson(await _get('/api/v1/operation/halls/$hallId/layout'));

  Future<HallVersions> versions(int hallId) async {
    final result = HallVersions.fromJson(
      await _get('/api/v1/operation/halls/$hallId/versions'),
    );
    if (result.hallId != hallId) throw _invalidResponse();
    return result;
  }

  /// Crea un salón visible y único por nombre (201).
  Future<HallSummary> createHall(String name) async {
    final body = await _request(
      'POST',
      '/api/v1/operation/halls',
      body: {'name': name},
      expectedStatus: 201,
    );
    return HallSummary.fromJson(body);
  }

  /// Oculta o muestra un salón existente (200).
  Future<HallSummary> setHallHidden(int hallId, bool hidden) async {
    final body = await _request(
      'PATCH',
      '/api/v1/operation/halls/$hallId',
      body: {'hidden': hidden},
    );
    return HallSummary.fromJson(body);
  }

  /// Ids asignados al salón, ordenados por el servidor; sin datos de identidad.
  Future<List<int>> employees(int hallId) async {
    final body = await _get('/api/v1/operation/halls/$hallId/employees');
    return List.unmodifiable(
      _listField(body, 'userIds').map((value) {
        if (value is! int) throw _invalidResponse();
        return value;
      }),
    );
  }

  /// Asignaciones de todos los empleados: `userId -> hallIds`.
  ///
  /// Respuesta estricta de `GET /api/v1/operation/employees`; un `userId`
  /// repetido o un id no positivo invalida el documento completo.
  Future<Map<int, List<int>>> employeeAssignments() async {
    final body = await _get('/api/v1/operation/employees');
    final assignments = <int, List<int>>{};
    for (final value in _listField(body, 'employees')) {
      final entry = _object(value);
      final userId = _intField(entry, 'userId');
      if (userId <= 0 || assignments.containsKey(userId)) {
        throw _invalidResponse();
      }
      final hallIds = <int>[];
      for (final hallValue in _listField(entry, 'hallIds')) {
        if (hallValue is! int ||
            hallValue <= 0 ||
            hallIds.contains(hallValue)) {
          throw _invalidResponse();
        }
        hallIds.add(hallValue);
      }
      assignments[userId] = List.unmodifiable(hallIds);
    }
    return Map.unmodifiable(assignments);
  }

  /// Asigna un mesero existente por id (204, idempotente en el servidor).
  Future<void> assignEmployee(int hallId, int userId) => _requestEmpty(
    'POST',
    '/api/v1/operation/halls/$hallId/employees',
    body: {'userId': userId},
  );

  /// Quita una asignación por id (204, idempotente en el servidor).
  Future<void> removeEmployee(int hallId, int userId) => _requestEmpty(
    'DELETE',
    '/api/v1/operation/halls/$hallId/employees/$userId',
  );

  /// Envía un PATCH con solo los campos de geometría modificados.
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
    final body = await _request(
      'PATCH',
      '/api/v1/operation/halls/$hallId/tables/$tableId',
      body: _geometryBody(
        x: x,
        y: y,
        width: width,
        height: height,
        rotation: rotation,
        version: version,
      ),
    );
    return TableGeometryUpdate.fromJson(body);
  }

  /// Envía un PATCH con solo los campos de geometría modificados.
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
    final body = await _request(
      'PATCH',
      '/api/v1/operation/halls/$hallId/walls/$wallId',
      body: _geometryBody(
        x: x,
        y: y,
        width: width,
        height: height,
        rotation: rotation,
        version: version,
      ),
    );
    return WallGeometryUpdate.fromJson(body);
  }

  /// Crea una mesa (201). La respuesta no incluye versiones del salón.
  Future<HallTable> createTable(
    int hallId, {
    required String identifier,
    required double x,
    required double y,
    required double width,
    required double height,
    double? rotation,
  }) async {
    _requirePositive(hallId, 'hallId');
    _validateGeometry(
      x: x,
      y: y,
      width: width,
      height: height,
      rotation: rotation,
    );
    final body = await _request(
      'POST',
      '/api/v1/operation/halls/$hallId/tables',
      body: {
        'identifier': _requireIdentifier(identifier, 'identifier'),
        ..._geometryBody(
          x: x,
          y: y,
          width: width,
          height: height,
          rotation: rotation,
        ),
      },
      expectedStatus: 201,
    );
    return HallTable.fromJson(body);
  }

  /// Borra una mesa (204). Una mesa enlazada a un grupo responde 409.
  Future<void> deleteTable(int hallId, int tableId) {
    _requirePositive(hallId, 'hallId');
    _requirePositive(tableId, 'tableId');
    return _requestEmpty(
      'DELETE',
      '/api/v1/operation/halls/$hallId/tables/$tableId',
    );
  }

  /// Crea una pared (201). La respuesta no incluye versiones del salón.
  Future<HallWall> createWall(
    int hallId, {
    required double x,
    required double y,
    required double width,
    required double height,
    double? rotation,
  }) async {
    _requirePositive(hallId, 'hallId');
    _validateGeometry(
      x: x,
      y: y,
      width: width,
      height: height,
      rotation: rotation,
    );
    final body = await _request(
      'POST',
      '/api/v1/operation/halls/$hallId/walls',
      body: _geometryBody(
        x: x,
        y: y,
        width: width,
        height: height,
        rotation: rotation,
      ),
      expectedStatus: 201,
    );
    return HallWall.fromJson(body);
  }

  /// Borra una pared (204).
  Future<void> deleteWall(int hallId, int wallId) {
    _requirePositive(hallId, 'hallId');
    _requirePositive(wallId, 'wallId');
    return _requestEmpty(
      'DELETE',
      '/api/v1/operation/halls/$hallId/walls/$wallId',
    );
  }

  /// Crea un grupo vacío (201). La respuesta no incluye versiones del salón.
  Future<HallGroup> createGroup(int hallId, String visibleIdentifier) async {
    _requirePositive(hallId, 'hallId');
    final body = await _request(
      'POST',
      '/api/v1/operation/halls/$hallId/groups',
      body: {
        'visibleIdentifier': _requireIdentifier(
          visibleIdentifier,
          'visibleIdentifier',
        ),
      },
      expectedStatus: 201,
    );
    return HallGroup.fromJson(body);
  }

  /// Borra un grupo y sus enlaces (204).
  Future<void> deleteGroup(int hallId, int groupId) {
    _requirePositive(hallId, 'hallId');
    _requirePositive(groupId, 'groupId');
    return _requestEmpty(
      'DELETE',
      '/api/v1/operation/halls/$hallId/groups/$groupId',
    );
  }

  /// Enlaza una mesa al grupo (204, idempotente en el servidor).
  Future<void> addTableToGroup(int hallId, int groupId, int tableId) {
    _requirePositive(hallId, 'hallId');
    _requirePositive(groupId, 'groupId');
    _requirePositive(tableId, 'tableId');
    return _requestEmpty(
      'POST',
      '/api/v1/operation/halls/$hallId/groups/$groupId/tables',
      body: {'tableId': tableId},
    );
  }

  /// Desenlaza una mesa del grupo (204, idempotente en el servidor).
  Future<void> removeTableFromGroup(int hallId, int groupId, int tableId) {
    _requirePositive(hallId, 'hallId');
    _requirePositive(groupId, 'groupId');
    _requirePositive(tableId, 'tableId');
    return _requestEmpty(
      'DELETE',
      '/api/v1/operation/halls/$hallId/groups/$groupId/tables/$tableId',
    );
  }

  /// Pedidos abiertos del salón con su `ordersVersion`.
  Future<OrderSnapshot> orders(int hallId) async {
    _requirePositive(hallId, 'hallId');
    final snapshot = OrderSnapshot.fromJson(
      await _get('/api/v1/operation/halls/$hallId/orders'),
    );
    if (snapshot.hallId != hallId) throw _invalidResponse();
    return snapshot;
  }

  /// Productos activos y disponibles en el salón.
  Future<HallProductSnapshot> products(int hallId) async {
    _requirePositive(hallId, 'hallId');
    final snapshot = HallProductSnapshot.fromJson(
      await _get('/api/v1/operation/halls/$hallId/products'),
    );
    if (snapshot.hallId != hallId) throw _invalidResponse();
    return snapshot;
  }

  /// Registro de actividad administrativa, ordenado por el servidor.
  Future<List<ActivityEntry>> activities({int limit = 100}) async {
    if (limit < 1 || limit > 100) {
      throw ArgumentError.value(limit, 'limit', 'must be between 1 and 100');
    }
    final body = await _get('/api/v1/operation/activities?limit=$limit');
    return List.unmodifiable(
      _listField(
        body,
        'activities',
      ).map((value) => ActivityEntry.fromJson(_object(value))),
    );
  }

  /// Conteo de pedidos del salón por estado.
  Future<OrderHistorySummary> historySummary(int hallId) async {
    _requirePositive(hallId, 'hallId');
    final summary = OrderHistorySummary.fromJson(
      await _get('/api/v1/operation/halls/$hallId/orders/history/summary'),
    );
    if (summary.hallId != hallId) throw _invalidResponse();
    return summary;
  }

  /// Historial filtrado por estado; `all` incluye abiertos y cerrados.
  ///
  /// `from` y `to` se envían siempre en UTC (RFC3339 con `Z`); el rango es
  /// `[from, to)`. `paymentMethod` filtra por el método del pedido o de
  /// cualquiera de sus pagos.
  Future<OrderHistory> history(
    int hallId, {
    int limit = 50,
    String status = 'closed',
    DateTime? from,
    DateTime? to,
    String? paymentMethod,
  }) async {
    _requireHistoryStatus(status);
    return _readHistory(
      hallId,
      limit: limit,
      status: status,
      from: from,
      to: to,
      paymentMethod: paymentMethod,
    );
  }

  /// Pedidos cerrados recientes del salón, ordenados por el servidor.
  Future<OrderHistory> orderHistory(
    int hallId, {
    int limit = 50,
    DateTime? from,
    DateTime? to,
    String? paymentMethod,
  }) async {
    final history = await _readHistory(
      hallId,
      limit: limit,
      from: from,
      to: to,
      paymentMethod: paymentMethod,
    );
    if (!history.orders.every((order) => order.isClosed)) {
      throw _invalidResponse();
    }
    return history;
  }

  Future<OrderHistory> _readHistory(
    int hallId, {
    required int limit,
    String? status,
    DateTime? from,
    DateTime? to,
    String? paymentMethod,
  }) async {
    _requirePositive(hallId, 'hallId');
    if (limit < 1 || limit > 200) {
      throw ArgumentError.value(limit, 'limit', 'must be between 1 and 200');
    }
    if (from != null && to != null && !from.isBefore(to)) {
      throw ArgumentError.value(to, 'to', 'must be after from');
    }
    final method = _optionalFilter(paymentMethod, 'paymentMethod');
    final query = Uri(
      queryParameters: {
        'status': ?status,
        'limit': '$limit',
        'from': ?from?.toUtc().toIso8601String(),
        'to': ?to?.toUtc().toIso8601String(),
        'paymentMethod': ?method,
      },
    ).query;
    final history = OrderHistory.fromJson(
      await _get('/api/v1/operation/halls/$hallId/orders/history?$query'),
    );
    if (history.hallId != hallId) throw _invalidResponse();
    return history;
  }

  void _requireHistoryStatus(String status) {
    if (!const {'waiting', 'eating', 'closed', 'all'}.contains(status)) {
      throw ArgumentError.value(
        status,
        'status',
        'must be waiting, eating, closed or all',
      );
    }
  }

  /// Crea un pedido sobre una mesa libre o reutiliza el abierto (201/200).
  Future<OperationOrder> createTableOrder(int hallId, int tableId) async {
    _requirePositive(hallId, 'hallId');
    _requirePositive(tableId, 'tableId');
    return _order(
      await _requestAny(
        'POST',
        '/api/v1/operation/halls/$hallId/tables/$tableId/orders',
        body: const {},
        statuses: const {200, 201},
      ),
    );
  }

  /// Crea un pedido externo con nombre opcional de 1..80 caracteres (201).
  Future<OperationOrder> createExternalOrder(int hallId, [String? name]) async {
    _requirePositive(hallId, 'hallId');
    final customerName = name == null
        ? null
        : _requireText(name, 'name', maxLength: 80);
    return _order(
      await _requestAny(
        'POST',
        '/api/v1/operation/halls/$hallId/orders',
        body: {'external': true, 'customerName': ?customerName},
        statuses: const {201},
      ),
    );
  }

  /// Añade una línea con cantidad 1..99 (200).
  Future<OperationOrder> addOrderItem(
    int orderId,
    int productId,
    int quantity, {
    String? specifications,
    List<int> removedIngredientIds = const [],
    int? parentItemId,
  }) async {
    _requirePositive(orderId, 'orderId');
    _requirePositive(productId, 'productId');
    _requireQuantity(quantity, 'quantity');
    return _order(
      await _request(
        'POST',
        '/api/v1/operation/orders/$orderId/items',
        body: {
          'productId': productId,
          'quantity': quantity,
          'specifications': ?_note(specifications),
          if (removedIngredientIds.isNotEmpty)
            'removedIngredientIds': _removedIngredients(removedIngredientIds),
          if (parentItemId != null) 'parentItemId': _parent(parentItemId),
        },
      ),
    );
  }

  /// Alta atómica de varias líneas; `parentIndex` referencia una línea previa.
  ///
  /// `description` reemplaza la nota general del pedido cuando se informa; una
  /// cadena en blanco la limpia.
  Future<OperationOrder> addOrderItemsBatch(
    int orderId,
    List<OrderItemBatchEntry> items, {
    String? description,
  }) async {
    _requirePositive(orderId, 'orderId');
    if (items.isEmpty) throw ArgumentError.value(items, 'items');
    final note = _noteAllowEmpty(description, 'description');
    return _order(
      await _request(
        'POST',
        '/api/v1/operation/orders/$orderId/items/batch',
        body: {
          'description': ?note,
          'items': [
            for (var index = 0; index < items.length; index++)
              _batchItem(items[index], index),
          ],
        },
      ),
    );
  }

  /// PATCH de una línea con solo los campos presentes (200).
  ///
  /// `clearSpecifications` y `clearParent` permiten enviar `null` explícito;
  /// `specifications` en blanco también limpia la nota.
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
    _requirePositive(orderId, 'orderId');
    _requirePositive(itemId, 'itemId');
    if (quantity == null &&
        specifications == null &&
        !clearSpecifications &&
        removedIngredientIds == null &&
        parentItemId == null &&
        !clearParent) {
      throw ArgumentError('At least one order item field is required.');
    }
    final note = clearSpecifications ? null : _note(specifications);
    return _order(
      await _request(
        'PATCH',
        '/api/v1/operation/orders/$orderId/items/$itemId',
        body: {
          if (quantity != null)
            'quantity': _requireQuantity(quantity, 'quantity'),
          if (clearSpecifications || (specifications != null && note == null))
            'specifications': null
          else
            'specifications': ?note,
          if (removedIngredientIds != null)
            'removedIngredientIds': _removedIngredients(removedIngredientIds),
          if (clearParent)
            'parentItemId': null
          else if (parentItemId != null)
            'parentItemId': _parent(parentItemId),
        },
      ),
    );
  }

  /// Cambia la cantidad pedida de una línea (200).
  Future<OperationOrder> updateOrderItemQuantity(
    int orderId,
    int itemId,
    int quantity,
  ) => updateOrderItem(orderId, itemId, quantity: quantity);

  /// Resta una unidad entregada de la línea y devuelve el pedido (200).
  Future<OperationOrder> undoDelivery(int orderId, int itemId) async {
    _requirePositive(orderId, 'orderId');
    _requirePositive(itemId, 'itemId');
    return _order(
      await _request(
        'POST',
        '/api/v1/operation/orders/$orderId/items/$itemId/undo-delivery',
      ),
    );
  }

  /// Cambia la nota general del pedido; una nota en blanco la limpia.
  Future<OperationOrder> updateOrderDescription(
    int orderId,
    String? description,
  ) async {
    _requirePositive(orderId, 'orderId');
    return _order(
      await _request(
        'PATCH',
        '/api/v1/operation/orders/$orderId',
        body: {'description': _noteAllowEmpty(description, 'description')},
      ),
    );
  }

  Map<String, Object?> _batchItem(OrderItemBatchEntry entry, int index) {
    final parent = entry.parentIndex;
    if (parent != null && (parent < 0 || parent >= index)) {
      throw ArgumentError.value(parent, 'parentIndex');
    }
    return {
      'productId': _requirePositive(entry.productId, 'productId'),
      'quantity': _requireQuantity(entry.quantity, 'quantity'),
      'specifications': ?_note(entry.specifications),
      if (entry.removedIngredientIds.isNotEmpty)
        'removedIngredientIds': _removedIngredients(entry.removedIngredientIds),
      'parentIndex': ?parent,
    };
  }

  /// Quita una línea sin unidades entregadas (200).
  Future<OperationOrder> removeOrderItem(int orderId, int itemId) async {
    _requirePositive(orderId, 'orderId');
    _requirePositive(itemId, 'itemId');
    return _order(
      await _request(
        'DELETE',
        '/api/v1/operation/orders/$orderId/items/$itemId',
      ),
    );
  }

  /// Entrega unidades de una línea sin superar lo pedido (200).
  Future<OperationOrder> deliverOrderItem(
    int orderId,
    int itemId,
    int quantity,
  ) async {
    _requirePositive(orderId, 'orderId');
    _requirePositive(itemId, 'itemId');
    _requireQuantity(quantity, 'quantity');
    return _order(
      await _request(
        'POST',
        '/api/v1/operation/orders/$orderId/items/$itemId/deliver',
        body: {'quantity': quantity},
      ),
    );
  }

  /// Marca todas las unidades pendientes como entregadas (200).
  Future<OperationOrder> deliverAll(int orderId) async {
    _requirePositive(orderId, 'orderId');
    return _order(
      await _request('POST', '/api/v1/operation/orders/$orderId/deliver-all'),
    );
  }

  /// Traslada el pedido a una mesa libre del mismo salón (200).
  Future<OperationOrder> transferOrder(int orderId, int tableId) async {
    _requirePositive(orderId, 'orderId');
    _requirePositive(tableId, 'tableId');
    return _order(
      await _request(
        'POST',
        '/api/v1/operation/orders/$orderId/transfer',
        body: {'tableId': tableId},
      ),
    );
  }

  /// Cobra y cierra el pedido; el medio de pago es opcional (200).
  Future<OperationOrder> closeOrder(
    int orderId, {
    String? paymentMethod,
  }) async {
    _requirePositive(orderId, 'orderId');
    final method = paymentMethod == null
        ? null
        : _requireText(paymentMethod, 'paymentMethod', maxLength: 40);
    return _order(
      await _request(
        'POST',
        '/api/v1/operation/orders/$orderId/close',
        body: {'paymentMethod': ?method},
      ),
    );
  }

  /// Registra un pago parcial o total del pedido (200).
  Future<OperationOrder> payOrder(
    int orderId,
    String method,
    int amount,
  ) async {
    _requirePositive(orderId, 'orderId');
    final paymentMethod = _requireText(method, 'method', maxLength: 40);
    if (amount <= 0) {
      throw ArgumentError.value(amount, 'amount', 'must be positive');
    }
    return _order(
      await _request(
        'POST',
        '/api/v1/operation/orders/$orderId/payments',
        body: {'method': paymentMethod, 'amount': amount},
      ),
    );
  }

  OperationOrder _order(Map<String, dynamic> body) =>
      OperationOrder.fromJson(_object(body['order']));

  int _parent(int value) {
    if (value <= 0) throw ArgumentError.value(value, 'parentItemId');
    return value;
  }

  /// Nota opcional: recorta y omite si queda vacía.
  String? _note(String? value) {
    final text = value?.trim();
    if (text == null || text.isEmpty) return null;
    if (text.length > 1000) throw ArgumentError.value(value, 'note');
    return text;
  }

  /// Nota opcional que conserva la cadena vacía para limpiarla en el servidor.
  String? _noteAllowEmpty(String? value, String name) {
    if (value == null) return null;
    final text = value.trim();
    if (text.length > 1000) throw ArgumentError.value(value, name);
    return text;
  }

  List<int> _removedIngredients(List<int> ids) {
    final unique = <int>{};
    for (final id in ids) {
      if (id <= 0 || !unique.add(id)) {
        throw ArgumentError.value(id, 'removedIngredientIds');
      }
    }
    return List.unmodifiable(unique);
  }

  /// Filtro de texto opcional de 1..40 caracteres.
  String? _optionalFilter(String? value, String name) {
    if (value == null) return null;
    final text = value.trim();
    if (text.isEmpty || text.length > 40) {
      throw ArgumentError.value(value, name, 'must be 1..40 chars');
    }
    return text;
  }

  int _requirePositive(int value, String name) {
    if (value <= 0) throw ArgumentError.value(value, name, 'must be positive');
    return value;
  }

  int _requireQuantity(int value, String name) {
    if (value < 1 || value > 99) {
      throw ArgumentError.value(value, name, 'must be between 1 and 99');
    }
    return value;
  }

  String _requireText(String value, String name, {required int maxLength}) {
    final trimmed = value.trim();
    if (trimmed.isEmpty || trimmed.length > maxLength) {
      throw ArgumentError.value(value, name, 'must be 1..$maxLength chars');
    }
    return trimmed;
  }

  String _requireIdentifier(String value, String name) {
    final trimmed = value.trim();
    if (trimmed.isEmpty || trimmed.contains('\u0000')) {
      throw ArgumentError.value(value, name, 'must be a non-empty identifier');
    }
    return trimmed;
  }

  void _validateGeometry({
    required double x,
    required double y,
    required double width,
    required double height,
    double? rotation,
  }) {
    _requireFinite(x, 'x');
    _requireFinite(y, 'y');
    _requireFinite(width, 'width');
    _requireFinite(height, 'height');
    if (width <= 0) {
      throw ArgumentError.value(width, 'width', 'must be positive');
    }
    if (height <= 0) {
      throw ArgumentError.value(height, 'height', 'must be positive');
    }
    if (rotation != null) {
      _requireFinite(rotation, 'rotation');
      if (rotation < 0 || rotation >= 360) {
        throw ArgumentError.value(rotation, 'rotation', 'must be in [0, 360)');
      }
    }
  }

  double _requireFinite(double value, String name) {
    if (!value.isFinite) {
      throw ArgumentError.value(value, name, 'must be finite');
    }
    return value;
  }

  Future<Map<String, dynamic>> _requestAny(
    String method,
    String path, {
    Map<String, Object?>? body,
    required Set<int> statuses,
  }) async {
    final response = await _send(method, path, body: body);
    final decoded = _decode(response);
    if (statuses.contains(response.statusCode) &&
        decoded is Map<String, dynamic>) {
      return decoded;
    }
    throw OperationApiException(
      _errorCodeFor(decoded, response.statusCode, statuses),
      statusCode: response.statusCode,
    );
  }

  Map<String, Object?> _geometryBody({
    double? x,
    double? y,
    double? width,
    double? height,
    double? rotation,
    int? version,
  }) => {
    'x': ?x,
    'y': ?y,
    'width': ?width,
    'height': ?height,
    'rotation': ?rotation,
    'version': ?version,
  };

  Future<Map<String, dynamic>> _get(String path) => _request('GET', path);

  Future<Map<String, dynamic>> _request(
    String method,
    String path, {
    Map<String, Object?>? body,
    int expectedStatus = 200,
  }) async {
    final response = await _send(method, path, body: body);
    final decoded = _decode(response);
    if (response.statusCode == expectedStatus &&
        decoded is Map<String, dynamic>) {
      return decoded;
    }
    throw OperationApiException(
      _errorCode(decoded, response.statusCode, expectedStatus),
      statusCode: response.statusCode,
    );
  }

  Future<void> _requestEmpty(
    String method,
    String path, {
    Map<String, Object?>? body,
    int expectedStatus = 204,
  }) async {
    final response = await _send(method, path, body: body);
    if (response.statusCode == expectedStatus) return;
    final decoded = _decode(response);
    throw OperationApiException(
      _errorCode(decoded, response.statusCode, expectedStatus),
      statusCode: response.statusCode,
    );
  }

  Future<http.Response> _send(
    String method,
    String path, {
    Map<String, Object?>? body,
  }) async {
    try {
      return await identity.authenticatedRequest(
        token: token,
        method: method,
        path: path,
        body: body,
      );
    } on IdentityException catch (error) {
      throw OperationApiException(error.code, statusCode: error.statusCode);
    }
  }

  Object? _decode(http.Response response) {
    try {
      return jsonDecode(response.body);
    } on FormatException {
      return null;
    }
  }

  String _errorCode(Object? decoded, int statusCode, int expectedStatus) {
    if (decoded is Map<String, dynamic> && decoded['error'] is String) {
      return decoded['error'] as String;
    }
    return statusCode == expectedStatus || statusCode == 200
        ? 'INVALID_RESPONSE'
        : 'HTTP_$statusCode';
  }

  String _errorCodeFor(Object? decoded, int statusCode, Set<int> statuses) {
    if (decoded is Map<String, dynamic> && decoded['error'] is String) {
      return decoded['error'] as String;
    }
    return statuses.contains(statusCode) || statusCode == 200
        ? 'INVALID_RESPONSE'
        : 'HTTP_$statusCode';
  }
}
