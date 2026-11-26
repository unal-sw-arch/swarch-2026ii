import 'dart:io';

import 'package:device_auth/device_auth.dart';
import 'package:device_auth/lan_discovery.dart';
import 'package:flutter_test/flutter_test.dart';

const _caCertificate = String.fromEnvironment('PROMETEO_CA_CERT_BASE64');

class _MemoryStorage implements SessionStorage {
  String? _value;

  @override
  Future<String?> read() async => _value;

  @override
  Future<void> write(String value) async => _value = value;

  @override
  Future<void> delete() async => _value = null;
}

void main() {
  test('descubre prometeo y hace login DPoP sin DNS', () async {
    final address = await ServerDiscovery.instance.addressFor('prometeo');
    expect(address, isNotNull);
    expect(address!.type, InternetAddressType.IPv4);
    // No se fija la IP: el anuncio debe funcionar en cualquier LAN.
    expect(address.isLoopback, isFalse);

    final identity = IdentityClient(
      origin: Uri.parse('https://prometeo:8443'),
      clientName: 'admin',
      expectedRole: 'admin',
      storage: _MemoryStorage(),
    );
    final session = await identity.login('admin', 'admin');
    expect(session.user['role'], 'admin');
    final restored = await identity.verify(session.token);
    expect(restored, isNotNull);
    expect(restored!.user['username'], 'admin');
  }, skip: _caCertificate.isEmpty ? 'requiere PROMETEO_CA_CERT_BASE64' : false);
}
