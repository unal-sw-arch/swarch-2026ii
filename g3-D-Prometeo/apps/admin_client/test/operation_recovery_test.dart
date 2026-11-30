import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:restaurante_admin/features/operation_reads/parts/recovery_controller.dart';
import 'package:restaurante_admin/features/operation_reads/parts/realtime_events.dart';
import 'package:restaurante_admin/services/operation_api/operation_api.dart';
import 'support/recovery_clock.dart';

class _Api extends OperationApi {
  _Api() : super(token: 'test');
  HallLayout snapshot = _layout();
  int layouts = 0;
  int checks = 0;
  Future<HallLayout> Function(int)? read;
  Future<HallVersions> Function(int)? versionsRead;

  @override
  Future<HallLayout> layout(int hallId) {
    layouts++;
    return read?.call(hallId) ?? Future.value(snapshot);
  }

  @override
  Future<HallVersions> versions(int hallId) {
    checks++;
    return versionsRead?.call(hallId) ??
        Future.value(
          HallVersions(
            hallId: hallId,
            layoutVersion: snapshot.layoutVersion,
            permissionsVersion: snapshot.permissionsVersion,
            ordersVersion: 1,
          ),
        );
  }
}

HallLayout _layout({
  int hall = 7,
  int version = 7,
  int permissions = 2,
  double x = 10,
}) => HallLayout(
  hall: HallSummary(id: hall, name: 'Salón $hall', hidden: false),
  layoutVersion: version,
  permissionsVersion: permissions,
  tables: [
    HallTable(
      id: 11,
      identifier: 'M1',
      x: x,
      y: 0,
      width: 20,
      height: 20,
      rotation: 0,
    ),
  ],
  walls: const [],
  groups: const [],
);

OperationRealtimeEvent _event(
  int version, {
  int permissions = 2,
  double x = 12,
  String kind = 'table.updated',
}) => OperationRealtimeEvent(
  kind: kind,
  hallId: 7,
  layoutVersion: version,
  permissionsVersion: permissions,
  ordersVersion: 1,
  entityId: 11,
  fields: {'x': x},
);

Future<void> _flush() async {
  for (var i = 0; i < 30; i++) {
    await Future<void>.value();
  }
}

void main() {
  late _Api api;
  late RecoveryTestClock clock;
  late OperationRecoveryController controller;
  late int lost;
  late int resubscriptions;
  setUp(() {
    api = _Api();
    clock = RecoveryTestClock();
    lost = 0;
    resubscriptions = 0;
    controller = OperationRecoveryController(
      api: api,
      schedule: clock.schedule,
      onState: () {},
      onSelectionLost: () => lost++,
      onResubscribe: () => resubscriptions++,
    );
  });
  tearDown(() => controller.dispose());

  test('snapshot requires positive layout and permissions versions', () {
    final json = <String, dynamic>{
      'hall': {'id': 7, 'name': 'Salón', 'hidden': false},
      'tables': [],
      'walls': [],
      'groups': [],
    };
    expect(
      () => HallLayout.fromJson(json),
      throwsA(isA<OperationApiException>()),
    );
    for (final invalid in [0, -1, '1', null]) {
      expect(
        () => HallLayout.fromJson({
          ...json,
          'layoutVersion': invalid,
          'permissionsVersion': 1,
        }),
        throwsA(isA<OperationApiException>()),
      );
      expect(
        () => HallLayout.fromJson({
          ...json,
          'layoutVersion': 1,
          'permissionsVersion': invalid,
        }),
        throwsA(isA<OperationApiException>()),
      );
    }
  });

  test('versions reject missing, zero and wrongly typed fields', () {
    for (final value in [null, 0, -1, '7']) {
      expect(
        () => HallVersions.fromJson({
          'hallId': 7,
          'layoutVersion': value,
          'permissionsVersion': 2,
          'ordersVersion': 1,
        }),
        throwsA(isA<OperationApiException>()),
      );
      expect(
        () => HallVersions.fromJson({
          'hallId': 7,
          'layoutVersion': 7,
          'permissionsVersion': value,
          'ordersVersion': 1,
        }),
        throwsA(isA<OperationApiException>()),
      );
      expect(
        () => HallVersions.fromJson({
          'hallId': 7,
          'layoutVersion': 7,
          'permissionsVersion': 2,
          'ordersVersion': value,
        }),
        throwsA(isA<OperationApiException>()),
      );
    }
  });

  test(
    'open checks versions, snapshot does not claim live before subscribed',
    () async {
      controller.select(7);
      await _flush();
      expect(api.checks, 1);
      expect(controller.layout!.layoutVersion, 7);
      expect(controller.live, isFalse);
      controller.subscribed(7, 7, 2);
      await _flush();
      expect(controller.live, isTrue);
      expect(api.checks, 2);
    },
  );

  test('duplicates and old layout events never roll back geometry', () async {
    controller.select(7);
    await _flush();
    controller.event(_event(8, x: 20));
    controller.event(_event(8, x: 99));
    controller.event(_event(6, x: 99));
    expect(controller.layout!.tables.single.x, 20);
    expect(controller.layout!.layoutVersion, 8);
    expect(api.layouts, 1);
  });

  test('concurrent events buffer while initial snapshot is delayed', () async {
    final pending = Completer<HallLayout>();
    api.read = (_) => pending.future;
    controller.select(7);
    controller.event(_event(8, x: 20));
    controller.event(_event(9, x: 30));
    pending.complete(_layout());
    await _flush();
    expect(controller.layout!.layoutVersion, 9);
    expect(controller.layout!.tables.single.x, 30);
    expect(api.layouts, 1);
  });

  test(
    'gap is coalesced, delayed snapshot drains consecutive buffered delta',
    () async {
      controller.select(7);
      await _flush();
      final pending = Completer<HallLayout>();
      api.read = (_) => pending.future;
      controller.event(_event(10, x: 100));
      controller.event(_event(11, x: 110));
      controller.event(_event(11, x: 110));
      expect(api.layouts, 2);
      pending.complete(_layout(version: 9, x: 90));
      await _flush();
      expect(controller.layout!.layoutVersion, 11);
      expect(controller.layout!.tables.single.x, 110);
      expect(controller.error, isNull);
      expect(api.layouts, 2);
    },
  );

  test('old HTTPS snapshot never replaces a newer applied state', () async {
    controller.select(7);
    await _flush();
    controller.event(_event(8, x: 80));
    final pending = Completer<HallLayout>();
    api.read = (_) => pending.future;
    final recovery = controller.recover();
    controller.event(_event(9, x: 90));
    pending.complete(_layout(version: 7, x: 0));
    await recovery;
    expect(controller.layout!.layoutVersion, 9);
    expect(controller.layout!.tables.single.x, 90);
  });

  test(
    'switching hall fences pending snapshot and versions responses',
    () async {
      final oldSnapshot = Completer<HallLayout>();
      final oldVersions = Completer<HallVersions>();
      api.read = (id) =>
          id == 7 ? oldSnapshot.future : Future.value(_layout(hall: 8));
      api.versionsRead = (id) => id == 7
          ? oldVersions.future
          : Future.value(
              HallVersions(
                hallId: 8,
                layoutVersion: 7,
                permissionsVersion: 2,
                ordersVersion: 1,
              ),
            );
      controller.select(7);
      controller.select(8);
      await _flush();
      oldSnapshot.complete(_layout(version: 99));
      oldVersions.complete(
        const HallVersions(
          hallId: 7,
          layoutVersion: 99,
          permissionsVersion: 99,
          ordersVersion: 1,
        ),
      );
      await _flush();
      expect(controller.layout!.hall.id, 8);
      expect(controller.layout!.layoutVersion, 7);
      expect(clock.active, 1);
    },
  );

  test(
    'permanent gap has bounded recovery and an explicit retryable error',
    () async {
      controller.select(7);
      await _flush();
      controller.event(_event(12));
      await _flush();
      expect(api.layouts, 3);
      expect(controller.error, isA<OperationApiException>());
      expect(controller.syncing, isFalse);
      api.snapshot = _layout(version: 12);
      await controller.recover();
      expect(controller.error, isNull);
      expect(controller.layout!.layoutVersion, 12);
    },
  );

  test(
    'permissions-only event with equal layout forces HTTPS validation',
    () async {
      controller.select(7);
      await _flush();
      api.snapshot = _layout(permissions: 3);
      controller.event(_event(7, permissions: 3, kind: 'employee.removed'));
      await _flush();
      expect(api.layouts, 2);
      expect(controller.layout!.permissionsVersion, 3);
      expect(lost, 0);
    },
  );

  test(
    'permissions unavailable withholds data until snapshot AND subscribed',
    () async {
      controller.select(7);
      await _flush();
      controller.subscribed(7, 7, 2);
      controller.permissionsUnavailable();
      expect(controller.layout, isNull);
      expect(controller.live, isFalse);
      controller.event(_event(8));
      await _flush();
      expect(controller.layout, isNull);
      expect(resubscriptions, greaterThan(0));
      controller.subscribed(7, 8, 2);
      await _flush();
      expect(controller.layout!.layoutVersion, 8);
      expect(controller.live, isTrue);
    },
  );

  test(
    'reconnect compares versions and repairs missing ephemeral events',
    () async {
      controller.select(7);
      await _flush();
      controller.subscribed(7, 7, 2);
      controller.disconnected();
      api.snapshot = _layout(version: 12, x: 120);
      controller.subscribed(7, 12, 2);
      expect(controller.live, isFalse);
      await _flush();
      expect(controller.layout!.tables.single.x, 120);
      expect(controller.live, isTrue);
    },
  );

  test(
    '30s check repairs a lost event and stops on clear and dispose',
    () async {
      controller.select(7);
      await _flush();
      api.snapshot = _layout(version: 12, x: 120);
      clock.advance(29);
      expect(api.checks, 1);
      clock.advance(1);
      await _flush();
      expect(controller.layout!.layoutVersion, 12);
      expect(api.checks, 2);
      controller.clear();
      clock.advance(300);
      await _flush();
      expect(api.checks, 2);
      expect(clock.active, 0);
      controller.select(7);
      await _flush();
      controller.dispose();
      clock.advance(300);
      expect(clock.active, 0);
    },
  );

  test('periodic requests never overlap while versions is delayed', () async {
    controller.select(7);
    await _flush();
    final pending = Completer<HallVersions>();
    api.versionsRead = (_) => pending.future;
    clock.advance(30);
    clock.advance(300);
    expect(api.checks, 2);
    expect(clock.active, 0);
    pending.complete(
      const HallVersions(
        hallId: 7,
        layoutVersion: 7,
        permissionsVersion: 2,
        ordersVersion: 1,
      ),
    );
    await _flush();
    expect(clock.active, 1);
  });

  for (final status in [403, 404]) {
    test('$status clears protected data and requests list refresh', () async {
      controller.select(7);
      await _flush();
      api.versionsRead = (_) => Future.error(
        OperationApiException('HALL_FORBIDDEN', statusCode: status),
      );
      await controller.checkVersions();
      expect(controller.layout, isNull);
      expect(lost, 1);
      expect(clock.active, 0);
    });
  }

  test('dispose fences a pending HTTPS result', () async {
    final pending = Completer<HallLayout>();
    api.read = (_) => pending.future;
    controller.select(7);
    controller.dispose();
    pending.complete(_layout());
    await _flush();
    expect(controller.layout, isNull);
    expect(clock.active, 0);
  });

  test(
    'events after disconnect wait for subscribed and a recovery snapshot',
    () async {
      controller.select(7);
      await _flush();
      controller.subscribed(7, 7, 2);
      await _flush();
      controller.disconnected();
      controller.event(_event(8, x: 80));
      expect(controller.layout!.layoutVersion, 7);
      controller.subscribed(7, 8, 2);
      await _flush();
      expect(controller.layout!.layoutVersion, 8);
      expect(controller.layout!.tables.single.x, 80);
      expect(controller.live, isTrue);
      expect(api.layouts, 2);
    },
  );

  test(
    'authentication stop cancels polling and fences pending results',
    () async {
      controller.select(7);
      await _flush();
      final pending = Completer<HallLayout>();
      api.read = (_) => pending.future;
      final recovery = controller.recover();
      controller.authenticationRequired();
      pending.complete(_layout(version: 99));
      await recovery;
      clock.advance(300);
      await _flush();
      expect(controller.layout!.layoutVersion, 7);
      expect(controller.live, isFalse);
      expect(api.checks, 1);
      expect(clock.active, 0);
    },
  );
}
