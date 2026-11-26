import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:device_auth/device_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:restaurante_operational/features/operation_reads/operation_halls_view.dart';
import 'package:restaurante_operational/services/operation_api/operation_api.dart';
import 'package:restaurante_operational/services/realtime_api/realtime_api.dart';

class _FakeOperationApi extends OperationApi {
  _FakeOperationApi({required this.hallsResult, required this.layouts})
    : super(token: 'test-token');

  final List<HallSummary> hallsResult;
  final Map<int, HallLayout> layouts;
  int hallsCalls = 0;
  int layoutCalls = 0;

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
  _RealtimeHarness({this.failuresRemaining = 0});

  int failuresRemaining;
  int attempts = 0;
  _FakeSocket? socket;
  late final RealtimeClient client;

  Future<void> init() async {
    final storage = _MemoryStorage();
    final now = DateTime.utc(2026, 11, 25, 12);
    final identity = IdentityClient(
      origin: Uri.parse('https://example.test:8443'),
      clientName: 'operational',
      expectedRole: 'waiter',
      storage: storage,
      now: () => now,
      httpClient: MockClient((request) async {
        return http.Response(
          jsonEncode({
            'token': 'test-token',
            'token_type': 'DPoP',
            'expiresAt': now.add(const Duration(hours: 12)).toIso8601String(),
            'user': {
              'id': 7,
              'fullName': 'Waiter',
              'username': 'waiter',
              'role': 'waiter',
            },
          }),
          200,
        );
      }),
    );
    await identity.login('waiter', 'password');
    client = RealtimeClient(
      identity: identity,
      origin: Uri.parse('wss://realtime.test:9443'),
      connector: (uri, headers, httpClient) async {
        attempts++;
        if (attempts <= failuresRemaining) {
          throw const SocketException('connection refused');
        }
        return socket ??= _FakeSocket();
      },
    );
  }
}

HallSummary _hall(int id) =>
    HallSummary(id: id, name: 'Salón $id', hidden: false);

HallLayout _layout(int hallId) => HallLayout(
  hall: _hall(hallId),
  tables: const [
    HallTable(
      id: 11,
      identifier: 'M1',
      x: 10,
      y: 20.5,
      width: 30,
      height: 40,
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
    'entityId': entityId,
    'fields': fields,
    'occurredAt': '2026-11-25T20:00:00Z',
  },
});

void main() {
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
    expect(find.byKey(const ValueKey('operation-layout')), findsOneWidget);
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
    await _selectHall(tester, 8);

    expect(harness.socket!.sent, [
      '{"type":"subscribe","hallId":7}',
      '{"type":"unsubscribe","hallId":7}',
      '{"type":"subscribe","hallId":8}',
    ]);
    expect(api.layoutCalls, 2);
    expect(find.text('ID: 8'), findsOneWidget);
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

    expect(find.textContaining('x 12.5'), findsOneWidget);
    expect(find.textContaining('45°'), findsOneWidget);
    expect(find.textContaining('M1'), findsOneWidget);
    expect(find.text('Versión: 8'), findsOneWidget);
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
      _event('wall.updated', version: 9, entityId: 5, fields: {'width': 250.0}),
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('250×10'), findsOneWidget);
    expect(find.text('Versión: 9'), findsOneWidget);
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
    await tester.pumpAndSettle();
    expect(api.layoutCalls, 2);
    expect(find.text('Versión: 8'), findsOneWidget);

    harness.socket!.receive(_event('table.deleted', version: 9, entityId: 12));
    await tester.pumpAndSettle();
    expect(api.layoutCalls, 3);
    expect(find.text('Versión: 9'), findsOneWidget);
  });

  testWidgets('hall.hidden clears the selection and shows a notice', (
    tester,
  ) async {
    final api = _api();
    final harness = _RealtimeHarness();
    await harness.init();
    await _pump(tester, api, harness);
    await _selectHall(tester, 7);

    harness.socket!.receive(_event('hall.hidden', version: 9));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('operation-layout')), findsNothing);
    expect(
      find.text('Selecciona un salón para ver su distribución.'),
      findsOneWidget,
    );
    expect(
      find.text('El salón ya no está disponible. Se ha cerrado la selección.'),
      findsOneWidget,
    );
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
      expect(find.byKey(const ValueKey('operation-layout')), findsOneWidget);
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
    expect(find.byKey(const ValueKey('operation-layout')), findsOneWidget);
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
    expect(find.byKey(const ValueKey('operation-layout')), findsOneWidget);
  });
}
