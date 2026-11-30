import 'package:device_auth/device_auth.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:restaurante_operational/services/realtime_api/realtime_api.dart';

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
  test('WSS descubre prometeo y completa el handshake DPoP', () async {
    final identity = IdentityClient(
      origin: Uri.parse('https://prometeo:8443'),
      clientName: 'admin',
      expectedRole: 'admin',
      storage: _MemoryStorage(),
    );
    final session = await identity.login('admin', 'admin');
    final realtime = RealtimeClient(
      identity: identity,
      origin: Uri.parse('wss://prometeo:9443'),
    );
    addTearDown(realtime.dispose);
    try {
      await realtime.connect(session.token);
      expect(realtime.isConnected, isTrue);
    } finally {
      await realtime.close();
    }
  }, skip: _caCertificate.isEmpty ? 'requiere PROMETEO_CA_CERT_BASE64' : false);
}
