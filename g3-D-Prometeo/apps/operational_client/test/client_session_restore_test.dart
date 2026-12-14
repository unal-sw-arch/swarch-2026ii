import 'dart:convert';

import 'package:device_auth/device_auth.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:restaurante_operational/services/client_auth_api.dart';
import 'package:restaurante_operational/services/client_session_store.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late IdentityClient identity;
  var status = 200;
  var offline = false;
  setUp(() {
    status = 200;
    offline = false;
    FlutterSecureStorage.setMockInitialValues({});
    identity = IdentityClient(
      origin: identityOrigin(),
      clientName: 'operational',
      expectedRole: 'waiter',
      storage: clientSessionStorage,
      httpClient: MockClient((request) async {
        if (offline) throw http.ClientException('offline');
        if (status != 200) return http.Response('{"error":"INVALID_SESSION"}', status);
        return http.Response(jsonEncode({
          'token': 'stored-token', 'token_type': 'DPoP',
          'expiresAt': DateTime.now().toUtc().add(const Duration(hours: 12)).toIso8601String(),
          'user': {'id': 7, 'fullName': 'Carlos Ruiz', 'username': 'carlos', 'role': 'waiter'},
        }), 200);
      }),
    );
  });
  test('restores a valid stored employee session with installation key', () async {
    await loginClient('carlos', 'password', identity: identity);
    final restored = await restoreStoredClientSession(identity: identity);
    expect(restored?.token, 'stored-token');
    expect(restored?.user.fullName, 'Carlos Ruiz');
  });
  test('clears a token explicitly rejected by the server', () async {
    await loginClient('carlos', 'password', identity: identity);
    status = 401;
    expect(await restoreStoredClientSession(identity: identity), isNull);
    expect(await clientSessionStorage.read(), isNull);
  });
  test('preserves credentials and reports temporary verification failure', () async {
    await loginClient('carlos', 'password', identity: identity);
    final record = await clientSessionStorage.read();
    offline = true;
    await expectLater(restoreStoredClientSession(identity: identity),
        throwsA(isA<IdentityException>()));
    expect(await clientSessionStorage.read(), record);
  });
  test('never restores a legacy token without an installation key', () async {
    FlutterSecureStorage.setMockInitialValues({'employee_session_token': 'old-token'});
    expect(await restoreStoredClientSession(identity: identity), isNull);
    expect(await const FlutterSecureStorage().read(key: 'employee_session_token'), isNull);
  });
}
