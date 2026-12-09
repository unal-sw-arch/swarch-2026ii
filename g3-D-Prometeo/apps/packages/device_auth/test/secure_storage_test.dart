import 'package:device_auth/device_auth.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('separate client namespaces and no legacy Bearer import', () async {
    FlutterSecureStorage.setMockInitialValues({
      'old-admin': 'legacy-token',
      'old-operational': 'legacy-token',
    });
    const admin = SecureSessionStorage(namespace: 'admin', legacyTokenKey: 'old-admin');
    const operational = SecureSessionStorage(
      namespace: 'operational', legacyTokenKey: 'old-operational',
    );
    expect(await admin.read(), isNull);
    expect(await operational.read(), isNull);
    expect(await const FlutterSecureStorage().readAll(), isEmpty);
    await admin.write('admin record');
    await operational.write('operational record');
    expect(await admin.read(), 'admin record');
    await admin.delete();
    expect(await admin.read(), isNull);
    expect(await operational.read(), 'operational record');
  });
  test('only explicit HTTPS origins are accepted', () {
    expect(identityOrigin().toString(), 'https://localhost:8443/');
    for (final origin in [
      'http://localhost:8443', 'localhost', 'https://user:pass@host',
      'https://host/api', 'https://host?query=1', 'https://host#fragment',
    ]) {
      expect(() => identityOrigin(origin), throwsFormatException);
    }
    expect(identityOrigin('https://restaurant.lan:8443').host, 'restaurant.lan');
  });
}
