import 'dart:convert';

import 'package:http/http.dart' as http;

import 'device_key.dart';
import 'identity_session.dart';
import 'installation.dart';
import 'session_storage.dart';
import 'transport.dart';

/// No application roles are defined here; the owning client supplies its policy.
class IdentityClient {
  IdentityClient({
    required Uri origin,
    required this.clientName,
    required this.expectedRole,
    required this.storage,
    http.Client? httpClient,
    DateTime Function()? now,
  }) : origin = identityOrigin(origin.toString()),
       _http = httpClient ?? createIdentityTransport(),
       _now = now ?? DateTime.now;

  final Uri origin;
  final String clientName;
  final String expectedRole;
  final SessionStorage storage;
  final http.Client _http;
  final DateTime Function() _now;
  Future<void> _pending = Future.value();
  String get _audience => '$origin|$clientName';

  // One writer per installation, including concurrent login/logout in one app.
  Future<T> _exclusive<T>(Future<T> Function() operation) {
    final result = _pending.then((_) => operation());
    _pending = result.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return result;
  }

  Future<Installation?> _read() async {
    final value = await storage.read();
    if (value == null) return null;
    try {
      return Installation.decode(value, _audience);
    } on FormatException {
      await storage.delete();
      return null;
    }
  }

  Future<IdentitySession> login(String username, String password) => _exclusive(
    () async {
      final installation = await _read() ?? Installation(DeviceKey.generate());
      // Persist key before issuing a token bound to it. Never fall back to RAM.
      await storage.write(installation.encode(_audience));
      final response = await _request(
        'POST',
        '/api/v1/auth/login',
        installation.key,
        body: {
          'username': username.trim().toLowerCase(),
          'password': password,
          'client': clientName,
        },
      );
      final body = _body(response);
      if (body['token_type'] != 'DPoP' || body['token'] is! String) {
        throw const IdentityException('INVALID_RESPONSE');
      }
      final session = _parse(body, body['token'] as String);
      await storage.write(
        Installation(installation.key, token: session.token).encode(_audience),
      );
      return session;
    },
  );

  Future<IdentitySession?> restore() => _exclusive(() async {
    final installation = await _read();
    if (installation?.token == null) return null;
    return _verify(installation!);
  });

  Future<IdentitySession?> verify(String token) => _exclusive(() async {
    final installation = await _read();
    if (installation?.token != token || token.isEmpty) return null;
    return _verify(installation!);
  });

  /// Signs and sends a same-origin resource request with the persisted installation.
  /// The response is untouched: resource owners retain their JSON/error contracts.
  /// Serialization includes the response, so logout cannot race credential use.
  Future<http.Response> authenticatedRequest({
    required String token,
    required String method,
    required String path,
    Map<String, Object?>? body,
  }) => _exclusive(() async {
    final relative = Uri.parse(path);
    if (!path.startsWith('/') ||
        path.startsWith('//') ||
        relative.hasScheme ||
        relative.hasAuthority ||
        relative.hasFragment) {
      throw const FormatException('INVALID_RESOURCE_PATH');
    }
    final installation = await _read();
    if (token.isEmpty || installation?.token != token) {
      throw const IdentityException('INVALID_SESSION', statusCode: 401);
    }
    return _send(method, path, installation!.key, token: token, body: body);
  });

  /// Fresh DPoP headers for a secure request owned by another transport.
  ///
  /// Reads the persisted installation so callers never copy the private key.
  /// It signs `uri` exactly as given (HTTPS or WSS) and does not send anything.
  Future<Map<String, String>> authenticationHeaders({
    required String token,
    required String method,
    required Uri uri,
  }) => _exclusive(() async {
    final installation = await _read();
    if (token.isEmpty || installation?.token != token) {
      throw const IdentityException('INVALID_SESSION', statusCode: 401);
    }
    return {
      'Authorization': 'DPoP $token',
      'DPoP': installation!.key.proof(
        method: method,
        uri: uri,
        token: token,
        now: _now(),
      ),
    };
  });

  Future<IdentitySession?> _verify(Installation installation) async {
    try {
      final response = await _request(
        'GET',
        '/api/v1/auth/session',
        installation.key,
        token: installation.token,
      );
      return _parse(_body(response), installation.token!);
    } on IdentityException catch (error) {
      if (error.statusCode != 401 && error.statusCode != 403) rethrow;
      await storage.delete();
      return null;
    }
  }

  Future<void> logout(String token) => _exclusive(() async {
    final installation = await _read();
    if (installation?.token != token || token.isEmpty) return;
    try {
      await _request(
        'POST',
        '/api/v1/auth/logout',
        installation!.key,
        token: token,
      );
    } on Object {
      // Best effort remote notification, not global revocation.
    } finally {
      // Errors deleting secure storage are not hidden as successful deletion.
      await storage.delete();
    }
  });

  IdentitySession _parse(Map<String, dynamic> body, String token) =>
      IdentitySession.parse(
        body,
        token: token,
        expectedRole: expectedRole,
        now: _now(),
      );

  Map<String, dynamic> _body(http.Response response) {
    try {
      final body = jsonDecode(response.body);
      if (body is Map<String, dynamic>) return body;
    } on FormatException {
      // Malformed upstream data is not an authentication rejection.
    }
    throw const IdentityException('INVALID_RESPONSE');
  }

  Future<http.Response> _request(
    String method,
    String path,
    DeviceKey key, {
    String? token,
    Map<String, Object?>? body,
  }) async {
    final response = await _send(method, path, key, token: token, body: body);
    if (response.statusCode == 200 || response.statusCode == 204) {
      return response;
    }
    String? code;
    try {
      final value = jsonDecode(response.body);
      if (value is Map<String, dynamic> && value['error'] is String) {
        code = value['error'] as String;
      }
    } on FormatException {
      // Gateways need not return JSON on unavailability.
    }
    throw IdentityException(
      code ?? 'HTTP_${response.statusCode}',
      statusCode: response.statusCode,
    );
  }

  Future<http.Response> _send(
    String method,
    String path,
    DeviceKey key, {
    String? token,
    Map<String, Object?>? body,
  }) async {
    final uri = origin.resolve(path);
    final request = http.Request(method, uri)
      ..followRedirects = false
      ..headers.addAll({
        'Accept': 'application/json',
        'DPoP': key.proof(method: method, uri: uri, token: token, now: _now()),
        if (token != null) ...{
          'Authorization': 'DPoP $token',
          'X-Prometeo-Client': clientName,
        },
      });
    if (body != null) {
      request.headers['Content-Type'] = 'application/json';
      request.body = jsonEncode(body);
    }
    http.Response response;
    try {
      response = await _http
          .send(request)
          .then(http.Response.fromStream)
          .timeout(const Duration(seconds: 10));
    } on Object {
      throw const IdentityException('SERVER_UNAVAILABLE');
    }
    return response;
  }
}
