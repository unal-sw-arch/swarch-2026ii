import 'dart:convert';

import 'package:device_auth/device_auth.dart';
import 'package:device_auth/src/transport_io.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/memory_storage.dart';

const _enabled = bool.fromEnvironment('IDENTITY_INTEGRATION');
const _origin = String.fromEnvironment(
  'RESTAURANT_API_URL',
  defaultValue: 'https://localhost:8443',
);
const _ca = String.fromEnvironment('PROMETEO_CA_CERT_BASE64');

void main() {
  group('real HTTPS identity stack (development fixtures only)', () {
    IdentityClient client(MemoryStorage storage, String name, String role) {
      expect(_ca, isNotEmpty, reason: 'An explicit test CA is required');
      final transport = createTransport(caCertificateBase64: _ca);
      addTearDown(transport.close);
      return IdentityClient(
        origin: Uri.parse(_origin),
        clientName: name,
        expectedRole: role,
        storage: storage,
        httpClient: transport,
      );
    }

    for (final fixture in [
      ('admin', 'admin', 'admin', 'admin'),
      ('daguilastro', '1234567890@Bc', 'operational', 'waiter'),
    ]) {
      test(
        '${fixture.$3} logs in and restores with its installation key',
        () async {
          final storage = MemoryStorage();
          final initial = client(storage, fixture.$3, fixture.$4);
          final session = await initial.login(fixture.$1, fixture.$2);
          expect(session.user['role'], fixture.$4);
          final restarted = client(storage, fixture.$3, fixture.$4);
          final restored = await restarted.restore();
          expect(restored?.token, session.token);
          expect(restored?.user['username'], fixture.$1);
          await restarted.logout(session.token);
          expect(storage.value, isNull);
        },
      );
    }

    test('roles cannot log in to the other client', () async {
      final operational = client(MemoryStorage(), 'operational', 'waiter');
      final administrative = client(MemoryStorage(), 'admin', 'admin');
      final wrongClient = isA<IdentityException>().having(
        (error) => error.statusCode,
        'statusCode',
        403,
      );
      await expectLater(
        operational.login('admin', 'admin'),
        throwsA(wrongClient),
      );
      await expectLater(
        administrative.login('daguilastro', '1234567890@Bc'),
        throwsA(wrongClient),
      );
    });

    test(
      'logout is local and a copied token fails with a different key',
      () async {
        final firstStore = MemoryStorage();
        final secondStore = MemoryStorage();
        final first = client(firstStore, 'admin', 'admin');
        final second = client(secondStore, 'admin', 'admin');
        final one = await first.login('admin', 'admin');
        final two = await second.login('admin', 'admin');
        expect(one.token, isNot(two.token));
        await first.logout(one.token);
        expect(firstStore.value, isNull);
        expect((await second.restore())?.token, two.token);

        final thirdStore = MemoryStorage();
        final third = client(thirdStore, 'admin', 'admin');
        await third.login('admin', 'admin');
        final record = jsonDecode(thirdStore.value!) as Map<String, dynamic>;
        record['token'] = two.token;
        thirdStore.value = jsonEncode(record);
        expect(await third.restore(), isNull);
        expect(thirdStore.value, isNull);
        expect((await second.restore())?.token, two.token);
        await second.logout(two.token);
      },
    );
  }, skip: !_enabled);
}
