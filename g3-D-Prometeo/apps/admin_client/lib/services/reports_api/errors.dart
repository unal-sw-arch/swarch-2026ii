part of 'reports_api.dart';

/// Error tipado del transporte de reportes.
///
/// `code` conserva el código del servidor (`INVALID_QUERY`,
/// `INVALID_SESSION`, `INVALID_DPOP_PROOF`, `DATABASE_UNAVAILABLE`, ...) o un
/// código local (`INVALID_RESPONSE`, `HTTP_<status>`); `statusCode` es el
/// estado HTTP cuando existió respuesta.
class ReportsApiException implements Exception {
  const ReportsApiException(this.code, {this.statusCode});

  final String code;
  final int? statusCode;

  @override
  String toString() => 'ReportsApiException($code, $statusCode)';
}
