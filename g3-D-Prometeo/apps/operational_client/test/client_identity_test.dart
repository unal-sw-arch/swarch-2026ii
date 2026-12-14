import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:restaurante_operational/services/client_auth_api.dart';
import 'package:restaurante_operational/services/client_session_store.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('operational identity proves key, enforces role and deletes offline', () async {
    FlutterSecureStorage.setMockInitialValues({});
    final requests = <http.Request>[];
    var role = 'waiter';
    var tokenType = 'DPoP';
    var offline = false;
    await http.runWithClient(
      () async {
        final session = await loginClient('employee', 'test-password');
        expect(session.user.role, 'waiter');
        expect(jsonDecode(requests.single.body)['client'], 'operational');
        expect(requests.single.headers['DPoP'], isNotEmpty);
        expect(requests.single.url.toString(), 'https://localhost:8443/api/v1/auth/login');
        expect((await restoreStoredClientSession())?.token, session.token);
        expect(requests.last.headers['Authorization'], 'DPoP ${session.token}');
        expect(requests.last.headers['X-Prometeo-Client'], 'operational');
        offline = true;
        await logoutClient(session);
        expect(await clientSessionStorage.read(), isNull);
        offline = false;
        role = 'admin';
        await expectLater(loginClient('administrator', 'test-password'),
          throwsA(isA<ClientLoginException>().having(
            (e) => e.code, 'code', 'CLIENT_NOT_ALLOWED',
          )));
        expect(jsonDecode((await clientSessionStorage.read())!)['token'], isNull);
        role = 'waiter';
        tokenType = 'Bearer';
        await expectLater(loginClient('employee', 'test-password'),
          throwsA(isA<ClientLoginException>().having(
            (e) => e.code, 'code', 'INVALID_RESPONSE',
          )));
        expect(jsonDecode((await clientSessionStorage.read())!)['token'], isNull);
      },
      () => MockClient((request) async {
        requests.add(request);
        if (offline) throw http.ClientException('offline');
        return http.Response(jsonEncode({
          'token': 'server-signed-token',
          'token_type': tokenType,
          'expiresAt': DateTime.now().toUtc().add(const Duration(hours: 12)).toIso8601String(),
          'user': {'id': 7, 'fullName': 'Employee', 'username': 'employee', 'role': role},
        }), 200);
      }),
    );
  });
}
