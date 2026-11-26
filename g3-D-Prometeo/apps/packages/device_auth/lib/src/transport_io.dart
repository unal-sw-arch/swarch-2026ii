import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';

import 'server_http_io.dart';

http.Client createTransport({
  String caCertificateBase64 = const String.fromEnvironment(
    'PROMETEO_CA_CERT_BASE64',
  ),
}) {
  // Sin CA explícita se conserva el cliente de `package:http` (zonas de test y
  // despliegues con CA pública). Los builds LAN incluyen la CA y descubren.
  if (caCertificateBase64.isEmpty) return http.Client();
  return IOClient(
    createPrometeoHttpClient(caCertificateBase64: caCertificateBase64),
  );
}
