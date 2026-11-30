import 'dart:convert';
import 'dart:typed_data';

import 'package:device_auth/device_auth.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:pointycastle/export.dart';

import 'support/memory_storage.dart';

Map<String, dynamic> _segment(String proof, int index) =>
    jsonDecode(
          utf8.decode(
            base64Url.decode(base64Url.normalize(proof.split('.')[index])),
          ),
        )
        as Map<String, dynamic>;

String _hash(String value) => base64Url
    .encode(SHA256Digest().process(Uint8List.fromList(utf8.encode(value))))
    .replaceAll('=', '');

void main() {
  late MemoryStorage storage;
  late IdentityClient client;
  late List<http.Request> requests;
  final now = DateTime.utc(2026, 11, 25, 12);

  setUp(() {
    storage = MemoryStorage();
    requests = [];
    client = IdentityClient(
      origin: Uri.parse('https://example.test:8443'),
      clientName: 'admin',
      expectedRole: 'admin',
      storage: storage,
      now: () => now,
      httpClient: MockClient((request) async {
        requests.add(request);
        return http.Response(
          jsonEncode({
            'token': 'header-token',
            'token_type': 'DPoP',
            'expiresAt': now.add(const Duration(hours: 12)).toIso8601String(),
            'user': {
              'id': 1,
              'fullName': 'Administrator',
              'username': 'admin',
              'role': 'admin',
            },
          }),
          200,
        );
      }),
    );
  });

  test('reuses the installation key and clock to sign a WSS upgrade', () async {
    final session = await client.login('admin', 'password');
    final uri = Uri.parse('wss://localhost:9443/api/v1/realtime');
    final headers = await client.authenticationHeaders(
      token: session.token,
      method: 'get',
      uri: uri,
    );

    expect(headers.keys, unorderedEquals(['Authorization', 'DPoP']));
    expect(headers['Authorization'], 'DPoP ${session.token}');
    final claims = _segment(headers['DPoP']!, 1);
    expect(claims['htm'], 'GET');
    expect(claims['htu'], 'wss://localhost:9443/api/v1/realtime');
    expect(claims['ath'], _hash(session.token));
    expect(claims['iat'], now.millisecondsSinceEpoch ~/ 1000);
    expect(claims['jti'], isNotEmpty);

    final loginClaims = _segment(requests.single.headers['DPoP']!, 0);
    final proofHeader = _segment(headers['DPoP']!, 0);
    expect(proofHeader['jwk'], loginClaims['jwk']);
    expect(requests, hasLength(1), reason: 'headers never send HTTP');
  });

  test('rejects a token that is not the persisted session', () async {
    await client.login('admin', 'password');
    for (final token in ['', 'other-token']) {
      await expectLater(
        client.authenticationHeaders(
          token: token,
          method: 'GET',
          uri: Uri.parse('wss://localhost:9443/api/v1/realtime'),
        ),
        throwsA(
          isA<IdentityException>()
              .having((e) => e.code, 'code', 'INVALID_SESSION')
              .having((e) => e.statusCode, 'status', 401),
        ),
      );
    }
  });

  test('refuses insecure targets before producing credentials', () async {
    final session = await client.login('admin', 'password');
    for (final uri in [
      Uri.parse('ws://localhost:9443/api/v1/realtime'),
      Uri.parse('http://localhost:9443/api/v1/realtime'),
      Uri.parse('https://user@localhost:9443/api/v1/realtime'),
    ]) {
      await expectLater(
        client.authenticationHeaders(
          token: session.token,
          method: 'GET',
          uri: uri,
        ),
        throwsFormatException,
      );
    }
  });
}
