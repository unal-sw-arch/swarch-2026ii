import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';

http.Client createTransport({
  String caCertificateBase64 = const String.fromEnvironment(
    'PROMETEO_CA_CERT_BASE64',
  ),
}) {
  if (caCertificateBase64.isEmpty) return http.Client();
  final context = SecurityContext(withTrustedRoots: true)
    ..setTrustedCertificatesBytes(base64.decode(caCertificateBase64));
  return IOClient(HttpClient(context: context));
}
