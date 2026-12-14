import 'package:flutter_test/flutter_test.dart';
import 'package:restaurante_admin/services/cloud_api.dart';

void main() {
  test('uses the local HTTPS gateway by default', () {
    final origin = getCloudApiBaseUri();
    expect(origin.hasScheme, isTrue);
    expect(origin.host, isNotEmpty);
    expect(origin.path, '/');
    expect(origin.scheme, 'https');
    expect(origin.host, 'localhost');
    expect(origin.port, 8443);
  });
}
