part of 'realtime_api.dart';

/// Resultado de un mensaje `subscribed` del servidor.
final class SubscribedMessage extends RealtimeMessage {
  const SubscribedMessage({
    required this.hallId,
    required this.layoutVersion,
    required this.permissionsVersion,
  });

  final int hallId;
  final int layoutVersion;
  final int permissionsVersion;
}

/// Resultado de un mensaje `unsubscribed`.
final class UnsubscribedMessage extends RealtimeMessage {
  const UnsubscribedMessage({required this.hallId});

  final int hallId;
}

/// Envelope `event` reenviado por realtime; el dominio lo interpreta el consumidor.
final class RealtimeEventMessage extends RealtimeMessage {
  const RealtimeEventMessage(this.event);

  final Map<String, dynamic> event;

  String? get kind => event['kind'] is String ? event['kind'] as String : null;
  int? get hallId => event['hallId'] is int ? event['hallId'] as int : null;
  int? get entityId =>
      event['entityId'] is int ? event['entityId'] as int : null;
}

/// Rechazo recuperable del servidor (`HALL_FORBIDDEN`, `UNAVAILABLE`, ...).
final class RealtimeServerErrorMessage extends RealtimeMessage {
  const RealtimeServerErrorMessage(this.error);

  final String error;
}

/// Mensaje ya validado del protocolo realtime.
sealed class RealtimeMessage {
  const RealtimeMessage();
}

/// Motivo tipado de cierre del socket.
enum RealtimeCloseKind {
  normal,
  authentication,
  forbidden,
  timeout,
  restart,
  transport,
}

/// Cierre propagado, incluido el 4401 de autenticación o revocación.
final class RealtimeClose {
  const RealtimeClose(this.code, {this.reason = ''});

  final int code;
  final String reason;

  bool get isAuthenticationFailure => code == 4401;

  RealtimeCloseKind get kind => switch (code) {
    1000 || 1001 => RealtimeCloseKind.normal,
    4401 => RealtimeCloseKind.authentication,
    4403 => RealtimeCloseKind.forbidden,
    4408 => RealtimeCloseKind.timeout,
    1012 => RealtimeCloseKind.restart,
    _ => RealtimeCloseKind.transport,
  };

  @override
  String toString() => 'RealtimeClose($code, "$reason")';
}
