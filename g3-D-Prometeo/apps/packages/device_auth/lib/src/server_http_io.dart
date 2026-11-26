import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'server_discovery.dart';

/// Cliente HTTP nativo que descubre el servidor en la LAN y conserva el host
/// lógico (TLS/SNI y DPoP) aunque el socket vaya a la IP anunciada.
HttpClient createPrometeoHttpClient({
  String caCertificateBase64 = const String.fromEnvironment(
    'PROMETEO_CA_CERT_BASE64',
  ),
}) {
  final context = SecurityContext(withTrustedRoots: true);
  if (caCertificateBase64.isNotEmpty) {
    context.setTrustedCertificatesBytes(base64.decode(caCertificateBase64));
  }
  final client = HttpClient(context: context);
  client.connectionFactory = (uri, proxyHost, proxyPort) =>
      _connect(uri, context);
  return client;
}

Future<ConnectionTask<Socket>> _connect(
  Uri uri,
  SecurityContext context,
) async {
  final socket = await _open(uri);
  if (uri.scheme == 'https' || uri.scheme == 'wss') {
    final SecureSocket secure;
    try {
      secure = await SecureSocket.secure(
        socket,
        host: uri.host,
        context: context,
      );
    } on TlsException {
      // Un anuncio falso o un certificado cambiado no debe envenenar la caché.
      ServerDiscovery.instance.invalidate(uri.host);
      rethrow;
    }
    return ConnectionTask.fromSocket(
      Future.value(secure),
      () => secure.destroy(),
    );
  }
  return ConnectionTask.fromSocket(
    Future.value(socket),
    () => socket.destroy(),
  );
}

Future<Socket> _open(Uri uri) async {
  const timeout = Duration(seconds: 2);
  if (shouldDiscover(uri.host)) {
    final address = await ServerDiscovery.instance.addressFor(uri.host);
    if (address != null) {
      try {
        return await Socket.connect(address, uri.port, timeout: timeout);
      } on SocketException {
        ServerDiscovery.instance.invalidate(uri.host);
        final retry = await ServerDiscovery.instance.addressFor(
          uri.host,
          force: true,
        );
        if (retry != null) {
          try {
            return await Socket.connect(retry, uri.port, timeout: timeout);
          } on SocketException {
            ServerDiscovery.instance.invalidate(uri.host);
          }
        }
      } on TimeoutException {
        ServerDiscovery.instance.invalidate(uri.host);
      }
    }
  }
  // Fallback: DNS normal (localhost, IP o una red con DNS propio).
  return Socket.connect(uri.host, uri.port, timeout: const Duration(seconds: 5));
}
