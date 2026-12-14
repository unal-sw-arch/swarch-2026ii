import 'package:flutter_test/flutter_test.dart';
import 'package:restaurante_admin/features/operation_reads/parts/realtime_events.dart';
import 'package:restaurante_admin/services/operation_api/operation_api.dart';

HallSummary _hall(int id) =>
    HallSummary(id: id, name: 'Salón $id', hidden: false);

HallLayout _layout() => HallLayout(
  layoutVersion: 7,
  permissionsVersion: 2,
  hall: _hall(7),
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

OperationRealtimeEvent? _parse(Map<String, Object?> json) =>
    OperationRealtimeEvent.tryParse({
      'permissionsVersion': 2,
      'ordersVersion': 1,
      ...json,
    });

void main() {
  test('parses the operation envelope and classifies each kind', () {
    final table = _parse({
      'kind': 'table.updated',
      'hallId': 7,
      'layoutVersion': 8,
      'entityId': 11,
      'fields': {'x': 12.5},
    });
    expect(table, isNotNull);
    expect(table!.effect, OperationRealtimeEffect.geometry);
    expect(table.hallId, 7);
    expect(table.layoutVersion, 8);
    expect(table.entityId, 11);

    expect(
      _parse({'kind': 'wall.updated', 'hallId': 7, 'layoutVersion': 8})!.effect,
      OperationRealtimeEffect.geometry,
    );
    for (final kind in [
      'table.created',
      'wall.created',
      'group.created',
      'table.deleted',
      'wall.deleted',
      'group.deleted',
      'group.member_added',
      'group.member_removed',
    ]) {
      expect(
        _parse({'kind': kind, 'hallId': 7, 'layoutVersion': 8})!.effect,
        OperationRealtimeEffect.reload,
        reason: kind,
      );
    }
    for (final kind in [
      'hall.hidden',
      'employee.assigned',
      'employee.removed',
    ]) {
      expect(
        _parse({'kind': kind, 'hallId': 7, 'layoutVersion': 8})!.effect,
        OperationRealtimeEffect.reload,
        reason: kind,
      );
    }
    expect(
      _parse({
        'kind': 'employee.added',
        'hallId': 7,
        'layoutVersion': 8,
      })!.effect,
      OperationRealtimeEffect.none,
    );
  });

  test('requires a positive ordersVersion and routes order kinds', () {
    final event = _parse({
      'kind': 'order.created',
      'hallId': 7,
      'layoutVersion': 8,
      'ordersVersion': 5,
      'entityId': 7,
      'fields': {'order': <String, Object?>{}},
    });
    expect(event, isNotNull);
    expect(event!.ordersVersion, 5);
    expect(event.effect, OperationRealtimeEffect.orders);

    for (final kind in [
      'order.created',
      'order.item_added',
      'order.item_updated',
      'order.item_removed',
      'order.delivered',
      'order.transferred',
      'order.payment_added',
      'order.closed',
    ]) {
      final parsed = _parse({
        'kind': kind,
        'hallId': 7,
        'layoutVersion': 8,
        'ordersVersion': 4,
      });
      expect(parsed!.effect, OperationRealtimeEffect.orders, reason: kind);
    }

    for (final ordersVersion in [null, 0, -1, '1', 1.5]) {
      expect(
        OperationRealtimeEvent.tryParse({
          'kind': 'table.updated',
          'hallId': 7,
          'layoutVersion': 8,
          'permissionsVersion': 2,
          'ordersVersion': ordersVersion,
        }),
        isNull,
        reason: '$ordersVersion',
      );
    }
  });

  test('rejects malformed envelopes without throwing', () {
    expect(OperationRealtimeEvent.tryParse(null), isNull);
    expect(OperationRealtimeEvent.tryParse('event'), isNull);
    expect(_parse({'kind': 'table.updated'}), isNull);
    expect(_parse({'hallId': 7, 'layoutVersion': 8}), isNull);
    expect(
      _parse({'kind': 'table.updated', 'hallId': 0, 'layoutVersion': 8}),
      isNull,
    );
    expect(
      _parse({'kind': 'table.updated', 'hallId': 7, 'layoutVersion': -1}),
      isNull,
    );
    expect(_parse({'kind': 3, 'hallId': 7, 'layoutVersion': 8}), isNull);
    for (final version in [null, 0, -1, '2']) {
      expect(
        OperationRealtimeEvent.tryParse({
          'kind': 'employee.removed',
          'hallId': 7,
          'layoutVersion': 8,
          'permissionsVersion': version,
        }),
        isNull,
      );
    }
  });

  test('applies partial table geometry keeping untouched fields', () {
    final layout = _layout();
    final event = _parse({
      'kind': 'table.updated',
      'hallId': 7,
      'layoutVersion': 8,
      'entityId': 11,
      'fields': {'x': 12.5, 'rotation': 45},
    })!;

    final updated = event.applyGeometry(layout);

    expect(updated, isNotNull);
    final table = updated!.tables.single;
    expect(table.id, 11);
    expect(table.identifier, 'M1');
    expect(table.x, 12.5);
    expect(table.y, 20.5);
    expect(table.width, 30);
    expect(table.height, 40);
    expect(table.rotation, 45);
    expect(updated.walls, same(layout.walls));
    expect(updated.hall.id, 7);
  });

  test('applies partial wall geometry keeping untouched fields', () {
    final event = _parse({
      'kind': 'wall.updated',
      'hallId': 7,
      'layoutVersion': 9,
      'entityId': 5,
      'fields': {'width': 250.0, 'y': 3},
    })!;

    final updated = event.applyGeometry(_layout());

    expect(updated, isNotNull);
    final wall = updated!.walls.single;
    expect(wall.id, 5);
    expect(wall.x, 0);
    expect(wall.y, 3);
    expect(wall.width, 250);
    expect(wall.height, 10);
    expect(wall.rotation, 0);
    expect(updated.tables, hasLength(1));
  });

  test('refuses geometry that cannot be applied safely', () {
    final layout = _layout();
    expect(
      _parse({
        'kind': 'table.updated',
        'hallId': 7,
        'layoutVersion': 8,
        'entityId': 99,
        'fields': {'x': 1},
      })!.applyGeometry(layout),
      isNull,
    );
    expect(
      _parse({
        'kind': 'table.updated',
        'hallId': 8,
        'layoutVersion': 8,
        'entityId': 11,
        'fields': {'x': 1},
      })!.applyGeometry(layout),
      isNull,
    );
    expect(
      _parse({
        'kind': 'table.updated',
        'hallId': 7,
        'layoutVersion': 8,
        'entityId': 11,
        'fields': {'x': 'left'},
      })!.applyGeometry(layout),
      isNull,
    );
    expect(
      _parse({
        'kind': 'table.updated',
        'hallId': 7,
        'layoutVersion': 8,
        'entityId': 11,
        'fields': {'identifier': 4},
      })!.applyGeometry(layout),
      isNull,
    );
    expect(
      _parse({
        'kind': 'table.created',
        'hallId': 7,
        'layoutVersion': 8,
        'entityId': 11,
        'fields': {'x': 1},
      })!.applyGeometry(layout),
      isNull,
    );
  });
}
