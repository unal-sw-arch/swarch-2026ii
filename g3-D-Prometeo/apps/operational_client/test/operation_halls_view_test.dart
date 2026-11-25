import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:restaurante_operational/features/operation_reads/operation_halls_view.dart';
import 'package:restaurante_operational/services/operation_api/operation_api.dart';

class _FakeOperationApi extends OperationApi {
  _FakeOperationApi({
    this.hallsResult = const [],
    this.layouts = const {},
    this.hallsFailuresRemaining = 0,
    this.layoutFailuresRemaining = 0,
  }) : super(token: 'test-token');

  final List<HallSummary> hallsResult;
  final Map<int, HallLayout> layouts;
  int hallsFailuresRemaining;
  int layoutFailuresRemaining;
  int hallsCalls = 0;
  int layoutCalls = 0;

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
}

HallSummary _hall(int id, String name, {bool hidden = false}) =>
    HallSummary(id: id, name: name, hidden: hidden);

HallLayout _layout() => HallLayout(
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
      layoutFailuresRemaining: 1,
    );
    await _pump(tester, api);

    await tester.tap(find.byKey(const ValueKey('operation-hall-7')));
    await tester.pumpAndSettle();

    expect(find.text('No se pudo cargar el layout.'), findsOneWidget);
    expect(find.byKey(const ValueKey('operation-layout')), findsNothing);

    await tester.tap(find.byKey(const ValueKey('operation-layout-retry')));
    await tester.pumpAndSettle();

    expect(api.layoutCalls, 2);
    expect(find.byKey(const ValueKey('operation-layout')), findsOneWidget);
    expect(find.textContaining('M1'), findsOneWidget);
  });
}
