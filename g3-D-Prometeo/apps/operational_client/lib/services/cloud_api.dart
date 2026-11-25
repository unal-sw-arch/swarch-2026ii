import 'dart:convert';
import 'dart:math' as math;

import 'package:http/http.dart' as http;
import 'package:device_auth/device_auth.dart';

/// Historical name retained for domain APIs; identity now uses the local gateway.
Uri get cloudApiOrigin => identityOrigin();

Uri cloudApiUri(String path) => cloudApiOrigin.resolve(path);

Uri cloudWebSocketUri(String path) {
  final uri = cloudApiUri(path);
  return uri.replace(scheme: uri.scheme == 'https' ? 'wss' : 'ws');
}

/// Realtime endpoint URI carrying the session token as a query parameter.
///
/// Browsers cannot set custom headers on the WebSocket handshake, so the token
/// travels as `access_token`. The Worker accepts it as an alternative to the
/// Authorization header. Over `wss` the query string is encrypted in transit.
Uri cloudRealtimeUri(String token) {
  final uri = cloudWebSocketUri('/api/v1/realtime');
  return uri.replace(
    queryParameters: {...uri.queryParameters, 'access_token': token},
  );
}

Future<void> verifyCloudApiIsRunning() async {
  final client = createIdentityTransport();
  late http.Response response;
  try {
    response = await client
        .get(cloudApiUri('/health'), headers: {'Accept': 'application/json'})
        .timeout(const Duration(seconds: 8));
  } finally {
    client.close();
  }
  if (response.statusCode != 200) {
    throw HttpException('HTTP_${response.statusCode}');
  }
  final decoded = jsonDecode(response.body);
  if (decoded is! Map<String, dynamic> || decoded['status'] != 'ok') {
    throw const FormatException('INVALID_HEALTH_RESPONSE');
  }
}

/// Minimal replacement for `dart:io`'s HttpException so error messages stay the
/// same without pulling in `dart:io` (unavailable on web).
class HttpException implements Exception {
  const HttpException(this.message);
  final String message;

  @override
  String toString() => 'HttpException: $message';
}

String newIdempotencyKey() {
  final source = math.Random.secure();
  final random = List<int>.generate(18, (_) => source.nextInt(256));
  final key = 'flutter-${base64Url.encode(random).replaceAll('=', '')}';
  _localMutationIds.add(key);
  if (_localMutationIds.length > 256) {
    _localMutationIds.remove(_localMutationIds.first);
  }
  return key;
}

final _localMutationIds = <String>{};

bool isLocalMutation(String? mutationId) =>
    mutationId != null && _localMutationIds.contains(mutationId);
