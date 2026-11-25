import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:restaurante_admin/services/admin_api.dart';
import 'package:restaurante_admin/services/admin_session_store.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('admin identity uses DPoP, enforces role, restores and clears offline', () async {
    FlutterSecureStorage.setMockInitialValues({});
    final requests = <http.Request>[];
    var role = 'admin';
    var offline = false;
    var status = 200;
    await http.runWithClient(
      () async {
        final session = await loginAdmin(username: 'administrator', password: 'test-password');
        expect(session.admin.role, 'admin');
        expect(jsonDecode(requests.single.body)['client'], 'admin');
        expect(requests.single.headers['DPoP'], isNotEmpty);
        expect(requests.single.url.toString(), 'https://localhost:8443/api/v1/auth/login');
        expect((await restoreStoredAdminSession())?.token, session.token);
        expect(requests.last.headers['Authorization'], 'DPoP ${session.token}');
        expect(requests.last.headers['X-Prometeo-Client'], 'admin');
        final saved = await adminSessionStorage.read();
        offline = true;
        await expectLater(restoreStoredAdminSession(), throwsA(anything));
        expect(await adminSessionStorage.read(), saved);
        await logoutAdmin(session.token);
        expect(await adminSessionStorage.read(), isNull);
        offline = false;
        role = 'waiter';
        await expectLater(
          loginAdmin(username: 'employee', password: 'test-password'),
          throwsA(isA<AdminRegistrationException>().having(
            (e) => e.code, 'code', 'CLIENT_NOT_ALLOWED',
          )),
        );
        expect(jsonDecode((await adminSessionStorage.read())!)['token'], isNull);
        role = 'admin';
        await loginAdmin(username: 'administrator', password: 'test-password');
        status = 403;
        expect(await restoreStoredAdminSession(), isNull);
        expect(await adminSessionStorage.read(), isNull);
      },
      () => MockClient((request) async {
        requests.add(request);
        if (offline) throw http.ClientException('offline');
        if (status != 200) return http.Response('{"error":"CLIENT_NOT_ALLOWED"}', status);
        return http.Response(jsonEncode({
          'token': 'server-signed-token',
          'token_type': 'DPoP',
          'expiresAt': DateTime.now().toUtc().add(const Duration(hours: 12)).toIso8601String(),
          'user': {'id': 1, 'fullName': 'Administrator', 'username': 'administrator', 'role': role},
        }), 200);
      }),
    );
  });
}
