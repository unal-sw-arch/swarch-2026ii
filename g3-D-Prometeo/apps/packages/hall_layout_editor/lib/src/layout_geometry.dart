import 'dart:math' as math;
import 'dart:ui';

import 'layout_models.dart';

/// Operaciones geométricas puras del editor.
///
/// Se mantienen fuera del controlador para poder probarlas sin widgets y para
/// que una sola definición gobierne colisiones, snap y redimensionado.
abstract final class LayoutGeometry {
  /// Lado mínimo de una mesa arrastrada o redimensionada.
  static const double minimumTableSize = 44;

  /// Grosor/longitud mínima de una pared.
  static const double minimumWallSize = 4;

  /// Distancia máxima para pegar un borde a otro objeto o a la rejilla.
  static const double snapDistance = 12;

  /// Separación de la rejilla visual y del snap.
  static const double gridSize = 20;

  /// Tolerancia para no declarar solapamiento por contacto exacto de bordes.
  static const double collisionTolerance = 0.05;

  /// Umbral para fijar la rotación a múltiplos de 90°.
  static const double rotationSnapThreshold = math.pi / 36;

  static Rect tableBounds(LayoutTable table) => boundsOf(
    x: table.x,
    y: table.y,
    width: table.width,
    height: table.height,
    rotation: table.rotation,
  );

  static Rect wallBounds(LayoutWall wall) => boundsOf(
    x: wall.x,
    y: wall.y,
    width: wall.width,
    height: wall.height,
    rotation: wall.rotation,
  );

  /// Rectángulo alineado a los ejes que envuelve un rectángulo rotado.
  static Rect boundsOf({
    required double x,
    required double y,
    required double width,
    required double height,
    double rotation = 0,
  }) {
    final cosine = math.cos(rotation).abs();
    final sine = math.sin(rotation).abs();
    return Rect.fromCenter(
      center: Offset(x + width / 2, y + height / 2),
      width: width * cosine + height * sine,
      height: width * sine + height * cosine,
    );
  }

  static bool overlaps(Rect first, Rect second) =>
      first.left < second.right - collisionTolerance &&
      first.right > second.left + collisionTolerance &&
      first.top < second.bottom - collisionTolerance &&
      first.bottom > second.top + collisionTolerance;

  /// Solapamiento entre mesas; las paredes no bloquean el movimiento.
  static bool tablesCollide(LayoutTable first, LayoutTable second) =>
      overlaps(tableBounds(first), tableBounds(second));

  /// Normaliza un ángulo a `(-pi, pi]`.
  static double normalizeAngle(double angle) {
    const fullTurn = math.pi * 2;
    var normalized = angle % fullTurn;
    if (normalized > math.pi) normalized -= fullTurn;
    if (normalized <= -math.pi) normalized += fullTurn;
    return normalized;
  }

  /// Fija la rotación a múltiplos de 90° cuando está muy cerca.
  static double snapAngle(double angle) {
    final normalized = normalizeAngle(angle);
    const quarterTurn = math.pi / 2;
    final nearestAxis = (normalized / quarterTurn).round() * quarterTurn;
    return (normalized - nearestAxis).abs() <= rotationSnapThreshold
        ? normalizeAngle(nearestAxis)
        : normalized;
  }

  /// Rotación que apunta la cara superior del objeto hacia [pointer].
  ///
  /// El handle de rotación nace en el centro de la cara superior, por lo que
  /// el ángulo del cursor necesita un cuarto de vuelta adicional.
  static double? angleToward(Offset center, Offset pointer) {
    final direction = pointer - center;
    if (direction.distanceSquared < 1) return null;
    return math.atan2(direction.dy, direction.dx) + math.pi / 2;
  }

  /// Nuevo `topLeft` al redimensionar desde la esquina inferior derecha.
  ///
  /// `Transform.rotate` gira alrededor del centro; al crecer, el centro debe
  /// moverse en los ejes rotados para que la esquina superior izquierda
  /// permanezca inmóvil.
  static Offset resizedTopLeft({
    required double x,
    required double y,
    required double oldWidth,
    required double oldHeight,
    required double newWidth,
    required double newHeight,
    required double rotation,
  }) {
    final halfWidthDelta = (newWidth - oldWidth) / 2;
    final halfHeightDelta = (newHeight - oldHeight) / 2;
    final cosine = math.cos(rotation);
    final sine = math.sin(rotation);
    final rotatedCenterDelta = Offset(
      halfWidthDelta * cosine - halfHeightDelta * sine,
      halfWidthDelta * sine + halfHeightDelta * cosine,
    );
    return Offset(
      x + rotatedCenterDelta.dx - halfWidthDelta,
      y + rotatedCenterDelta.dy - halfHeightDelta,
    );
  }

  /// Corrige [moving] para alinear sus bordes con [others] y con la rejilla.
  ///
  /// Por eje gana la corrección de menor magnitud que no supere
  /// [snapDistance]. Las correcciones de rejilla solo se consideran si
  /// [gridSize] es positivo.
  static Offset snapCorrection({
    required Rect moving,
    required Iterable<Rect> others,
    double snapDistance = LayoutGeometry.snapDistance,
    double? gridSize = LayoutGeometry.gridSize,
  }) {
    var bestX = double.infinity;
    var bestY = double.infinity;
    var correctionX = 0.0;
    var correctionY = 0.0;

    void considerX(double candidate) {
      final magnitude = candidate.abs();
      if (magnitude > 0 && magnitude <= snapDistance && magnitude < bestX) {
        bestX = magnitude;
        correctionX = candidate;
      }
    }

    void considerY(double candidate) {
      final magnitude = candidate.abs();
      if (magnitude > 0 && magnitude <= snapDistance && magnitude < bestY) {
        bestY = magnitude;
        correctionY = candidate;
      }
    }

    for (final other in others) {
      final verticalGap = _gap(
        moving.top,
        moving.bottom,
        other.top,
        other.bottom,
      );
      if (verticalGap <= snapDistance) {
        considerX(other.left - moving.left);
        considerX(other.left - moving.right);
        considerX(other.right - moving.left);
        considerX(other.right - moving.right);
      }
      final horizontalGap = _gap(
        moving.left,
        moving.right,
        other.left,
        other.right,
      );
      if (horizontalGap <= snapDistance) {
        considerY(other.top - moving.top);
        considerY(other.top - moving.bottom);
        considerY(other.bottom - moving.top);
        considerY(other.bottom - moving.bottom);
      }
    }

    if (gridSize != null && gridSize > 0) {
      final leftRemainder = moving.left % gridSize;
      final topRemainder = moving.top % gridSize;
      considerX(
        leftRemainder <= gridSize / 2
            ? -leftRemainder
            : gridSize - leftRemainder,
      );
      considerY(
        topRemainder <= gridSize / 2 ? -topRemainder : gridSize - topRemainder,
      );
    }

    return Offset(correctionX, correctionY);
  }

  /// Distancia entre dos intervalos; negativa cuando se solapan.
  static double _gap(double aStart, double aEnd, double bStart, double bEnd) {
    if (aEnd < bStart) return bStart - aEnd;
    if (bEnd < aStart) return aStart - bEnd;
    return 0;
  }
}
