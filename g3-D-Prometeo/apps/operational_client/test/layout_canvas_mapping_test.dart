import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:hall_layout_editor/hall_layout_editor.dart';
import 'package:restaurante_operational/features/operation_reads/parts/layout_canvas_mapping.dart';
import 'package:restaurante_operational/services/operation_api/operation_api.dart';

HallLayout _layout() => const HallLayout(
  layoutVersion: 4,
  permissionsVersion: 1,
  hall: HallSummary(id: 7, name: 'Salón', hidden: false),
  tables: [
    HallTable(
      id: 11,
      identifier: 'M1',
      x: 12.5,
      y: 20,
      width: 80,
      height: 60,
      rotation: 90,
    ),
  ],
  walls: [HallWall(id: 5, x: 0, y: 0, width: 200, height: 10, rotation: 180)],
  groups: [
    HallGroup(id: 3, visibleIdentifier: 'Terraza', tableIds: [11]),
  ],
);

OperationOrder _order({
  required int id,
  int? tableId,
  required OrderStatus status,
}) => OperationOrder(
  id: id,
  hallId: 7,
  tableId: tableId,
  external: tableId == null,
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

void main() {
  test('convierte grados del contrato a radianes y de vuelta', () {
    expect(layoutRadians(90), closeTo(math.pi / 2, 1e-12));
    expect(layoutDegrees(math.pi / 2), 90);
    expect(layoutDegrees(math.pi), 180);
    expect(layoutDegrees(math.pi * 2), 0);
    expect(layoutDegrees(-math.pi / 2), 270);
  });

  test('mapea layout, mesas, paredes y grupos al documento del lienzo', () {
    final document = layoutDocumentFromHall(_layout());

    expect(document.hallId, 7);
    expect(document.layoutVersion, 4);
    expect(document.tables.single.id, 11);
    expect(document.tables.single.identifier, 'M1');
    expect(document.tables.single.x, 12.5);
    expect(document.tables.single.width, 80);
    expect(document.tables.single.rotation, closeTo(math.pi / 2, 1e-12));
    expect(document.walls.single.id, 5);
    expect(document.walls.single.rotation, closeTo(math.pi, 1e-12));
    expect(document.groups.single.identifier, 'Terraza');
    expect(document.groups.single.tableIds, [11]);
  });

  test('la geometría confirmada vuelve al contrato en grados', () {
    final table = hallTableFromLayout(
      LayoutTable(
        id: 11,
        identifier: 'M1',
        x: 12.5,
        y: 20,
        width: 80,
        height: 60,
        rotation: math.pi / 2,
      ),
    );
    expect(table.rotation, 90);
    expect(table.x, 12.5);

    final wall = hallWallFromLayout(
      LayoutWall(id: 5, x: 0, y: 0, width: 200, height: 10, rotation: math.pi),
    );
    expect(wall.rotation, 180);
  });

  test('estado por mesa ignora externos/cerrados y prefiere eating', () {
    final statuses = layoutTableStatuses([
      _order(id: 1, tableId: 11, status: OrderStatus.waiting),
      _order(id: 2, tableId: 12, status: OrderStatus.eating),
      _order(id: 3, tableId: 12, status: OrderStatus.waiting),
      _order(id: 4, tableId: 13, status: OrderStatus.closed),
      _order(id: 5, tableId: 14, status: OrderStatus.eating),
      _order(id: 6, tableId: null, status: OrderStatus.waiting),
    ]);

    expect(statuses[11], LayoutTableStatus.waiting);
    expect(statuses[12], LayoutTableStatus.eating);
    expect(statuses[14], LayoutTableStatus.eating);
    expect(statuses.containsKey(13), isFalse);
    expect(statuses.containsKey(15), isFalse);
  });
}
