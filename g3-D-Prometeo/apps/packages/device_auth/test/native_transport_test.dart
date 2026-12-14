import 'dart:convert';
import 'dart:io';

import 'package:device_auth/src/transport_io.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('malformed explicit CA fails closed instead of disabling verification', () {
    expect(() => createTransport(caCertificateBase64: 'not base64'),
        throwsFormatException);
    expect(() => createTransport(
      caCertificateBase64: base64.encode(utf8.encode('not a certificate')),
    ), throwsA(isA<TlsException>()));
  });
}
