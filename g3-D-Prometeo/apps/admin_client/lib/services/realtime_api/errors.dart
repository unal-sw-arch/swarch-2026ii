part of 'realtime_api.dart';

/// Error del transporte realtime. `code` es estable para la UI y las pruebas.
sealed class RealtimeException implements Exception {
  const RealtimeException(this.code, [this.detail]);

  final String code;
  final String? detail;

  @override
  String toString() =>
      'RealtimeException($code${detail == null ? '' : ', $detail'})';
}

/// La sesión o la clave persistida no permiten firmar el upgrade.
final class RealtimeAuthenticationException extends RealtimeException {
  const RealtimeAuthenticationException(super.code, [super.detail]);
}

/// No se pudo abrir el socket, incluidos TLS y timeouts de conexión.
final class RealtimeConnectionException extends RealtimeException {
  const RealtimeConnectionException([String? detail])
    : super('CONNECT_FAILED', detail);
}

/// Mensaje del servidor que no cumple el protocolo estricto.
final class RealtimeProtocolException extends RealtimeException {
  const RealtimeProtocolException(super.code, [super.detail]);
}

/// Uso inválido del cliente: sin conexión, salón inválido o ya conectado.
final class RealtimeStateException extends RealtimeException {
  const RealtimeStateException(super.code);
}
