import 'dart:convert';

import 'package:device_auth/device_auth.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:restaurante_admin/services/operation_api/operation_api.dart';
import 'package:restaurante_admin/services/realtime_api/realtime_api.dart'
    as admin;
import 'package:restaurante_operational/services/realtime_api/realtime_api.dart'
    as operational;

/// Opt-in real-stack E2E. No rendering, no physical keystore.
const _enabled = bool.fromEnvironment('REALTIME_E2E');
const _realtimeOrigin = String.fromEnvironment('REALTIME_PUBLIC_ORIGIN');

class MemoryStorage implements SessionStorage {
  String? value;
  @override
  Future<String?> read() async => value;
  @override
  Future<void> write(String value) async => this.value = value;
  @override
  Future<void> delete() async => value = null;
}

void main() {
  test(
    'real admin/waiter WSS: subscribe, HTTPS edit event, HALL_FORBIDDEN, logout 4401',
    () async {
      expect(_realtimeOrigin, startsWith('wss://'));
      final origin = identityOrigin();
      final adminIdentity = IdentityClient(
        origin: origin,
        clientName: 'admin',
        expectedRole: 'admin',
        storage: MemoryStorage(),
      );
      final waiterIdentity = IdentityClient(
        origin: origin,
        clientName: 'operational',
        expectedRole: 'waiter',
        storage: MemoryStorage(),
      );

      final adminSession = await adminIdentity.login('admin', 'admin');
      final waiterSession = await waiterIdentity.login(
        'daguilastro',
        '1234567890@Bc',
      );
      expect(adminSession.user['id'], isNot(waiterSession.user['id']));

      final adminRealtime = admin.RealtimeClient(
        identity: adminIdentity,
        origin: Uri.parse(_realtimeOrigin),
      );
      final waiterRealtime = operational.RealtimeClient(
        identity: waiterIdentity,
        origin: Uri.parse(_realtimeOrigin),
      );

      try {
        await adminRealtime.connect(adminSession.token);
        await waiterRealtime.connect(waiterSession.token);
        expect(adminRealtime.isConnected, isTrue);
        expect(waiterRealtime.isConnected, isTrue);

        final operation = OperationApi(
          token: adminSession.token,
          identity: adminIdentity,
        );
        final hall = await operation.createHall(
          'P6d ${DateTime.now().microsecondsSinceEpoch}',
        );
        final tableId = await _createTable(
          adminIdentity,
          adminSession.token,
          hall.id,
        );
        await operation.assignEmployee(
          hall.id,
          waiterSession.user['id'] as int,
        );

        final subscribed = adminRealtime.messages
            .where((message) => message is admin.SubscribedMessage)
            .cast<admin.SubscribedMessage>()
            .firstWhere((message) => message.hallId == hall.id)
            .timeout(const Duration(seconds: 15));
        adminRealtime.subscribe(hall.id);
        expect((await subscribed).hallId, hall.id);

        final event = adminRealtime.events
            .firstWhere(
              (message) =>
                  message.kind == 'table.updated' &&
                  message.hallId == hall.id &&
                  message.entityId == tableId,
            )
            .timeout(const Duration(seconds: 20));
        await operation.updateTableGeometry(hall.id, tableId, x: 12.5);
        final received = await event;
        expect((received.event['fields'] as Map<String, dynamic>)['x'], 12.5);

        final otherHall = await operation.createHall(
          'P6d unassigned ${DateTime.now().microsecondsSinceEpoch}',
        );
        final forbidden = waiterRealtime.messages
            .where(
              (message) => message is operational.RealtimeServerErrorMessage,
            )
            .cast<operational.RealtimeServerErrorMessage>()
            .firstWhere((message) => message.error == 'HALL_FORBIDDEN')
            .timeout(const Duration(seconds: 15));
        waiterRealtime.subscribe(otherHall.id);
        expect((await forbidden).error, 'HALL_FORBIDDEN');
        expect(waiterRealtime.isConnected, isTrue);

        final closed = waiterRealtime.closes
            .firstWhere((close) => close.code == 4401)
            .timeout(const Duration(seconds: 25));
        await waiterIdentity.logout(waiterSession.token);
        final close = await closed;
        expect(close.kind, operational.RealtimeCloseKind.authentication);
        expect(close.isAuthenticationFailure, isTrue);
        expect(waiterRealtime.isConnected, isFalse);
      } finally {
        await adminRealtime.dispose();
        await waiterRealtime.dispose();
        await adminIdentity.logout(adminSession.token);
      }
    },
    skip: _enabled
        ? false
        : 'Opt-in real stack: --dart-define=REALTIME_E2E=true',
  );
}

Future<int> _createTable(
  IdentityClient identity,
  String token,
  int hallId,
) async {
  final response = await identity.authenticatedRequest(
    token: token,
    method: 'POST',
    path: '/api/v1/operation/halls/$hallId/tables',
    body: {'identifier': 'P6D1', 'x': 1, 'y': 2, 'width': 10, 'height': 10},
  );
  expect(response.statusCode, 201);
  final body = jsonDecode(response.body) as Map<String, dynamic>;
  return body['id'] as int;
}
