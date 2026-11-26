import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:restaurante_operational/features/operation_reads/parts/hall_recovery.dart';
import 'package:restaurante_operational/features/operation_reads/parts/realtime_events.dart';
import 'package:restaurante_operational/services/operation_api/operation_api.dart';
import 'support/manual_scheduler.dart';

HallLayout snapshot(int hall, int version, {int permissions = 1}) => HallLayout(
  hall: HallSummary(id: hall, name: 'Hall $hall', hidden: false),
  layoutVersion: version,
  permissionsVersion: permissions,
  tables: const [
    HallTable(
      id: 1,
      identifier: '1',
      x: 0,
      y: 0,
      width: 20,
      height: 20,
      rotation: 0,
    ),
  ],
  walls: const [],
  groups: const [],
);

OperationRealtimeEvent move(int hall, int version, double x) =>
    OperationRealtimeEvent(
      kind: 'table.updated',
      hallId: hall,
      layoutVersion: version,
      permissionsVersion: 1,
      ordersVersion: 1,
      entityId: 1,
      fields: {'x': x},
    );

class FakeApi extends OperationApi {
  FakeApi() : super(token: 'fake');
  final requests = <Completer<HallLayout>>[];
  final versionRequests = <int>[];
  HallVersions current = const HallVersions(
    hallId: 1,
    layoutVersion: 1,
    permissionsVersion: 1,
    ordersVersion: 1,
  );
  Object? versionError;
  Completer<HallVersions>? pendingVersions;
  @override
  Future<HallLayout> layout(int id) {
    final request = Completer<HallLayout>();
    requests.add(request);
    return request.future;
  }

  @override
  Future<HallVersions> versions(int id) async {
    versionRequests.add(id);
    if (pendingVersions != null) return pendingVersions!.future;
    if (versionError != null) throw versionError!;
    return HallVersions(
      hallId: id,
      layoutVersion: current.layoutVersion,
      permissionsVersion: current.permissionsVersion,
      ordersVersion: current.ordersVersion,
    );
  }
}

Future<void> flush() async {
  for (var i = 0; i < 10; i++) {
    await Future<void>.value();
  }
}

void main() {
  test(
    'another employee removal repairs permissions without revoking this user',
    () async {
      final api = FakeApi();
      final recovery = HallRecovery(api: api, userId: 7);
      addTearDown(recovery.dispose);
      recovery.open(1);
      api.requests.single.complete(snapshot(1, 1));
      await flush();
      recovery.event(
        const OperationRealtimeEvent(
          kind: 'employee.removed',
          entityId: 9,
          hallId: 1,
          layoutVersion: 1,
          permissionsVersion: 2,
          ordersVersion: 1,
        ),
      );
      api.requests.last.complete(snapshot(1, 1, permissions: 2));
      await flush();
      expect(recovery.hallId, 1);
      expect(recovery.layout!.permissionsVersion, 2);
    },
  );

  test(
    'a delayed snapshot does not overwrite an event received during retry',
    () async {
      final api = FakeApi();
      final recovery = HallRecovery(api: api);
      addTearDown(recovery.dispose);
      recovery.open(1);
      api.requests.first.complete(snapshot(1, 1));
      await flush();
      recovery.event(move(1, 2, 22));
      recovery.retry();
      recovery.event(move(1, 3, 33));
      api.requests.last.complete(snapshot(1, 1));
      await flush();
      expect(recovery.layout!.layoutVersion, 3);
      expect(recovery.layout!.tables.single.x, 33);
    },
  );

  test('polls and explicit retries do not accumulate HTTPS requests', () async {
    final clock = ManualScheduler();
    final api = FakeApi()..pendingVersions = Completer<HallVersions>();
    final recovery = HallRecovery(api: api, schedule: clock.schedule);
    addTearDown(recovery.dispose);
    recovery.open(1);
    recovery.retry();
    recovery.retry();
    await clock.advance(const Duration(seconds: 90));
    expect(api.requests.length, 1);
    expect(api.versionRequests.length, 1);
    api.pendingVersions!.complete(api.current);
    api.requests.single.complete(snapshot(1, 1));
    await flush();
    expect(api.requests.length, 1);
    expect(recovery.error, isNull);
  });

  test(
    'buffers a concurrent event and ignores duplicate/old layout events',
    () async {
      final api = FakeApi();
      final recovery = HallRecovery(api: api);
      addTearDown(recovery.dispose);
      recovery.open(1);
      recovery.event(move(1, 2, 42));
      api.requests.single.complete(snapshot(1, 1));
      await flush();
      expect(recovery.layout!.tables.single.x, 42);
      expect(recovery.layout!.layoutVersion, 2);
      recovery.event(move(1, 2, 5));
      recovery.event(move(1, 1, 6));
      expect(recovery.layout!.tables.single.x, 42);
    },
  );

  test(
    'gap coalesces; a delayed snapshot cannot roll back newer data',
    () async {
      final api = FakeApi();
      final recovery = HallRecovery(api: api);
      addTearDown(recovery.dispose);
      recovery.open(1);
      api.requests.single.complete(snapshot(1, 1));
      await flush();
      recovery.event(move(1, 3, 30));
      recovery.event(move(1, 4, 40));
      expect(api.requests.length, 2);
      api.requests.last.complete(snapshot(1, 2));
      await flush();
      expect(recovery.layout!.layoutVersion, 4);
      expect(recovery.layout!.tables.single.x, 40);
      recovery.retry();
      api.requests.last.complete(snapshot(1, 1));
      await flush();
      expect(recovery.layout!.layoutVersion, 4);
    },
  );

  test('switching halls invalidates outstanding responses', () async {
    final api = FakeApi();
    final recovery = HallRecovery(api: api);
    addTearDown(recovery.dispose);
    recovery.open(1);
    recovery.open(2);
    api.requests.last.complete(snapshot(2, 1));
    await flush();
    api.requests.first.complete(snapshot(1, 7));
    await flush();
    expect(recovery.layout!.hall.id, 2);
  });

  test(
    'permission revocation with same layout version clears protected data',
    () async {
      final api = FakeApi();
      var revoked = 0;
      final recovery = HallRecovery(
        api: api,
        userId: 7,
        onSelectionLost: () => revoked++,
      );
      addTearDown(recovery.dispose);
      recovery.open(1);
      api.requests.single.complete(snapshot(1, 1));
      await flush();
      recovery.event(
        const OperationRealtimeEvent(
          kind: 'employee.removed',
          entityId: 7,
          hallId: 1,
          layoutVersion: 1,
          permissionsVersion: 2,
          ordersVersion: 1,
        ),
      );
      expect(recovery.layout, isNull);
      expect(recovery.hallId, isNull);
      expect(revoked, 1);
    },
  );

  test('403/404 versions clears selection, not only the error label', () async {
    for (final status in [403, 404]) {
      final api = FakeApi();
      var revoked = 0;
      final recovery = HallRecovery(api: api, onSelectionLost: () => revoked++);
      recovery.open(1);
      api.requests.single.complete(snapshot(1, 1));
      await flush();
      api.versionError = OperationApiException(
        'HALL_FORBIDDEN',
        statusCode: status,
      );
      await recovery.checkVersions();
      expect(recovery.layout, isNull);
      expect(revoked, 1);
      recovery.dispose();
    }
  });

  test('30s polling repairs a lost event and stops on clear/dispose', () async {
    final api = FakeApi();
    final clock = ManualScheduler();
    final recovery = HallRecovery(api: api, schedule: clock.schedule);
    recovery.open(1);
    api.requests.single.complete(snapshot(1, 1));
    await flush();
    api.current = const HallVersions(
      hallId: 1,
      layoutVersion: 2,
      permissionsVersion: 1,
      ordersVersion: 1,
    );
    await clock.advance(const Duration(seconds: 29));
    expect(api.versionRequests.length, 1);
    await clock.advance(const Duration(seconds: 1));
    expect(api.versionRequests.length, 2);
    expect(api.requests.length, 2);
    api.requests.last.complete(snapshot(1, 2));
    await flush();
    expect(recovery.layout!.layoutVersion, 2);
    recovery.clear();
    await clock.advance(const Duration(minutes: 2));
    expect(api.versionRequests.length, 2);
    expect(clock.activeCount, 0);
    recovery.dispose();
  });

  test(
    'a persistent gap is bounded and visible, rather than a snapshot loop',
    () async {
      final api = FakeApi();
      final recovery = HallRecovery(api: api);
      addTearDown(recovery.dispose);
      recovery.open(1);
      recovery.event(move(1, 8, 80));
      api.requests.first.complete(snapshot(1, 1));
      await flush();
      api.requests.last.complete(snapshot(1, 1));
      await flush();
      expect(api.requests.length, 2);
      expect(recovery.syncing, isFalse);
      expect(recovery.error, isNotNull);
    },
  );

  test(
    'permissions unavailable hides data until HTTPS and subscription validate',
    () async {
      final api = FakeApi();
      var subscriptions = 0;
      final recovery = HallRecovery(
        api: api,
        onResubscribe: () => subscriptions++,
      );
      addTearDown(recovery.dispose);
      recovery.open(1);
      api.requests.single.complete(snapshot(1, 1));
      await flush();
      recovery.acknowledged(1, 1, 1);
      await flush();
      recovery.permissionsUnavailable();
      expect(recovery.layout, isNull);
      recovery.event(move(1, 2, 42));
      api.requests.last.complete(snapshot(1, 1));
      await flush();
      expect(recovery.layout, isNull);
      expect(recovery.live, isFalse);
      expect(subscriptions, 1);
      recovery.acknowledged(1, 1, 1);
      await flush();
      expect(recovery.layout!.layoutVersion, 2);
      expect(recovery.layout!.tables.single.x, 42);
      expect(recovery.live, isTrue);
    },
  );

  test('subscribed version never advances the snapshot baseline', () async {
    final api = FakeApi();
    final recovery = HallRecovery(api: api);
    addTearDown(recovery.dispose);
    recovery.open(1);
    api.requests.first.complete(snapshot(1, 1));
    await flush();
    recovery.acknowledged(1, 3, 1);
    expect(recovery.layout!.layoutVersion, 1);
    expect(recovery.live, isFalse);
    api.requests.last.complete(snapshot(1, 3));
    await flush();
    expect(recovery.layout!.layoutVersion, 3);
    expect(recovery.live, isTrue);
  });

  test(
    'a reconnect buffers events until a new HTTPS baseline converges',
    () async {
      final api = FakeApi();
      final recovery = HallRecovery(api: api);
      addTearDown(recovery.dispose);
      recovery.open(1);
      api.requests.first.complete(snapshot(1, 1));
      await flush();
      recovery.disconnected();
      recovery.event(move(1, 3, 33));
      expect(recovery.layout!.layoutVersion, 1);
      recovery.acknowledged(1, 2, 1);
      api.requests.last.complete(snapshot(1, 2));
      await flush();
      expect(recovery.layout!.layoutVersion, 3);
      expect(recovery.layout!.tables.single.x, 33);
      expect(api.versionRequests.length, greaterThanOrEqualTo(2));
    },
  );

  test(
    'dispose invalidates a delayed snapshot without notifying listeners',
    () async {
      final api = FakeApi();
      final recovery = HallRecovery(api: api);
      var notices = 0;
      recovery.addListener(() => notices++);
      recovery.open(1);
      recovery.dispose();
      final before = notices;
      api.requests.single.complete(snapshot(1, 9));
      await flush();
      expect(notices, before);
      expect(recovery.layout, isNull);
    },
  );
}
