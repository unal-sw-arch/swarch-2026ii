import 'dart:math' as math;
import 'dart:ui';

import 'package:hall_layout_editor/hall_layout_editor.dart' show LayoutGeometry;

import '../../../services/operation_api/operation_api.dart';

/// Colocación de mesas y paredes sin colisiones.
///
/// Mesas y paredes ocupan el rectángulo que las envuelve con su rotación
/// aplicada. Las nuevas se sitúan en el centro del contenido cuando está libre
/// y, si no lo está, en el hueco libre más cercano sobre la rejilla.
abstract final class Placement {
  /// Rectángulos ocupados del salón, excluyendo opcionalmente el elemento que
  /// se está moviendo.
  static List<Rect> occupied(
    HallLayout layout, {
    int? exceptTableId,
    int? exceptWallId,
  }) => [
    for (final table in layout.tables)
      if (table.id != exceptTableId)
        bounds(
          x: table.x,
          y: table.y,
          width: table.width,
          height: table.height,
          degrees: table.rotation,
        ),
    for (final wall in layout.walls)
      if (wall.id != exceptWallId)
        bounds(
          x: wall.x,
          y: wall.y,
          width: wall.width,
          height: wall.height,
          degrees: wall.rotation,
        ),
  ];

  static Rect bounds({
    required double x,
    required double y,
    required double width,
    required double height,
    required double degrees,
  }) => LayoutGeometry.boundsOf(
    x: x,
    y: y,
    width: width,
    height: height,
    rotation: degrees * math.pi / 180,
  );

  static bool collides(Rect candidate, Iterable<Rect> others) {
    for (final other in others) {
      if (LayoutGeometry.overlaps(candidate, other)) return true;
    }
    return false;
  }

  /// Hueco libre más cercano a [preferred] para un elemento del tamaño dado.
  ///
  /// Si [preferred] está libre se devuelve tal cual. Si no, se exploran anillos
  /// de radio creciente sobre la rejilla en 32 direcciones, de modo que el
  /// resultado queda lo más cerca posible del punto deseado sin solaparse.
  static Offset nearestFree({
    required Offset preferred,
    required double width,
    required double height,
    required Iterable<Rect> occupied,
    double step = LayoutGeometry.gridSize,
    int maxRings = 750,
  }) {
    final obstacles = occupied.toList(growable: false);
    bool free(Offset topLeft) => !collides(
      Rect.fromLTWH(topLeft.dx, topLeft.dy, width, height),
      obstacles,
    );

    if (free(preferred)) return preferred;
    const directions = 32;
    for (var ring = 1; ring <= maxRings; ring++) {
      final radius = ring * step;
      for (var index = 0; index < directions; index++) {
        final angle = index * 2 * math.pi / directions;
        final candidate = Offset(
          preferred.dx + math.cos(angle) * radius,
          preferred.dy + math.sin(angle) * radius,
        );
        if (free(candidate)) return candidate;
      }
    }
    return preferred;
  }
}
