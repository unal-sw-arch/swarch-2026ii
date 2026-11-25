import 'dart:convert';

import 'device_key.dart';

class Installation {
  const Installation(this.key, {this.token});
  final DeviceKey key;
  final String? token;

  String encode(String audience) => jsonEncode({
    'key': key.serialize(),
    'token': token,
    'token_type': 'DPoP',
    'audience': audience,
  });

  factory Installation.decode(String value, String audience) {
    final record = jsonDecode(value);
    if (record is! Map<String, dynamic> ||
        record['key'] is! String ||
        record['token_type'] != 'DPoP' ||
        record['audience'] != audience ||
        (record['token'] != null && record['token'] is! String)) {
      throw const FormatException('INVALID_INSTALLATION');
    }
    return Installation(
      DeviceKey.restore(record['key'] as String),
      token: record['token'] as String?,
    );
  }
}
