import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'dart:math' as math;

import 'package:hall_layout_editor/hall_layout_editor.dart'
    show LayoutEditorKeys, LayoutGeometry;
import 'package:restaurante_admin/features/operation_reads/operation_halls_view.dart';
import 'package:restaurante_admin/features/operation_reads/parts/hall_canvas_panel.dart';
import 'package:restaurante_admin/services/admin_api.dart' show EmployeeAccount;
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
  List<OperationOrder> openOrders = const [];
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
  double? lastCreatedWidth;
  double? lastCreatedX;
  double? lastCreatedY;
  double? lastCreatedHeight;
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
  Future<OrderSnapshot> orders(int hallId) async => OrderSnapshot(
    hallId: hallId,
    ordersVersion: 1,
    orders: [
      for (final order in openOrders)
        if (order.hallId == hallId) order,
    ],
  );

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
    final layout = layouts[hallId]!;
    final base = layout.tables.firstWhere((table) => table.id == tableId);
    final updated = HallTable(
      id: base.id,
      identifier: base.identifier,
      x: x ?? base.x,
      y: y ?? base.y,
      width: width ?? base.width,
      height: height ?? base.height,
      rotation: rotation ?? base.rotation,
    );
    layouts = {
      ...layouts,
      hallId: _bumped(
        layout,
        tables: [
          for (final table in layout.tables)
            table.id == tableId ? updated : table,
        ],
      ),
    };
    return TableGeometryUpdate(
      table: updated,
      layoutVersion: layout.layoutVersion + 1,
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
    final layout = layouts[hallId]!;
    final base = layout.walls.firstWhere((wall) => wall.id == wallId);
    final updated = HallWall(
      id: base.id,
      x: x ?? base.x,
      y: y ?? base.y,
      width: width ?? base.width,
      height: height ?? base.height,
      rotation: rotation ?? base.rotation,
    );
    layouts = {
      ...layouts,
      hallId: _bumped(
        layout,
        walls: [
          for (final wall in layout.walls) wall.id == wallId ? updated : wall,
        ],
      ),
    };
    return WallGeometryUpdate(
      wall: updated,
      layoutVersion: layout.layoutVersion + 1,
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
    lastCreatedWidth = width;
    lastCreatedHeight = height;
    lastCreatedX = x;
    lastCreatedY = y;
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
    lastCreatedX = x;
    lastCreatedY = y;
    lastCreatedWidth = width;
    lastCreatedHeight = height;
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
      width: 80,
      height: 80,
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

List<Rect> _occupiedBounds(HallLayout layout) => [
  for (final table in layout.tables)
    LayoutGeometry.boundsOf(
      x: table.x,
      y: table.y,
      width: table.width,
      height: table.height,
      rotation: table.rotation * math.pi / 180,
    ),
  for (final wall in layout.walls)
    LayoutGeometry.boundsOf(
      x: wall.x,
      y: wall.y,
      width: wall.width,
      height: wall.height,
      rotation: wall.rotation * math.pi / 180,
    ),
];

HallLayout _canvasLayout() => HallLayout(
  layoutVersion: 4,
  permissionsVersion: 2,
  hall: _hall(7, 'Salón principal'),
  tables: const [
    HallTable(
      id: 11,
      identifier: 'M1',
      x: 100,
      y: 100,
      width: 120,
      height: 80,
      rotation: 0,
    ),
    HallTable(
      id: 12,
      identifier: 'M2',
      x: 400,
      y: 100,
      width: 120,
      height: 80,
      rotation: 0,
    ),
  ],
  walls: const [
    HallWall(id: 5, x: 100, y: 320, width: 200, height: 10, rotation: 0),
  ],
  groups: const [],
);

OperationOrder _canvasOrder({
  required int id,
  required int tableId,
  required OperationOrderStatus status,
}) => OperationOrder(
  id: id,
  hallId: 7,
  tableId: tableId,
  external: false,
  customerName: null,
  status: status,
  openedBy: 9,
  openedAt: DateTime.utc(2026, 11, 26, 12),
  closedAt: null,
  items: const [],
  total: 0,
  payments: const [],
  totalPaid: 0,
  remaining: 0,
);

Future<void> _pump(WidgetTester tester, _FakeOperationApi api) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: OperationHallsView(
          token: 'test-token',
          spanish: true,
          api: api,
          loadEmployees: (_) async => _directory,
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

const _directory = <EmployeeAccount>[
  EmployeeAccount(id: 3, fullName: '', username: 'ana', role: 'waiter'),
  EmployeeAccount(id: 9, fullName: '', username: 'luis', role: 'waiter'),
  EmployeeAccount(id: 12, fullName: '', username: 'marta', role: 'waiter'),
];

/// Abre el editor de geometría de una mesa mediante el menú contextual del
/// lienzo (clic derecho), el único acceso que queda tras retirar la lista.
Future<void> _openTableEditor(WidgetTester tester, int id) async {
  await tester.tap(
    find.byKey(ValueKey('layout-table-$id')),
    buttons: kSecondaryMouseButton,
  );
  await tester.pumpAndSettle();
  await tester.tap(find.text('Editar mesa').last);
  await tester.pumpAndSettle();
}

/// Abre el editor de geometría de una pared mediante su menú contextual.
Future<void> _openWallEditor(WidgetTester tester, int id) async {
  await tester.tap(
    find.byKey(ValueKey('layout-wall-$id')),
    buttons: kSecondaryMouseButton,
  );
  await tester.pumpAndSettle();
  await tester.tap(find.text('Editar pared').last);
  await tester.pumpAndSettle();
}

Future<void> _pumpWide(WidgetTester tester, _FakeOperationApi api) async {
  tester.view.physicalSize = const Size(1400, 2000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await _pump(tester, api);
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

  testWidgets('hall cards use 2 columns on narrow and 3 on desktop', (
    tester,
  ) async {
    final api = _FakeOperationApi(
      hallsResult: [
        _hall(1, 'Terraza'),
        _hall(2, 'Salón principal'),
        _hall(3, 'Almacén'),
        _hall(4, 'Terraza norte'),
      ],
    );
    await _pump(tester, api);

    SliverGridDelegateWithFixedCrossAxisCount delegateOf(GridView grid) =>
        grid.gridDelegate as SliverGridDelegateWithFixedCrossAxisCount;

    final narrow = tester.widget<GridView>(
      find.byKey(const ValueKey('operation-halls-grid')),
    );
    expect(delegateOf(narrow).crossAxisCount, 2);

    await _pumpWide(tester, api);
    final wide = tester.widget<GridView>(
      find.byKey(const ValueKey('operation-halls-grid')),
    );
    expect(delegateOf(wide).crossAxisCount, 3);
  });

  testWidgets('long hall names wrap inside cards without overflow', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final api = _FakeOperationApi(
      hallsResult: [
        _hall(
          1,
          'UI operación 1795718924521 con un nombre realmente largo de prueba',
        ),
        _hall(2, 'Terraza'),
      ],
    );
    await _pump(tester, api);

    expect(tester.takeException(), isNull);
    expect(find.text('Terraza'), findsOneWidget);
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
    expect(find.byKey(const ValueKey('operation-hall-canvas')), findsOneWidget);
    expect(find.text('Salón principal'), findsWidgets);
    expect(find.byKey(const ValueKey('layout-table-11')), findsOneWidget);
    expect(find.byKey(const ValueKey('layout-wall-5')), findsOneWidget);
    // El editor nunca vuelve a mostrar la lista de salones mientras edita.
    expect(find.byKey(const ValueKey('operation-halls-grid')), findsNothing);

    await _tap(tester, 'operation-hall-back');
    expect(find.byKey(const ValueKey('operation-halls-grid')), findsOneWidget);
    expect(find.byKey(const ValueKey('operation-hall-canvas')), findsNothing);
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

  testWidgets('notifies full screen while a hall is open and on return', (
    tester,
  ) async {
    final api = _FakeOperationApi(
      hallsResult: [_hall(7, 'Salón principal')],
      layouts: {7: _layout()},
    );
    final states = <bool>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: OperationHallsView(
            token: 'test-token',
            spanish: true,
            api: api,
            loadEmployees: (_) async => _directory,
            onFullscreenChanged: states.add,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await _selectHall(tester, 7);
    expect(states.last, isTrue);
    expect(find.byKey(const ValueKey('operation-hall-canvas')), findsOneWidget);

    await _tap(tester, 'operation-hall-back');
    expect(states.last, isFalse);
    expect(find.byKey(const ValueKey('operation-halls-grid')), findsOneWidget);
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
    expect(find.byKey(const ValueKey('operation-hall-canvas')), findsNothing);

    await tester.tap(find.byKey(const ValueKey('operation-layout-retry')));
    await tester.pumpAndSettle();

    expect(api.layoutCalls, 2);
    expect(find.byKey(const ValueKey('operation-hall-canvas')), findsOneWidget);
    expect(find.byKey(const ValueKey('layout-table-11')), findsOneWidget);
  });

  testWidgets('opens the geometry editor for a selected table', (tester) async {
    final api = _FakeOperationApi(
      hallsResult: [_hall(7, 'Salón principal')],
      layouts: {7: _layout()},
    );
    await _pump(tester, api);
    await _selectHall(tester, 7);
    await _openTableEditor(tester, 11);

    expect(find.byKey(const ValueKey('geometry-dialog')), findsOneWidget);
    expect(find.text('Editar mesa M1'), findsOneWidget);
    expect(_fieldText(tester, 'x'), '10');
    expect(_fieldText(tester, 'y'), '20.5');
    expect(_fieldText(tester, 'width'), '80');
    expect(_fieldText(tester, 'height'), '80');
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
    await _openTableEditor(tester, 11);

    await _enter(tester, 'width', '0');
    await _tapKey(tester, 'geometry-submit');
    expect(find.text('El ancho debe ser mayor que 0.'), findsOneWidget);

    await _enter(tester, 'width', '80');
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
    await _openTableEditor(tester, 11);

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
    expect(find.byKey(const ValueKey('layout-table-11')), findsOneWidget);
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
      await _openTableEditor(tester, 11);

      await _enter(tester, 'x', '15');
      await _tapKey(tester, 'geometry-submit');

      expect(api.tableUpdateCalls, 1);
      expect(find.byKey(const ValueKey('geometry-dialog')), findsOneWidget);
      expect(
        find.text('No tienes permiso para editar este salón.'),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('operation-hall-canvas')),
        findsOneWidget,
      );

      await _tapKey(tester, 'geometry-retry');

      expect(api.tableUpdateCalls, 2);
      expect(find.byKey(const ValueKey('geometry-dialog')), findsNothing);
      expect(find.byKey(const ValueKey('layout-table-11')), findsOneWidget);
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
    await _openWallEditor(tester, 5);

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
    expect(find.byKey(const ValueKey('layout-wall-5')), findsOneWidget);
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
    await _tap(tester, 'operation-hall-back');
    expect(
      find.byKey(const ValueKey('operation-hall-hidden-7')),
      findsOneWidget,
    );
    await _selectHall(tester, 7);

    await _tap(tester, 'operation-hall-visibility-toggle');
    await _tap(tester, 'operation-hall-visibility-confirm');
    expect(api.visibilityCalls, 2);
    expect(api.hiddenValue, isFalse);
    await _tap(tester, 'operation-hall-back');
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
    // La persona se identifica por nombre de usuario, nunca por id.
    expect(find.text('ana'), findsOneWidget);
    expect(find.text('luis'), findsOneWidget);

    await _tap(tester, 'operation-assignment-select');
    await tester.tap(find.text('marta').last);
    await tester.pumpAndSettle();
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

    await _tap(tester, 'operation-assignment-select');
    await tester.tap(find.text('marta').last);
    await tester.pumpAndSettle();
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
    // Solo se pide el identificador: la posición y el tamaño son automáticos.
    expect(find.byKey(const ValueKey('structure-table-x')), findsNothing);
    expect(find.byKey(const ValueKey('structure-table-width')), findsNothing);
    await _enterKey(tester, 'structure-table-identifier', 'M2');
    await _tap(tester, 'structure-table-submit');

    expect(api.createTableCalls, 1);
    expect(api.lastIdentifier, 'M2');
    // Sin colisiones y cerca del centro del contenido (100, 50.25).
    final created = Rect.fromLTWH(
      api.lastCreatedX!,
      api.lastCreatedY!,
      api.lastCreatedWidth!,
      api.lastCreatedHeight!,
    );
    for (final rect in _occupiedBounds(_layout())) {
      expect(LayoutGeometry.overlaps(created, rect), isFalse);
    }
    expect(
      (created.center - const Offset(100, 50.25)).distance,
      lessThan(120),
    );
    expect(find.byKey(const ValueKey('structure-table-dialog')), findsNothing);
    expect(find.byKey(const ValueKey('layout-table-101')), findsOneWidget);
    expect(api.layoutCalls, greaterThanOrEqualTo(2));
  });

  testWidgets('table creation only asks for a non-empty identifier', (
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
    expect(api.createTableCalls, 0);

    await _tap(tester, 'structure-table-cancel');
    expect(find.byKey(const ValueKey('structure-table-dialog')), findsNothing);
  });

  testWidgets('creates a wall from the floating structure actions', (
    tester,
  ) async {
    final api = _FakeOperationApi(
      hallsResult: [_hall(7, 'Salón principal')],
      layouts: {7: _layout()},
    );
    await _pump(tester, api);
    await _selectHall(tester, 7);

    // Alta de pared desde la barra flotante del lienzo: sin diálogo.
    await _tap(tester, 'operation-create-wall');
    expect(find.byKey(const ValueKey('structure-wall-dialog')), findsNothing);
    expect(api.createWallCalls, 1);
    expect(api.lastCreatedWidth, 200);
    expect(api.lastCreatedHeight, 10);
    final created = Rect.fromLTWH(
      api.lastCreatedX!,
      api.lastCreatedY!,
      api.lastCreatedWidth!,
      api.lastCreatedHeight!,
    );
    for (final rect in _occupiedBounds(_layout())) {
      expect(LayoutGeometry.overlaps(created, rect), isFalse);
    }
    expect(
      (created.center - const Offset(100, 50.25)).distance,
      lessThan(150),
    );
    expect(find.byKey(const ValueKey('layout-wall-201')), findsOneWidget);
  });

  testWidgets('deletes a table only after confirmation', (tester) async {
    final api = _FakeOperationApi(
      hallsResult: [_hall(7, 'Salón principal')],
      layouts: {7: _layout()},
    );
    await _pump(tester, api);
    await _selectHall(tester, 7);

    await tester.tap(
      find.byKey(const ValueKey('layout-table-11')),
      buttons: kSecondaryMouseButton,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Eliminar').last);
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('structure-delete-dialog')),
      findsOneWidget,
    );
    await _tap(tester, 'structure-delete-cancel');
    expect(api.deleteTableCalls, 0);
    expect(find.byKey(const ValueKey('layout-table-11')), findsOneWidget);

    await tester.tap(
      find.byKey(const ValueKey('layout-table-11')),
      buttons: kSecondaryMouseButton,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Eliminar').last);
    await tester.pumpAndSettle();
    await _tap(tester, 'operation-canvas-delete-confirm');
    expect(api.deleteTableCalls, 1);
    expect(find.byKey(const ValueKey('layout-table-11')), findsNothing);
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

    await tester.tap(
      find.byKey(const ValueKey('layout-table-11')),
      buttons: kSecondaryMouseButton,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Eliminar').last);
    await tester.pumpAndSettle();
    await _tap(tester, 'operation-canvas-delete-confirm');

    expect(api.deleteTableCalls, 1);
    expect(
      find.text('La mesa está en uso o pertenece a un grupo.'),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('layout-table-11')), findsOneWidget);
  });

  testWidgets('el lienzo dibuja mesas y paredes y colorea por estado', (
    tester,
  ) async {
    final api = _FakeOperationApi(
      hallsResult: [_hall(7, 'Salón principal')],
      layouts: {7: _canvasLayout()},
    );
    api.openOrders = [
      _canvasOrder(id: 1, tableId: 11, status: OperationOrderStatus.waiting),
      _canvasOrder(id: 2, tableId: 12, status: OperationOrderStatus.eating),
    ];
    await _pumpWide(tester, api);
    await _selectHall(tester, 7);

    expect(find.byKey(const ValueKey('hall-layout-canvas')), findsOneWidget);
    expect(find.byKey(const ValueKey('layout-table-11')), findsOneWidget);
    expect(find.byKey(const ValueKey('layout-table-12')), findsOneWidget);
    expect(find.byKey(const ValueKey('layout-wall-5')), findsOneWidget);
    expect(find.text('M1'), findsWidgets);
    expect(find.text('M2'), findsWidgets);
    expect(_canvasTableColor(tester, 11), const Color(0xFFFFF1B8));
    expect(_canvasTableColor(tester, 12), const Color(0xFFDDF1D9));
  });

  testWidgets('arrastrar una mesa del lienzo persiste con la API', (
    tester,
  ) async {
    final api = _FakeOperationApi(
      hallsResult: [_hall(7, 'Salón principal')],
      layouts: {7: _canvasLayout()},
    );
    await _pumpWide(tester, api);
    await _selectHall(tester, 7);

    await tester.drag(
      find.byKey(const ValueKey('layout-table-11')),
      const Offset(60, 40),
      kind: PointerDeviceKind.mouse,
    );
    await tester.pumpAndSettle();

    expect(api.tableUpdateCalls, 1);
    expect(api.lastHallId, 7);
    expect(api.lastTableId, 11);
    expect(api.lastX, greaterThan(100));
    expect(api.lastY, greaterThan(100));
    expect(api.lastRotation, 0);
    expect(api.lastVersion, 4);
  });

  testWidgets('rechaza persistir una mesa encima de otra', (tester) async {
    final base = _canvasLayout();
    final layout = HallLayout(
      layoutVersion: base.layoutVersion,
      permissionsVersion: base.permissionsVersion,
      hall: base.hall,
      tables: const [
        HallTable(
          id: 11,
          identifier: 'M1',
          x: 100,
          y: 100,
          width: 120,
          height: 80,
          rotation: 0,
        ),
        HallTable(
          id: 12,
          identifier: 'M2',
          x: 300,
          y: 100,
          width: 120,
          height: 80,
          rotation: 0,
        ),
      ],
      walls: const [],
      groups: const [],
    );
    final api = _FakeOperationApi(
      hallsResult: [_hall(7, 'Salón principal')],
      layouts: {7: layout},
    );
    await _pumpWide(tester, api);
    await _selectHall(tester, 7);

    final panel = tester.widget<HallCanvasPanel>(
      find.byType(HallCanvasPanel),
    );
    // M1 movida a 300..420, justo encima de M2.
    await expectLater(
      () => panel.onTableGeometryChanged(
        const HallTable(
          id: 11,
          identifier: 'M1',
          x: 300,
          y: 100,
          width: 120,
          height: 80,
          rotation: 0,
        ),
      ),
      throwsA(isA<Exception>()),
    );
    expect(api.tableUpdateCalls, 0);
  });

  testWidgets('arrastrar una pared del lienzo persiste con la API', (
    tester,
  ) async {
    final api = _FakeOperationApi(
      hallsResult: [_hall(7, 'Salón principal')],
      layouts: {7: _canvasLayout()},
    );
    await _pumpWide(tester, api);
    await _selectHall(tester, 7);

    await tester.drag(
      find.byKey(const ValueKey('layout-wall-5')),
      const Offset(0, -60),
      kind: PointerDeviceKind.mouse,
    );
    await tester.pumpAndSettle();

    expect(api.wallUpdateCalls, 1);
    expect(api.lastWallId, 5);
    expect(api.lastY, 260);
    expect(api.lastRotation, 0);
  });

  testWidgets('redimensionar con el handle de la mesa persiste con la API', (
    tester,
  ) async {
    final api = _FakeOperationApi(
      hallsResult: [_hall(7, 'Salón principal')],
      layouts: {7: _canvasLayout()},
    );
    await _pumpWide(tester, api);
    await _selectHall(tester, 7);

    await tester.tap(find.byKey(const ValueKey('layout-table-12')));
    await tester.pump();
    expect(find.byKey(const ValueKey('layout-resize-12')), findsOneWidget);
    await tester.drag(
      find.byKey(const ValueKey('layout-resize-12')),
      const Offset(40, 20),
    );
    await tester.pumpAndSettle();

    expect(api.tableUpdateCalls, 1);
    expect(api.lastTableId, 12);
    expect(api.lastWidth, 160);
    expect(api.lastHeight, 100);
  });

  testWidgets('la sidebar crea mesas y el toolbar agrupa la selección', (
    tester,
  ) async {
    final api = _FakeOperationApi(
      hallsResult: [_hall(7, 'Salón principal')],
      layouts: {7: _canvasLayout()},
    );
    await _pumpWide(tester, api);
    await _selectHall(tester, 7);

    for (final key in [
      LayoutEditorKeys.addTable,
      LayoutEditorKeys.addWall,
    ]) {
      expect(find.byKey(ValueKey(key)), findsNothing, reason: key);
    }
    for (final key in [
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

    await _tap(tester, 'operation-create-table');
    expect(
      find.byKey(const ValueKey('structure-table-dialog')),
      findsOneWidget,
    );
    await _enterKey(tester, 'structure-table-identifier', 'M3');
    await _tap(tester, 'structure-table-submit');
    expect(api.createTableCalls, 1);
    expect(api.lastIdentifier, 'M3');

    await tester.tap(find.byKey(const ValueKey('layout-table-11')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('layout-table-12')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey(LayoutEditorKeys.group)));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('structure-group-dialog')),
      findsOneWidget,
    );
    await _enterKey(tester, 'structure-group-identifier', 'G2');
    await _tap(tester, 'structure-group-submit');

    expect(api.createGroupCalls, 1);
    expect(api.addGroupTableCalls, 2);
    expect(api.lastIdentifier, 'G2');
  });

  testWidgets('copiar y pegar mesa abre el alta con un identificador nuevo', (
    tester,
  ) async {
    final api = _FakeOperationApi(
      hallsResult: [_hall(7, 'Salón principal')],
      layouts: {7: _canvasLayout()},
    );
    await _pumpWide(tester, api);
    await _selectHall(tester, 7);

    await tester.tap(find.byKey(const ValueKey('layout-table-11')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey(LayoutEditorKeys.copy)));
    await tester.pump();
    expect(
      tester
          .widget<IconButton>(
            find.byKey(const ValueKey(LayoutEditorKeys.paste)),
          )
          .onPressed,
      isNotNull,
    );
    await tester.tap(find.byKey(const ValueKey(LayoutEditorKeys.paste)));
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey('canvas-paste-table-dialog')),
      findsOneWidget,
    );
    expect(
      tester
          .widget<TextField>(
            find.byKey(const ValueKey('canvas-paste-table-identifier')),
          )
          .controller!
          .text,
      isEmpty,
    );
    await _enterKey(tester, 'canvas-paste-table-identifier', 'M9');
    await _tap(tester, 'canvas-paste-table-submit');

    expect(api.createTableCalls, 1);
    expect(api.lastIdentifier, 'M9');
    expect(api.lastCreatedWidth, 120);
    expect(api.lastCreatedHeight, 80);
  });

  testWidgets('borrar la selección del lienzo pide confirmación', (
    tester,
  ) async {
    final api = _FakeOperationApi(
      hallsResult: [_hall(7, 'Salón principal')],
      layouts: {7: _canvasLayout()},
    );
    await _pumpWide(tester, api);
    await _selectHall(tester, 7);

    await tester.tap(find.byKey(const ValueKey('layout-table-11')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey(LayoutEditorKeys.delete)));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('operation-canvas-delete-confirm')),
      findsOneWidget,
    );

    await _tap(tester, 'operation-canvas-delete-confirm');
    expect(api.deleteTableCalls, 1);
    expect(find.byKey(const ValueKey('layout-table-11')), findsNothing);
  });

  testWidgets('un fallo de la API revierte el arrastre y muestra el error', (
    tester,
  ) async {
    final api = _FakeOperationApi(
      hallsResult: [_hall(7, 'Salón principal')],
      layouts: {7: _canvasLayout()},
      tableFailuresRemaining: 1,
    );
    await _pumpWide(tester, api);
    await _selectHall(tester, 7);

    final canvas = find.byKey(const ValueKey('operation-hall-canvas'));
    final before =
        tester.getTopLeft(find.byKey(const ValueKey('layout-table-11'))) -
        tester.getTopLeft(canvas);
    await tester.drag(
      find.byKey(const ValueKey('layout-table-11')),
      const Offset(60, 40),
      kind: PointerDeviceKind.mouse,
    );
    await tester.pumpAndSettle();

    expect(api.tableUpdateCalls, 1);
    expect(
      find.byKey(const ValueKey('operation-canvas-error')),
      findsOneWidget,
    );
    expect(
      find.text('El servicio no está disponible. Inténtalo de nuevo.'),
      findsOneWidget,
    );
    expect(
      tester.getTopLeft(find.byKey(const ValueKey('layout-table-11'))) -
          tester.getTopLeft(canvas),
      before,
    );
  });
}

Future<void> _selectHall(WidgetTester tester, int id) async {
  final finder = find.byKey(ValueKey('operation-hall-$id'));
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

Color? _canvasTableColor(WidgetTester tester, int id) {
  final container = tester.widget<AnimatedContainer>(
    find.descendant(
      of: find.byKey(ValueKey('layout-table-$id')),
      matching: find.byType(AnimatedContainer),
    ),
  );
  return (container.decoration as BoxDecoration).color;
}
