import 'dart:convert';

import 'package:device_auth/device_auth.dart';

class CloudApiUnavailableException implements Exception {
  const CloudApiUnavailableException();

  @override
  String toString() => 'No se encontró el servidor local de Restaurante.';
}

Uri getCloudApiBaseUri() {
  return identityOrigin();
}

Future<void> verifyCloudApiIsRunning() async {
  final client = createIdentityTransport();
  try {
    final response = await client
        .get(getCloudApiBaseUri().resolve('/health'))
        .timeout(const Duration(seconds: 8));
    final decoded = jsonDecode(response.body);
    if (response.statusCode == 200 &&
        decoded is Map<String, dynamic> &&
        decoded['status'] == 'ok') {
      return;
    }
  } on Object {
    // All transport/configuration failures use the existing unavailable view.
  } finally {
    client.close();
  }
  throw const CloudApiUnavailableException();
}
