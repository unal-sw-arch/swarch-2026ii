import 'dart:convert';
import 'dart:typed_data';

import 'package:device_auth/device_auth.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pointycastle/export.dart';

Map<String, dynamic> part(String proof, int index) =>
    jsonDecode(utf8.decode(base64Url.decode(base64Url.normalize(
      proof.split('.')[index],
    )))) as Map<String, dynamic>;

BigInt integer(List<int> bytes) => BigInt.parse(
  bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join(),
  radix: 16,
);

void main() {
  test('ES256 proof verifies with independent PointyCastle public verifier', () {
    final key = DeviceKey.generate();
    final proof = key.proof(
      method: 'POST',
      uri: Uri.parse('https://example.test:8443/api/v1/auth/login?q=1#secret'),
      now: DateTime.utc(2026, 11, 24),
    );
    final header = part(proof, 0);
    final claims = part(proof, 1);
    expect(header['typ'], 'dpop+jwt');
    expect(header['alg'], 'ES256');
    final jwk = header['jwk'] as Map<String, dynamic>;
    expect(jwk.keys, unorderedEquals(['crv', 'kty', 'x', 'y']));
    expect(jwk['crv'], 'P-256');
    expect(jwk['kty'], 'EC');
    final curve = ECDomainParameters('prime256v1');
    final point = curve.curve.decodePoint(Uint8List.fromList([
      4,
      ...base64Url.decode(base64Url.normalize(jwk['x'] as String)),
      ...base64Url.decode(base64Url.normalize(jwk['y'] as String)),
    ]));
    final verifier = ECDSASigner(SHA256Digest())
      ..init(false, PublicKeyParameter(ECPublicKey(point, curve)));
    final segments = proof.split('.');
    final signature = base64Url.decode(base64Url.normalize(segments[2]));
    expect(signature, hasLength(64)); // JOSE r || s, not ASN.1 DER.
    expect(verifier.verifySignature(
      Uint8List.fromList(utf8.encode('${segments[0]}.${segments[1]}')),
      ECSignature(integer(signature.sublist(0, 32)),
          integer(signature.sublist(32))),
    ), isTrue);
    expect(verifier.verifySignature(
      Uint8List.fromList(utf8.encode('altered.${segments[1]}')),
      ECSignature(integer(signature.sublist(0, 32)),
          integer(signature.sublist(32))),
    ), isFalse);
    expect(verifier.verifySignature(
      Uint8List.fromList(utf8.encode('${segments[0]}.${segments[1]}')),
      ECSignature(integer(signature.sublist(0, 32)) + BigInt.one,
          integer(signature.sublist(32))),
    ), isFalse);
    expect(claims['htu'], 'https://example.test:8443/api/v1/auth/login');
    expect(claims['htm'], 'POST');
    expect(claims['iat'], DateTime.utc(2026, 11, 24).millisecondsSinceEpoch ~/ 1000);
    expect(claims.containsKey('ath'), isFalse);
    expect(base64Url.decode(base64Url.normalize(claims['jti'] as String)).length,
        greaterThanOrEqualTo(12));
    final canonical = jsonEncode({
      'crv': 'P-256', 'kty': 'EC', 'x': jwk['x'], 'y': jwk['y'],
    });
    expect(key.thumbprint, base64Url.encode(SHA256Digest().process(
      Uint8List.fromList(utf8.encode(canonical)),
    )).replaceAll('=', ''));
  });

  test('fresh jti and ath hash, stable key only within an installation', () {
    final key = DeviceKey.generate();
    final copy = DeviceKey.restore(key.serialize());
    final uri = Uri.parse('https://example.test/api/v1/auth/session');
    final first = part(key.proof(method: 'GET', uri: uri, token: 'token'), 1);
    final next = part(copy.proof(method: 'GET', uri: uri, token: 'token'), 1);
    expect(first['jti'], isNot(next['jti']));
    expect(first['ath'], base64Url.encode(SHA256Digest().process(
      Uint8List.fromList(utf8.encode('token')),
    )).replaceAll('=', ''));
    expect(copy.thumbprint, key.thumbprint);
    expect(DeviceKey.generate().thumbprint, isNot(key.thumbprint));
  });

  test('signs WSS targets for the realtime upgrade', () {
    final proof = DeviceKey.generate().proof(
      method: 'GET',
      uri: Uri.parse('wss://localhost:9443/api/v1/realtime'),
      token: 'token',
    );
    final claims = part(proof, 1);
    expect(claims['htm'], 'GET');
    expect(claims['htu'], 'wss://localhost:9443/api/v1/realtime');
    expect(claims['ath'], isNotEmpty);
  });

  test('rejects invalid private keys and non HTTPS targets', () {
    expect(() => DeviceKey.restore('AA'), throwsFormatException);
    expect(() => DeviceKey.generate().proof(
      method: 'GET', uri: Uri.parse('http://example.test/session'),
    ), throwsFormatException);
  });
}
