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

  /// Resumen del panel para un periodo y rango del contrato de reportes.
  ///
  /// `period` es `minute`, `hour`, `day`, `month` o `year`. Los rangos válidos
  /// son 2..30 (minuto), 2..31 (día), 2..24 (mes) y 2..10 (año); `hour` ignora
  /// `range` y no lo valida. Un argumento inválido lanza `ArgumentError` antes
  /// de enviar la solicitud.
  Future<ReportOverview> overview({
    String period = 'day',
    int range = 7,
  }) async {
    _requirePeriod(period);
    _requireRange(period, range);
    // `hour` always returns 24 local-hour buckets and ignores the requested
    // range, so send the effective value the server uses.
    final effectiveRange = period == 'hour' ? 24 : range;
    final result = ReportOverview.fromJson(
      await _get(
        '/api/v1/reports/overview?period=$period&range=$effectiveRange',
      ),
    );
    if (result.period != period || result.range != effectiveRange) {
      throw _invalidResponse();
    }
    return result;
  }

  void _requirePositive(int value, String name) {
    if (value <= 0) throw ArgumentError.value(value, name, 'must be positive');
  }

  static const _ranges = <String, (int, int)>{
    'minute': (2, 30),
    'day': (2, 31),
    'month': (2, 24),
    'year': (2, 10),
  };

  void _requirePeriod(String period) {
    if (period != 'hour' && !_ranges.containsKey(period)) {
      throw ArgumentError.value(
        period,
        'period',
        'must be minute, hour, day, month or year',
      );
    }
  }

  void _requireRange(String period, int range) {
    final limits = _ranges[period];
    if (limits == null) return;
    final (minimum, maximum) = limits;
    if (range < minimum || range > maximum) {
      throw ArgumentError.value(
        range,
        'range',
        'must be between $minimum and $maximum for $period',
      );
    }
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
    if (parsed.year != year || parsed.month != month || parsed.day != day) {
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
