import 'dart:async';

import 'operation_api/operation_api.dart';
import 'realtime_api/realtime_api.dart';

/// Mensaje realtime ya traducido para el dashboard administrativo.
///
/// La API se conserva para no cambiar a sus consumidores. Los eventos nuevos
/// llegan con `type = event.kind`, `hallId`, `resource`, `version` y `payload`
/// construidos desde el envelope de operación. `changesCatalog` sigue existiendo
/// por compatibilidad, pero el realtime nuevo no reenvía eventos de catálogo.
class AdminRealtimeMessage {
  const AdminRealtimeMessage({
    required this.type,
    this.hallId,
    this.resource,
    this.version,
    this.mutationId,
    this.payload = const {},
    this.staleResources = const {},
  });

  final String type;
  final int? hallId;
  final String? resource;
  final int? version;
  final String? mutationId;
  final Map<String, dynamic> payload;
  final Set<String> staleResources;

  bool get changesCatalog =>
      type.startsWith('catalog.') ||
      type == 'hall.catalog.changed' ||
      (type == 'realtime.resync-required' &&
          staleResources.contains('catalog'));

  /// Pedidos, salón y empleado cambian el historial de actividad reciente.
  bool get changesActivity =>
      type == 'activity.created' ||
      _changesOperationOverview ||
      (type == 'realtime.resync-required' &&
          staleResources.contains('activity'));

  /// Pedidos, salón y empleado afectan a las métricas del overview.
  bool get changesDashboard =>
      type == 'dashboard.changed' ||
      _changesOperationOverview ||
      (type == 'realtime.resync-required' &&
          staleResources.contains('dashboard'));

  bool get _changesOperationOverview =>
      type.startsWith('order.') ||
      type == 'hall.created' ||
      type == 'hall.hidden' ||
      type == 'hall.shown' ||
      type.startsWith('employee.');
}

/// Inyectable en pruebas para no depender de temporizadores reales.
typedef AdminRealtimeScheduler =
    Timer Function(Duration delay, void Function() run);

/// Ciclo de vida del WSS administrativo sobre [RealtimeClient].
///
/// Al arrancar carga los salones visibles con [OperationApi.halls], conecta con
/// DPoP y se suscribe a cada salón. Cada reconexión firma una prueba nueva; un
/// `4401` o [dispose] detienen los reintentos. No hay eventos globales ni una
/// suscripción administrativa única: el servicio realtime solo entrega eventos
/// de los salones suscritos.
class AdminRealtimeService {
  AdminRealtimeService(
    this.token, {
    RealtimeClient? realtime,
    OperationApi? api,
    AdminRealtimeScheduler? schedule,
  }) : _realtime = realtime ?? RealtimeClient(),
       _api = api ?? OperationApi(token: token),
       _schedule = schedule ?? Timer.new {
    _messages = _realtime.messages.listen(_handleMessage);
    _closes = _realtime.closes.listen(_handleClose);
    _failures = _realtime.failures.listen(_handleFailure);
  }

  final String token;
  final RealtimeClient _realtime;
  final OperationApi _api;
  final AdminRealtimeScheduler _schedule;

  final _out = StreamController<AdminRealtimeMessage>.broadcast();
  late final StreamSubscription<RealtimeMessage> _messages;
  late final StreamSubscription<RealtimeClose> _closes;
  late final StreamSubscription<RealtimeException> _failures;

  final _desiredHalls = <int>{};
  final _subscribedHalls = <int>{};
  Timer? _retry;
  int _attempt = 0;
  bool _started = false;
  bool _closed = false;
  bool _authenticationFailed = false;
  bool _syncing = false;
  bool _syncPending = false;

  Stream<AdminRealtimeMessage> get messages => _out.stream;

  Future<void> start() async {
    if (_closed || _started) return;
    _started = true;
    if (token.isEmpty) return;
    await _synchronize();
  }

  /// Recarga los salones y ajusta las suscripciones sin cerrar el socket.
  ///
  /// El contrato realtime no tiene un canal global de salones: un salón nuevo
  /// solo se descubre al volver a leer `halls()` (arranque, reconexión o esta
  /// llamada).
  Future<void> refreshHalls() {
    if (_closed || _authenticationFailed || token.isEmpty) {
      return Future<void>.value();
    }
    return _synchronize();
  }

  Future<void> _synchronize() async {
    if (_closed || _authenticationFailed) return;
    if (_syncing) {
      _syncPending = true;
      return;
    }
    _syncing = true;
    try {
      do {
        _syncPending = false;
        await _syncOnce();
      } while (_syncPending && !_closed && !_authenticationFailed);
    } finally {
      _syncing = false;
    }
  }

  Future<void> _syncOnce() async {
    final List<HallSummary> halls;
    try {
      halls = await _api.halls();
    } on Object {
      if (!_closed) _scheduleRetry();
      return;
    }
    if (_closed || _authenticationFailed) return;

    _applyHalls({
      for (final hall in halls)
        if (!hall.hidden) hall.id,
    });

    if (!_realtime.isConnected) {
      try {
        await _realtime.connect(token);
      } on RealtimeAuthenticationException {
        _failAuthentication();
        return;
      } on Object {
        if (!_closed) _scheduleRetry();
        return;
      }
      if (_closed) return;
      _subscribedHalls.clear();
    }
    _ensureSubscriptions();
  }

  void _applyHalls(Set<int> visible) {
    final removed = _desiredHalls.difference(visible);
    _desiredHalls
      ..clear()
      ..addAll(visible);
    for (final hallId in removed) {
      _unsubscribe(hallId);
    }
    if (!_realtime.isConnected) return;
    for (final hallId in visible.difference(_subscribedHalls)) {
      if (!_subscribe(hallId)) return;
    }
  }

  void _ensureSubscriptions() {
    if (!_realtime.isConnected) return;
    for (final hallId in _subscribedHalls.toList()) {
      if (!_desiredHalls.contains(hallId)) _unsubscribe(hallId);
    }
    for (final hallId in _desiredHalls) {
      if (_subscribedHalls.contains(hallId)) continue;
      if (!_subscribe(hallId)) return;
    }
  }

  bool _subscribe(int hallId) {
    try {
      _realtime.subscribe(hallId);
      _subscribedHalls.add(hallId);
      return true;
    } on Object {
      _transportLost();
      return false;
    }
  }

  void _unsubscribe(int hallId) {
    _subscribedHalls.remove(hallId);
    if (!_realtime.isConnected) return;
    try {
      _realtime.unsubscribe(hallId);
    } on Object {
      _transportLost();
    }
  }

  void _handleMessage(RealtimeMessage message) {
    if (_closed) return;
    switch (message) {
      case SubscribedMessage():
        _attempt = 0;
        _retry?.cancel();
        _retry = null;
      case RealtimeEventMessage():
        _handleEvent(message.event);
      case RealtimeServerErrorMessage():
        _handleServerError(message.error);
      case UnsubscribedMessage():
        break;
    }
  }

  void _handleEvent(Map<String, dynamic> event) {
    final kind = event['kind'];
    if (kind is! String || kind.isEmpty) return;
    final hallId = _asInt(event['hallId']);

    if (hallId != null) {
      if (kind == 'hall.hidden') {
        _desiredHalls.remove(hallId);
        _unsubscribe(hallId);
      } else if (kind == 'hall.created' || kind == 'hall.shown') {
        _desiredHalls.add(hallId);
      }
    }

    _emit(
      AdminRealtimeMessage(
        type: kind,
        hallId: hallId,
        resource: _resourceFor(event, kind),
        version: _versionFor(event, kind),
        mutationId: event['mutationId'] is String
            ? event['mutationId'] as String
            : null,
        payload: Map<String, dynamic>.from(event),
      ),
    );

    if (kind == 'hall.created' || kind == 'hall.shown') {
      unawaited(refreshHalls());
    }
  }

  void _handleServerError(String error) {
    if (_closed) return;
    if (error == 'UNAVAILABLE' ||
        error == 'PERMISSIONS_UNAVAILABLE' ||
        error == 'HALL_FORBIDDEN' ||
        error == 'HALL_NOT_FOUND') {
      _subscribedHalls.clear();
      _scheduleRetry();
    }
  }

  void _handleClose(RealtimeClose close) {
    _subscribedHalls.clear();
    if (_closed || _authenticationFailed) return;
    if (close.isAuthenticationFailure) {
      _failAuthentication();
      return;
    }
    _scheduleRetry();
  }

  void _handleFailure(RealtimeException error) {
    if (_closed || _authenticationFailed) return;
    if (error is RealtimeAuthenticationException) {
      _failAuthentication();
      return;
    }
    if (error is RealtimeConnectionException) {
      _transportLost();
    }
  }

  void _transportLost() {
    if (_closed || _authenticationFailed) return;
    _subscribedHalls.clear();
    _scheduleRetry();
  }

  void _failAuthentication() {
    if (_closed || _authenticationFailed) return;
    _authenticationFailed = true;
    _retry?.cancel();
    _retry = null;
    _subscribedHalls.clear();
    unawaited(_realtime.close());
  }

  void _scheduleRetry() {
    if (_closed || _authenticationFailed || _retry?.isActive == true) return;
    const seconds = [1, 2, 4, 8, 16, 30];
    final delay = seconds[_attempt.clamp(0, seconds.length - 1)];
    _attempt++;
    _retry = _schedule(Duration(seconds: delay), () {
      _retry = null;
      unawaited(_synchronize());
    });
  }

  void _emit(AdminRealtimeMessage message) {
    if (!_out.isClosed) _out.add(message);
  }

  Future<void> dispose() async {
    if (_closed) return;
    _closed = true;
    _retry?.cancel();
    _retry = null;
    _desiredHalls.clear();
    _subscribedHalls.clear();
    await _messages.cancel();
    await _closes.cancel();
    await _failures.cancel();
    await _realtime.dispose();
    await _out.close();
  }
}

String _resourceFor(Map<String, dynamic> event, String kind) {
  final explicit = event['resource'];
  if (explicit is String && explicit.isNotEmpty) return explicit;
  final separator = kind.indexOf('.');
  return separator > 0 ? kind.substring(0, separator) : kind;
}

int? _versionFor(Map<String, dynamic> event, String kind) {
  final explicit = _asInt(event['version']);
  if (explicit != null) return explicit;
  final separator = kind.indexOf('.');
  final resource = separator > 0 ? kind.substring(0, separator) : kind;
  return switch (resource) {
    'order' => _asInt(event['ordersVersion']),
    'hall' || 'employee' || 'catalog' => _asInt(event['permissionsVersion']),
    _ => _asInt(event['layoutVersion']),
  };
}

int? _asInt(Object? value) => value is int
    ? value
    : value is num
    ? value.toInt()
    : int.tryParse('$value');
