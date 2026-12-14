import 'dart:convert';

import 'package:device_auth/device_auth.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:restaurante_admin/features/operation_reads/parts/recovery_controller.dart'
    as admin;
import 'package:restaurante_admin/features/operation_reads/parts/realtime_controller.dart'
    as admin;
import 'package:restaurante_admin/services/operation_api/operation_api.dart'
    as admin;
import 'package:restaurante_admin/services/realtime_api/realtime_api.dart'
    as admin;
import 'package:restaurante_operational/features/operation_reads/parts/hall_recovery.dart'
    as op;
import 'package:restaurante_operational/features/operation_reads/parts/realtime_controller.dart'
    as op;
import 'package:restaurante_operational/services/operation_api/operation_api.dart'
    as op;
import 'package:restaurante_operational/services/realtime_api/realtime_api.dart'
    as op;

/// Opt-in real-stack E2E: two clients, lost events, HTTPS repair, admin
/// retention, waiter withdrawal and logout. No UI, keystore or external network.
const _enabled = bool.fromEnvironment('RECOVERY_E2E');
const _realtimeOrigin = String.fromEnvironment('REALTIME_PUBLIC_ORIGIN');

class _MemoryStorage implements SessionStorage {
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
    'two clients converge after an outage; admin keeps hidden hall; waiter withdraws and logout closes 4401',
    () async {
      expect(_realtimeOrigin, startsWith('wss://'));
      final origin = identityOrigin();
      final adminIdentity = IdentityClient(
        origin: origin,
        clientName: 'admin',
        expectedRole: 'admin',
        storage: _MemoryStorage(),
      );
      final waiterIdentity = IdentityClient(
        origin: origin,
        clientName: 'operational',
        expectedRole: 'waiter',
        storage: _MemoryStorage(),
      );
      final adminSession = await adminIdentity.login('admin', 'admin');
      final waiterSession = await waiterIdentity.login(
        'daguilastro',
        '1234567890@Bc',
      );
      final waiterId = waiterSession.user['id'] as int;

      final adminRealtime = admin.RealtimeClient(
        identity: adminIdentity,
        origin: Uri.parse(_realtimeOrigin),
      );
      final waiterRealtime = op.RealtimeClient(
        identity: waiterIdentity,
        origin: Uri.parse(_realtimeOrigin),
      );
      final adminApi = admin.OperationApi(
        token: adminSession.token,
        identity: adminIdentity,
      );
      final waiterApi = op.OperationApi(
        token: waiterSession.token,
        identity: waiterIdentity,
      );

      var adminLost = 0;
      var waiterLost = 0;
      late final admin.OperationRecoveryController adminRecovery;
      late final admin.OperationRealtimeController adminRt;
      void adminSelectionLost() {
        adminLost++;
        adminRecovery.clear();
        adminRt.clearSelection();
      }

      adminRecovery = admin.OperationRecoveryController(
        api: adminApi,
        onState: () {},
        onSelectionLost: adminSelectionLost,
        onResubscribe: () => adminRt.resubscribe(),
      );
      adminRt = admin.OperationRealtimeController(
        token: adminSession.token,
        client: adminRealtime,
        onEvent: adminRecovery.event,
        onSubscribed: adminRecovery.subscribed,
        onDisconnected: adminRecovery.disconnected,
        onAuthenticationRequired: adminRecovery.authenticationRequired,
        onPermissionsUnavailable: adminRecovery.permissionsUnavailable,
        onSelectionLost: adminSelectionLost,
      );

      late final op.OperationRealtimeController waiterRt;
      final waiterRecovery = op.HallRecovery(
        api: waiterApi,
        userId: waiterId,
        onSelectionLost: () {
          waiterLost++;
          waiterRt.clearSelection();
        },
        onResubscribe: () => waiterRt.resubscribe(),
      );
      waiterRt = op.OperationRealtimeController(
        token: waiterSession.token,
        client: waiterRealtime,
        onEvent: waiterRecovery.event,
        onAcknowledged: waiterRecovery.acknowledged,
        onPermissionsUnavailable: waiterRecovery.permissionsUnavailable,
        onSelectionLost: waiterRecovery.revoke,
        onState: () {
          if (waiterRt.connection != op.OperationRealtimeConnection.live) {
            waiterRecovery.disconnected();
          }
          if (waiterRt.connection ==
              op.OperationRealtimeConnection.authenticationRequired) {
            waiterRecovery.stop();
          }
        },
      );

      admin.HallSummary? hall;
      try {
        hall = await adminApi.createHall(
          'Recovery E2E ${DateTime.now().microsecondsSinceEpoch}',
        );
        final tableId = await _createTable(
          adminIdentity,
          adminSession.token,
          hall.id,
        );
        await adminApi.assignEmployee(hall.id, waiterId);

        adminRecovery.select(hall.id);
        adminRt.select(hall.id);
        waiterRecovery.open(hall.id);
        waiterRt.select(hall.id);
        await _waitFor(
          () => adminRecovery.live && adminRecovery.layout != null,
          'admin subscribed and converged',
        );
        await _waitFor(
          () => waiterRecovery.live && waiterRecovery.layout != null,
          'waiter subscribed and converged',
        );
        expect(adminLost, 0);
        expect(waiterLost, 0);

        final first = await adminApi.updateTableGeometry(
          hall.id,
          tableId,
          x: 12.5,
        );
        await _waitFor(
          () =>
              _adminTable(adminRecovery.layout!, tableId).x == 12.5 &&
              _waiterTable(waiterRecovery.layout!, tableId).x == 12.5,
          'admin edit reached both clients',
        );
        final second = await waiterApi.updateTableGeometry(
          hall.id,
          tableId,
          y: 22.5,
        );
        await _waitFor(
          () =>
              _adminTable(adminRecovery.layout!, tableId).y == 22.5 &&
              _waiterTable(waiterRecovery.layout!, tableId).y == 22.5,
          'waiter edit reached both clients',
        );
        expect(second.layoutVersion, greaterThan(first.layoutVersion));

        // Drop the admin transport and edit while it is unable to receive the
        // events. The reconnect must repair through HTTPS and versions.
        final versionBeforeOutage = adminRecovery.layout!.layoutVersion;
        await adminRealtime.close(1006, 'E2E outage');
        await _waitFor(
          () => !adminRealtime.isConnected && !adminRecovery.live,
          'admin transport and live state dropped',
        );
        final edits = await Future.wait([
          waiterApi.updateTableGeometry(hall.id, tableId, width: 30),
          waiterApi.updateTableGeometry(hall.id, tableId, height: 40),
        ]);
        final lostVersion = edits
            .map((edit) => edit.layoutVersion)
            .reduce((a, b) => a > b ? a : b);
        expect(adminRecovery.layout!.layoutVersion, versionBeforeOutage);
        expect(adminRecovery.layout!.layoutVersion, lessThan(lostVersion));
        await _waitFor(
          () => _waiterTable(waiterRecovery.layout!, tableId).width == 30,
          'waiter applied the first lost edit',
        );
        await _waitFor(
          () => _waiterTable(waiterRecovery.layout!, tableId).height == 40,
          'waiter applied the second lost edit',
        );
        await _waitFor(
          () =>
              adminRealtime.isConnected &&
              adminRecovery.live &&
              adminRecovery.layout!.layoutVersion >= lostVersion,
          'admin reconnected and repaired',
          timeout: const Duration(seconds: 25),
        );
        final repaired = _adminTable(adminRecovery.layout!, tableId);
        expect(repaired.width, 30);
        expect(repaired.height, 40);

        // Admin keeps a hidden hall: no withdrawal, later events still arrive.
        await adminApi.setHallHidden(hall.id, true);
        await _waitFor(
          () => waiterLost == 1 && waiterRecovery.layout == null,
          'waiter withdrew from the hidden hall',
        );
        await _waitFor(
          () =>
              adminRecovery.live &&
              adminRecovery.layout != null &&
              adminRecovery.layout!.hall.hidden,
          'admin kept the hidden hall',
        );
        expect(adminLost, 0);
        await adminApi.updateTableGeometry(hall.id, tableId, rotation: 15);
        await _waitFor(
          () =>
              adminRecovery.live &&
              _adminTable(adminRecovery.layout!, tableId).rotation == 15,
          'admin received an event after hiding',
        );

        // Re-open after showing it, then remove the assignment.
        await adminApi.setHallHidden(hall.id, false);
        await _waitFor(
          () => adminRecovery.layout!.hall.hidden == false,
          'admin observed the hall shown again',
        );
        waiterRecovery.open(hall.id);
        waiterRt.select(hall.id);
        await _waitFor(
          () => waiterRecovery.live && waiterRecovery.layout != null,
          'waiter subscribed again after shown',
        );
        expect(
          _waiterTable(waiterRecovery.layout!, tableId).rotation,
          15,
          reason: 'waiter snapshot includes the edit made while withdrawn',
        );
        await adminApi.removeEmployee(hall.id, waiterId);
        await _waitFor(
          () => waiterLost == 2 && waiterRecovery.layout == null,
          'waiter withdrew after unassignment',
        );
        await _waitFor(
          () => adminRecovery.live && adminRecovery.layout != null,
          'admin stayed subscribed after unassignment',
        );

        final waiterClosed = waiterRealtime.closes
            .firstWhere((close) => close.code == 4401)
            .timeout(const Duration(seconds: 20));
        await waiterIdentity.logout(waiterSession.token);
        expect((await waiterClosed).code, 4401);
        await _waitFor(
          () => !waiterRealtime.isConnected,
          'waiter socket closed after logout',
        );
        expect(
          waiterRt.connection,
          op.OperationRealtimeConnection.authenticationRequired,
        );

        final adminClosed = adminRealtime.closes
            .firstWhere((close) => close.code == 4401)
            .timeout(const Duration(seconds: 20));
        await adminIdentity.logout(adminSession.token);
        expect((await adminClosed).code, 4401);
        await _waitFor(
          () => !adminRealtime.isConnected,
          'admin socket closed after logout',
        );
      } finally {
        await adminRt.dispose();
        await waiterRt.dispose();
        adminRecovery.dispose();
        waiterRecovery.dispose();
        await adminRealtime.dispose();
        await waiterRealtime.dispose();
        try {
          await adminIdentity.logout(adminSession.token);
        } on Object {
          // Already logged out by the scenario.
        }
        try {
          await waiterIdentity.logout(waiterSession.token);
        } on Object {
          // Already logged out by the scenario.
        }
      }
    },
    skip: _enabled
        ? false
        : 'Opt-in real stack: --dart-define=RECOVERY_E2E=true',
    timeout: const Timeout(Duration(minutes: 3)),
  );
}

admin.HallTable _adminTable(admin.HallLayout layout, int id) =>
    layout.tables.firstWhere((table) => table.id == id);

op.HallTable _waiterTable(op.HallLayout layout, int id) =>
    layout.tables.firstWhere((table) => table.id == id);

Future<int> _createTable(
  IdentityClient identity,
  String token,
  int hallId,
) async {
  final response = await identity.authenticatedRequest(
    token: token,
    method: 'POST',
    path: '/api/v1/operation/halls/$hallId/tables',
    body: {'identifier': 'REC1', 'x': 1, 'y': 2, 'width': 10, 'height': 10},
  );
  expect(response.statusCode, 201);
  final body = jsonDecode(response.body) as Map<String, dynamic>;
  return body['id'] as int;
}

Future<void> _waitFor(
  bool Function() condition,
  String reason, {
  Duration timeout = const Duration(seconds: 20),
}) async {
  final deadline = DateTime.now().add(timeout);
  while (!condition()) {
    if (DateTime.now().isAfter(deadline)) {
      fail('Timed out waiting for: $reason');
    }
    await Future<void>.delayed(const Duration(milliseconds: 100));
  }
}
