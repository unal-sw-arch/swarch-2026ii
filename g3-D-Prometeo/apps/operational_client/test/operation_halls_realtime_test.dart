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
import 'package:restaurante_operational/features/operation_reads/parts/realtime_controller.dart';
import 'support/manual_scheduler.dart';

class _FakeOperationApi extends OperationApi {
  _FakeOperationApi({required this.hallsResult, required this.layouts})
    : super(token: 'test-token');

  final List<HallSummary> hallsResult;
  final Map<int, HallLayout> layouts;
  List<OperationOrder> openOrders = const [];
  int ordersVersion = 1;
  int hallsCalls = 0;
  int layoutCalls = 0;
  Object? versionsError;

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
  Future<HallVersions> versions(int hallId) async {
    if (versionsError != null) throw versionsError!;
    return HallVersions(
      hallId: hallId,
      layoutVersion: layouts[hallId]!.layoutVersion,
      permissionsVersion: layouts[hallId]!.permissionsVersion,
      ordersVersion: 1,
    );
  }

  @override
  Future<OrderSnapshot> orders(int hallId) async => OrderSnapshot(
    hallId: hallId,
    ordersVersion: ordersVersion,
    orders: List.unmodifiable(openOrders),
  );

  @override
  Future<HallProductSnapshot> products(int hallId) async =>
      HallProductSnapshot(hallId: hallId, products: const []);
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
  _FakeSocket({this.autoAcknowledge = true});
  final bool autoAcknowledge;
  final controller = StreamController<Object?>();
  final sent = <String>[];
  @override
  int? closeCode;
  @override
  String? closeReason;

  @override
  Stream<Object?> get messages => controller.stream;

  @override
  void send(String message) {
    sent.add(message);
    final command = jsonDecode(message) as Map<String, dynamic>;
    if (command['type'] == 'subscribe' && autoAcknowledge) {
      receive(
        jsonEncode({
          'type': 'subscribed',
          'hallId': command['hallId'],
          'layoutVersion': 7,
          'permissionsVersion': 2,
        }),
      );
    }
  }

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
  _RealtimeHarness({
    this.failuresRemaining = 0,
    this.token = 'test-token',
    this.autoAcknowledge = true,
  });

  int failuresRemaining;
  final String token;
  final bool autoAcknowledge;
  int attempts = 0;
  final proofs = <String>[];
  Completer<RealtimeSocket>? pendingConnection;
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
            'token': token,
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
        proofs.add(headers['DPoP']!);
        if (pendingConnection != null) return pendingConnection!.future;
        if (attempts <= failuresRemaining) {
          throw const SocketException('connection refused');
        }
        if (socket == null || socket!.controller.isClosed) {
          socket = _FakeSocket(autoAcknowledge: autoAcknowledge);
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
      height: 60,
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
  int ordersVersion = 1,
  int? entityId,
  Map<String, Object?>? fields,
}) => jsonEncode({
  'type': 'event',
  'event': {
    'kind': kind,
    'hallId': hallId,
    'layoutVersion': version,
    'permissionsVersion': 2,
    'ordersVersion': ordersVersion,
    'entityId': entityId,
    'fields': fields,
    'occurredAt': '2026-11-25T20:00:00Z',
  },
});

void main() {
  test(
    'disposing during handshake closes the late socket without subscribing',
    () async {
      final harness = _RealtimeHarness()
        ..pendingConnection = Completer<RealtimeSocket>();
      await harness.init();
      final clock = ManualScheduler();
      final controller = OperationRealtimeController(
        token: harness.token,
        client: harness.client,
        schedule: clock.schedule,
      );
      controller.select(7);
      await flushTasks();
      expect(harness.attempts, 1);
      await controller.dispose();
      final lateSocket = _FakeSocket();
      harness.pendingConnection!.complete(lateSocket);
      await flushTasks();
      expect(lateSocket.closeCode, 1000);
      expect(lateSocket.sent, isEmpty);
      expect(harness.client.isConnected, isFalse);
      expect(clock.activeCount, 0);
    },
  );

  testWidgets('does not claim live before subscribed acknowledges the hall', (
    tester,
  ) async {
    final api = _api();
    final harness = _RealtimeHarness(autoAcknowledge: false);
    await harness.init();
    await _pump(tester, api, harness);
    await _selectHall(tester, 7);
    expect(find.text('Sincronizando salón…'), findsOneWidget);
    harness.socket!.receive(
      jsonEncode({
        'type': 'subscribed',
        'hallId': 7,
        'layoutVersion': 7,
        'permissionsVersion': 2,
      }),
    );
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('operation-realtime-banner')),
      findsNothing,
    );
  });

  testWidgets(
    'PERMISSIONS_UNAVAILABLE hides the layout and resets the toolbar until revalidated',
    (tester) async {
      final api = _api();
      final harness = _RealtimeHarness();
      await harness.init();
      await _pump(tester, api, harness);
      await _selectHall(tester, 7);
      await tester.tap(find.byKey(const ValueKey('operation-bottom-move')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('operation-layout-autosave-hint')),
        findsOneWidget,
      );
      harness.socket!.receive(
        '{"type":"error","error":"PERMISSIONS_UNAVAILABLE"}',
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('operation-layout')), findsNothing);
      expect(find.byKey(const ValueKey('operation-bottom-bar')), findsNothing);
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('operation-layout')), findsOneWidget);
      expect(
        find.byKey(const ValueKey('operation-layout-tap-hint')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('operation-realtime-banner')),
        findsNothing,
      );
    },
  );

  for (final status in [403, 404]) {
    testWidgets(
      '/versions $status removes layout/selection and refreshes halls',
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
        api.hallsResult.removeWhere((hall) => hall.id == 7);
        await tester.pump(const Duration(seconds: 30));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('operation-layout')), findsNothing);
        expect(find.byKey(const ValueKey('operation-hall-7')), findsNothing);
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

  test(
    'reconnect backoff is 1,2,4,8,16,30,30 and cancels on clear/dispose',
    () async {
      final harness = _RealtimeHarness(failuresRemaining: 100);
      await harness.init();
      final clock = ManualScheduler();
      final controller = OperationRealtimeController(
        token: harness.token,
        client: harness.client,
        schedule: clock.schedule,
      );
      controller.select(7);
      await flushTasks();
      expect(harness.attempts, 1);
      for (final delay in [1, 2, 4, 8, 16, 30, 30]) {
        final before = harness.attempts;
        await clock.advance(Duration(milliseconds: delay * 1000 - 1));
        expect(harness.attempts, before);
        await clock.advance(const Duration(milliseconds: 1));
        expect(harness.attempts, before + 1);
      }
      expect(
        harness.proofs.toSet().length,
        harness.proofs.length,
        reason: 'Every attempt must have a fresh DPoP proof',
      );
      controller.clearSelection();
      await clock.advance(const Duration(minutes: 2));
      expect(harness.attempts, 8);
      expect(clock.activeCount, 0);
      await controller.dispose();
    },
  );

  test(
    'reconnect re-subscribes only the current hall with a fresh proof',
    () async {
      final harness = _RealtimeHarness();
      await harness.init();
      final clock = ManualScheduler();
      final controller = OperationRealtimeController(
        token: harness.token,
        client: harness.client,
        schedule: clock.schedule,
      );
      controller.select(7);
      await flushTasks();
      expect(controller.connection, OperationRealtimeConnection.live);
      await harness.socket!.serverClose(1006);
      await flushTasks();
      controller.select(8);
      await flushTasks();
      expect(harness.attempts, 2);
      expect(harness.socket!.sent, ['{"type":"subscribe","hallId":8}']);
      expect(harness.proofs.toSet().length, 2);
      await controller.dispose();
      await clock.advance(const Duration(minutes: 2));
      expect(harness.attempts, 2);
    },
  );

  test(
    '4401 is terminal and never reconnects even after retry/select',
    () async {
      final harness = _RealtimeHarness();
      await harness.init();
      final clock = ManualScheduler();
      final controller = OperationRealtimeController(
        token: harness.token,
        client: harness.client,
        schedule: clock.schedule,
      );
      controller.select(7);
      await flushTasks();
      await harness.socket!.serverClose(4401);
      await flushTasks();
      controller.retry();
      controller.select(8);
      await clock.advance(const Duration(minutes: 5));
      expect(
        controller.connection,
        OperationRealtimeConnection.authenticationRequired,
      );
      expect(harness.attempts, 1);
      expect(clock.activeCount, 0);
      await controller.dispose();
    },
  );

  test('JWT expiry stops reconnect without refreshing the session', () async {
    final now = DateTime.utc(2026, 11, 25, 12);
    final exp =
        now.add(const Duration(seconds: 3)).millisecondsSinceEpoch ~/ 1000;
    final token =
        'e30.${base64Url.encode(utf8.encode(jsonEncode({'exp': exp}))).replaceAll('=', '')}.signature';
    final harness = _RealtimeHarness(token: token, failuresRemaining: 100);
    await harness.init();
    final clock = ManualScheduler();
    final controller = OperationRealtimeController(
      token: token,
      client: harness.client,
      schedule: clock.schedule,
      now: () => now.add(clock.elapsed),
    );
    controller.select(7);
    await flushTasks();
    await clock.advance(const Duration(seconds: 1));
    expect(harness.attempts, 2);
    await clock.advance(const Duration(seconds: 2));
    expect(
      controller.connection,
      OperationRealtimeConnection.authenticationRequired,
    );
    final before = harness.attempts;
    await clock.advance(const Duration(minutes: 5));
    expect(harness.attempts, before);
    expect(clock.activeCount, 0);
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

    final before = tester.getTopLeft(
      find.byKey(const ValueKey('layout-table-11')),
    );
    harness.socket!.receive(
      _event(
        'table.updated',
        version: 8,
        entityId: 11,
        fields: {'x': 12.5, 'rotation': 45},
      ),
    );
    await tester.pumpAndSettle();

    final after = tester.getTopLeft(
      find.byKey(const ValueKey('layout-table-11')),
    );
    expect(after, isNot(equals(before)));
    expect(find.textContaining('M1'), findsWidgets);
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
      _event('wall.updated', version: 8, entityId: 5, fields: {'width': 250.0}),
    );
    await tester.pumpAndSettle();

    expect(
      tester.getSize(find.byKey(const ValueKey('layout-wall-5'))).width,
      250,
    );
    expect(find.text('Versión: 8'), findsOneWidget);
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

    api.layouts[7] = _layout(7).withVersions(8, 2);
    harness.socket!.receive(
      _event('table.created', version: 8, entityId: 12, fields: {'x': 1}),
    );
    await tester.pumpAndSettle();
    expect(api.layoutCalls, 2);
    expect(find.text('Versión: 8'), findsOneWidget);

    api.layouts[7] = _layout(7).withVersions(9, 2);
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

  testWidgets('el color de mesa sigue los eventos de pedidos', (tester) async {
    final api = _api();
    api.openOrders = [_openOrder(11, OrderStatus.eating)];
    final harness = _RealtimeHarness();
    await harness.init();
    await _pump(tester, api, harness);
    await _selectHall(tester, 7);

    expect(_tableColor(tester, 11), const Color(0xFFDDF1D9));

    harness.socket!.receive(
      _event(
        'order.updated',
        version: 8,
        ordersVersion: 2,
        entityId: 100,
        fields: {'order': _orderJson(100, 11, 'waiting')},
      ),
    );
    await tester.pumpAndSettle();

    expect(_tableColor(tester, 11), const Color(0xFFFFF1B8));
  });
}

OperationOrder _openOrder(int tableId, OrderStatus status) => OperationOrder(
  id: 100,
  hallId: 7,
  tableId: tableId,
  external: false,
  customerName: null,
  status: status,
  openedBy: 7,
  openedAt: DateTime.utc(2026, 11, 25, 12),
  closedAt: null,
  items: const [],
  total: 0,
  accounts: const [],
  accountsTotal: 0,
  unassigned: 0,
  payments: const [],
  totalPaid: 0,
  remaining: 0,
  totalTip: 0,
);

Map<String, Object?> _orderJson(int id, int tableId, String status) => {
  'id': id,
  'hallId': 7,
  'tableId': tableId,
  'external': false,
  'customerName': null,
  'status': status,
  'openedBy': 7,
  'openedAt': '2026-11-25T12:00:00Z',
  'closedAt': null,
  'items': const <Object?>[],
  'total': 0,
  'accounts': const <Object?>[],
  'accountsTotal': 0,
  'unassigned': 0,
  'payments': const <Object?>[],
  'totalPaid': 0,
  'remaining': 0,
  'totalTip': 0,
};

Color? _tableColor(WidgetTester tester, int id) {
  final container = tester.widget<AnimatedContainer>(
    find.descendant(
      of: find.byKey(ValueKey('layout-table-$id')),
      matching: find.byType(AnimatedContainer),
    ),
  );
  return (container.decoration as BoxDecoration).color;
}
