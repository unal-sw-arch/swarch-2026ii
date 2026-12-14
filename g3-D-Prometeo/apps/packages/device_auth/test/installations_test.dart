import 'dart:convert';
import 'dart:typed_data';

import 'package:device_auth/device_auth.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:pointycastle/export.dart';

import 'support/memory_storage.dart';

Map<String, dynamic> decodePart(String proof, int part) => jsonDecode(utf8.decode(
  base64Url.decode(base64Url.normalize(proof.split('.')[part])),
)) as Map<String, dynamic>;

String thumbprint(Map<String, dynamic> jwk) => base64Url.encode(
  SHA256Digest().process(Uint8List.fromList(utf8.encode(jsonEncode({
    'crv': jwk['crv'], 'kty': jwk['kty'], 'x': jwk['x'], 'y': jwk['y'],
  })))),
).replaceAll('=', '');

void main() {
  test('two installations login independently; copied token fails key binding', () async {
    final tokens = <String, String>{};
    final seenProofs = <String>{};
    final now = DateTime.now().toUtc();
    Future<http.Response> server(http.Request request) async {
      final proof = request.headers['DPoP']!;
      final header = decodePart(proof, 0);
      final claims = decodePart(proof, 1);
      final jkt = thumbprint(header['jwk'] as Map<String, dynamic>);
      expect(seenProofs.add(claims['jti'] as String), isTrue);
      expect(claims['htm'], request.method);
      expect(claims['htu'], request.url.toString());
      final login = request.url.path.endsWith('/login');
      final token = login ? 'token-${tokens.length}' :
          request.headers['Authorization']!.substring('DPoP '.length);
      if (login) {
        tokens[token] = jkt;
      } else if (tokens[token] != jkt) {
        return http.Response('{"error":"INVALID_DPOP_PROOF"}', 401);
      }
      return http.Response(jsonEncode({
        if (login) ...{'token': token, 'token_type': 'DPoP'},
        'expiresAt': now.add(const Duration(hours: 12)).toIso8601String(),
        'user': {'id': 7, 'fullName': 'Employee', 'username': 'same', 'role': 'waiter'},
      }), 200);
    }
    IdentityClient installation(MemoryStorage storage) => IdentityClient(
      origin: Uri.parse('https://local.test:8443'),
      clientName: 'operational', expectedRole: 'waiter',
      storage: storage, httpClient: MockClient(server),
    );
    final storeA = MemoryStorage();
    final storeB = MemoryStorage();
    final a = installation(storeA);
    final b = installation(storeB);
    final sessionA = await a.login('same', 'password');
    final sessionB = await b.login('same', 'password');
    expect(tokens[sessionA.token], isNot(tokens[sessionB.token]));
    expect((await installation(storeA).restore())?.token, sessionA.token);
    expect((await installation(storeB).restore())?.token, sessionB.token);
    final record = jsonDecode(storeB.value!) as Map<String, dynamic>;
    storeB.value = jsonEncode({...record, 'token': sessionA.token});
    expect(await b.restore(), isNull);
    expect(storeB.value, isNull);
    expect((await a.restore())?.token, sessionA.token);
    await a.logout(sessionA.token);
    expect(storeA.value, isNull);
    final next = await a.login('same', 'password');
    expect(tokens[next.token], isNot(tokens[sessionA.token]));
  });
}
