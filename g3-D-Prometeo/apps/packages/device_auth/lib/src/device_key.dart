import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:pointycastle/export.dart';

String _encode(List<int> bytes) => base64Url.encode(bytes).replaceAll('=', '');
Uint8List _bytes(String text) => Uint8List.fromList(utf8.encode(text));
String _hash(String text) => _encode(SHA256Digest().process(_bytes(text)));
final _curve = ECDomainParameters('prime256v1');

Uint8List _randomBytes(int count) {
  final random = Random.secure();
  return Uint8List.fromList(List.generate(count, (_) => random.nextInt(256)));
}

Uint8List _coordinate(BigInt value) {
  final hex = value.toRadixString(16).padLeft(64, '0');
  return Uint8List.fromList([
    for (var i = 0; i < 64; i += 2)
      int.parse(hex.substring(i, i + 2), radix: 16),
  ]);
}

/// Installation private key. Serialization belongs only in secure storage.
class DeviceKey {
  DeviceKey._(this._privateKey);

  factory DeviceKey.generate() {
    final random = FortunaRandom()..seed(KeyParameter(_randomBytes(32)));
    final generator = ECKeyGenerator()
      ..init(ParametersWithRandom(ECKeyGeneratorParameters(_curve), random));
    return DeviceKey._(generator.generateKeyPair().privateKey);
  }

  factory DeviceKey.restore(String encoded) {
    final bytes = base64Url.decode(base64Url.normalize(encoded));
    if (bytes.length != 32) throw const FormatException('INVALID_DEVICE_KEY');
    final scalar = BigInt.parse(
      bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join(),
      radix: 16,
    );
    if (scalar <= BigInt.zero || scalar >= _curve.n) {
      throw const FormatException('INVALID_DEVICE_KEY');
    }
    return DeviceKey._(ECPrivateKey(scalar, _curve));
  }

  final ECPrivateKey _privateKey;

  String serialize() => _encode(_coordinate(_privateKey.d!));

  Map<String, String> get publicJwk {
    final point = (_curve.G * _privateKey.d!)!;
    // Insertion order is RFC 7638 canonical lexicographical order.
    return {
      'crv': 'P-256',
      'kty': 'EC',
      'x': _encode(_coordinate(point.x!.toBigInteger()!)),
      'y': _encode(_coordinate(point.y!.toBigInteger()!)),
    };
  }

  String get thumbprint => _hash(jsonEncode(publicJwk));

  String proof({
    required String method,
    required Uri uri,
    String? token,
    DateTime? now,
  }) {
    if ((uri.scheme != 'https' && uri.scheme != 'wss') ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty) {
      throw const FormatException('SECURE_ORIGIN_REQUIRED');
    }
    final header = {'typ': 'dpop+jwt', 'alg': 'ES256', 'jwk': publicJwk};
    final claims = {
      'jti': _encode(_randomBytes(18)),
      'iat': (now ?? DateTime.now()).millisecondsSinceEpoch ~/ 1000,
      'htm': method.toUpperCase(),
      'htu': uri.removeFragment().replace(query: '').toString().split('?').first,
      if (token != null) 'ath': _hash(token),
    };
    final input =
        '${_encode(_bytes(jsonEncode(header)))}.'
        '${_encode(_bytes(jsonEncode(claims)))}';
    // PointyCastle RFC 6979 deterministic ECDSA avoids ad hoc nonce handling.
    final signer = ECDSASigner(SHA256Digest(), HMac(SHA256Digest(), 64))
      ..init(true, PrivateKeyParameter(_privateKey));
    final signature = signer.generateSignature(_bytes(input)) as ECSignature;
    return '$input.${_encode([
      ..._coordinate(signature.r),
      ..._coordinate(signature.s),
    ])}';
  }
}
