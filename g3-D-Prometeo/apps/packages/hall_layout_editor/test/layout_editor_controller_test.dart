import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:hall_layout_editor/hall_layout_editor.dart';

void main() {
  group('LayoutEditorController selección', () {
    test('selecciona, alterna y limpia mesas', () {
      final controller = LayoutEditorController(document: _document());
      controller.toggleTableSelection(1);
      expect(controller.selectedTableIds, {1});
      controller.toggleTableSelection(2);
      expect(controller.selectedTableIds, {1, 2});
      controller.toggleTableSelection(1);
      expect(controller.selectedTableIds, {2});
      controller.clearSelection();
      expect(controller.hasSelection, isFalse);
    });

    test('seleccionar una pared limpia la selección de mesas', () {
      final controller = LayoutEditorController(document: _document());
      controller.selectTable(1);
      controller.selectWall(10);
      expect(controller.selectedWallId, 10);
      expect(controller.selectedTableIds, isEmpty);
      expect(controller.selectedWall?.id, 10);
    });

    test('conoce el grupo de una mesa', () {
      final controller = LayoutEditorController(document: _document());
      expect(controller.groupForTable(1)?.identifier, 'Juntas');
      expect(controller.groupForTable(2)?.id, 5);
    });
  });

  group('LayoutEditorController arrastre', () {
    test('mueve todas las mesas del grupo con el mismo delta', () {
      final controller = LayoutEditorController(document: _document());
      controller.beginMove(1);
      expect(controller.selectedTableIds, {1, 2});
      controller.moveBy(const Offset(60, 0));
      expect(controller.tableById(1)?.x, 160);
      expect(controller.tableById(2)?.x, 360);
      final changed = controller.endMove();
      expect(changed, hasLength(2));
      expect(changed.map((table) => table.id), unorderedEquals([1, 2]));
      expect(controller.interaction, LayoutInteraction.idle);
    });

    test('rechaza un solapamiento y revierte al soltar', () {
      final controller = LayoutEditorController(
        document: _document(withGroup: false),
      );
      controller.beginMove(1);
      controller.moveBy(const Offset(200, 200));
      expect(controller.invalidPlacement, isTrue);
      expect(controller.tableById(1)?.x, 300);
      final changed = controller.endMove();
      expect(changed, isEmpty);
      expect(controller.invalidPlacement, isFalse);
      expect(controller.tableById(1)?.x, 100);
      expect(controller.tableById(1)?.y, 100);
    });

    test('cancelar restaura la posición inicial', () {
      final controller = LayoutEditorController(
        document: _document(withGroup: false),
      );
      controller.beginMove(1);
      controller.moveBy(const Offset(80, 40));
      controller.cancelMove();
      expect(controller.tableById(1)?.x, 100);
      expect(controller.tableById(1)?.y, 100);
    });

    test('pega el movimiento a la rejilla', () {
      final controller = LayoutEditorController(
        document: _document(withGroup: false),
      );
      controller.beginMove(1);
      controller.moveBy(const Offset(3, 7));
      expect(controller.tableById(1)?.x, 100);
      expect(controller.tableById(1)?.y, 100);
      controller.cancelMove();
    });
  });

  group('LayoutEditorController redimensionado', () {
    test('crece desde la esquina inferior derecha sin moverla', () {
      final controller = LayoutEditorController(
        document: _document(withGroup: false),
      );
      controller.beginResize(1);
      controller.resizeBy(const Offset(40, 20));
      final resized = controller.endResize();
      expect(resized, isNotNull);
      expect(resized!.width, 140);
      expect(resized.height, 100);
      expect(resized.x, 100);
      expect(resized.y, 100);
    });

    test('respeta el tamaño mínimo de mesa', () {
      final controller = LayoutEditorController(
        document: _document(withGroup: false),
      );
      controller.beginResize(1);
      controller.resizeBy(const Offset(-500, -500));
      final resized = controller.endResize();
      expect(resized!.width, LayoutGeometry.minimumTableSize);
      expect(resized.height, LayoutGeometry.minimumTableSize);
    });

    test('un resize que solapa se rechaza al soltar', () {
      final controller = LayoutEditorController(
        document: _document(withGroup: false),
      );
      controller.beginResize(1);
      controller.resizeBy(const Offset(300, 300));
      expect(controller.invalidPlacement, isTrue);
      expect(controller.endResize(), isNull);
      expect(controller.tableById(1)?.width, 100);
      expect(controller.tableById(1)?.height, 80);
    });
  });

  group('LayoutEditorController rotación', () {
    test('gira hacia el puntero y fija el cuarto de vuelta', () {
      final controller = LayoutEditorController(
        document: _document(withGroup: false),
      );
      controller.beginTableRotation(1);
      controller.rotateTableToward(1, const Offset(1000, 140));
      expect(controller.tableById(1)?.rotation, closeTo(math.pi / 2, 1e-9));
      final rotated = controller.endTableRotation();
      expect(rotated, isNotNull);
      expect(rotated!.rotation, closeTo(math.pi / 2, 1e-9));
    });

    test('cancelar la rotación vuelve al ángulo inicial', () {
      final controller = LayoutEditorController(
        document: _document(withGroup: false),
      );
      controller.beginTableRotation(1);
      controller.rotateTableToward(1, const Offset(1000, 140));
      controller.cancelTableRotation();
      expect(controller.tableById(1)?.rotation, 0);
    });
  });

  group('LayoutEditorController paredes', () {
    test('mueve, redimensiona y rota una pared', () {
      final controller = LayoutEditorController(
        document: _document(withGroup: false),
      );
      controller.beginWallMove(10);
      controller.moveWallBy(const Offset(0, -60));
      expect(controller.wallById(10)?.y, 240);
      expect(controller.endWallMove()?.y, 240);

      controller.beginWallResize(10);
      controller.resizeWallBy(const Offset(20, 10));
      final resized = controller.endWallResize();
      expect(resized!.width, 220);
      expect(resized.height, 20);

      controller.beginWallRotation(10);
      controller.rotateWallToward(10, const Offset(1000, 245));
      expect(controller.wallById(10)?.rotation, closeTo(math.pi / 2, 1e-9));
      expect(controller.endWallRotation(), isNotNull);
    });

    test('respeta el grosor mínimo de pared', () {
      final controller = LayoutEditorController(
        document: _document(withGroup: false),
      );
      controller.beginWallResize(10);
      controller.resizeWallBy(const Offset(-500, -500));
      final resized = controller.endWallResize();
      expect(resized!.width, LayoutGeometry.minimumWallSize);
      expect(resized.height, LayoutGeometry.minimumWallSize);
    });
  });

  group('LayoutEditorController sincronización', () {
    test('aplica un documento nuevo y conserva la selección existente', () {
      final controller = LayoutEditorController(document: _document());
      controller.selectTable(1);
      final next = controller.document.copyWith(
        layoutVersion: 4,
        tables: [
          controller.tableById(1)!.copyWith(identifier: 'M1 nueva'),
          controller.tableById(2)!,
        ],
      );
      expect(controller.syncDocument(next), isTrue);
      expect(controller.document.layoutVersion, 4);
      expect(controller.tableById(1)?.identifier, 'M1 nueva');
      expect(controller.selectedTableIds, {1});
    });

    test('descarta la selección de objetos que ya no existen', () {
      final controller = LayoutEditorController(document: _document());
      controller.selectTable(1);
      controller.syncDocument(
        controller.document.copyWith(tables: [controller.tableById(2)!]),
      );
      expect(controller.selectedTableIds, isEmpty);
    });

    test('durante una interacción deja el documento pendiente', () {
      final controller = LayoutEditorController(
        document: _document(withGroup: false),
      );
      controller.beginMove(1);
      controller.moveBy(const Offset(60, 0));
      final next = controller.document.copyWith(
        layoutVersion: 8,
        tables: [
          controller.tableById(1)!.copyWith(x: 999, y: 999),
          controller.tableById(2)!,
        ],
      );
      expect(controller.syncDocument(next), isFalse);
      expect(controller.hasPendingDocument, isTrue);
      expect(controller.tableById(1)?.x, 160);
      controller.endMove();
      expect(controller.flushPendingDocument(), isTrue);
      expect(controller.hasPendingDocument, isFalse);
      expect(controller.document.layoutVersion, 8);
      expect(controller.tableById(1)?.x, 999);
      expect(controller.interaction, LayoutInteraction.idle);
    });

    test('pressObject bloquea la sincronización hasta cancelar', () {
      final controller = LayoutEditorController(document: _document());
      controller.pressObject();
      final next = controller.document.copyWith(layoutVersion: 9);
      expect(controller.syncDocument(next), isFalse);
      controller.cancelObjectPress();
      expect(controller.flushPendingDocument(), isTrue);
      expect(controller.document.layoutVersion, 9);
    });

    test('revertir usa el último documento confirmado', () {
      final controller = LayoutEditorController(
        document: _document(withGroup: false),
      );
      controller.beginMove(1);
      controller.moveBy(const Offset(60, 0));
      controller.endMove();
      controller.revertToBase();
      expect(controller.tableById(1)?.x, 100);
      expect(controller.document.layoutVersion, 3);
    });

    test('markPersisted convierte el estado optimista en nueva base', () {
      final controller = LayoutEditorController(
        document: _document(withGroup: false),
      );
      controller.beginMove(1);
      controller.moveBy(const Offset(60, 0));
      controller.endMove();
      controller.markPersisted();
      controller.revertToBase();
      expect(controller.tableById(1)?.x, 160);
    });
  });

  group('LayoutEditorController límites y consultas', () {
    test('contentBounds incluye mesas y paredes', () {
      final controller = LayoutEditorController(document: _document());
      final bounds = controller.contentBounds;
      expect(bounds.left, 100);
      expect(bounds.top, 100);
      expect(bounds.right, 400);
      expect(bounds.bottom, 380);
    });

    test('puede agrupar y desagrupar según la selección', () {
      final controller = LayoutEditorController(document: _document());
      expect(controller.canGroupSelected, isFalse);
      controller.toggleTableSelection(1);
      controller.toggleTableSelection(2);
      expect(controller.canGroupSelected, isTrue);
      expect(controller.canUngroupSelected, isTrue);
      controller.selectTable(1);
      expect(controller.canUngroupSelected, isTrue);
      expect(controller.canGroupSelected, isFalse);
    });
  });
}

LayoutDocument _document({bool withGroup = true}) => LayoutDocument(
  hallId: 7,
  layoutVersion: 3,
  tables: const [
    LayoutTable(
      id: 1,
      identifier: 'M1',
      x: 100,
      y: 100,
      width: 100,
      height: 80,
    ),
    LayoutTable(
      id: 2,
      identifier: 'M2',
      x: 300,
      y: 300,
      width: 100,
      height: 80,
    ),
  ],
  walls: const [LayoutWall(id: 10, x: 100, y: 300, width: 200, height: 10)],
  groups: withGroup
      ? const [
          LayoutGroup(id: 5, identifier: 'Juntas', tableIds: [1, 2]),
        ]
      : const [],
);
