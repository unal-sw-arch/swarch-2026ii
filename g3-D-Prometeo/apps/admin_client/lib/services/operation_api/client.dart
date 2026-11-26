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
}
