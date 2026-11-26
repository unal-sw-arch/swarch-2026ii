import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:restaurante_admin/features/operation_reads/operation_halls_view.dart';
import 'package:restaurante_admin/services/operation_api/operation_api.dart';

class _FakeOperationApi extends OperationApi {
  _FakeOperationApi({
    this.hallsResult = const [],
    this.layouts = const {},
    this.hallsFailuresRemaining = 0,
    this.layoutFailuresRemaining = 0,
    this.tableFailuresRemaining = 0,
    this.wallFailuresRemaining = 0,
    this.createFailuresRemaining = 0,
    this.visibilityFailuresRemaining = 0,
    this.employeeFailuresRemaining = 0,
    this.assignFailuresRemaining = 0,
    this.structureFailuresRemaining = 0,
    this.tableError = const OperationApiException('HTTP_503', statusCode: 503),
    this.wallError = const OperationApiException('HTTP_503', statusCode: 503),
    this.managementError = const OperationApiException(
      'HTTP_503',
      statusCode: 503,
    ),
    this.structureError = const OperationApiException(
      'HTTP_503',
      statusCode: 503,
    ),
    Map<int, List<int>> assignments = const {},
  }) : assignments = {
         for (final entry in assignments.entries) entry.key: [...entry.value],
       },
       super(token: 'test-token');

  List<HallSummary> hallsResult;
  Map<int, HallLayout> layouts;
  int hallsFailuresRemaining;
  int layoutFailuresRemaining;
  int tableFailuresRemaining;
  int wallFailuresRemaining;
  int createFailuresRemaining;
  int visibilityFailuresRemaining;
  int employeeFailuresRemaining;
  int assignFailuresRemaining;
  int removeFailuresRemaining = 0;
  int structureFailuresRemaining;
  OperationApiException tableError;
  OperationApiException wallError;
  OperationApiException managementError;
  OperationApiException structureError;
  Map<int, List<int>> assignments;
  int hallsCalls = 0;
  int layoutCalls = 0;
  int tableUpdateCalls = 0;
  int wallUpdateCalls = 0;
  int createCalls = 0;
  int visibilityCalls = 0;
  int employeeCalls = 0;
  int assignCalls = 0;
  int removeCalls = 0;
  int? lastHallId;
  int? lastTableId;
  int? lastWallId;
  double? lastX;
  double? lastY;
  double? lastWidth;
  double? lastHeight;
  double? lastRotation;
  int? lastVersion;
  String? createdName;
  int? hiddenHallId;
  bool? hiddenValue;
  int? employeesHallId;
  int? assignedUserId;
  int? removedUserId;
  int createTableCalls = 0;
  int createWallCalls = 0;
  int createGroupCalls = 0;
  int deleteTableCalls = 0;
  int deleteWallCalls = 0;
  int deleteGroupCalls = 0;
  int addGroupTableCalls = 0;
  int removeGroupTableCalls = 0;
  String? lastIdentifier;
  int? lastGroupId;
  int? lastGroupTableId;

  void _maybeFailStructure() {
    if (structureFailuresRemaining > 0) {
      structureFailuresRemaining--;
      throw structureError;
    }
  }

  HallLayout _bumped(
    HallLayout layout, {
    List<HallTable>? tables,
    List<HallWall>? walls,
    List<HallGroup>? groups,
  }) => HallLayout(
    layoutVersion: layout.layoutVersion + 1,
    permissionsVersion: layout.permissionsVersion,
    hall: layout.hall,
    tables: tables ?? layout.tables,
    walls: walls ?? layout.walls,
    groups: groups ?? layout.groups,
  );

  @override
  Future<List<HallSummary>> halls() async {
    hallsCalls++;
    if (hallsFailuresRemaining > 0) {
      hallsFailuresRemaining--;
      throw const OperationApiException('HTTP_503', statusCode: 503);
    }
    return hallsResult;
  }

  @override
  Future<HallLayout> layout(int hallId) async {
    layoutCalls++;
    if (layoutFailuresRemaining > 0) {
      layoutFailuresRemaining--;
      throw const OperationApiException('INVALID_RESPONSE');
    }
    return layouts[hallId]!;
  }

  @override
  Future<HallVersions> versions(int hallId) async => HallVersions(
    hallId: hallId,
    layoutVersion: layouts[hallId]!.layoutVersion,
    permissionsVersion: layouts[hallId]!.permissionsVersion,
    ordersVersion: 1,
  );

  @override
  Future<HallSummary> createHall(String name) async {
    createCalls++;
    createdName = name;
    if (createFailuresRemaining > 0) {
      createFailuresRemaining--;
      throw managementError;
    }
    final hall = HallSummary(id: 90 + createCalls, name: name, hidden: false);
    hallsResult = [...hallsResult, hall];
    return hall;
  }

  @override
  Future<HallSummary> setHallHidden(int hallId, bool hidden) async {
    visibilityCalls++;
    hiddenHallId = hallId;
    hiddenValue = hidden;
    if (visibilityFailuresRemaining > 0) {
      visibilityFailuresRemaining--;
      throw managementError;
    }
    final current = hallsResult.firstWhere((hall) => hall.id == hallId);
    final updated = HallSummary(
      id: current.id,
      name: current.name,
      hidden: hidden,
    );
    hallsResult = [
      for (final hall in hallsResult) hall.id == hallId ? updated : hall,
    ];
    final layout = layouts[hallId];
    if (layout != null) {
      layouts = {
        ...layouts,
        hallId: HallLayout(
          layoutVersion: layout.layoutVersion,
          permissionsVersion: layout.permissionsVersion,
          hall: updated,
          tables: layout.tables,
          walls: layout.walls,
          groups: layout.groups,
        ),
      };
    }
    return updated;
  }

  @override
  Future<OrderSnapshot> orders(int hallId) async =>
      OrderSnapshot(hallId: hallId, ordersVersion: 1, orders: const []);

  @override
  Future<HallProductSnapshot> products(int hallId) async =>
      HallProductSnapshot(hallId: hallId, products: const []);

  @override
  Future<List<int>> employees(int hallId) async {
    employeeCalls++;
    employeesHallId = hallId;
    if (employeeFailuresRemaining > 0) {
      employeeFailuresRemaining--;
      throw managementError;
    }
    return List.unmodifiable(
      [...(assignments[hallId] ?? const <int>[])]..sort(),
    );
  }

  @override
  Future<void> assignEmployee(int hallId, int userId) async {
    assignCalls++;
    assignedUserId = userId;
    if (assignFailuresRemaining > 0) {
      assignFailuresRemaining--;
      throw managementError;
    }
    assignments = {
      ...assignments,
      hallId: [...(assignments[hallId] ?? const <int>[]), userId],
    };
  }

  @override
  Future<void> removeEmployee(int hallId, int userId) async {
    removeCalls++;
    removedUserId = userId;
    if (removeFailuresRemaining > 0) {
      removeFailuresRemaining--;
      throw managementError;
    }
    assignments = {
      ...assignments,
      hallId: [
        for (final id in assignments[hallId] ?? const <int>[])
          if (id != userId) id,
      ],
    };
  }

  void _record(
    int hallId, {
    required double? x,
    required double? y,
    required double? width,
    required double? height,
    required double? rotation,
    required int? version,
  }) {
    lastHallId = hallId;
    lastX = x;
    lastY = y;
    lastWidth = width;
    lastHeight = height;
    lastRotation = rotation;
    lastVersion = version;
  }

  @override
  Future<TableGeometryUpdate> updateTableGeometry(
    int hallId,
    int tableId, {
    double? x,
    double? y,
    double? width,
    double? height,
    double? rotation,
    int? version,
  }) async {
    tableUpdateCalls++;
    lastTableId = tableId;
    _record(
      hallId,
      x: x,
      y: y,
      width: width,
      height: height,
      rotation: rotation,
      version: version,
    );
    if (tableFailuresRemaining > 0) {
      tableFailuresRemaining--;
      throw tableError;
    }
    final base = layouts[hallId]!.tables.firstWhere(
      (table) => table.id == tableId,
    );
    return TableGeometryUpdate(
      table: HallTable(
        id: base.id,
        identifier: base.identifier,
        x: x ?? base.x,
        y: y ?? base.y,
        width: width ?? base.width,
        height: height ?? base.height,
        rotation: rotation ?? base.rotation,
      ),
      layoutVersion: 5,
    );
  }

  @override
  Future<WallGeometryUpdate> updateWallGeometry(
    int hallId,
    int wallId, {
    double? x,
    double? y,
    double? width,
    double? height,
    double? rotation,
    int? version,
  }) async {
    wallUpdateCalls++;
    lastWallId = wallId;
    _record(
      hallId,
      x: x,
      y: y,
      width: width,
      height: height,
      rotation: rotation,
      version: version,
    );
    if (wallFailuresRemaining > 0) {
      wallFailuresRemaining--;
      throw wallError;
    }
    final base = layouts[hallId]!.walls.firstWhere((wall) => wall.id == wallId);
    return WallGeometryUpdate(
      wall: HallWall(
        id: base.id,
        x: x ?? base.x,
        y: y ?? base.y,
        width: width ?? base.width,
        height: height ?? base.height,
        rotation: rotation ?? base.rotation,
      ),
      layoutVersion: 5,
    );
  }

  @override
  Future<HallTable> createTable(
    int hallId, {
    required String identifier,
    required double x,
    required double y,
    required double width,
    required double height,
    double? rotation,
  }) async {
    createTableCalls++;
    lastIdentifier = identifier;
    _maybeFailStructure();
    final layout = layouts[hallId]!;
    final table = HallTable(
      id: 100 + createTableCalls,
      identifier: identifier,
      x: x,
      y: y,
      width: width,
      height: height,
      rotation: rotation ?? 0,
    );
    layouts = {
      ...layouts,
      hallId: _bumped(layout, tables: [...layout.tables, table]),
    };
    return table;
  }

  @override
  Future<void> deleteTable(int hallId, int tableId) async {
    deleteTableCalls++;
    _maybeFailStructure();
    final layout = layouts[hallId]!;
    layouts = {
      ...layouts,
      hallId: _bumped(
        layout,
        tables: [
          for (final table in layout.tables)
            if (table.id != tableId) table,
        ],
      ),
    };
  }

  @override
  Future<HallWall> createWall(
    int hallId, {
    required double x,
    required double y,
    required double width,
    required double height,
    double? rotation,
  }) async {
    createWallCalls++;
    _maybeFailStructure();
    final layout = layouts[hallId]!;
    final wall = HallWall(
      id: 200 + createWallCalls,
      x: x,
      y: y,
      width: width,
      height: height,
      rotation: rotation ?? 0,
    );
    layouts = {
      ...layouts,
      hallId: _bumped(layout, walls: [...layout.walls, wall]),
    };
    return wall;
  }

  @override
  Future<void> deleteWall(int hallId, int wallId) async {
    deleteWallCalls++;
    _maybeFailStructure();
    final layout = layouts[hallId]!;
    layouts = {
      ...layouts,
      hallId: _bumped(
        layout,
        walls: [
          for (final wall in layout.walls)
            if (wall.id != wallId) wall,
        ],
      ),
    };
  }

  @override
  Future<HallGroup> createGroup(int hallId, String visibleIdentifier) async {
    createGroupCalls++;
    lastIdentifier = visibleIdentifier;
    _maybeFailStructure();
    final layout = layouts[hallId]!;
    final group = HallGroup(
      id: 300 + createGroupCalls,
      visibleIdentifier: visibleIdentifier,
      tableIds: const [],
    );
    layouts = {
      ...layouts,
      hallId: _bumped(layout, groups: [...layout.groups, group]),
    };
    return group;
  }

  @override
  Future<void> deleteGroup(int hallId, int groupId) async {
    deleteGroupCalls++;
    _maybeFailStructure();
    final layout = layouts[hallId]!;
    layouts = {
      ...layouts,
      hallId: _bumped(
        layout,
        groups: [
          for (final group in layout.groups)
            if (group.id != groupId) group,
        ],
      ),
    };
  }

  @override
  Future<void> addTableToGroup(int hallId, int groupId, int tableId) async {
    addGroupTableCalls++;
    lastGroupId = groupId;
    lastGroupTableId = tableId;
    _maybeFailStructure();
    final layout = layouts[hallId]!;
    layouts = {
      ...layouts,
      hallId: _bumped(
        layout,
        groups: [
          for (final group in layout.groups)
            group.id == groupId
                ? HallGroup(
                    id: group.id,
                    visibleIdentifier: group.visibleIdentifier,
                    tableIds: [...group.tableIds, tableId],
                  )
                : group,
        ],
      ),
    };
  }

  @override
  Future<void> removeTableFromGroup(
    int hallId,
    int groupId,
    int tableId,
  ) async {
    removeGroupTableCalls++;
    lastGroupId = groupId;
    lastGroupTableId = tableId;
    _maybeFailStructure();
    final layout = layouts[hallId]!;
    layouts = {
      ...layouts,
      hallId: _bumped(
        layout,
        groups: [
          for (final group in layout.groups)
            group.id == groupId
                ? HallGroup(
                    id: group.id,
                    visibleIdentifier: group.visibleIdentifier,
                    tableIds: [
                      for (final id in group.tableIds)
                        if (id != tableId) id,
                    ],
                  )
                : group,
        ],
      ),
    };
  }
}

HallSummary _hall(int id, String name, {bool hidden = false}) =>
    HallSummary(id: id, name: name, hidden: hidden);

HallLayout _layout() => HallLayout(
  layoutVersion: 4,
  permissionsVersion: 2,
  hall: _hall(7, 'Salón principal'),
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
    HallGroup(id: 3, visibleIdentifier: 'G1', tableIds: [11, 12]),
  ],
);

Future<void> _pump(WidgetTester tester, _FakeOperationApi api) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: OperationHallsView(token: 'test-token', spanish: true, api: api),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('shows the empty state when the API returns no halls', (
    tester,
  ) async {
    final api = _FakeOperationApi();
    await _pump(tester, api);

    expect(api.hallsCalls, 1);
    expect(find.text('No hay salones disponibles.'), findsOneWidget);
    expect(api.layoutCalls, 0);
  });

  testWidgets('lists halls and marks hidden ones', (tester) async {
    final api = _FakeOperationApi(
      hallsResult: [_hall(1, 'Terraza'), _hall(2, 'Almacén', hidden: true)],
    );
    await _pump(tester, api);

    expect(find.text('Terraza'), findsOneWidget);
    expect(find.text('Almacén'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('operation-hall-hidden-2')),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('operation-hall-hidden-1')), findsNothing);
    expect(find.text('Oculto'), findsOneWidget);
    expect(api.layoutCalls, 0);
  });

  testWidgets('shows the selected hall layout with tables, walls and groups', (
    tester,
  ) async {
    final api = _FakeOperationApi(
      hallsResult: [_hall(7, 'Salón principal')],
      layouts: {7: _layout()},
    );
    await _pump(tester, api);

    await tester.tap(find.byKey(const ValueKey('operation-hall-7')));
    await tester.pumpAndSettle();

    expect(api.layoutCalls, 1);
    expect(find.byKey(const ValueKey('operation-layout')), findsOneWidget);
    expect(find.text('Salón principal'), findsWidgets);
    expect(find.text('ID: 7'), findsOneWidget);
    expect(find.text('Mesas (1)'), findsOneWidget);
    expect(find.textContaining('M1'), findsWidgets);
    expect(find.textContaining('#11'), findsWidgets);
    expect(find.text('Paredes (1)'), findsOneWidget);
    expect(find.textContaining('200×10'), findsOneWidget);
    expect(find.text('Grupos (1)'), findsOneWidget);
    expect(find.textContaining('G1'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('operation-group-3-member-11')),
      findsOneWidget,
    );
  });

  testWidgets('shows a retryable error when halls fail', (tester) async {
    final api = _FakeOperationApi(
      hallsResult: [_hall(1, 'Terraza')],
      hallsFailuresRemaining: 1,
    );
    await _pump(tester, api);

    expect(find.text('No se pudieron cargar los salones.'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('operation-halls-retry')));
    await tester.pumpAndSettle();

    expect(api.hallsCalls, 2);
    expect(find.text('Terraza'), findsOneWidget);
    expect(find.text('No se pudieron cargar los salones.'), findsNothing);
  });

  testWidgets('shows a retryable error when the layout fails', (tester) async {
    final api = _FakeOperationApi(
      hallsResult: [_hall(7, 'Salón principal')],
      layouts: {7: _layout()},
      layoutFailuresRemaining: 1,
    );
    await _pump(tester, api);

    await tester.tap(find.byKey(const ValueKey('operation-hall-7')));
    await tester.pumpAndSettle();

    expect(find.text('No se pudo sincronizar el salón.'), findsOneWidget);
    expect(find.byKey(const ValueKey('operation-layout')), findsNothing);

    await tester.tap(find.byKey(const ValueKey('operation-layout-retry')));
    await tester.pumpAndSettle();

    expect(api.layoutCalls, 2);
    expect(find.byKey(const ValueKey('operation-layout')), findsOneWidget);
    expect(find.textContaining('M1'), findsWidgets);
  });

  testWidgets('opens the geometry editor for a selected table', (tester) async {
    final api = _FakeOperationApi(
      hallsResult: [_hall(7, 'Salón principal')],
      layouts: {7: _layout()},
    );
    await _pump(tester, api);
    await _selectHall(tester, 7);
    await _openEditor(tester, 'operation-table-edit-11');

    expect(find.byKey(const ValueKey('geometry-dialog')), findsOneWidget);
    expect(find.text('Editar mesa M1'), findsOneWidget);
    expect(_fieldText(tester, 'x'), '10');
    expect(_fieldText(tester, 'y'), '20.5');
    expect(_fieldText(tester, 'width'), '30');
    expect(_fieldText(tester, 'height'), '40');
    expect(_fieldText(tester, 'rotation'), '90');
  });

  testWidgets('validates geometry locally before sending anything', (
    tester,
  ) async {
    final api = _FakeOperationApi(
      hallsResult: [_hall(7, 'Salón principal')],
      layouts: {7: _layout()},
    );
    await _pump(tester, api);
    await _selectHall(tester, 7);
    await _openEditor(tester, 'operation-table-edit-11');

    await _enter(tester, 'width', '0');
    await _tapKey(tester, 'geometry-submit');
    expect(find.text('El ancho debe ser mayor que 0.'), findsOneWidget);

    await _enter(tester, 'width', '30');
    await _enter(tester, 'rotation', '360');
    await _tapKey(tester, 'geometry-submit');
    expect(
      find.text('La rotación debe estar entre 0 y 360 grados.'),
      findsOneWidget,
    );

    await _enter(tester, 'rotation', '90');
    await _enter(tester, 'x', 'abc');
    await _tapKey(tester, 'geometry-submit');
    expect(find.text('Introduce un número válido en x.'), findsOneWidget);
    expect(api.tableUpdateCalls, 0);
    expect(find.byKey(const ValueKey('geometry-dialog')), findsOneWidget);
  });

  testWidgets('sends only changed table fields and updates the layout', (
    tester,
  ) async {
    final api = _FakeOperationApi(
      hallsResult: [_hall(7, 'Salón principal')],
      layouts: {7: _layout()},
    );
    await _pump(tester, api);
    await _selectHall(tester, 7);
    await _openEditor(tester, 'operation-table-edit-11');

    await _enter(tester, 'x', '15');
    await _tapKey(tester, 'geometry-submit');

    expect(api.tableUpdateCalls, 1);
    expect(api.lastHallId, 7);
    expect(api.lastTableId, 11);
    expect(api.lastX, 15);
    expect(api.lastY, isNull);
    expect(api.lastWidth, isNull);
    expect(api.lastHeight, isNull);
    expect(api.lastRotation, isNull);
    expect(api.lastVersion, 4);
    expect(api.layoutCalls, 1);
    expect(api.hallsCalls, 1);
    expect(find.byKey(const ValueKey('geometry-dialog')), findsNothing);
    expect(find.textContaining('x 15'), findsOneWidget);
    expect(find.text('Versión: 5'), findsOneWidget);
  });

  testWidgets(
    'shows a permission error and retries without losing the layout',
    (tester) async {
      final api = _FakeOperationApi(
        hallsResult: [_hall(7, 'Salón principal')],
        layouts: {7: _layout()},
        tableFailuresRemaining: 1,
        tableError: const OperationApiException(
          'HALL_FORBIDDEN',
          statusCode: 403,
        ),
      );
      await _pump(tester, api);
      await _selectHall(tester, 7);
      await _openEditor(tester, 'operation-table-edit-11');

      await _enter(tester, 'x', '15');
      await _tapKey(tester, 'geometry-submit');

      expect(api.tableUpdateCalls, 1);
      expect(find.byKey(const ValueKey('geometry-dialog')), findsOneWidget);
      expect(
        find.text('No tienes permiso para editar este salón.'),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('operation-layout')), findsOneWidget);

      await _tapKey(tester, 'geometry-retry');

      expect(api.tableUpdateCalls, 2);
      expect(find.byKey(const ValueKey('geometry-dialog')), findsNothing);
      expect(find.textContaining('x 15'), findsOneWidget);
      expect(find.text('Versión: 5'), findsOneWidget);
    },
  );

  testWidgets('edits a wall, distinguishes 404 and retries', (tester) async {
    final api = _FakeOperationApi(
      hallsResult: [_hall(7, 'Salón principal')],
      layouts: {7: _layout()},
      wallFailuresRemaining: 1,
      wallError: const OperationApiException('WALL_NOT_FOUND', statusCode: 404),
    );
    await _pump(tester, api);
    await _selectHall(tester, 7);
    await _openEditor(tester, 'operation-wall-edit-5');

    expect(find.text('Editar pared #5'), findsOneWidget);
    await _enter(tester, 'width', '250');
    await _tapKey(tester, 'geometry-submit');

    expect(api.wallUpdateCalls, 1);
    expect(find.text('La pared ya no existe.'), findsOneWidget);
    expect(
      find.text('No tienes permiso para editar este salón.'),
      findsNothing,
    );

    await _tapKey(tester, 'geometry-retry');

    expect(api.wallUpdateCalls, 2);
    expect(api.lastWallId, 5);
    expect(api.lastWidth, 250);
    expect(api.lastX, isNull);
    expect(api.lastY, isNull);
    expect(api.lastHeight, isNull);
    expect(api.lastRotation, isNull);
    expect(find.byKey(const ValueKey('geometry-dialog')), findsNothing);
    expect(find.textContaining('250×10'), findsOneWidget);
    expect(find.text('Versión: 5'), findsOneWidget);
    expect(api.layoutCalls, 1);
  });

  testWidgets('creates a hall with a non-empty name and refreshes', (
    tester,
  ) async {
    final api = _FakeOperationApi(hallsResult: [_hall(1, 'Terraza')]);
    await _pump(tester, api);

    await _enterKey(tester, 'operation-hall-create-name', '   ');
    await _tap(tester, 'operation-hall-create-submit');
    expect(find.text('Escribe un nombre para el salón.'), findsOneWidget);
    expect(api.createCalls, 0);

    await _enterKey(tester, 'operation-hall-create-name', 'Nueva sala');
    await _tap(tester, 'operation-hall-create-submit');

    expect(api.createCalls, 1);
    expect(api.createdName, 'Nueva sala');
    expect(api.hallsCalls, 2);
    expect(find.text('Nueva sala'), findsOneWidget);
  });

  testWidgets('shows a 409 when creating a hall and retries', (tester) async {
    final api = _FakeOperationApi(
      hallsResult: [_hall(1, 'Terraza')],
      createFailuresRemaining: 1,
      managementError: const OperationApiException(
        'HALL_EXISTS',
        statusCode: 409,
      ),
    );
    await _pump(tester, api);

    await _enterKey(tester, 'operation-hall-create-name', 'Terraza');
    await _tap(tester, 'operation-hall-create-submit');
    expect(find.text('Ya existe un salón con ese nombre.'), findsOneWidget);
    expect(api.createCalls, 1);

    await _tap(tester, 'operation-hall-create-submit');
    expect(api.createCalls, 2);
    expect(find.text('Ya existe un salón con ese nombre.'), findsNothing);
  });

  testWidgets('hides and shows a hall after confirmation', (tester) async {
    final api = _FakeOperationApi(
      hallsResult: [_hall(7, 'Salón principal')],
      layouts: {7: _layout()},
    );
    await _pump(tester, api);
    await _selectHall(tester, 7);

    await _tap(tester, 'operation-hall-visibility-toggle');
    expect(
      find.byKey(const ValueKey('operation-hall-visibility-dialog')),
      findsOneWidget,
    );
    await _tap(tester, 'operation-hall-visibility-confirm');

    expect(api.visibilityCalls, 1);
    expect(api.hiddenHallId, 7);
    expect(api.hiddenValue, isTrue);
    await _scrollToHalls(tester);
    expect(
      find.byKey(const ValueKey('operation-hall-hidden-7')),
      findsOneWidget,
    );

    await _tap(tester, 'operation-hall-visibility-toggle');
    await _tap(tester, 'operation-hall-visibility-confirm');
    expect(api.visibilityCalls, 2);
    expect(api.hiddenValue, isFalse);
    await _scrollToHalls(tester);
    expect(find.byKey(const ValueKey('operation-hall-hidden-7')), findsNothing);
  });

  testWidgets('shows a retryable 404 when hiding a hall', (tester) async {
    final api = _FakeOperationApi(
      hallsResult: [_hall(7, 'Salón principal')],
      layouts: {7: _layout()},
      visibilityFailuresRemaining: 1,
      managementError: const OperationApiException(
        'HALL_NOT_FOUND',
        statusCode: 404,
      ),
    );
    await _pump(tester, api);
    await _selectHall(tester, 7);

    await _tap(tester, 'operation-hall-visibility-toggle');
    await _tap(tester, 'operation-hall-visibility-confirm');
    expect(find.text('El salón ya no está disponible.'), findsOneWidget);
    expect(api.visibilityCalls, 1);

    await _tap(tester, 'operation-hall-visibility-toggle');
    await _tap(tester, 'operation-hall-visibility-confirm');
    expect(api.visibilityCalls, 2);
    expect(find.text('El salón ya no está disponible.'), findsNothing);
  });

  testWidgets('lists, adds and removes hall assignments', (tester) async {
    final api = _FakeOperationApi(
      hallsResult: [_hall(7, 'Salón principal')],
      layouts: {7: _layout()},
      assignments: {
        7: [9, 3],
      },
    );
    await _pump(tester, api);
    await _selectHall(tester, 7);

    await _tap(tester, 'operation-assignments-open');
    expect(api.employeeCalls, 1);
    expect(api.employeesHallId, 7);
    expect(
      find.byKey(const ValueKey('operation-assignment-3')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('operation-assignment-9')),
      findsOneWidget,
    );

    await _enterKey(tester, 'operation-assignment-input', '0');
    await _tap(tester, 'operation-assignment-add');
    expect(find.text('Introduce un id de mesero positivo.'), findsOneWidget);
    expect(api.assignCalls, 0);

    await _enterKey(tester, 'operation-assignment-input', '12');
    await _tap(tester, 'operation-assignment-add');
    expect(api.assignCalls, 1);
    expect(api.assignedUserId, 12);
    expect(
      find.byKey(const ValueKey('operation-assignment-12')),
      findsOneWidget,
    );
    expect(api.employeeCalls, 2);

    api.removeFailuresRemaining = 1;
    api.managementError = const OperationApiException(
      'VALIDATION_ERROR',
      statusCode: 400,
    );
    await _tap(tester, 'operation-assignment-remove-12');
    expect(
      find.text('Los valores no son válidos para el servidor.'),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('operation-assignment-12')),
      findsOneWidget,
    );

    await _tap(tester, 'operation-assignment-remove-12');
    expect(api.removeCalls, 2);
    expect(api.removedUserId, 12);
    expect(find.byKey(const ValueKey('operation-assignment-12')), findsNothing);
  });

  testWidgets('shows a retryable error when assignments fail to load', (
    tester,
  ) async {
    final api = _FakeOperationApi(
      hallsResult: [_hall(7, 'Salón principal')],
      layouts: {7: _layout()},
      assignments: {
        7: [3],
      },
      employeeFailuresRemaining: 1,
      managementError: const OperationApiException(
        'HALL_NOT_FOUND',
        statusCode: 404,
      ),
    );
    await _pump(tester, api);
    await _selectHall(tester, 7);

    await _tap(tester, 'operation-assignments-open');
    expect(
      find.byKey(const ValueKey('operation-assignments-error')),
      findsOneWidget,
    );
    expect(find.text('El salón ya no está disponible.'), findsOneWidget);

    await _tap(tester, 'operation-assignments-retry');
    expect(api.employeeCalls, 2);
    expect(
      find.byKey(const ValueKey('operation-assignment-3')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('operation-assignments-error')),
      findsNothing,
    );
  });

  testWidgets('shows a 403 when assigning and retries', (tester) async {
    final api = _FakeOperationApi(
      hallsResult: [_hall(7, 'Salón principal')],
      layouts: {7: _layout()},
      assignFailuresRemaining: 1,
      managementError: const OperationApiException(
        'ADMIN_REQUIRED',
        statusCode: 403,
      ),
    );
    await _pump(tester, api);
    await _selectHall(tester, 7);
    await _tap(tester, 'operation-assignments-open');

    await _enterKey(tester, 'operation-assignment-input', '12');
    await _tap(tester, 'operation-assignment-add');
    expect(
      find.text('Solo un administrador puede gestionar salones.'),
      findsOneWidget,
    );
    expect(api.assignCalls, 1);

    await _tap(tester, 'operation-assignment-add');
    expect(api.assignCalls, 2);
    expect(
      find.byKey(const ValueKey('operation-assignment-12')),
      findsOneWidget,
    );
    expect(
      find.text('Solo un administrador puede gestionar salones.'),
      findsNothing,
    );
  });

  testWidgets('creates a table and reloads the layout over HTTPS', (
    tester,
  ) async {
    final api = _FakeOperationApi(
      hallsResult: [_hall(7, 'Salón principal')],
      layouts: {7: _layout()},
    );
    await _pump(tester, api);
    await _selectHall(tester, 7);

    await _tap(tester, 'operation-create-table');
    expect(
      find.byKey(const ValueKey('structure-table-dialog')),
      findsOneWidget,
    );
    await _enterKey(tester, 'structure-table-identifier', 'M2');
    await _tap(tester, 'structure-table-submit');

    expect(api.createTableCalls, 1);
    expect(api.lastIdentifier, 'M2');
    expect(find.byKey(const ValueKey('structure-table-dialog')), findsNothing);
    expect(find.byKey(const ValueKey('operation-table-101')), findsOneWidget);
    expect(api.layoutCalls, greaterThanOrEqualTo(2));
  });

  testWidgets('validates table creation locally before sending', (
    tester,
  ) async {
    final api = _FakeOperationApi(
      hallsResult: [_hall(7, 'Salón principal')],
      layouts: {7: _layout()},
    );
    await _pump(tester, api);
    await _selectHall(tester, 7);

    await _tap(tester, 'operation-create-table');
    await _tap(tester, 'structure-table-submit');
    expect(find.text('Escribe un identificador para la mesa.'), findsOneWidget);

    await _enterKey(tester, 'structure-table-identifier', 'M2');
    await _enterKey(tester, 'structure-table-width', '0');
    await _tap(tester, 'structure-table-submit');
    expect(find.text('El ancho debe ser mayor que 0.'), findsOneWidget);
    expect(api.createTableCalls, 0);

    await _tap(tester, 'structure-table-cancel');
    expect(find.byKey(const ValueKey('structure-table-dialog')), findsNothing);
  });

  testWidgets('creates a wall and a group from the structure actions', (
    tester,
  ) async {
    final api = _FakeOperationApi(
      hallsResult: [_hall(7, 'Salón principal')],
      layouts: {7: _layout()},
    );
    await _pump(tester, api);
    await _selectHall(tester, 7);

    await _tap(tester, 'operation-create-wall');
    await _tap(tester, 'structure-wall-submit');
    expect(api.createWallCalls, 1);
    expect(find.byKey(const ValueKey('operation-wall-201')), findsOneWidget);

    await _tap(tester, 'operation-create-group');
    await _enterKey(tester, 'structure-group-identifier', 'G2');
    await _tap(tester, 'structure-group-submit');
    expect(api.createGroupCalls, 1);
    expect(api.lastIdentifier, 'G2');
    expect(find.byKey(const ValueKey('operation-group-301')), findsOneWidget);
  });

  testWidgets('deletes a table only after confirmation', (tester) async {
    final api = _FakeOperationApi(
      hallsResult: [_hall(7, 'Salón principal')],
      layouts: {7: _layout()},
    );
    await _pump(tester, api);
    await _selectHall(tester, 7);

    await _tap(tester, 'operation-table-delete-11');
    expect(
      find.byKey(const ValueKey('structure-delete-dialog')),
      findsOneWidget,
    );
    await _tap(tester, 'structure-delete-cancel');
    expect(api.deleteTableCalls, 0);
    expect(find.byKey(const ValueKey('operation-table-11')), findsOneWidget);

    await _tap(tester, 'operation-table-delete-11');
    await _tap(tester, 'operation-table-delete-confirm-11');
    expect(api.deleteTableCalls, 1);
    expect(find.byKey(const ValueKey('operation-table-11')), findsNothing);
  });

  testWidgets('links and unlinks a table from a group', (tester) async {
    final base = _layout();
    final layout = HallLayout(
      layoutVersion: base.layoutVersion,
      permissionsVersion: base.permissionsVersion,
      hall: base.hall,
      tables: [
        ...base.tables,
        const HallTable(
          id: 13,
          identifier: 'M3',
          x: 40,
          y: 20,
          width: 30,
          height: 40,
          rotation: 0,
        ),
      ],
      walls: base.walls,
      groups: base.groups,
    );
    final api = _FakeOperationApi(
      hallsResult: [_hall(7, 'Salón principal')],
      layouts: {7: layout},
    );
    await _pump(tester, api);
    await _selectHall(tester, 7);

    await _tap(tester, 'operation-group-3-add-13');
    expect(api.addGroupTableCalls, 1);
    expect(api.lastGroupId, 3);
    expect(api.lastGroupTableId, 13);
    expect(
      find.byKey(const ValueKey('operation-group-3-member-13')),
      findsOneWidget,
    );

    await _tap(tester, 'operation-group-3-remove-13');
    expect(api.removeGroupTableCalls, 1);
    expect(
      find.byKey(const ValueKey('operation-group-3-member-13')),
      findsNothing,
    );
    expect(
      find.byKey(const ValueKey('operation-group-3-add-13')),
      findsOneWidget,
    );
  });

  testWidgets('shows a structural conflict and keeps the layout', (
    tester,
  ) async {
    final api = _FakeOperationApi(
      hallsResult: [_hall(7, 'Salón principal')],
      layouts: {7: _layout()},
      structureFailuresRemaining: 1,
      structureError: const OperationApiException(
        'RESOURCE_IN_USE',
        statusCode: 409,
      ),
    );
    await _pump(tester, api);
    await _selectHall(tester, 7);

    await _tap(tester, 'operation-table-delete-11');
    await _tap(tester, 'operation-table-delete-confirm-11');

    expect(api.deleteTableCalls, 1);
    expect(
      find.text('La mesa está en uso o pertenece a un grupo.'),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('operation-table-11')), findsOneWidget);
  });
}

Future<void> _scrollToHalls(WidgetTester tester) async {
  await tester.drag(find.byType(ListView).first, const Offset(0, 1200));
  await tester.pumpAndSettle();
}

Future<void> _selectHall(WidgetTester tester, int id) async {
  final finder = find.byKey(ValueKey('operation-hall-$id'));
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

Future<void> _openEditor(WidgetTester tester, String key) async {
  final finder = find.byKey(ValueKey(key));
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

Future<void> _enter(WidgetTester tester, String field, String value) async {
  final finder = find.byKey(ValueKey('geometry-$field'));
  await tester.ensureVisible(finder);
  await tester.enterText(finder, value);
  await tester.pump();
}

Future<void> _tapKey(WidgetTester tester, String key) async {
  final finder = find.byKey(ValueKey(key));
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

Future<void> _tap(WidgetTester tester, String key) => _tapKey(tester, key);

Future<void> _enterKey(WidgetTester tester, String key, String value) async {
  final finder = find.byKey(ValueKey(key));
  await tester.ensureVisible(finder);
  await tester.enterText(finder, value);
  await tester.pump();
}

String _fieldText(WidgetTester tester, String field) => tester
    .widget<TextField>(find.byKey(ValueKey('geometry-$field')))
    .controller!
    .text;
