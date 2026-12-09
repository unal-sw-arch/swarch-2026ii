import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:device_auth/device_auth.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:restaurante_admin/services/admin_realtime.dart';
import 'package:restaurante_admin/services/operation_api/operation_api.dart';
import 'package:restaurante_admin/services/realtime_api/realtime_api.dart';

import 'support/recovery_clock.dart';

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

class _FakeOperationApi extends OperationApi {
  _FakeOperationApi(this.hallsResult) : super(token: 'test-token');

  List<HallSummary> hallsResult;
  int hallsCalls = 0;

  @override
  Future<List<HallSummary>> halls() async {
    hallsCalls++;
    return hallsResult;
  }
}

HallSummary _hall(int id, {bool hidden = false}) =>
    HallSummary(id: id, name: 'Salón $id', hidden: hidden);

class _Harness {
  _Harness({this.failuresRemaining = 0});

  final int failuresRemaining;
  final proofs = <String>[];
  final connections =
      <({Uri uri, Map<String, String> headers, HttpClient? client})>[];
  int attempts = 0;
  _FakeSocket? socket;
  late final RealtimeClient client;

  Future<void> init() async {
    final now = DateTime.utc(2026, 11, 25, 12);
    final identity = IdentityClient(
      origin: Uri.parse('https://example.test:8443'),
      clientName: 'admin',
      expectedRole: 'admin',
      storage: _MemoryStorage(),
      now: () => now,
      httpClient: MockClient((request) async {
        return http.Response(
          jsonEncode({
            'token': 'test-token',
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
        connections.add((uri: uri, headers: headers, client: httpClient));
        proofs.add(headers['DPoP']!);
        if (attempts <= failuresRemaining) {
          throw const SocketException('connection refused');
        }
        final next = _FakeSocket();
        socket = next;
        return next;
      },
    );
  }
}

String _event(
  String kind, {
  int hallId = 1,
  int? entityId,
  int layoutVersion = 4,
  int permissionsVersion = 3,
  int ordersVersion = 7,
  Map<String, Object?>? fields,
}) => jsonEncode({
  'type': 'event',
  'event': {
    'kind': kind,
    'hallId': hallId,
    'layoutVersion': layoutVersion,
    'permissionsVersion': permissionsVersion,
    'ordersVersion': ordersVersion,
    'entityId': entityId,
    'fields': fields,
    'occurredAt': '2026-11-25T20:00:00Z',
  },
});

void main() {
  test(
    'start loads visible halls, connects with DPoP and subscribes each',
    () async {
      final harness = _Harness();
      await harness.init();
      final api = _FakeOperationApi([
        _hall(1),
        _hall(2),
        _hall(3, hidden: true),
      ]);
      final service = AdminRealtimeService(
        'test-token',
        realtime: harness.client,
        api: api,
      );
      addTearDown(service.dispose);

      await service.start();

      expect(api.hallsCalls, 1);
      expect(harness.attempts, 1);
      expect(harness.socket!.sent, [
        '{"type":"subscribe","hallId":1}',
        '{"type":"subscribe","hallId":2}',
      ]);
      final connection = harness.connections.single;
      expect(connection.uri.path, '/api/v1/realtime');
      expect(connection.headers['Authorization'], 'DPoP test-token');
      expect(connection.headers['Authorization'], isNot(contains('Bearer')));
    },
  );

  test('empty token neither loads halls nor opens a socket', () async {
    final harness = _Harness();
    await harness.init();
    final api = _FakeOperationApi([_hall(1)]);
    final service = AdminRealtimeService(
      '',
      realtime: harness.client,
      api: api,
    );
    addTearDown(service.dispose);

    await service.start();

    expect(api.hallsCalls, 0);
    expect(harness.attempts, 0);
  });

  test('maps operation events and changes flags', () async {
    final harness = _Harness();
    await harness.init();
    final api = _FakeOperationApi([_hall(1), _hall(2)]);
    final service = AdminRealtimeService(
      'test-token',
      realtime: harness.client,
      api: api,
    );
    addTearDown(service.dispose);
    final received = <AdminRealtimeMessage>[];
    service.messages.listen(received.add);
    await service.start();

    harness.socket!.receive(_event('order.created', hallId: 2, entityId: 9));
    await pumpEventQueue();
    final order = received.single;
    expect(order.type, 'order.created');
    expect(order.hallId, 2);
    expect(order.resource, 'order');
    expect(order.version, 7);
    expect(order.payload['kind'], 'order.created');
    expect(order.payload['ordersVersion'], 7);
    expect(order.changesActivity, isTrue);
    expect(order.changesDashboard, isTrue);
    expect(order.changesCatalog, isFalse);

    harness.socket!.receive(_event('table.updated', hallId: 1, entityId: 4));
    await pumpEventQueue();
    final table = received.last;
    expect(table.resource, 'table');
    expect(table.version, 4);
    expect(table.changesActivity, isFalse);
    expect(table.changesDashboard, isFalse);

    harness.socket!.receive(_event('employee.assigned', hallId: 1));
    await pumpEventQueue();
    expect(received.last.changesActivity, isTrue);
    expect(received.last.changesDashboard, isTrue);
  });

  test(
    'refreshHalls adds new halls and cancels hidden or missing ones',
    () async {
      final harness = _Harness();
      await harness.init();
      final api = _FakeOperationApi([_hall(1), _hall(2)]);
      final service = AdminRealtimeService(
        'test-token',
        realtime: harness.client,
        api: api,
      );
      addTearDown(service.dispose);
      await service.start();
      expect(harness.socket!.sent, [
        '{"type":"subscribe","hallId":1}',
        '{"type":"subscribe","hallId":2}',
      ]);

      api.hallsResult = [_hall(2, hidden: true), _hall(3)];
      await service.refreshHalls();

      expect(harness.socket!.sent.sublist(2), [
        '{"type":"unsubscribe","hallId":1}',
        '{"type":"unsubscribe","hallId":2}',
        '{"type":"subscribe","hallId":3}',
      ]);
    },
  );

  test('hall.hidden cancels its subscription', () async {
    final harness = _Harness();
    await harness.init();
    final api = _FakeOperationApi([_hall(1), _hall(2)]);
    final service = AdminRealtimeService(
      'test-token',
      realtime: harness.client,
      api: api,
    );
    addTearDown(service.dispose);
    await service.start();

    harness.socket!.receive(_event('hall.hidden', hallId: 2));
    await pumpEventQueue();

    expect(harness.socket!.sent.last, '{"type":"unsubscribe","hallId":2}');
    api.hallsResult = [_hall(1), _hall(2, hidden: true)];
    await service.refreshHalls();
    expect(
      harness.socket!.sent.where(
        (value) => value == '{"type":"subscribe","hallId":2}',
      ),
      hasLength(1),
    );
  });

  test('reconnect uses 1,2,4,8,16,30s backoff and fresh DPoP', () async {
    final clock = RecoveryTestClock();
    final harness = _Harness(failuresRemaining: 20);
    await harness.init();
    final api = _FakeOperationApi([_hall(1)]);
    final service = AdminRealtimeService(
      'test-token',
      realtime: harness.client,
      api: api,
      schedule: clock.schedule,
    );
    addTearDown(service.dispose);

    await service.start();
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
  });

  test(
    'transport close reconnects and resubscribes every visible hall',
    () async {
      final clock = RecoveryTestClock();
      final harness = _Harness();
      await harness.init();
      final api = _FakeOperationApi([_hall(1), _hall(2)]);
      final service = AdminRealtimeService(
        'test-token',
        realtime: harness.client,
        api: api,
        schedule: clock.schedule,
      );
      addTearDown(service.dispose);
      await service.start();

      await harness.socket!.serverClose(1006);
      await flushRecoveryTasks();
      clock.advance(1);
      await flushRecoveryTasks();

      expect(harness.attempts, 2);
      expect(harness.socket!.sent, [
        '{"type":"subscribe","hallId":1}',
        '{"type":"subscribe","hallId":2}',
      ]);
      expect(harness.proofs.toSet().length, 2);
    },
  );

  test('4401 stops the retry loop', () async {
    final clock = RecoveryTestClock();
    final harness = _Harness();
    await harness.init();
    final api = _FakeOperationApi([_hall(1)]);
    final service = AdminRealtimeService(
      'test-token',
      realtime: harness.client,
      api: api,
      schedule: clock.schedule,
    );
    addTearDown(service.dispose);
    await service.start();

    await harness.socket!.serverClose(4401);
    await flushRecoveryTasks();
    clock.advance(300);
    await flushRecoveryTasks();

    expect(harness.attempts, 1);
  });

  test('authentication failure during connect stops the retry loop', () async {
    final clock = RecoveryTestClock();
    final harness = _Harness();
    await harness.init();
    final api = _FakeOperationApi([_hall(1)]);
    final service = AdminRealtimeService(
      'stale-token',
      realtime: harness.client,
      api: api,
      schedule: clock.schedule,
    );
    addTearDown(service.dispose);

    await service.start();
    clock.advance(300);
    await flushRecoveryTasks();

    expect(harness.attempts, 0);
  });

  test('dispose closes the socket and cancels pending retries', () async {
    final clock = RecoveryTestClock();
    final harness = _Harness(failuresRemaining: 1);
    await harness.init();
    final api = _FakeOperationApi([_hall(1)]);
    final service = AdminRealtimeService(
      'test-token',
      realtime: harness.client,
      api: api,
      schedule: clock.schedule,
    );

    await service.start();
    expect(harness.attempts, 1);
    await service.dispose();
    clock.advance(300);
    await flushRecoveryTasks();

    expect(harness.attempts, 1);
    expect(clock.active, 0);
  });

  test('dispose closes an active socket without reconnecting', () async {
    final clock = RecoveryTestClock();
    final harness = _Harness();
    await harness.init();
    final api = _FakeOperationApi([_hall(1)]);
    final service = AdminRealtimeService(
      'test-token',
      realtime: harness.client,
      api: api,
      schedule: clock.schedule,
    );
    await service.start();

    await service.dispose();
    clock.advance(300);
    await flushRecoveryTasks();

    expect(harness.socket!.closeCode, 1000);
    expect(harness.attempts, 1);
    expect(clock.active, 0);
  });

  test('legacy changesCatalog remains compatible', () {
    expect(
      const AdminRealtimeMessage(
        type: 'catalog.product.changed',
      ).changesCatalog,
      isTrue,
    );
    expect(
      const AdminRealtimeMessage(
        type: 'realtime.resync-required',
        staleResources: {'catalog'},
      ).changesCatalog,
      isTrue,
    );
    expect(
      const AdminRealtimeMessage(type: 'order.created').changesCatalog,
      isFalse,
    );
  });
}
