part of 'reports_api.dart';

/// Lecturas de reportes autenticadas con la sesión DPoP de la instalación.
///
/// `token` es el token vigente del cliente administrativo y `identity` permite
/// inyectar el transporte en pruebas; por defecto se usa la instancia única de
/// `adminIdentity`, sin crear otra sesión ni otro DPoP.
class ReportsApi {
  ReportsApi({required this.token, IdentityClient? identity})
    : identity = identity ?? adminIdentity;

  final String token;
  final IdentityClient identity;

  /// Resumen agregado del salón para un día UTC `YYYY-MM-DD`.
  Future<ReportSummary> summary({
    required int hallId,
    required String date,
  }) async {
    _requirePositive(hallId, 'hallId');
    final day = _requireDate(date);
    final result = ReportSummary.fromJson(
      await _get('/api/v1/reports/summary?hallId=$hallId&date=$day'),
    );
    if (result.hallId != hallId || result.date != day) {
      throw _invalidResponse();
    }
    return result;
  }

  /// Ventas cerradas recientes del salón, ordenadas por el servidor.
  Future<HallSales> sales({required int hallId, int limit = 50}) async {
    _requirePositive(hallId, 'hallId');
    if (limit < 1 || limit > 200) {
      throw ArgumentError.value(limit, 'limit', 'must be between 1 and 200');
    }
    final result = HallSales.fromJson(
      await _get('/api/v1/reports/sales?hallId=$hallId&limit=$limit'),
    );
    if (result.hallId != hallId) throw _invalidResponse();
    return result;
  }

  void _requirePositive(int value, String name) {
    if (value <= 0) throw ArgumentError.value(value, name, 'must be positive');
  }

  String _requireDate(String value) {
    final match = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$').firstMatch(value);
    if (match == null) {
      throw ArgumentError.value(value, 'date', 'must be YYYY-MM-DD');
    }
    final year = int.parse(match.group(1)!);
    final month = int.parse(match.group(2)!);
    final day = int.parse(match.group(3)!);
    final parsed = DateTime.utc(year, month, day);
    if (parsed.year != year ||
        parsed.month != month ||
        parsed.day != day) {
      throw ArgumentError.value(value, 'date', 'must be a real date');
    }
    return value;
  }

  Future<Map<String, dynamic>> _get(String path) async {
    final response = await _send(path);
    final decoded = _decode(response);
    if (response.statusCode == 200 && decoded is Map<String, dynamic>) {
      return decoded;
    }
    throw ReportsApiException(
      _errorCode(decoded, response.statusCode),
      statusCode: response.statusCode,
    );
  }

  Future<http.Response> _send(String path) async {
    try {
      return await identity.authenticatedRequest(
        token: token,
        method: 'GET',
        path: path,
      );
    } on IdentityException catch (error) {
      throw ReportsApiException(error.code, statusCode: error.statusCode);
    }
  }

  Object? _decode(http.Response response) {
    try {
      return jsonDecode(response.body);
    } on FormatException {
      return null;
    }
  }

  String _errorCode(Object? decoded, int statusCode) {
    if (decoded is Map<String, dynamic> && decoded['error'] is String) {
      return decoded['error'] as String;
    }
    return statusCode == 200 ? 'INVALID_RESPONSE' : 'HTTP_$statusCode';
  }
}
