part of 'realtime_api.dart';

/// Ruta fija del upgrade WSS.
const realtimePath = '/api/v1/realtime';

/// Variables de compilación del cliente operativo.
const _defaultRealtimeOrigin = String.fromEnvironment(
  'REALTIME_PUBLIC_ORIGIN',
  defaultValue: 'wss://localhost:9443',
);
const _caCertificateBase64 = String.fromEnvironment('PROMETEO_CA_CERT_BASE64');

/// Origen externo `wss://host[:puerto]`, sin path, query ni credenciales.
Uri realtimeOrigin([String value = _defaultRealtimeOrigin]) {
  final uri = Uri.parse(value.trim());
  if (uri.scheme != 'wss' ||
      uri.host.isEmpty ||
      uri.userInfo.isNotEmpty ||
      (uri.path.isNotEmpty && uri.path != '/') ||
      uri.hasQuery ||
      uri.hasFragment) {
    throw const FormatException('INVALID_REALTIME_PUBLIC_ORIGIN');
  }
  return uri.replace(path: '');
}

/// Socket mínimo que permite probar el protocolo sin red.
abstract interface class RealtimeSocket {
  Stream<Object?> get messages;
  int? get closeCode;
  String? get closeReason;
  void send(String message);
  Future<void> close([int code = 1000, String reason = '']);
}

/// Inyectable en pruebas; por defecto usa `dart:io WebSocket.connect`.
typedef RealtimeConnector =
    Future<RealtimeSocket> Function(
      Uri uri,
      Map<String, String> headers,
      HttpClient? client,
    );

/// Conexión WSS autenticada por DPoP, con suscripciones por salón.
final class RealtimeClient {
  RealtimeClient({
    IdentityClient? identity,
    Uri? origin,
    RealtimeConnector? connector,
    HttpClient? httpClient,
    this.connectTimeout = const Duration(seconds: 10),
  }) : identity = identity ?? clientIdentity,
       origin = realtimeOrigin(
         (origin ?? Uri.parse(_defaultRealtimeOrigin)).toString(),
       ),
       _connector = connector ?? _connectWebSocket,
       _httpClient = httpClient,
       _ownsHttpClient = httpClient == null;

  /// Instancia única del cliente operativo; no crea otra sesión ni otra clave.
  final IdentityClient identity;
  final Uri origin;
  final Duration connectTimeout;
  final RealtimeConnector _connector;
  final bool _ownsHttpClient;

  final _messages = StreamController<RealtimeMessage>.broadcast();
  final _failures = StreamController<RealtimeException>.broadcast();
  final _closes = StreamController<RealtimeClose>.broadcast();

  HttpClient? _httpClient;
  RealtimeSocket? _socket;
  StreamSubscription<Object?>? _subscription;
  bool _closed = false;
  bool _disposed = false;

  Stream<RealtimeMessage> get messages => _messages.stream;

  /// Solo envelopes `event`, ya validados por el parser estricto.
  Stream<RealtimeEventMessage> get events => messages
      .where((message) => message is RealtimeEventMessage)
      .cast<RealtimeEventMessage>();
  Stream<RealtimeException> get failures => _failures.stream;
  Stream<RealtimeClose> get closes => _closes.stream;
  bool get isConnected => _socket != null;

  /// Abre el socket firmando exactamente `wss://<host>/api/v1/realtime`.
  Future<void> connect(String token) async {
    if (_disposed) throw const RealtimeStateException('CLIENT_DISPOSED');
    if (_socket != null) {
      throw const RealtimeStateException('ALREADY_CONNECTED');
    }

    final endpoint = origin.resolve(realtimePath);
    final Map<String, String> headers;
    try {
      headers = await identity.authenticationHeaders(
        token: token,
        method: 'GET',
        uri: endpoint,
      );
    } on IdentityException catch (error) {
      throw RealtimeAuthenticationException(error.code);
    } on FormatException catch (error) {
      throw RealtimeAuthenticationException(error.message);
    }
    if (_disposed) throw const RealtimeStateException('CLIENT_DISPOSED');

    final RealtimeSocket socket;
    var timedOut = false;
    try {
      final connecting =
          _connector(
            endpoint,
            headers,
            _httpClient ??= _createHttpClient(),
          ).then((value) {
            if (timedOut || _disposed) {
              unawaited(value.close(1000, 'Obsolete connection'));
            }
            return value;
          });
      socket = await connecting.timeout(
        connectTimeout,
        onTimeout: () {
          timedOut = true;
          throw TimeoutException('Realtime connect timed out', connectTimeout);
        },
      );
    } on Object catch (error) {
      throw RealtimeConnectionException('$error');
    }
    if (_disposed) {
      await socket.close(1000, 'Client closed');
      throw const RealtimeStateException('CLIENT_DISPOSED');
    }

    _socket = socket;
    _closed = false;
    _subscription = socket.messages.listen(
      (raw) {
        if (identical(_socket, socket)) _receive(raw);
      },
      onError: (Object error, StackTrace trace) {
        if (identical(_socket, socket)) _socketError(error, trace);
      },
      onDone: () {
        if (identical(_socket, socket)) _socketDone();
      },
    );
  }

  void subscribe(int hallId) => _send('subscribe', hallId);

  void unsubscribe(int hallId) => _send('unsubscribe', hallId);

  Future<void> close([int code = 1000, String reason = 'Client closed']) async {
    final socket = _socket;
    _socket = null;
    if (socket == null) return;
    await _subscription?.cancel();
    _subscription = null;
    try {
      await socket.close(code, reason);
    } on Object {
      // A socket that already failed still propagates the local close below.
    }
    _emitClose(RealtimeClose(code, reason: reason));
  }

  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    await _subscription?.cancel();
    await close();
    if (_ownsHttpClient) _httpClient?.close(force: true);
    await _messages.close();
    await _failures.close();
    await _closes.close();
  }

  void _send(String type, int hallId) {
    if (_socket == null) throw const RealtimeStateException('NOT_CONNECTED');
    if (hallId <= 0) throw const RealtimeStateException('INVALID_HALL_ID');
    _socket!.send(jsonEncode({'type': type, 'hallId': hallId}));
  }

  void _receive(Object? raw) {
    try {
      final message = _parse(raw);
      if (message != null && !_messages.isClosed) _messages.add(message);
    } on RealtimeProtocolException catch (error) {
      if (!_failures.isClosed) _failures.add(error);
    }
  }

  RealtimeMessage? _parse(Object? raw) {
    if (raw is! String) {
      throw const RealtimeProtocolException('BINARY_FRAME');
    }
    if (utf8.encode(raw).length > 4096) {
      throw const RealtimeProtocolException('MESSAGE_TOO_LARGE');
    }
    final Object? decoded;
    try {
      decoded = jsonDecode(raw);
    } on FormatException {
      throw const RealtimeProtocolException('INVALID_JSON');
    }
    if (decoded is! Map<String, dynamic> || decoded['type'] is! String) {
      throw const RealtimeProtocolException('INVALID_MESSAGE');
    }
    final type = decoded['type'] as String;
    switch (type) {
      case 'subscribed':
        _requireKeys(decoded, const {
          'type',
          'hallId',
          'layoutVersion',
          'permissionsVersion',
        });
        return SubscribedMessage(
          hallId: _positiveInt(decoded['hallId']),
          layoutVersion: _version(decoded['layoutVersion']),
          permissionsVersion: _version(decoded['permissionsVersion']),
        );
      case 'unsubscribed':
        _requireKeys(decoded, const {'type', 'hallId'});
        return UnsubscribedMessage(hallId: _positiveInt(decoded['hallId']));
      case 'event':
        _requireKeys(decoded, const {'type', 'event'});
        final event = decoded['event'];
        if (event is! Map<String, dynamic>) {
          throw const RealtimeProtocolException('INVALID_MESSAGE');
        }
        return RealtimeEventMessage(Map.unmodifiable(event));
      case 'error':
        _requireKeys(decoded, const {'type', 'error'});
        final error = decoded['error'];
        if (error is! String || error.isEmpty) {
          throw const RealtimeProtocolException('INVALID_MESSAGE');
        }
        return RealtimeServerErrorMessage(error);
      case 'pong':
        _requireKeys(decoded, const {'type'});
        return null;
      default:
        throw const RealtimeProtocolException('UNKNOWN_MESSAGE');
    }
  }

  void _requireKeys(Map<String, dynamic> value, Set<String> expected) {
    if (value.length != expected.length || !expected.every(value.containsKey)) {
      throw const RealtimeProtocolException('INVALID_MESSAGE');
    }
  }

  int _positiveInt(Object? value) {
    if (value is! int || value <= 0) {
      throw const RealtimeProtocolException('INVALID_MESSAGE');
    }
    return value;
  }

  int _version(Object? value) {
    if (value is! int || value < 0) {
      throw const RealtimeProtocolException('INVALID_MESSAGE');
    }
    return value;
  }

  void _socketError(Object error, StackTrace stackTrace) {
    if (!_failures.isClosed) {
      _failures.add(RealtimeConnectionException('$error'));
    }
    unawaited(close(1000, 'Transport failure'));
  }

  void _socketDone() {
    final socket = _socket;
    if (socket == null) return;
    _socket = null;
    _emitClose(
      RealtimeClose(socket.closeCode ?? 1006, reason: socket.closeReason ?? ''),
    );
  }

  void _emitClose(RealtimeClose close) {
    if (_closed) return;
    _closed = true;
    if (!_closes.isClosed) _closes.add(close);
  }

  HttpClient? _createHttpClient() {
    if (_caCertificateBase64.isEmpty) return null;
    final context = SecurityContext(withTrustedRoots: true)
      ..setTrustedCertificatesBytes(base64.decode(_caCertificateBase64));
    return HttpClient(context: context);
  }
}

Future<RealtimeSocket> _connectWebSocket(
  Uri uri,
  Map<String, String> headers,
  HttpClient? client,
) async {
  final socket = await WebSocket.connect(
    uri.toString(),
    headers: headers,
    customClient: client,
  );
  return _IoRealtimeSocket(socket);
}

final class _IoRealtimeSocket implements RealtimeSocket {
  _IoRealtimeSocket(this._socket);

  final WebSocket _socket;

  @override
  Stream<Object?> get messages => _socket;

  @override
  int? get closeCode => _socket.closeCode;

  @override
  String? get closeReason => _socket.closeReason;

  @override
  void send(String message) => _socket.add(message);

  @override
  Future<void> close([int code = 1000, String reason = '']) async {
    await _socket.close(code, reason);
  }
}
