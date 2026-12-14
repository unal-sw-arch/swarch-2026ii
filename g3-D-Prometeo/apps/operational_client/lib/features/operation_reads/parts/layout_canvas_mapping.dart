import 'dart:math' as math;

import 'package:hall_layout_editor/hall_layout_editor.dart';

import '../../../services/operation_api/operation_api.dart';

/// Traducción entre el contrato de operación y los modelos del lienzo.
///
/// El contrato expresa `rotation` en grados dentro de `[0, 360)`; el paquete
/// reutilizable la expresa en radianes. El resto de la geometría (`x`, `y`,
/// `width`, `height`) comparte unidades y semántica (esquina superior
/// izquierda y tamaño sin rotar), así que solo se convierte el ángulo.

/// Grados del contrato a radianes del lienzo.
double layoutRadians(double degrees) => degrees * math.pi / 180;

/// Radianes del lienzo a grados del contrato, normalizados a `[0, 360)`.
///
/// Se redondea a seis decimales para no enviar colas binarias que el backend
/// rechazaría por no ser un valor limpio y para que 90° siga siendo `90`.
double layoutDegrees(double radians) {
  final degrees = (radians * 180 / math.pi) % 360;
  final positive = degrees < 0 ? degrees + 360 : degrees;
  final rounded = double.parse(positive.toStringAsFixed(6));
  return rounded >= 360 ? 0 : rounded;
}

/// Documento del lienzo a partir del layout confirmado por HTTPS.
LayoutDocument layoutDocumentFromHall(HallLayout layout) => LayoutDocument(
  hallId: layout.hall.id,
  layoutVersion: layout.layoutVersion,
  tables: [
    for (final table in layout.tables)
      LayoutTable(
        id: table.id,
        identifier: table.identifier,
        x: table.x,
        y: table.y,
        width: table.width,
        height: table.height,
        rotation: layoutRadians(table.rotation),
      ),
  ],
  walls: [
    for (final wall in layout.walls)
      LayoutWall(
        id: wall.id,
        x: wall.x,
        y: wall.y,
        width: wall.width,
        height: wall.height,
        rotation: layoutRadians(wall.rotation),
      ),
  ],
  groups: [
    for (final group in layout.groups)
      LayoutGroup(
        id: group.id,
        identifier: group.visibleIdentifier,
        tableIds: List.unmodifiable(group.tableIds),
      ),
  ],
);

/// Estado visual por mesa a partir de los pedidos abiertos del controlador.
///
/// Una mesa sin pedido abierto queda libre. Un pedido `eating` prevalece sobre
/// uno `waiting` si el backend devolviera dos para la misma mesa; los pedidos
/// externos (`tableId == null`) y los cerrados no se asocian a ninguna mesa.
Map<int, LayoutTableStatus> layoutTableStatuses(
  Iterable<OperationOrder> orders,
) {
  final statuses = <int, LayoutTableStatus>{};
  for (final order in orders) {
    final tableId = order.tableId;
    if (tableId == null) continue;
    switch (order.status) {
      case OrderStatus.waiting:
        statuses.putIfAbsent(tableId, () => LayoutTableStatus.waiting);
      case OrderStatus.eating:
        statuses[tableId] = LayoutTableStatus.eating;
      case OrderStatus.closed:
        break;
    }
  }
  return statuses;
}

/// Mesa del contrato con la geometría confirmada por el lienzo.
HallTable hallTableFromLayout(LayoutTable table) => HallTable(
  id: table.id,
  identifier: table.identifier,
  x: table.x,
  y: table.y,
  width: table.width,
  height: table.height,
  rotation: layoutDegrees(table.rotation),
);

/// Pared del contrato con la geometría confirmada por el lienzo.
HallWall hallWallFromLayout(LayoutWall wall) => HallWall(
  id: wall.id,
  x: wall.x,
  y: wall.y,
  width: wall.width,
  height: wall.height,
  rotation: layoutDegrees(wall.rotation),
);
