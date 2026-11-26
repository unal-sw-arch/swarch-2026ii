part of 'operation_api.dart';

/// Lecturas de operación autenticadas con la sesión DPoP de la instalación.
///
/// `token` es el token vigente del cliente operativo y `identity` permite
/// inyectar el transporte en pruebas; por defecto se usa la instancia única de
/// `clientIdentity`, sin crear otra sesión ni otro DPoP.
class OperationApi {
  OperationApi({required this.token, IdentityClient? identity})
    : identity = identity ?? clientIdentity;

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

  Future<HallVersions> versions(int hallId) async => HallVersions.fromJson(
    await _get('/api/v1/operation/halls/$hallId/versions'),
  );

  Future<OrderSnapshot> orders(int hallId) async => OrderSnapshot.fromJson(
    await _get('/api/v1/operation/halls/$hallId/orders'),
  );

  /// Pedidos cerrados recientes del salón, ordenados por el servidor.
  Future<OrderHistory> orderHistory(int hallId, {int limit = 50}) async {
    if (limit < 1 || limit > 200) {
      throw RangeError.range(limit, 1, 200, 'limit');
    }
    final history = OrderHistory.fromJson(
      await _get('/api/v1/operation/halls/$hallId/orders/history?limit=$limit'),
    );
    if (history.hallId != hallId) throw _invalidResponse();
    return history;
  }

  Future<HallProductSnapshot> products(int hallId) async =>
      HallProductSnapshot.fromJson(
        await _get('/api/v1/operation/halls/$hallId/products'),
        hallId: hallId,
      );

  /// Crea el pedido de una mesa libre o devuelve el pedido ya abierto.
  Future<OperationOrder> createTableOrder(int hallId, int tableId) async =>
      _order(
        await _request(
          'POST',
          '/api/v1/operation/halls/$hallId/tables/$tableId/orders',
          body: const {},
        ),
      );

  Future<OperationOrder> createExternalOrder(int hallId, String? name) async {
    final trimmed = name?.trim();
    if (trimmed != null && trimmed.length > 80) {
      throw ArgumentError.value(name, 'name');
    }
    final customerName = trimmed == null || trimmed.isEmpty ? null : trimmed;
    return _order(
      await _request(
        'POST',
        '/api/v1/operation/halls/$hallId/orders',
        body: {'external': true, 'customerName': ?customerName},
      ),
    );
  }

  Future<OperationOrder> addOrderItem(
    int orderId,
    int productId,
    int quantity,
  ) async => _order(
    await _request(
      'POST',
      '/api/v1/operation/orders/$orderId/items',
      body: {'productId': productId, 'quantity': _quantity(quantity)},
    ),
  );

  Future<OperationOrder> updateOrderItemQuantity(
    int orderId,
    int itemId,
    int quantity,
  ) async => _order(
    await _request(
      'PATCH',
      '/api/v1/operation/orders/$orderId/items/$itemId',
      body: {'quantity': _quantity(quantity)},
    ),
  );

  Future<OperationOrder> removeOrderItem(int orderId, int itemId) async =>
      _order(
        await _request(
          'DELETE',
          '/api/v1/operation/orders/$orderId/items/$itemId',
        ),
      );

  Future<OperationOrder> deliverOrderItem(
    int orderId,
    int itemId,
    int quantity,
  ) async => _order(
    await _request(
      'POST',
      '/api/v1/operation/orders/$orderId/items/$itemId/deliver',
      body: {'quantity': _quantity(quantity)},
    ),
  );

  Future<OperationOrder> deliverAll(int orderId) async => _order(
    await _request('POST', '/api/v1/operation/orders/$orderId/deliver-all'),
  );

  Future<OperationOrder> transferOrder(int orderId, int tableId) async =>
      _order(
        await _request(
          'POST',
          '/api/v1/operation/orders/$orderId/transfer',
          body: {'tableId': tableId},
        ),
      );

  Future<OperationOrder> closeOrder(
    int orderId, {
    String? paymentMethod,
    int tip = 0,
    int? tendered,
  }) async {
    final trimmed = paymentMethod?.trim();
    if (trimmed != null && trimmed.length > 40) {
      throw ArgumentError.value(paymentMethod, 'paymentMethod');
    }
    _paymentExtras(tip: tip, tendered: tendered);
    final payment = trimmed == null || trimmed.isEmpty ? null : trimmed;
    return _order(
      await _request(
        'POST',
        '/api/v1/operation/orders/$orderId/close',
        body: {
          'paymentMethod': ?payment,
          if (tip > 0) 'tip': tip,
          'tendered': ?tendered,
        },
      ),
    );
  }

  /// Registra un pago parcial o el que cubre el pendiente y cierra el pedido.
  Future<OperationOrder> payOrder(
    int orderId,
    String method,
    int amount, {
    int tip = 0,
    int? tendered,
  }) async {
    final trimmed = method.trim();
    if (trimmed.isEmpty || trimmed.length > 40) {
      throw ArgumentError.value(method, 'method');
    }
    if (amount <= 0) throw RangeError.value(amount, 'amount');
    _paymentExtras(tip: tip, tendered: tendered);
    return _order(
      await _request(
        'POST',
        '/api/v1/operation/orders/$orderId/payments',
        body: {
          'method': trimmed,
          'amount': amount,
          if (tip > 0) 'tip': tip,
          'tendered': ?tendered,
        },
      ),
    );
  }

  /// Crea una cuenta por líneas de producto o por importe exacto.
  ///
  /// `kind: products` exige `items` no vacío y no admite `amount`;
  /// `kind: amount` exige un importe positivo y no admite `items`.
  Future<OperationOrder> createOrderAccount(
    int orderId, {
    required OrderAccountKind kind,
    List<OrderAccountItem> items = const [],
    int? amount,
  }) async {
    final Map<String, Object?> body;
    switch (kind) {
      case OrderAccountKind.products:
        if (amount != null || items.isEmpty) {
          throw ArgumentError('A products account needs items and no amount.');
        }
        final itemIds = <int>{};
        for (final item in items) {
          if (item.itemId <= 0) {
            throw ArgumentError.value(item.itemId, 'itemId');
          }
          if (item.quantity < 1 || item.quantity > 99) {
            throw RangeError.range(item.quantity, 1, 99, 'quantity');
          }
          if (!itemIds.add(item.itemId)) {
            throw ArgumentError.value(item.itemId, 'itemId');
          }
        }
        body = {
          'kind': kind.wire,
          'items': [
            for (final item in items)
              {'itemId': item.itemId, 'quantity': item.quantity},
          ],
        };
      case OrderAccountKind.amount:
        if (items.isNotEmpty || amount == null || amount <= 0) {
          throw ArgumentError('An amount account needs a positive amount.');
        }
        body = {'kind': kind.wire, 'amount': amount};
    }
    return _order(
      await _request(
        'POST',
        '/api/v1/operation/orders/$orderId/accounts',
        body: body,
      ),
    );
  }

  /// Elimina una cuenta abierta del pedido.
  Future<OperationOrder> deleteOrderAccount(int orderId, int accountId) async =>
      _order(
        await _request(
          'DELETE',
          '/api/v1/operation/orders/$orderId/accounts/$accountId',
        ),
      );

  /// Cobra una cuenta completa, con propina y cambio opcionales.
  Future<OperationOrder> payOrderAccount(
    int orderId,
    int accountId,
    String method, {
    int tip = 0,
    int? tendered,
  }) async {
    final trimmed = method.trim();
    if (trimmed.isEmpty || trimmed.length > 40) {
      throw ArgumentError.value(method, 'method');
    }
    _paymentExtras(tip: tip, tendered: tendered);
    return _order(
      await _request(
        'POST',
        '/api/v1/operation/orders/$orderId/accounts/$accountId/pay',
        body: {
          'method': trimmed,
          if (tip > 0) 'tip': tip,
          'tendered': ?tendered,
        },
      ),
    );
  }

  /// Valida los extras de pago que el servidor exige no negativos/positivos.
  void _paymentExtras({required int tip, required int? tendered}) {
    if (tip < 0) throw RangeError.value(tip, 'tip');
    if (tendered != null && tendered <= 0) {
      throw RangeError.value(tendered, 'tendered');
    }
  }

  OperationOrder _order(Map<String, dynamic> body) =>
      OperationOrder.fromJson(_object(body['order']));

  int _quantity(int value) {
    if (value < 1 || value > 99) throw RangeError.range(value, 1, 99);
    return value;
  }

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
  }) async {
    final http.Response response;
    try {
      response = await identity.authenticatedRequest(
        token: token,
        method: method,
        path: path,
        body: body,
      );
    } on IdentityException catch (error) {
      throw OperationApiException(error.code, statusCode: error.statusCode);
    }
    Object? decoded;
    try {
      decoded = jsonDecode(response.body);
    } on FormatException {
      decoded = null;
    }
    if ((response.statusCode == 200 || response.statusCode == 201) &&
        decoded is Map<String, dynamic>) {
      return decoded;
    }
    throw OperationApiException(
      _errorCode(decoded, response.statusCode),
      statusCode: response.statusCode,
    );
  }

  String _errorCode(Object? decoded, int statusCode) {
    if (decoded is Map<String, dynamic> && decoded['error'] is String) {
      return decoded['error'] as String;
    }
    return statusCode == 200 || statusCode == 201
        ? 'INVALID_RESPONSE'
        : 'HTTP_$statusCode';
  }
}
