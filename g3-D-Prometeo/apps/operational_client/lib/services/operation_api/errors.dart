part of 'operation_api.dart';

/// Error tipado del transporte de operación.
///
/// `code` conserva el código del servidor (`HALL_FORBIDDEN`,
/// `HALL_NOT_FOUND`, ...) o un código local (`INVALID_RESPONSE`,
/// `HTTP_<status>`); `statusCode` es el estado HTTP cuando existió respuesta.
class OperationApiException implements Exception {
  const OperationApiException(this.code, {this.statusCode});

  final String code;
  final int? statusCode;

  @override
  String toString() => 'OperationApiException($code, $statusCode)';
}
