import 'package:flutter/material.dart';
import 'package:device_auth/device_auth.dart';
import 'package:http/testing.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:restaurante_operational/features/operation_reads/operation_halls_view.dart';
import 'package:restaurante_operational/services/operation_api/operation_api.dart';
import 'package:restaurante_operational/services/realtime_api/realtime_api.dart';

class _Storage implements SessionStorage {
  @override
  Future<String?> read() async => null;
  @override
  Future<void> write(String value) async {}
  @override
  Future<void> delete() async {}
}

class _OfflineIdentity extends IdentityClient {
  _OfflineIdentity()
    : super(
        origin: Uri.parse('https://example.test'),
        clientName: 'operational',
        expectedRole: 'waiter',
        storage: _Storage(),
        httpClient: MockClient(
          (_) async => throw StateError('No HTTP in widget tests'),
        ),
      );
  @override
  Future<Map<String, String>> authenticationHeaders({
    required String token,
    required String method,
    required Uri uri,
  }) async => {};
}

class _FakeOperationApi extends OperationApi {
  _FakeOperationApi({
    this.hallsResult = const [],
    this.layouts = const {},
    this.hallsFailuresRemaining = 0,
    this.layoutFailuresRemaining = 0,
    this.tableFailuresRemaining = 0,
    this.wallFailuresRemaining = 0,
    this.tableError = const OperationApiException('HTTP_503', statusCode: 503),
    this.wallError = const OperationApiException('HTTP_503', statusCode: 503),
  }) : super(token: 'test-token');

  final List<HallSummary> hallsResult;
  final Map<int, HallLayout> layouts;
  int hallsFailuresRemaining;
  int layoutFailuresRemaining;
  int tableFailuresRemaining;
  int wallFailuresRemaining;
  OperationApiException tableError;
  OperationApiException wallError;
  int hallsCalls = 0;
  int layoutCalls = 0;
  int tableUpdateCalls = 0;
  int wallUpdateCalls = 0;
  int? lastHallId;
  int? lastTableId;
  int? lastWallId;
  double? lastX;
  double? lastY;
  double? lastWidth;
  double? lastHeight;
  double? lastRotation;
  int? lastVersion;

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
  );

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
}

HallSummary _hall(int id, String name, {bool hidden = false}) =>
    HallSummary(id: id, name: name, hidden: hidden);

HallLayout _layout() => HallLayout(
  layoutVersion: 4,
  permissionsVersion: 1,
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
        body: OperationHallsView(
          token: 'test-token',
          spanish: true,
          api: api,
          realtime: RealtimeClient(
            identity: _OfflineIdentity(),
            connector: (_, _, _) async => throw StateError('Offline fixture'),
          ),
        ),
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
    expect(find.textContaining('M1'), findsOneWidget);
    expect(find.textContaining('#11'), findsOneWidget);
    expect(find.text('Paredes (1)'), findsOneWidget);
    expect(find.textContaining('200×10'), findsOneWidget);
    expect(find.text('Grupos (1)'), findsOneWidget);
    expect(find.textContaining('G1'), findsOneWidget);
    expect(find.textContaining('mesas 11, 12'), findsOneWidget);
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
      layoutFailuresRemaining: 2,
    );
    await _pump(tester, api);

    await tester.tap(find.byKey(const ValueKey('operation-hall-7')));
    await tester.pumpAndSettle();

    expect(
      find.text('No se pudo sincronizar el salón. Reintenta.'),
      findsWidgets,
    );
    expect(find.byKey(const ValueKey('operation-layout')), findsNothing);

    await tester.tap(find.byKey(const ValueKey('operation-layout-retry')));
    await tester.pumpAndSettle();

    expect(api.layoutCalls, 3);
    expect(find.byKey(const ValueKey('operation-layout')), findsOneWidget);
    expect(find.textContaining('M1'), findsOneWidget);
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

  testWidgets('403 HALL_FORBIDDEN clears protected layout and the editor', (
    tester,
  ) async {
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
    expect(find.byKey(const ValueKey('geometry-dialog')), findsNothing);
    expect(find.byKey(const ValueKey('operation-layout')), findsNothing);
    expect(api.hallsCalls, 2);
    expect(
      find.text('El salón ya no está disponible. Se ha cerrado la selección.'),
      findsOneWidget,
    );
  });

  testWidgets('distinguishes 404 for a missing table from 403', (tester) async {
    final api = _FakeOperationApi(
      hallsResult: [_hall(7, 'Salón principal')],
      layouts: {7: _layout()},
      tableFailuresRemaining: 1,
      tableError: const OperationApiException(
        'TABLE_NOT_FOUND',
        statusCode: 404,
      ),
    );
    await _pump(tester, api);
    await _selectHall(tester, 7);
    await _openEditor(tester, 'operation-table-edit-11');

    await _enter(tester, 'x', '15');
    await _tapKey(tester, 'geometry-submit');

    expect(find.text('La mesa ya no existe en este salón.'), findsOneWidget);
    expect(
      find.text('No tienes permiso para editar este salón.'),
      findsNothing,
    );
  });

  testWidgets('distinguishes 401 from 403 when the session is invalid', (
    tester,
  ) async {
    final api = _FakeOperationApi(
      hallsResult: [_hall(7, 'Salón principal')],
      layouts: {7: _layout()},
      tableFailuresRemaining: 1,
      tableError: const OperationApiException(
        'INVALID_SESSION',
        statusCode: 401,
      ),
    );
    await _pump(tester, api);
    await _selectHall(tester, 7);
    await _openEditor(tester, 'operation-table-edit-11');

    await _enter(tester, 'x', '15');
    await _tapKey(tester, 'geometry-submit');

    expect(
      find.text('La sesión no es válida. Vuelve a iniciar sesión.'),
      findsOneWidget,
    );
    expect(
      find.text('No tienes permiso para editar este salón.'),
      findsNothing,
    );
  });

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

String _fieldText(WidgetTester tester, String field) => tester
    .widget<TextField>(find.byKey(ValueKey('geometry-$field')))
    .controller!
    .text;
