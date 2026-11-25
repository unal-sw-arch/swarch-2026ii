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

  Future<Map<String, dynamic>> _get(String path) async {
    final http.Response response;
    try {
      response = await identity.authenticatedRequest(
        token: token,
        method: 'GET',
        path: path,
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
    if (response.statusCode == 200 && decoded is Map<String, dynamic>) {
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
    return statusCode == 200 ? 'INVALID_RESPONSE' : 'HTTP_$statusCode';
  }
}
