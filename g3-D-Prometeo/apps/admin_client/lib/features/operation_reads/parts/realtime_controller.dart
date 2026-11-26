import 'dart:async';
import 'dart:convert';

import '../../../services/realtime_api/realtime_api.dart';
import 'realtime_events.dart';
import 'recovery_controller.dart';

/// Estado de la conexión en vivo que la vista muestra de forma discreta.
enum OperationRealtimeConnection {
  offline,
  connecting,
  live,
  authenticationRequired,
}

/// Aviso accionable que la vista traduce y muestra sin toast.
enum OperationRealtimeNotice {
  transportFailure,
  subscriptionUnavailable,
  authentication,
}

/// Ciclo de vida de `RealtimeClient` para la vista de operación.
///
/// Conecta al seleccionar el primer salón, cambia de suscripción al cambiar de
/// salón y cierra el cliente al liberarse. Reconecta con backoff acotado sin
/// refresh; solo `subscribed` confirma que el servidor validó la suscripción.
class OperationRealtimeController {
  OperationRealtimeController({
    required this.token,
    RealtimeClient? client,
    this.onEvent,
    this.onSubscribed,
    this.onState,
    this.onSelectionLost,
    this.onPermissionsUnavailable,
    this.onDisconnected,
    this.onAuthenticationRequired,
    RecoveryScheduler? schedule,
    DateTime Function()? now,
  }) : _client = client ?? RealtimeClient(),
       _schedule = schedule ?? Timer.new,
       _now = now ?? DateTime.now {
    _messages = _client.messages.listen(_handleMessage);
    _closes = _client.closes.listen(_handleClose);
    _failures = _client.failures.listen(_handleFailure);
  }

  final String token;
  final void Function(OperationRealtimeEvent event)? onEvent;
  final void Function(int hallId, int layoutVersion, int permissionsVersion)?
  onSubscribed;
  final void Function()? onState;
  final void Function()? onSelectionLost;
  final void Function()? onPermissionsUnavailable;
  final void Function()? onDisconnected;
  final void Function()? onAuthenticationRequired;
  final RecoveryScheduler _schedule;
  Timer? _retry;
  Timer? _expiry;
  final DateTime Function() _now;
  int _attempt = 0;

  final RealtimeClient _client;
  late final StreamSubscription<RealtimeMessage> _messages;
  late final StreamSubscription<RealtimeClose> _closes;
  late final StreamSubscription<RealtimeException> _failures;

  OperationRealtimeConnection _connection = OperationRealtimeConnection.offline;
  OperationRealtimeNotice? _notice;
  int? _desiredHallId;
  int? _subscribedHallId;
  bool _syncing = false;
  bool _syncPending = false;
  bool _disposed = false;

  OperationRealtimeConnection get connection => _connection;
  OperationRealtimeNotice? get notice => _notice;
  bool get canRetry =>
      _notice != null &&
      _connection != OperationRealtimeConnection.authenticationRequired &&
      _desiredHallId != null;

  /// Selecciona el salón cuyo layout se está mostrando.
  void select(int hallId) {
    if (_disposed ||
        hallId <= 0 ||
        _connection == OperationRealtimeConnection.authenticationRequired) {
      return;
    }
    _retry?.cancel();
    _attempt = 0;
    _desiredHallId = hallId;
    _watchExpiry();
    unawaited(_sync());
  }

  /// Deja de estar suscrito sin cerrar el socket (el salón ya no se muestra).
  void clearSelection() {
    if (_disposed) return;
    _desiredHallId = null;
    _retry?.cancel();
    _expiry?.cancel();
    _attempt = 0;
    final previous = _subscribedHallId;
    _subscribedHallId = null;
    if (previous != null && _client.isConnected) {
      try {
        _client.unsubscribe(previous);
      } on Object {
        // The socket may have closed already; the close event drives the UI.
      }
    }
    if (_connection != OperationRealtimeConnection.authenticationRequired) {
      _setState(OperationRealtimeConnection.offline, notice: null);
    }
  }

  /// Reintento manual tras un fallo de transporte o de suscripción.
  void retry() {
    if (_disposed ||
        !canRetry ||
        _connection == OperationRealtimeConnection.authenticationRequired) {
      return;
    }
    _notice = null;
    _retry?.cancel();
    _notify();
    unawaited(_sync());
  }

  void resubscribe() {
    if (_disposed ||
        _connection == OperationRealtimeConnection.authenticationRequired) {
      return;
    }
    onDisconnected?.call();
    _subscribedHallId = null;
    unawaited(_sync());
  }

  Future<void> _sync() async {
    if (_disposed) return;
    if (_syncing) {
      _syncPending = true;
      return;
    }
    _syncing = true;
    try {
      do {
        _syncPending = false;
        await _syncOnce();
      } while (_syncPending && !_disposed);
    } finally {
      _syncing = false;
    }
  }

  Future<void> _syncOnce() async {
    while (!_disposed) {
      final target = _desiredHallId;
      if (target == null ||
          _connection == OperationRealtimeConnection.authenticationRequired) {
        return;
      }
      if (_expired) {
        _failAuthentication();
        return;
      }
      if (!_client.isConnected) {
        _setState(OperationRealtimeConnection.connecting, notice: null);
        try {
          await _client.connect(token);
        } on RealtimeAuthenticationException {
          _failAuthentication();
          return;
        } on Object {
          _failTransport();
          return;
        }
        if (_disposed) return;
        if (_desiredHallId != target) continue;
      }
      if (_subscribedHallId == target) {
        return;
      }
      final previous = _subscribedHallId;
      if (previous != null) {
        try {
          _client.unsubscribe(previous);
        } on Object {
          // A closed socket is already degraded; subscribing below reports it.
        }
        _subscribedHallId = null;
      }
      try {
        _client.subscribe(target);
        _subscribedHallId = target;
        _setState(OperationRealtimeConnection.connecting, notice: null);
      } on Object {
        _failTransport();
      }
      return;
    }
  }

  void _handleMessage(RealtimeMessage message) {
    if (_disposed ||
        _connection == OperationRealtimeConnection.authenticationRequired) {
      return;
    }
    switch (message) {
      case SubscribedMessage():
        if (message.hallId == _desiredHallId) {
          _attempt = 0;
          _retry?.cancel();
          onSubscribed?.call(
            message.hallId,
            message.layoutVersion,
            message.permissionsVersion,
          );
          _setState(OperationRealtimeConnection.live, notice: null);
        }
      case RealtimeEventMessage():
        final event = OperationRealtimeEvent.tryParse(message.event);
        if (event != null) onEvent?.call(event);
      case RealtimeServerErrorMessage():
        _handleServerError(message.error);
      case UnsubscribedMessage():
        break;
    }
  }

  void _handleServerError(String error) {
    if (error == 'HALL_FORBIDDEN' || error == 'HALL_NOT_FOUND') {
      _desiredHallId = null;
      _subscribedHallId = null;
      _setState(OperationRealtimeConnection.offline, notice: null);
      onSelectionLost?.call();
      return;
    }
    if (error == 'PERMISSIONS_UNAVAILABLE') {
      _subscribedHallId = null;
      _setState(
        OperationRealtimeConnection.offline,
        notice: OperationRealtimeNotice.subscriptionUnavailable,
      );
      onPermissionsUnavailable?.call();
      return;
    }
    if (error == 'UNAVAILABLE') {
      _subscribedHallId = null;
      onDisconnected?.call();
      _setState(
        OperationRealtimeConnection.offline,
        notice: OperationRealtimeNotice.subscriptionUnavailable,
      );
      _scheduleRetry();
    }
  }

  void _handleClose(RealtimeClose close) {
    if (_disposed) return;
    _subscribedHallId = null;
    if (close.isAuthenticationFailure) {
      _failAuthentication();
    } else {
      _failTransport();
    }
  }

  void _handleFailure(RealtimeException error) {
    if (_disposed) return;
    if (error is RealtimeConnectionException) {
      unawaited(_client.close());
      _failTransport();
    }
  }

  void _failAuthentication() {
    if (_disposed ||
        _connection == OperationRealtimeConnection.authenticationRequired) {
      return;
    }
    _retry?.cancel();
    _expiry?.cancel();
    unawaited(_client.close());
    _subscribedHallId = null;
    onAuthenticationRequired?.call();
    _setState(
      OperationRealtimeConnection.authenticationRequired,
      notice: OperationRealtimeNotice.authentication,
    );
  }

  DateTime? get _expiresAt {
    try {
      final parts = token.split('.');
      if (parts.length != 3) return null;
      final claims = jsonDecode(
        utf8.decode(base64Url.decode(base64Url.normalize(parts[1]))),
      );
      final exp = claims is Map ? claims['exp'] : null;
      return exp is int
          ? DateTime.fromMillisecondsSinceEpoch(exp * 1000, isUtc: true)
          : null;
    } on FormatException {
      return null;
    }
  }

  bool get _expired {
    final expiry = _expiresAt;
    return expiry != null && !_now().isBefore(expiry);
  }

  void _watchExpiry() {
    _expiry?.cancel();
    final expiry = _expiresAt;
    if (expiry == null) return;
    if (_expired) {
      _failAuthentication();
      return;
    }
    _expiry = _schedule(expiry.difference(_now()), _failAuthentication);
  }

  void _failTransport() {
    if (_disposed ||
        _connection == OperationRealtimeConnection.authenticationRequired) {
      return;
    }
    _subscribedHallId = null;
    onDisconnected?.call();
    _setState(
      OperationRealtimeConnection.offline,
      notice: OperationRealtimeNotice.transportFailure,
    );
    _scheduleRetry();
  }

  void _scheduleRetry() {
    if (!_disposed &&
        _connection != OperationRealtimeConnection.authenticationRequired &&
        _desiredHallId != null &&
        _retry?.isActive != true) {
      final seconds = [1, 2, 4, 8, 16, 30][_attempt.clamp(0, 5)];
      _attempt++;
      _retry = _schedule(Duration(seconds: seconds), () {
        unawaited(_sync());
      });
    }
  }

  void _setState(
    OperationRealtimeConnection connection, {
    OperationRealtimeNotice? notice,
  }) {
    if (_connection == connection && _notice == notice) return;
    _connection = connection;
    _notice = notice;
    _notify();
  }

  void _notify() {
    if (!_disposed) onState?.call();
  }

  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    _retry?.cancel();
    _expiry?.cancel();
    _desiredHallId = null;
    await _messages.cancel();
    await _closes.cancel();
    await _failures.cancel();
    await _client.dispose();
  }
}
