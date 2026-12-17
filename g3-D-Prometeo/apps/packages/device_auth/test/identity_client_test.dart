import 'dart:convert';

import 'package:device_auth/device_auth.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'support/memory_storage.dart';

Map<String, dynamic> claims(http.Request request) =>
    jsonDecode(
          utf8.decode(
            base64Url.decode(
              base64Url.normalize(request.headers['DPoP']!.split('.')[1]),
            ),
          ),
        )
        as Map<String, dynamic>;

void main() {
  late MemoryStorage storage;
  late IdentityClient client;
  late List<http.Request> requests;
  var role = 'waiter';
  var tokenType = 'DPoP';
  var status = 200;
  var offline = false;
  var expired = false;
  final now = DateTime.utc(2026, 11, 24);
  setUp(() {
    storage = MemoryStorage();
    requests = [];
    role = 'waiter';
    tokenType = 'DPoP';
    status = 200;
    offline = false;
    expired = false;
    client = IdentityClient(
      origin: Uri.parse('https://example.test:8443'),
      clientName: 'operational',
      expectedRole: 'waiter',
      storage: storage,
      now: () => now,
      httpClient: MockClient((request) async {
        requests.add(request);
        if (offline) throw http.ClientException('offline');
        if (status != 200) return http.Response('{"error":"REJECTED"}', status);
        if (request.url.path.endsWith('/logout')) return http.Response('', 204);
        return http.Response(
          jsonEncode({
            if (request.url.path.endsWith('/login')) ...{
              'token': 'opaque-signed-on-server',
              'token_type': tokenType,
            },
            'expiresAt': now
                .add(Duration(hours: expired ? -1 : 12))
                .toIso8601String(),
            'user': {
              'id': 7,
              'fullName': 'Employee',
              'username': 'employee',
              'role': role,
            },
          }),
          200,
        );
      }),
    );
  });

  test(
    'login persists key and DPoP token in one record; restore calls server',
    () async {
      final session = await client.login(' Employee ', 'password unmodified ');
      expect(session.user['role'], 'waiter');
      expect(jsonDecode(requests.single.body), {
        'username': 'employee',
        'password': 'password unmodified ',
        'client': 'operational',
      });
      expect(claims(requests.single).containsKey('ath'), isFalse);
      final record = storage.value;
      expect(record, contains('opaque-signed-on-server'));
      final restored = await client.restore();
      expect(restored?.token, session.token);
      expect(requests.last.headers['Authorization'], 'DPoP ${session.token}');
      expect(requests.last.headers['X-Prometeo-Client'], 'operational');
      expect(claims(requests.last)['ath'], isNotNull);
      expect(
        claims(requests.first)['jti'],
        isNot(claims(requests.last)['jti']),
      );
      expect(storage.value, record);
    },
  );

  for (final code in [401, 403]) {
    test('restore clears rejected session ($code)', () async {
      await client.login('employee', 'password');
      status = code;
      expect(await client.restore(), isNull);
      expect(storage.value, isNull);
    });
  }
  for (final code in [500, 503]) {
    test('restore preserves potentially valid credentials ($code)', () async {
      await client.login('employee', 'password');
      final saved = storage.value;
      status = code;
      await expectLater(client.restore(), throwsA(isA<IdentityException>()));
      expect(storage.value, saved);
    });
  }
  test(
    'network failure preserves session and reports unavailability',
    () async {
      await client.login('employee', 'password');
      final saved = storage.value;
      offline = true;
      await expectLater(
        client.restore(),
        throwsA(
          isA<IdentityException>().having(
            (e) => e.code,
            'code',
            'SERVER_UNAVAILABLE',
          ),
        ),
      );
      expect(storage.value, saved);
    },
  );
  test(
    'logout uses new authenticated proof and always deletes key and token',
    () async {
      final session = await client.login('employee', 'password');
      await client.logout(session.token);
      expect(requests.last.method, 'POST');
      expect(requests.last.url.path, '/api/v1/auth/logout');
      expect(claims(requests.last)['ath'], isNotNull);
      expect(storage.value, isNull);
      await client.login('employee', 'password');
      offline = true;
      await client.logout(session.token);
      expect(storage.value, isNull);
    },
  );
  test(
    'login rejects wrong role and Bearer without persisting a session',
    () async {
      role = 'admin';
      await expectLater(
        client.login('employee', 'password'),
        throwsA(isA<IdentityException>()),
      );
      expect(storage.value, isNot(contains('opaque-signed-on-server')));
      role = 'waiter';
      tokenType = 'Bearer';
      await expectLater(
        client.login('employee', 'password'),
        throwsA(isA<IdentityException>()),
      );
      expect(storage.value, isNot(contains('opaque-signed-on-server')));
    },
  );
  test('restore rejects wrong role and expired response', () async {
    await client.login('employee', 'password');
    role = 'admin';
    expect(await client.restore(), isNull);
    expect(storage.value, isNull);
    role = 'waiter';
    await client.login('employee', 'password');
    expired = true;
    expect(await client.restore(), isNull);
    expect(storage.value, isNull);
  });
  test(
    'token without a key, corrupt key and old Bearer record never restore',
    () async {
      await client.login('employee', 'password');
      final valid = jsonDecode(storage.value!) as Map<String, dynamic>;
      requests.clear();
      for (final value in [
        'old-token',
        '{"token":"old-token","token_type":"DPoP"}',
        '{"key":"AA","token":"old-token","token_type":"DPoP"}',
        jsonEncode({
          'key': DeviceKey.generate().serialize(),
          'token': 'old-token',
          'token_type': 'Bearer',
        }),
        jsonEncode({...valid, 'key': 'AA'}),
        jsonEncode({...valid, 'key': base64Url.encode(List.filled(32, 0))}),
        jsonEncode({...valid, 'token_type': 'Bearer'}),
        jsonEncode({...valid, 'audience': 'https://other.test/|operational'}),
      ]) {
        storage.value = value;
        expect(await client.restore(), isNull);
        expect(storage.value, isNull);
      }
      expect(requests, isEmpty);
    },
  );
  test('expired login response never saves a session', () async {
    expired = true;
    await expectLater(
      client.login('employee', 'password'),
      throwsA(isA<IdentityException>()),
    );
    expect(jsonDecode(storage.value!)['token'], isNull);
  });
  test('redirect is not followed with credentials or proof', () async {
    status = 307;
    await expectLater(
      client.login('employee', 'password'),
      throwsA(isA<IdentityException>()),
    );
    expect(requests.single.followRedirects, isFalse);
    expect(jsonDecode(storage.value!)['token'], isNull);
  });
  test(
    'logout waits for pending login and cannot resurrect a deleted session',
    () async {
      final login = client.login('employee', 'password');
      final logout = client.logout('opaque-signed-on-server');
      await login;
      await logout;
      expect(storage.value, isNull);
    },
  );
  test('storage failure cannot produce a successful login', () async {
    storage.failWrite = true;
    await expectLater(client.login('employee', 'password'), throwsA(anything));
    expect(requests, isEmpty);
  });
  test(
    'generic resource request signs method/path and returns original response',
    () async {
      final session = await client.login('employee', 'password');
      status = 201;
      final response = await client.authenticatedRequest(
        token: session.token,
        method: 'PATCH',
        path: '/api/v1/catalog/admin/products/7?view=full',
        body: {'name': 'Product'},
      );
      expect(response.statusCode, 201);
      final request = requests.last;
      expect(request.headers['Authorization'], 'DPoP ${session.token}');
      expect(request.headers['X-Prometeo-Client'], 'operational');
      expect(request.followRedirects, isFalse);
      expect(claims(request)['htm'], 'PATCH');
      expect(
        claims(request)['htu'],
        'https://example.test:8443/api/v1/catalog/admin/products/7',
      );
      expect(claims(request)['ath'], isNotNull);
      expect(jsonDecode(request.body), {'name': 'Product'});
    },
  );
  test(
    'resource request cannot use foreign origin or token without installation',
    () async {
      final session = await client.login('employee', 'password');
      for (final path in [
        'https://evil.test/api',
        '//evil.test/api',
        '/api#fragment',
      ]) {
        await expectLater(
          client.authenticatedRequest(
            token: session.token,
            method: 'GET',
            path: path,
          ),
          throwsA(anything),
        );
      }
      await client.logout(session.token);
      final count = requests.length;
      await expectLater(
        client.authenticatedRequest(
          token: session.token,
          method: 'GET',
          path: '/api/v1/catalog',
        ),
        throwsA(isA<IdentityException>()),
      );
      expect(requests.length, count);
    },
  );
  test('queued resource after logout never resurrects credentials', () async {
    final session = await client.login('employee', 'password');
    final logout = client.logout(session.token);
    final resource = client.authenticatedRequest(
      token: session.token,
      method: 'GET',
      path: '/api/v1/catalog',
    );
    await logout;
    await expectLater(resource, throwsA(isA<IdentityException>()));
    expect(storage.value, isNull);
  });
  test('stale logout cannot delete a newer installation session', () async {
    await client.login('employee', 'password');
    final saved = storage.value;
    final count = requests.length;
    await client.logout('stale-token');
    expect(storage.value, saved);
    expect(requests.length, count);
  });
  test('rejects HTTP configuration before credentials can be sent', () {
    expect(
      () => IdentityClient(
        origin: Uri.parse('http://example.test'),
        clientName: 'operational',
        expectedRole: 'waiter',
        storage: storage,
      ),
      throwsFormatException,
    );
  });
}
