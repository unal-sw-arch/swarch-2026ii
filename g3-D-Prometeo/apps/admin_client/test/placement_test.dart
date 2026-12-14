import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:restaurante_admin/features/operation_reads/parts/placement.dart';
import 'package:restaurante_admin/services/operation_api/operation_api.dart';

HallLayout _layout({
  List<HallTable> tables = const [],
  List<HallWall> walls = const [],
}) => HallLayout(
  layoutVersion: 1,
  permissionsVersion: 1,
  hall: const HallSummary(id: 7, name: 'Salón', hidden: false),
  tables: tables,
  walls: walls,
  groups: const [],
);

HallTable _table(int id, double x, double y, {double rotation = 0}) =>
    HallTable(
      id: id,
      identifier: 'M$id',
      x: x,
      y: y,
      width: 80,
      height: 80,
      rotation: rotation,
    );

void main() {
  test('occupied includes rotated bounds and can skip the moved item', () {
    final layout = _layout(
      tables: [_table(1, 0, 0), _table(2, 200, 0, rotation: 90)],
      walls: const [HallWall(id: 3, x: 0, y: 300, width: 200, height: 10, rotation: 0)],
    );

    expect(Placement.occupied(layout).length, 3);
    expect(Placement.occupied(layout, exceptTableId: 1).length, 2);

    final rotated = Placement.occupied(layout)[1];
    expect(rotated.left, 200);
    expect(rotated.width, 80);
  });

  test('touching edges do not collide but overlapping does', () {
    final occupied = [const Rect.fromLTWH(0, 0, 100, 100)];

    expect(
      Placement.collides(const Rect.fromLTWH(100, 0, 80, 80), occupied),
      isFalse,
    );
    expect(
      Placement.collides(const Rect.fromLTWH(20, 20, 80, 80), occupied),
      isTrue,
    );
  });

  test('a free preferred position is kept as is', () {
    const preferred = Offset(500, 500);
    expect(
      Placement.nearestFree(
        preferred: preferred,
        width: 80,
        height: 80,
        occupied: const [Rect.fromLTWH(0, 0, 100, 100)],
      ),
      preferred,
    );
  });

  test('an occupied center moves to the nearest free spot without overlap', () {
    final occupied = [const Rect.fromLTWH(0, 0, 200, 200)];
    const preferred = Offset(60, 60);

    final spot = Placement.nearestFree(
      preferred: preferred,
      width: 80,
      height: 80,
      occupied: occupied,
    );

    final candidate = Rect.fromLTWH(spot.dx, spot.dy, 80, 80);
    expect(Placement.collides(candidate, occupied), isFalse);
    expect(
      (spot - preferred).distance,
      lessThan(160),
      reason: 'debe quedar junto al centro, no en un extremo del lienzo',
    );
  });

  test('the search squeezes into the nearest gap between several obstacles', () {
    final occupied = [
      const Rect.fromLTWH(0, 0, 200, 80),
      const Rect.fromLTWH(0, 160, 200, 80),
    ];
    final spot = Placement.nearestFree(
      preferred: const Offset(60, 60),
      width: 80,
      height: 60,
      occupied: occupied,
    );

    final candidate = Rect.fromLTWH(spot.dx, spot.dy, 80, 60);
    expect(Placement.collides(candidate, occupied), isFalse);
    expect((spot - const Offset(60, 60)).distance, lessThan(200));
  });
}
