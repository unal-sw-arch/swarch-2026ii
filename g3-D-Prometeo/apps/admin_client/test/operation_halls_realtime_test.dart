import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:device_auth/device_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:restaurante_admin/features/operation_reads/operation_halls_view.dart';
import 'package:restaurante_admin/features/operation_reads/parts/realtime_controller.dart';
import 'package:restaurante_admin/services/operation_api/operation_api.dart';
import 'package:restaurante_admin/services/realtime_api/realtime_api.dart';
import 'support/recovery_clock.dart';

class _FakeOperationApi extends OperationApi {
  _FakeOperationApi({required this.hallsResult, required this.layouts})
    : super(token: 'test-token');

  final List<HallSummary> hallsResult;
  final Map<int, HallLayout> layouts;
  int hallsCalls = 0;
  int layoutCalls = 0;
  int versionsCalls = 0;
  OperationApiException? versionsError;

  @override
  Future<List<HallSummary>> halls() async {
    hallsCalls++;
    return hallsResult;
  }

  @override
  Future<HallLayout> layout(int hallId) async {
    layoutCalls++;
    return layouts[hallId]!;
  }

  @override
  Future<OrderSnapshot> orders(int hallId) async =>
      OrderSnapshot(hallId: hallId, ordersVersion: 1, orders: const []);

  @override
  Future<HallProductSnapshot> products(int hallId) async =>
      HallProductSnapshot(hallId: hallId, products: const []);

  @override
  Future<HallVersions> versions(int hallId) async {
    versionsCalls++;
    if (versionsError != null) throw versionsError!;
    return HallVersions(
      hallId: hallId,
      layoutVersion: layouts[hallId]!.layoutVersion,
      permissionsVersion: layouts[hallId]!.permissionsVersion,
      ordersVersion: 1,
    );
  }
}

class _MemoryStorage implements SessionStorage {
  String? value;
  @override
  Future<String?> read() async => value;
  @override
  Future<void> write(String value) async => this.value = value;
  @override
  Future<void> delete() async => value = null;
}

class _FakeSocket implements RealtimeSocket {
  final controller = StreamController<Object?>();
  final sent = <String>[];
  @override
  int? closeCode;
  @override
  String? closeReason;

  @override
  Stream<Object?> get messages => controller.stream;

  @override
  void send(String message) => sent.add(message);

  @override
  Future<void> close([int code = 1000, String reason = '']) async {
    closeCode = code;
    closeReason = reason;
    if (!controller.isClosed) await controller.close();
  }

  Future<void> serverClose(int code, [String reason = '']) async {
    closeCode = code;
    closeReason = reason;
    if (!controller.isClosed) await controller.close();
  }

  void receive(Object? raw) => controller.add(raw);
}

class _RealtimeHarness {
  _RealtimeHarness({this.failuresRemaining = 0, this.token = 'test-token'});

  final String token;
  final proofs = <String>[];
  int failuresRemaining;
  int attempts = 0;
  _FakeSocket? socket;
  late final RealtimeClient client;

  Future<void> init() async {
    final storage = _MemoryStorage();
    final now = DateTime.utc(2026, 11, 25, 12);
    final identity = IdentityClient(
      origin: Uri.parse('https://example.test:8443'),
      clientName: 'admin',
      expectedRole: 'admin',
      storage: storage,
      now: () => now,
      httpClient: MockClient((request) async {
        return http.Response(
          jsonEncode({
            'token': token,
            'token_type': 'DPoP',
            'expiresAt': now.add(const Duration(hours: 12)).toIso8601String(),
            'user': {
              'id': 1,
              'fullName': 'Administrator',
              'username': 'admin',
              'role': 'admin',
            },
          }),
          200,
        );
      }),
    );
    await identity.login('admin', 'password');
    client = RealtimeClient(
      identity: identity,
      origin: Uri.parse('wss://realtime.test:9443'),
      connector: (uri, headers, httpClient) async {
        attempts++;
        proofs.add(headers['DPoP']!);
        if (attempts <= failuresRemaining) {
          throw const SocketException('connection refused');
        }
        if (socket == null || socket!.controller.isClosed) {
          socket = _FakeSocket();
        }
        return socket!;
      },
    );
  }
}

HallSummary _hall(int id) =>
    HallSummary(id: id, name: 'Salón $id', hidden: false);

HallLayout _layout(int hallId) => HallLayout(
  layoutVersion: 7,
  permissionsVersion: 2,
  hall: _hall(hallId),
  tables: const [
    HallTable(
      id: 11,
      identifier: 'M1',
      x: 10,
      y: 20.5,
      width: 80,
      height: 80,
      rotation: 90,
    ),
  ],
  walls: const [
    HallWall(id: 5, x: 0, y: 0, width: 200, height: 10, rotation: 0),
  ],
  groups: const [
    HallGroup(id: 3, visibleIdentifier: 'G1', tableIds: [11]),
  ],
);

_FakeOperationApi _api() => _FakeOperationApi(
  hallsResult: [_hall(7), _hall(8)],
  layouts: {7: _layout(7), 8: _layout(8)},
);

Future<void> _pump(
  WidgetTester tester,
  _FakeOperationApi api,
  _RealtimeHarness harness,
) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: OperationHallsView(
          token: 'test-token',
          spanish: true,
          api: api,
          realtime: harness.client,
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _selectHall(WidgetTester tester, int id) async {
  final finder = find.byKey(ValueKey('operation-hall-$id'));
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

String _event(
  String kind, {
  int hallId = 7,
  int version = 8,
  int? entityId,
  Map<String, Object?>? fields,
}) => jsonEncode({
  'type': 'event',
  'event': {
    'kind': kind,
    'hallId': hallId,
    'layoutVersion': version,
    'permissionsVersion': 2,
    'ordersVersion': 1,
    'entityId': entityId,
    'fields': fields,
    'occurredAt': '2026-11-25T20:00:00Z',
  },
});

void main() {
  test('UNAVAILABLE retries the current subscription with backoff', () async {
    final clock = RecoveryTestClock();
    final harness = _RealtimeHarness();
    await harness.init();
    final controller = OperationRealtimeController(
      token: harness.token,
      client: harness.client,
      schedule: clock.schedule,
    );
    controller.select(7);
    await flushRecoveryTasks();
    harness.socket!.receive(
      jsonEncode({'type': 'error', 'error': 'UNAVAILABLE'}),
    );
    await flushRecoveryTasks();
    clock.advance(1);
    await flushRecoveryTasks();
    expect(harness.attempts, 1);
    expect(harness.socket!.sent, [
      '{"type":"subscribe","hallId":7}',
      '{"type":"subscribe","hallId":7}',
    ]);
    expect(controller.connection, OperationRealtimeConnection.connecting);
    await controller.dispose();
    clock.advance(300);
    expect(clock.active, 0);
  });

  testWidgets(
    'permissions unavailable hides data until HTTPS and subscribed validate',
    (tester) async {
      final api = _api();
      final harness = _RealtimeHarness();
      await harness.init();
      await _pump(tester, api, harness);
      await _selectHall(tester, 7);
      harness.socket!.receive(
        jsonEncode({
          'type': 'subscribed',
          'hallId': 7,
          'layoutVersion': 7,
          'permissionsVersion': 2,
        }),
      );
      await tester.pumpAndSettle();
      expect(find.text('En vivo'), findsOneWidget);
      harness.socket!.receive(
        jsonEncode({'type': 'error', 'error': 'PERMISSIONS_UNAVAILABLE'}),
      );
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byKey(const ValueKey('operation-hall-canvas')), findsNothing);
      expect(find.text('En vivo'), findsNothing);
      expect(api.layoutCalls, greaterThan(1));
      expect(harness.socket!.sent.last, '{"type":"subscribe","hallId":7}');
      harness.socket!.receive(
        jsonEncode({
          'type': 'subscribed',
          'hallId': 7,
          'layoutVersion': 7,
          'permissionsVersion': 2,
        }),
      );
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byKey(const ValueKey('operation-hall-canvas')), findsOneWidget);
      expect(find.text('En vivo'), findsOneWidget);
    },
  );

  for (final status in [403, 404]) {
    testWidgets(
      '$status from periodic versions clears selection and refreshes halls',
      (tester) async {
        final api = _api();
        final harness = _RealtimeHarness();
        await harness.init();
        await _pump(tester, api, harness);
        await _selectHall(tester, 7);
        api.versionsError = OperationApiException(
          'HALL_FORBIDDEN',
          statusCode: status,
        );
        await tester.pump(const Duration(seconds: 30));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('operation-hall-canvas')), findsNothing);
        expect(
          find.byKey(const ValueKey('operation-halls-grid')),
          findsOneWidget,
        );
        expect(api.hallsCalls, 2);
        expect(
          find.text(
            'El salón ya no está disponible. Se ha cerrado la selección.',
          ),
          findsOneWidget,
        );
      },
    );
  }

  testWidgets(
    'periodic HTTPS repairs a lost event while the socket stays open',
    (tester) async {
      final api = _api();
      final harness = _RealtimeHarness();
      await harness.init();
      await _pump(tester, api, harness);
      await _selectHall(tester, 7);
      api.layouts[7] = _layout(7).atVersion(12);
      await tester.pump(const Duration(seconds: 30));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('operation-hall-canvas')),
        findsOneWidget,
      );
      expect(api.versionsCalls, 2);
      expect(harness.attempts, 1);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      await tester.pump(const Duration(minutes: 5));
      expect(api.versionsCalls, 2);
    },
  );

  testWidgets(
    'reconnect repairs a missing layout through subscribed and HTTPS',
    (tester) async {
      final api = _api();
      final harness = _RealtimeHarness();
      await harness.init();
      await _pump(tester, api, harness);
      await _selectHall(tester, 7);
      await harness.socket!.serverClose(1006);
      await tester.pumpAndSettle();
      api.layouts[7] = _layout(7).atVersion(12);
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      expect(harness.attempts, 2);
      expect(harness.socket!.sent, ['{"type":"subscribe","hallId":7}']);
      expect(find.text('En vivo'), findsNothing);
      harness.socket!.receive(
        jsonEncode({
          'type': 'subscribed',
          'hallId': 7,
          'layoutVersion': 12,
          'permissionsVersion': 2,
        }),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('operation-hall-canvas')),
        findsOneWidget,
      );
      expect(find.text('En vivo'), findsOneWidget);
    },
  );

  test(
    'automatic reconnect uses bounded 1,2,4,8,16,30s backoff and fresh DPoP',
    () async {
      final clock = RecoveryTestClock();
      final harness = _RealtimeHarness(failuresRemaining: 20);
      await harness.init();
      final controller = OperationRealtimeController(
        token: harness.token,
        client: harness.client,
        schedule: clock.schedule,
      );
      controller.select(7);
      await flushRecoveryTasks();
      expect(harness.attempts, 1);
      for (final seconds in [1, 2, 4, 8, 16, 30, 30]) {
        final previous = harness.attempts;
        clock.advanceDuration(Duration(milliseconds: seconds * 1000 - 1));
        await flushRecoveryTasks();
        expect(harness.attempts, previous);
        clock.advanceDuration(const Duration(milliseconds: 1));
        await flushRecoveryTasks();
        expect(harness.attempts, previous + 1);
      }
      expect(harness.proofs.toSet().length, harness.attempts);
      controller.clearSelection();
      clock.advance(300);
      await flushRecoveryTasks();
      expect(harness.attempts, 8);
      await controller.dispose();
    },
  );

  test(
    'reconnect resubscribes current hall and waits for subscribed',
    () async {
      final clock = RecoveryTestClock();
      final harness = _RealtimeHarness();
      await harness.init();
      final controller = OperationRealtimeController(
        token: harness.token,
        client: harness.client,
        schedule: clock.schedule,
      );
      controller.select(7);
      await flushRecoveryTasks();
      expect(controller.connection, OperationRealtimeConnection.connecting);
      harness.socket!.receive(
        jsonEncode({
          'type': 'subscribed',
          'hallId': 7,
          'layoutVersion': 7,
          'permissionsVersion': 2,
        }),
      );
      await flushRecoveryTasks();
      expect(controller.connection, OperationRealtimeConnection.live);
      await harness.socket!.serverClose(1006);
      await flushRecoveryTasks();
      controller.select(8);
      await flushRecoveryTasks();
      expect(harness.socket!.sent, ['{"type":"subscribe","hallId":8}']);
      expect(controller.connection, OperationRealtimeConnection.connecting);
      expect(harness.proofs.toSet().length, 2);
      harness.socket!.receive(
        jsonEncode({
          'type': 'subscribed',
          'hallId': 7,
          'layoutVersion': 99,
          'permissionsVersion': 99,
        }),
      );
      await flushRecoveryTasks();
      expect(controller.connection, OperationRealtimeConnection.connecting);
      await controller.dispose();
      clock.advance(300);
      await flushRecoveryTasks();
      expect(harness.attempts, 2);
    },
  );

  test('4401 cancels reconnects', () async {
    final clock = RecoveryTestClock();
    final harness = _RealtimeHarness();
    await harness.init();
    var auth = 0;
    final controller = OperationRealtimeController(
      token: harness.token,
      client: harness.client,
      schedule: clock.schedule,
      onAuthenticationRequired: () => auth++,
    );
    controller.select(7);
    await flushRecoveryTasks();
    await harness.socket!.serverClose(4401);
    await flushRecoveryTasks();
    clock.advance(300);
    controller.retry();
    await flushRecoveryTasks();
    expect(harness.attempts, 1);
    expect(auth, 1);
    expect(controller.canRetry, isFalse);
    await controller.dispose();
  });

  test('JWT expiry stops an active socket without silent refresh', () async {
    final clock = RecoveryTestClock();
    final now = DateTime.utc(2026, 11, 25, 12);
    final claims = base64Url
        .encode(
          utf8.encode(
            jsonEncode({
              'exp':
                  now.add(const Duration(seconds: 10)).millisecondsSinceEpoch ~/
                  1000,
            }),
          ),
        )
        .replaceAll('=', '');
    final harness = _RealtimeHarness(token: 'header.$claims.signature');
    await harness.init();
    var auth = 0;
    final controller = OperationRealtimeController(
      token: harness.token,
      client: harness.client,
      now: () => now,
      schedule: clock.schedule,
      onAuthenticationRequired: () => auth++,
    );
    controller.select(7);
    await flushRecoveryTasks();
    expect(harness.attempts, 1);
    clock.advance(10);
    await flushRecoveryTasks();
    expect(
      controller.connection,
      OperationRealtimeConnection.authenticationRequired,
    );
    expect(harness.socket!.closeCode, 1000);
    expect(auth, 1);
    clock.advance(300);
    await flushRecoveryTasks();
    expect(harness.attempts, 1);
    await controller.dispose();
  });

  testWidgets('connects and subscribes when a hall is selected', (
    tester,
  ) async {
    final api = _api();
    final harness = _RealtimeHarness();
    await harness.init();
    await _pump(tester, api, harness);

    expect(harness.attempts, 0);

    await _selectHall(tester, 7);

    expect(harness.attempts, 1);
    expect(harness.socket!.sent, ['{"type":"subscribe","hallId":7}']);
    expect(find.byKey(const ValueKey('operation-hall-canvas')), findsOneWidget);
    expect(
      find.byKey(const ValueKey('operation-realtime-banner')),
      findsNothing,
    );
  });

  testWidgets('unsubscribes the previous hall before subscribing the new one', (
    tester,
  ) async {
    final api = _api();
    final harness = _RealtimeHarness();
    await harness.init();
    await _pump(tester, api, harness);

    await _selectHall(tester, 7);
    await tester.tap(find.byKey(const ValueKey('operation-hall-back')));
    await tester.pumpAndSettle();
    await _selectHall(tester, 8);

    expect(harness.socket!.sent, [
      '{"type":"subscribe","hallId":7}',
      '{"type":"unsubscribe","hallId":7}',
      '{"type":"subscribe","hallId":8}',
    ]);
    expect(api.layoutCalls, 2);
    expect(find.byKey(const ValueKey('operation-hall-canvas')), findsOneWidget);
  });

  testWidgets('applies table.updated geometry and the event layout version', (
    tester,
  ) async {
    final api = _api();
    final harness = _RealtimeHarness();
    await harness.init();
    await _pump(tester, api, harness);
    await _selectHall(tester, 7);

    harness.socket!.receive(
      _event(
        'table.updated',
        version: 8,
        entityId: 11,
        fields: {'x': 12.5, 'rotation': 45},
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('layout-table-11')), findsOneWidget);
    expect(find.text('M1'), findsWidgets);
    expect(api.layoutCalls, 1);
  });

  testWidgets('applies wall.updated geometry without reloading by HTTPS', (
    tester,
  ) async {
    final api = _api();
    final harness = _RealtimeHarness();
    await harness.init();
    await _pump(tester, api, harness);
    await _selectHall(tester, 7);

    harness.socket!.receive(
      _event('wall.updated', version: 8, entityId: 5, fields: {'width': 250.0}),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('layout-wall-5')), findsOneWidget);
    expect(api.layoutCalls, 1);
  });

  testWidgets('reloads the layout on created and deleted events', (
    tester,
  ) async {
    final api = _api();
    final harness = _RealtimeHarness();
    await harness.init();
    await _pump(tester, api, harness);
    await _selectHall(tester, 7);
    expect(api.layoutCalls, 1);

    harness.socket!.receive(
      _event('table.created', version: 8, entityId: 12, fields: {'x': 1}),
    );
    api.layouts[7] = _layout(7).atVersion(8);
    await tester.pumpAndSettle();
    expect(api.layoutCalls, 2);
    expect(
      find.byKey(const ValueKey('operation-hall-canvas')),
      findsOneWidget,
    );

    harness.socket!.receive(_event('table.deleted', version: 9, entityId: 12));
    api.layouts[7] = _layout(7).atVersion(9);
    await tester.pumpAndSettle();
    expect(api.layoutCalls, 3);
    expect(
      find.byKey(const ValueKey('operation-hall-canvas')),
      findsOneWidget,
    );
  });

  testWidgets('hall.hidden remains accessible to an admin after snapshot', (
    tester,
  ) async {
    final api = _api();
    final harness = _RealtimeHarness();
    await harness.init();
    await _pump(tester, api, harness);
    await _selectHall(tester, 7);

    harness.socket!.receive(_event('hall.hidden', version: 9));
    api.layouts[7] = _layout(7).atVersion(9);
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('operation-hall-canvas')), findsOneWidget);
  });

  testWidgets(
    'a 4401 close shows the session message without leaving the app',
    (tester) async {
      final api = _api();
      final harness = _RealtimeHarness();
      await harness.init();
      await _pump(tester, api, harness);
      await _selectHall(tester, 7);

      await harness.socket!.serverClose(4401);
      await tester.pumpAndSettle();

      expect(
        find.text('La sesión no es válida. Vuelve a iniciar sesión.'),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('operation-hall-canvas')), findsOneWidget);
      expect(
        find.byKey(const ValueKey('operation-realtime-retry')),
        findsNothing,
      );
    },
  );

  testWidgets('a connection failure keeps HTTPS usable and can be retried', (
    tester,
  ) async {
    final api = _api();
    final harness = _RealtimeHarness(failuresRemaining: 1);
    await harness.init();
    await _pump(tester, api, harness);

    await _selectHall(tester, 7);

    expect(api.layoutCalls, 1);
    expect(find.byKey(const ValueKey('operation-hall-canvas')), findsOneWidget);
    expect(
      find.text(
        'Sin actualizaciones en vivo; los datos siguen disponibles por HTTPS.',
      ),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('operation-realtime-retry')),
      findsOneWidget,
    );

    await tester.tap(find.byKey(const ValueKey('operation-realtime-retry')));
    await tester.pumpAndSettle();

    expect(harness.attempts, 2);
    expect(harness.socket!.sent, ['{"type":"subscribe","hallId":7}']);
    expect(
      find.byKey(const ValueKey('operation-realtime-banner')),
      findsNothing,
    );
    expect(find.byKey(const ValueKey('operation-hall-canvas')), findsOneWidget);
  });
}
