import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:hall_layout_editor/hall_layout_editor.dart';

void main() {
  group('LayoutGeometry.boundsOf', () {
    test('sin rotación devuelve el rectángulo original', () {
      final bounds = LayoutGeometry.boundsOf(
        x: 10,
        y: 20,
        width: 100,
        height: 50,
      );
      expect(bounds, const Rect.fromLTWH(10, 20, 100, 50));
    });

    test(
      'al girar 90 grados intercambia ancho y alto alrededor del centro',
      () {
        final bounds = LayoutGeometry.boundsOf(
          x: 100,
          y: 100,
          width: 100,
          height: 50,
          rotation: math.pi / 2,
        );
        expect(bounds.center, const Offset(150, 125));
        expect(bounds.width, closeTo(50, 1e-9));
        expect(bounds.height, closeTo(100, 1e-9));
      },
    );
  });

  group('LayoutGeometry.overlaps', () {
    test('bordes que solo se tocan no colisionan', () {
      expect(
        LayoutGeometry.overlaps(
          const Rect.fromLTWH(0, 0, 10, 10),
          const Rect.fromLTWH(10, 0, 10, 10),
        ),
        isFalse,
      );
    });

    test('intersección real colisiona', () {
      expect(
        LayoutGeometry.overlaps(
          const Rect.fromLTWH(0, 0, 10, 10),
          const Rect.fromLTWH(9, 9, 10, 10),
        ),
        isTrue,
      );
    });

    test('mesas rotadas usan su caja alineada a los ejes', () {
      const table = LayoutTable(
        id: 1,
        identifier: 'A',
        x: 0,
        y: 0,
        width: 100,
        height: 20,
        rotation: math.pi / 2,
      );
      const nearby = LayoutTable(
        id: 2,
        identifier: 'B',
        x: 50,
        y: -30,
        width: 10,
        height: 10,
      );
      expect(LayoutGeometry.tablesCollide(table, nearby), isTrue);
    });
  });

  group('LayoutGeometry rotación', () {
    test('normaliza ángulos al intervalo (-pi, pi]', () {
      expect(
        LayoutGeometry.normalizeAngle(3 * math.pi).abs(),
        closeTo(math.pi, 1e-9),
      );
      expect(
        LayoutGeometry.normalizeAngle(-3 * math.pi).abs(),
        closeTo(math.pi, 1e-9),
      );
      expect(
        LayoutGeometry.normalizeAngle(5 * math.pi / 2),
        closeTo(math.pi / 2, 1e-9),
      );
    });

    test('fija a 90 grados cuando está cerca y conserva el resto', () {
      expect(
        LayoutGeometry.snapAngle(math.pi / 2 + 0.02),
        closeTo(math.pi / 2, 1e-9),
      );
      expect(
        LayoutGeometry.snapAngle(math.pi / 2 + 0.3),
        closeTo(math.pi / 2 + 0.3, 1e-9),
      );
    });

    test('el puntero sobre la cara superior produce rotación cero', () {
      expect(
        LayoutGeometry.angleToward(
          const Offset(100, 100),
          const Offset(100, 0),
        ),
        closeTo(0, 1e-9),
      );
    });

    test('el puntero a la derecha produce un cuarto de vuelta', () {
      expect(
        LayoutGeometry.angleToward(
          const Offset(100, 100),
          const Offset(200, 100),
        ),
        closeTo(math.pi / 2, 1e-9),
      );
    });

    test('un puntero en el centro no produce ángulo', () {
      expect(
        LayoutGeometry.angleToward(
          const Offset(100, 100),
          const Offset(100, 100),
        ),
        isNull,
      );
    });
  });

  group('LayoutGeometry.resizedTopLeft', () {
    test('sin rotación mantiene fija la esquina superior izquierda', () {
      final topLeft = LayoutGeometry.resizedTopLeft(
        x: 100,
        y: 100,
        oldWidth: 100,
        oldHeight: 80,
        newWidth: 140,
        newHeight: 100,
        rotation: 0,
      );
      expect(topLeft, const Offset(100, 100));
    });

    test('con rotación conserva la esquina opuesta en el espacio girado', () {
      const rotation = math.pi / 2;
      final topLeft = LayoutGeometry.resizedTopLeft(
        x: 100,
        y: 100,
        oldWidth: 100,
        oldHeight: 80,
        newWidth: 140,
        newHeight: 100,
        rotation: rotation,
      );
      final newCenter = topLeft + const Offset(70, 50);
      final fixedCorner = newCenter + _rotate(const Offset(-70, -50), rotation);
      final oldCenter = const Offset(100, 100) + const Offset(50, 40);
      final oldCorner = oldCenter + _rotate(const Offset(-50, -40), rotation);
      expect(fixedCorner.dx, closeTo(oldCorner.dx, 1e-9));
      expect(fixedCorner.dy, closeTo(oldCorner.dy, 1e-9));
    });
  });

  group('LayoutGeometry.snapCorrection', () {
    test('pega el borde derecho al borde izquierdo de otra mesa', () {
      final correction = LayoutGeometry.snapCorrection(
        moving: const Rect.fromLTWH(103, 100, 50, 50),
        others: const [Rect.fromLTWH(156, 100, 50, 50)],
      );
      expect(correction.dx, closeTo(3, 1e-9));
      expect(correction.dy, closeTo(0, 1e-9));
    });

    test('usa la rejilla cuando no hay otros objetos', () {
      final correction = LayoutGeometry.snapCorrection(
        moving: const Rect.fromLTWH(103, 107, 50, 50),
        others: const [],
      );
      expect(correction, const Offset(-3, -7));
    });

    test('no corrige más allá de la distancia de snap', () {
      final correction = LayoutGeometry.snapCorrection(
        moving: const Rect.fromLTWH(103, 107, 50, 50),
        others: const [Rect.fromLTWH(160, 200, 50, 50)],
        gridSize: null,
      );
      expect(correction, Offset.zero);
    });

    test('prefiere la corrección de menor magnitud por eje', () {
      final correction = LayoutGeometry.snapCorrection(
        moving: const Rect.fromLTWH(100, 100, 50, 50),
        others: const [
          Rect.fromLTWH(152, 100, 50, 50),
          Rect.fromLTWH(110, 100, 50, 50),
        ],
        gridSize: null,
      );
      expect(correction.dx, closeTo(2, 1e-9));
    });
  });
}

Offset _rotate(Offset value, double angle) {
  final cosine = math.cos(angle);
  final sine = math.sin(angle);
  return Offset(
    value.dx * cosine - value.dy * sine,
    value.dx * sine + value.dy * cosine,
  );
}
