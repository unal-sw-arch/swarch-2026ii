import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hall_layout_editor/hall_layout_editor.dart';

const LayoutDocument _document = LayoutDocument(
  hallId: 7,
  layoutVersion: 3,
  tables: [
    LayoutTable(
      id: 1,
      identifier: 'M1',
      x: 100,
      y: 100,
      width: 120,
      height: 80,
    ),
    LayoutTable(
      id: 2,
      identifier: 'M2',
      x: 400,
      y: 100,
      width: 120,
      height: 80,
    ),
  ],
  walls: [LayoutWall(id: 10, x: 100, y: 300, width: 200, height: 10)],
  groups: [
    LayoutGroup(id: 5, identifier: 'Juntas', tableIds: [1, 2]),
  ],
);

void main() {
  Future<LayoutEditorController> pumpCanvas(
    WidgetTester tester, {
    LayoutDocument document = _document,
    LayoutEditorCapabilities capabilities = const LayoutEditorCapabilities(),
    LayoutTableStatus Function(int tableId)? statusOf,
    Future<void> Function(LayoutTable table)? onTableGeometryChanged,
    Future<void> Function(LayoutWall wall)? onWallGeometryChanged,
    void Function(LayoutTable table)? onTableTap,
    void Function(Offset position)? onCreateTable,
    void Function(Offset position)? onCreateWall,
    void Function(Set<int> tableIds)? onDeleteTables,
    void Function(Set<int> wallIds)? onDeleteWalls,
    void Function(List<int> tableIds)? onGroupTables,
    void Function(Set<int> tableIds)? onUngroupTables,
    void Function(LayoutTable table, Offset position)? onPasteTable,
    void Function(LayoutWall wall, Offset position)? onPasteWall,
    void Function(LayoutTable table)? onEditTable,
    void Function(Object error)? onError,
    LayoutEditorController? controller,
    Widget? cameraLeading,
  }) async {
    tester.view.physicalSize = const Size(900, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final activeController =
        controller ?? LayoutEditorController(document: document);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: HallLayoutCanvas(
            document: document,
            capabilities: capabilities,
            statusOf: statusOf,
            onTableGeometryChanged: onTableGeometryChanged,
            onWallGeometryChanged: onWallGeometryChanged,
            onTableTap: onTableTap,
            onCreateTable: onCreateTable,
            onCreateWall: onCreateWall,
            onDeleteTables: onDeleteTables,
            onDeleteWalls: onDeleteWalls,
            onGroupTables: onGroupTables,
            onUngroupTables: onUngroupTables,
            onPasteTable: onPasteTable,
            onPasteWall: onPasteWall,
            onEditTable: onEditTable,
            onError: onError,
            controller: activeController,
            cameraLeading: cameraLeading,
          ),
        ),
      ),
    );
    await tester.pump();
    return activeController;
  }

  group('HallLayoutCanvas render', () {
    testWidgets('dibuja mesas y paredes con claves estables', (tester) async {
      await pumpCanvas(tester);
      expect(find.byKey(const ValueKey('hall-layout-canvas')), findsOneWidget);
      expect(find.byKey(const ValueKey('layout-table-1')), findsOneWidget);
      expect(find.byKey(const ValueKey('layout-table-2')), findsOneWidget);
      expect(find.byKey(const ValueKey('layout-wall-10')), findsOneWidget);
      expect(find.text('M1'), findsOneWidget);
      expect(find.text('M2'), findsOneWidget);
    });

    testWidgets('cameraLeading se muestra junto a los controles de cámara', (
      tester,
    ) async {
      await pumpCanvas(tester);
      expect(find.byKey(const ValueKey('camera-leading')), findsNothing);

      await pumpCanvas(
        tester,
        cameraLeading: const Text(
          'Nueva mesa',
          key: ValueKey('camera-leading'),
        ),
      );
      final leading = find.byKey(const ValueKey('camera-leading'));
      final zoomOut = find.byKey(const ValueKey(LayoutEditorKeys.zoomOut));
      expect(leading, findsOneWidget);
      expect(zoomOut, findsOneWidget);
      expect(
        tester.getCenter(leading).dx,
        lessThan(tester.getCenter(zoomOut).dx),
      );
    });

    testWidgets('oculta identificadores cuando la capability lo pide', (
      tester,
    ) async {
      await pumpCanvas(
        tester,
        capabilities: const LayoutEditorCapabilities(showIdentifiers: false),
      );
      expect(find.text('M1'), findsNothing);
      expect(find.text('M2'), findsNothing);
    });

    testWidgets('mesa 30x40 con identificador y grupo no desborda', (
      tester,
    ) async {
      const small = LayoutDocument(
        hallId: 9,
        layoutVersion: 1,
        tables: [
          LayoutTable(
            id: 1,
            identifier: 'M1',
            x: 100,
            y: 100,
            width: 30,
            height: 40,
          ),
        ],
        walls: [],
        groups: [
          LayoutGroup(id: 5, identifier: 'Juntas', tableIds: [1]),
        ],
      );
      await pumpCanvas(tester, document: small);
      expect(tester.takeException(), isNull);
      expect(find.text('M1'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('layout-table-1')),
          matching: find.byIcon(Icons.link),
        ),
        findsOneWidget,
      );
    });

    testWidgets('colorea por estado operativo', (tester) async {
      await pumpCanvas(
        tester,
        statusOf: (id) =>
            id == 1 ? LayoutTableStatus.waiting : LayoutTableStatus.eating,
      );
      expect(_tableColor(tester, 1), const Color(0xFFFFF1B8));
      expect(_tableColor(tester, 2), const Color(0xFFDDF1D9));
    });

    testWidgets('usa color neutro si showStatusColors es falso', (
      tester,
    ) async {
      await pumpCanvas(
        tester,
        capabilities: const LayoutEditorCapabilities(showStatusColors: false),
        statusOf: (_) => LayoutTableStatus.eating,
      );
      expect(_tableColor(tester, 1), const Color(0xFFF7F6F4));
    });
  });

  group('HallLayoutCanvas selección', () {
    testWidgets('tocar una mesa la selecciona y muestra handles', (
      tester,
    ) async {
      final controller = await pumpCanvas(tester);
      await tester.tap(find.byKey(const ValueKey('layout-table-1')));
      await tester.pump();
      expect(controller.selectedTableIds, {1});
      expect(find.byKey(const ValueKey('layout-resize-1')), findsOneWidget);
      expect(find.byKey(const ValueKey('layout-rotate-1')), findsOneWidget);
    });

    testWidgets('multiselección con toques consecutivos', (tester) async {
      final controller = await pumpCanvas(tester);
      await tester.tap(find.byKey(const ValueKey('layout-table-1')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('layout-table-2')));
      await tester.pump();
      expect(controller.selectedTableIds, {1, 2});
    });

    testWidgets('tocar el fondo limpia la selección', (tester) async {
      final controller = await pumpCanvas(tester);
      await tester.tap(find.byKey(const ValueKey('layout-table-1')));
      await tester.pump();
      await tester.tapAt(const Offset(650, 480));
      await tester.pump();
      expect(controller.hasSelection, isFalse);
    });

    testWidgets('seleccionar pared muestra sus handles', (tester) async {
      final controller = await pumpCanvas(tester);
      await tester.tap(find.byKey(const ValueKey('layout-wall-10')));
      await tester.pump();
      expect(controller.selectedWallId, 10);
      expect(
        find.byKey(const ValueKey('layout-resize-wall-10')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('layout-rotate-wall-10')),
        findsOneWidget,
      );
    });

    testWidgets('sin canEditGeometry no aparecen handles', (tester) async {
      await pumpCanvas(
        tester,
        capabilities: const LayoutEditorCapabilities(canEditGeometry: false),
      );
      await tester.tap(find.byKey(const ValueKey('layout-table-1')));
      await tester.pump();
      expect(find.byKey(const ValueKey('layout-resize-1')), findsNothing);
    });
  });

  group('HallLayoutCanvas arrastre', () {
    testWidgets('arrastra con ratón y persiste al soltar', (tester) async {
      LayoutTable? saved;
      final controller = await pumpCanvas(
        tester,
        document: _document.copyWith(groups: const []),
        onTableGeometryChanged: (table) async => saved = table,
      );
      await tester.drag(
        find.byKey(const ValueKey('layout-table-1')),
        const Offset(40, 40),
        kind: PointerDeviceKind.mouse,
      );
      await tester.pumpAndSettle();
      expect(saved, isNotNull);
      expect(saved!.x, 140);
      expect(saved!.y, 140);
      expect(controller.tableById(1)?.x, 140);
      expect(controller.baseDocument.tables.first.x, 140);
    });

    testWidgets('revierte y avisa si el callback falla', (tester) async {
      Object? error;
      final controller = await pumpCanvas(
        tester,
        document: _document.copyWith(groups: const []),
        onTableGeometryChanged: (_) async => throw StateError('boom'),
        onError: (value) => error = value,
      );
      await tester.drag(
        find.byKey(const ValueKey('layout-table-1')),
        const Offset(40, 40),
        kind: PointerDeviceKind.mouse,
      );
      await tester.pumpAndSettle();
      expect(error, isA<StateError>());
      expect(controller.tableById(1)?.x, 100);
      expect(controller.tableById(1)?.y, 100);
    });

    testWidgets('rechaza un arrastre que solapa otra mesa', (tester) async {
      LayoutTable? saved;
      final controller = await pumpCanvas(
        tester,
        document: _document.copyWith(groups: const []),
        onTableGeometryChanged: (table) async => saved = table,
      );
      await tester.drag(
        find.byKey(const ValueKey('layout-table-1')),
        const Offset(300, 0),
        kind: PointerDeviceKind.mouse,
      );
      await tester.pumpAndSettle();
      expect(saved, isNull);
      expect(controller.tableById(1)?.x, 100);
    });

    testWidgets('arrastra una pared y persiste', (tester) async {
      LayoutWall? saved;
      final controller = await pumpCanvas(
        tester,
        onWallGeometryChanged: (wall) async => saved = wall,
      );
      await tester.drag(
        find.byKey(const ValueKey('layout-wall-10')),
        const Offset(0, -60),
        kind: PointerDeviceKind.mouse,
      );
      await tester.pumpAndSettle();
      expect(saved, isNotNull);
      expect(saved!.y, 240);
      expect(controller.wallById(10)?.y, 240);
    });
  });

  group('HallLayoutCanvas resize y rotación', () {
    testWidgets('redimensiona desde el handle y persiste', (tester) async {
      LayoutTable? saved;
      final controller = await pumpCanvas(
        tester,
        onTableGeometryChanged: (table) async => saved = table,
      );
      await tester.tap(find.byKey(const ValueKey('layout-table-1')));
      await tester.pump();
      await tester.drag(
        find.byKey(const ValueKey('layout-resize-1')),
        const Offset(40, 20),
      );
      await tester.pumpAndSettle();
      expect(saved, isNotNull);
      expect(saved!.width, 160);
      expect(saved!.height, 100);
      expect(controller.tableById(1)?.width, 160);
    });

    testWidgets('rota con el handle y persiste el ángulo', (tester) async {
      LayoutTable? saved;
      final controller = await pumpCanvas(
        tester,
        onTableGeometryChanged: (table) async => saved = table,
      );
      await tester.tap(find.byKey(const ValueKey('layout-table-1')));
      await tester.pump();
      await tester.drag(
        find.byKey(const ValueKey('layout-rotate-1')),
        const Offset(150, 61),
      );
      await tester.pumpAndSettle();
      expect(saved, isNotNull);
      expect(saved!.rotation, closeTo(math.pi / 2, 1e-6));
      expect(controller.tableById(1)?.rotation, closeTo(math.pi / 2, 1e-6));
    });

    testWidgets('redimensiona una pared con su handle', (tester) async {
      LayoutWall? saved;
      await pumpCanvas(
        tester,
        onWallGeometryChanged: (wall) async => saved = wall,
      );
      await tester.tap(find.byKey(const ValueKey('layout-wall-10')));
      await tester.pump();
      await tester.drag(
        find.byKey(const ValueKey('layout-resize-wall-10')),
        const Offset(40, 20),
      );
      await tester.pumpAndSettle();
      expect(saved, isNotNull);
      expect(saved!.width, 240);
      expect(saved!.height, 30);
    });
  });

  group('HallLayoutCanvas toolbar', () {
    testWidgets('muestra todas las acciones con capabilities completas', (
      tester,
    ) async {
      await pumpCanvas(tester, onCreateTable: (_) {}, onCreateWall: (_) {});
      for (final key in [
        LayoutEditorKeys.addTable,
        LayoutEditorKeys.addWall,
        LayoutEditorKeys.group,
        LayoutEditorKeys.ungroup,
        LayoutEditorKeys.delete,
        LayoutEditorKeys.copy,
        LayoutEditorKeys.paste,
        LayoutEditorKeys.zoomIn,
        LayoutEditorKeys.zoomOut,
        LayoutEditorKeys.center,
      ]) {
        expect(find.byKey(ValueKey(key)), findsOneWidget, reason: key);
      }
    });

    testWidgets('readOnly oculta acciones de estructura', (tester) async {
      await pumpCanvas(
        tester,
        capabilities: LayoutEditorCapabilities.readOnlyView,
      );
      expect(
        find.byKey(const ValueKey(LayoutEditorKeys.addTable)),
        findsNothing,
      );
      expect(find.byKey(const ValueKey(LayoutEditorKeys.delete)), findsNothing);
      expect(
        find.byKey(const ValueKey(LayoutEditorKeys.zoomIn)),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey(LayoutEditorKeys.center)),
        findsOneWidget,
      );
    });

    testWidgets('sin callbacks de creación no muestra añadir mesa/pared', (
      tester,
    ) async {
      await pumpCanvas(tester);
      expect(
        find.byKey(const ValueKey(LayoutEditorKeys.addTable)),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey(LayoutEditorKeys.addWall)),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey(LayoutEditorKeys.group)),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey(LayoutEditorKeys.delete)),
        findsOneWidget,
      );
    });

    testWidgets('agrupar se habilita al seleccionar dos mesas', (tester) async {
      await pumpCanvas(tester, onGroupTables: (_) {});
      expect(_button(tester, LayoutEditorKeys.group).onPressed, isNull);
      await tester.tap(find.byKey(const ValueKey('layout-table-1')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('layout-table-2')));
      await tester.pump();
      expect(_button(tester, LayoutEditorKeys.group).onPressed, isNotNull);
    });

    testWidgets('crear mesa y pared llama al callback con una posición', (
      tester,
    ) async {
      Offset? tablePosition;
      Offset? wallPosition;
      await pumpCanvas(
        tester,
        onCreateTable: (value) => tablePosition = value,
        onCreateWall: (value) => wallPosition = value,
      );
      await tester.tap(find.byKey(const ValueKey(LayoutEditorKeys.addTable)));
      await tester.tap(find.byKey(const ValueKey(LayoutEditorKeys.addWall)));
      await tester.pump();
      expect(tablePosition, isNotNull);
      expect(wallPosition, isNotNull);
    });

    testWidgets('borrar selección delega las mesas y las paredes', (
      tester,
    ) async {
      Set<int>? deletedTables;
      Set<int>? deletedWalls;
      await pumpCanvas(
        tester,
        onDeleteTables: (ids) => deletedTables = ids,
        onDeleteWalls: (ids) => deletedWalls = ids,
      );
      await tester.tap(find.byKey(const ValueKey('layout-table-1')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey(LayoutEditorKeys.delete)));
      await tester.pump();
      expect(deletedTables, {1});
      await tester.tap(find.byKey(const ValueKey('layout-wall-10')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey(LayoutEditorKeys.delete)));
      await tester.pump();
      expect(deletedWalls, {10});
    });

    testWidgets('agrupar y desagrupar delegan los ids', (tester) async {
      List<int>? grouped;
      Set<int>? ungrouped;
      await pumpCanvas(
        tester,
        onGroupTables: (ids) => grouped = ids,
        onUngroupTables: (ids) => ungrouped = ids,
      );
      await tester.tap(find.byKey(const ValueKey('layout-table-1')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('layout-table-2')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey(LayoutEditorKeys.group)));
      await tester.pump();
      expect(grouped, unorderedEquals([1, 2]));
      await tester.tap(find.byKey(const ValueKey(LayoutEditorKeys.ungroup)));
      await tester.pump();
      expect(ungrouped, {1, 2});
    });

    testWidgets('copiar y pegar entrega la mesa y la posición', (tester) async {
      LayoutTable? copied;
      Offset? position;
      await pumpCanvas(
        tester,
        onPasteTable: (table, value) {
          copied = table;
          position = value;
        },
      );
      await tester.tap(find.byKey(const ValueKey('layout-table-1')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey(LayoutEditorKeys.copy)));
      await tester.pump();
      expect(_button(tester, LayoutEditorKeys.paste).onPressed, isNotNull);
      await tester.tap(find.byKey(const ValueKey(LayoutEditorKeys.paste)));
      await tester.pump();
      expect(copied?.id, 1);
      expect(copied?.identifier, 'M1');
      expect(position, isNotNull);
    });

    testWidgets('el menú contextual de una mesa permite editarla', (
      tester,
    ) async {
      LayoutTable? edited;
      await pumpCanvas(tester, onEditTable: (table) => edited = table);
      await tester.tap(
        find.byKey(const ValueKey('layout-table-1')),
        buttons: kSecondaryButton,
      );
      await tester.pumpAndSettle();
      expect(find.text('Editar mesa'), findsOneWidget);
      await tester.tap(find.text('Editar mesa'));
      await tester.pumpAndSettle();
      expect(edited?.id, 1);
    });

    testWidgets('el menú de fondo crea una mesa en esa posición', (
      tester,
    ) async {
      Offset? position;
      await pumpCanvas(tester, onCreateTable: (value) => position = value);
      await tester.tapAt(const Offset(650, 480), buttons: kSecondaryButton);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Crear mesa aquí'));
      await tester.pumpAndSettle();
      expect(position, isNotNull);
    });
  });

  group('HallLayoutCanvas roles', () {
    testWidgets('operativo abre pedido al tocar sin seleccionar', (
      tester,
    ) async {
      LayoutTable? tapped;
      final controller = await pumpCanvas(
        tester,
        capabilities: LayoutEditorCapabilities.readOnlyView,
        onTableTap: (table) => tapped = table,
      );
      await tester.tap(find.byKey(const ValueKey('layout-table-1')));
      await tester.pump();
      expect(tapped?.id, 1);
      expect(controller.hasSelection, isFalse);
    });

    testWidgets('canEditGeometry sin estructura conserva handles y drag', (
      tester,
    ) async {
      LayoutTable? saved;
      await pumpCanvas(
        tester,
        document: _document.copyWith(groups: const []),
        capabilities: const LayoutEditorCapabilities(canManageStructure: false),
        onTableGeometryChanged: (table) async => saved = table,
      );
      expect(
        find.byKey(const ValueKey(LayoutEditorKeys.addTable)),
        findsNothing,
      );
      await tester.drag(
        find.byKey(const ValueKey('layout-table-1')),
        const Offset(40, 40),
        kind: PointerDeviceKind.mouse,
      );
      await tester.pumpAndSettle();
      expect(saved?.x, 140);
    });
  });

  group('HallLayoutCanvas sincronización', () {
    testWidgets('aplica un documento nuevo del padre y conserva selección', (
      tester,
    ) async {
      final controller = await pumpCanvas(tester);
      await tester.tap(find.byKey(const ValueKey('layout-table-1')));
      await tester.pump();
      expect(controller.selectedTableIds, {1});
      final updated = _document.copyWith(
        layoutVersion: 4,
        tables: [
          _document.tables.first.copyWith(x: 250, y: 220),
          _document.tables.last,
        ],
      );
      await tester.pumpWidget(_rebuild(updated, controller));
      await tester.pump();
      expect(controller.document.layoutVersion, 4);
      expect(controller.tableById(1)?.x, 250);
      expect(controller.selectedTableIds, {1});
    });
  });

  group('HallLayoutCanvas coordenadas negativas y lejanas', () {
    const viewport = Rect.fromLTWH(0, 0, 900, 700);

    testWidgets('renderiza, selecciona y arrastra una mesa en negativo', (
      tester,
    ) async {
      final controller = await pumpCanvas(
        tester,
        document: _oneTable(id: 1, x: -500, y: -300),
      );
      final table = find.byKey(const ValueKey('layout-table-1'));
      final initial = tester.getRect(table);
      expect(initial.width, closeTo(120, 0.01));
      expect(initial.height, closeTo(80, 0.01));
      expect(initial.overlaps(viewport), isTrue);

      await tester.tap(table);
      await tester.pump();
      expect(controller.selectedTableIds, {1});

      await tester.drag(
        table,
        const Offset(40, 40),
        kind: PointerDeviceKind.mouse,
      );
      await tester.pumpAndSettle();
      expect(controller.tableById(1)?.x, -460);
      expect(controller.tableById(1)?.y, -260);
      expect(tester.getRect(table).overlaps(viewport), isTrue);
    });

    testWidgets('renderiza, selecciona y arrastra una mesa lejana', (
      tester,
    ) async {
      final controller = await pumpCanvas(
        tester,
        document: _oneTable(id: 1, x: 5000, y: 5000),
      );
      final table = find.byKey(const ValueKey('layout-table-1'));
      final initial = tester.getRect(table);
      expect(initial.width, closeTo(120, 0.01));
      expect(initial.height, closeTo(80, 0.01));
      expect(initial.overlaps(viewport), isTrue);

      await tester.tap(table);
      await tester.pump();
      expect(controller.selectedTableIds, {1});

      await tester.drag(
        table,
        const Offset(40, 40),
        kind: PointerDeviceKind.mouse,
      );
      await tester.pumpAndSettle();
      expect(controller.tableById(1)?.x, 5040);
      expect(controller.tableById(1)?.y, 5040);
      expect(tester.getRect(table).overlaps(viewport), isTrue);
    });

    testWidgets('un arrastre largo no pierde la mesa y centrar la recupera', (
      tester,
    ) async {
      final controller = await pumpCanvas(
        tester,
        document: _oneTable(id: 1, x: 5000, y: 5000),
      );
      final table = find.byKey(const ValueKey('layout-table-1'));
      await tester.drag(
        table,
        const Offset(3000, 2000),
        kind: PointerDeviceKind.mouse,
      );
      await tester.pumpAndSettle();
      expect(controller.tableById(1)?.x, 8000);
      expect(controller.tableById(1)?.y, 7000);

      await tester.tap(find.byKey(const ValueKey(LayoutEditorKeys.center)));
      await tester.pumpAndSettle();
      final restored = tester.getRect(table);
      expect(restored.overlaps(viewport), isTrue);
      expect(restored.center.dx, inInclusiveRange(0, 900));
      expect(restored.center.dy, inInclusiveRange(0, 700));
      expect(controller.tableById(1)?.x, 8000);
      expect(controller.tableById(1)?.y, 7000);
    });

    testWidgets('no reencuadra el mismo salón tras pan del usuario', (
      tester,
    ) async {
      final controller = await pumpCanvas(
        tester,
        document: _oneTable(id: 1, x: 5000, y: 5000),
      );
      final table = find.byKey(const ValueKey('layout-table-1'));
      final before = tester.getRect(table);

      await tester.dragFrom(
        const Offset(150, 500),
        const Offset(120, 80),
        kind: PointerDeviceKind.mouse,
      );
      await tester.pumpAndSettle();
      final panned = tester.getRect(table);
      expect((panned.topLeft - before.topLeft).distance, greaterThan(20));

      final updated = _oneTable(id: 1, x: 5000, y: 5000, layoutVersion: 2);
      await tester.pumpWidget(_rebuild(updated, controller));
      await tester.pump();
      expect(tester.getRect(table).topLeft, panned.topLeft);
    });

    testWidgets('al cambiar de salón reencuadra el contenido', (tester) async {
      final controller = await pumpCanvas(
        tester,
        document: _oneTable(id: 1, x: -500, y: -300, hallId: 1),
      );
      final table = find.byKey(const ValueKey('layout-table-1'));
      await tester.dragFrom(
        const Offset(150, 500),
        const Offset(100, 60),
        kind: PointerDeviceKind.mouse,
      );
      await tester.pumpAndSettle();

      final nextHall = _oneTable(id: 1, x: 5000, y: 5000, hallId: 2);
      await tester.pumpWidget(_rebuild(nextHall, controller));
      await tester.pump();
      final rect = tester.getRect(table);
      expect(rect.overlaps(viewport), isTrue);
      expect(rect.center.dx, inInclusiveRange(0, 900));
      expect(rect.center.dy, inInclusiveRange(0, 700));
    });

    testWidgets('encuadra el primer contenido que llega al mismo salón', (
      tester,
    ) async {
      final controller = await pumpCanvas(
        tester,
        document: LayoutDocument.empty(hallId: 7),
      );
      final loaded = _oneTable(id: 1, x: 5000, y: 5000);
      await tester.pumpWidget(_rebuild(loaded, controller));
      await tester.pump();
      final rect = tester.getRect(find.byKey(const ValueKey('layout-table-1')));
      expect(rect.overlaps(viewport), isTrue);
      expect(rect.center.dx, inInclusiveRange(0, 900));
      expect(rect.center.dy, inInclusiveRange(0, 700));
    });
  });

  group('HallLayoutCanvas cámara', () {
    testWidgets('zoom, rotación de lienzo y centrar no lanzan errores', (
      tester,
    ) async {
      await pumpCanvas(tester);
      await tester.tap(find.byKey(const ValueKey(LayoutEditorKeys.zoomIn)));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey(LayoutEditorKeys.zoomOut)));
      await tester.pump();
      await tester.tap(
        find.byKey(const ValueKey(LayoutEditorKeys.rotateCanvas)),
      );
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey(LayoutEditorKeys.center)));
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(find.byKey(const ValueKey('layout-table-1')), findsOneWidget);
    });
  });
}

Widget _rebuild(LayoutDocument document, LayoutEditorController controller) =>
    MaterialApp(
      home: Scaffold(
        body: HallLayoutCanvas(document: document, controller: controller),
      ),
    );

LayoutDocument _oneTable({
  required int id,
  required double x,
  required double y,
  int hallId = 7,
  int layoutVersion = 1,
}) => LayoutDocument(
  hallId: hallId,
  layoutVersion: layoutVersion,
  tables: [
    LayoutTable(id: id, identifier: 'M$id', x: x, y: y, width: 120, height: 80),
  ],
  walls: const [],
  groups: const [],
);

IconButton _button(WidgetTester tester, String key) =>
    tester.widget<IconButton>(find.byKey(ValueKey(key)));

Color? _tableColor(WidgetTester tester, int id) {
  final container = tester.widget<AnimatedContainer>(
    find.descendant(
      of: find.byKey(ValueKey('layout-table-$id')),
      matching: find.byType(AnimatedContainer),
    ),
  );
  return (container.decoration as BoxDecoration).color;
}
