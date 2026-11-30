import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:restaurante_admin/features/auth/login_page.dart';
import 'package:restaurante_admin/features/dashboard/admin_dashboard.dart';
import 'package:restaurante_admin/features/dashboard/reports/reports_page.dart';
import 'package:restaurante_admin/services/operation_api/operation_api.dart';
import 'package:restaurante_admin/services/reports_api/reports_api.dart';

const _utcDay = '2026-11-26';

HallSummary _hall(int id, String name, {bool hidden = false}) =>
    HallSummary(id: id, name: name, hidden: hidden);

ReportSummary _summary({
  int hallId = 1,
  String date = _utcDay,
  int orders = 2,
  int total = 18000,
  int tip = 0,
  int paymentCount = 4,
  int? paymentTotal,
  Map<String, int>? byMethod,
  List<ReportTopProduct>? topProducts,
}) => ReportSummary(
  hallId: hallId,
  date: date,
  orders: orders,
  total: total,
  tip: tip,
  payments: ReportPayments(
    count: paymentCount,
    total: paymentTotal ?? total,
    byMethod: byMethod ?? const {'card': 6000, 'cash': 12000},
  ),
  topProducts: topProducts ?? const [],
);

ReportSale _sale({
  required int orderId,
  int hallId = 1,
  int? tableId,
  bool external = false,
  String? customerName,
  int total = 8000,
  int tip = 0,
  int? totalPaid,
  List<ReportSalePayment>? payments,
}) => ReportSale(
  orderId: orderId,
  hallId: hallId,
  tableId: tableId,
  external: external,
  customerName: customerName,
  closedAt: DateTime.utc(2026, 11, 26, 12),
  total: total,
  tip: tip,
  totalPaid: totalPaid ?? total,
  payments:
      payments ??
      [ReportSalePayment(method: 'cash', amount: totalPaid ?? total)],
);

Future<void> _pumpPage(
  WidgetTester tester, {
  required List<HallSummary> halls,
  required LoadReportSummary loadSummary,
  required LoadReportSales loadSales,
  LoadReportHalls? loadHalls,
  PickReportDate? pickDate,
  List<String>? hallsCalls,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: ReportsPage(
          spanish: true,
          token: 'admin-token',
          today: DateTime.utc(2026, 11, 26),
          loadHalls: (token) {
            hallsCalls?.add(token);
            return (loadHalls ?? (_) async => halls)(token);
          },
          loadSummary: loadSummary,
          loadSales: loadSales,
          pickDate: pickDate ?? (_, _) async => null,
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Finder _inside(String key, Finder matching) =>
    find.descendant(of: find.byKey(ValueKey(key)), matching: matching);

void main() {
  testWidgets('renders summary and closed sales for the injected UTC day', (
    tester,
  ) async {
    final hallsCalls = <String>[];
    final summaryCalls = <({String token, int hallId, String date})>[];
    final salesCalls = <({String token, int hallId, int limit})>[];
    final summary = _summary(
      topProducts: const [
        ReportTopProduct(productId: 5, name: 'Café', quantity: 4, total: 14000),
        ReportTopProduct(productId: 6, name: 'Pan', quantity: 4, total: 4000),
      ],
    );
    final sales = HallSales(
      hallId: 1,
      sales: [
        _sale(
          orderId: 7,
          tableId: 3,
          total: 8000,
          payments: const [
            ReportSalePayment(method: 'cash', amount: 5000),
            ReportSalePayment(method: 'card', amount: 3000),
          ],
        ),
        _sale(
          orderId: 8,
          external: true,
          customerName: 'Ana',
          total: 5000,
          payments: const [ReportSalePayment(method: 'card', amount: 5000)],
        ),
        _sale(orderId: 9, total: 3000),
      ],
    );

    await _pumpPage(
      tester,
      halls: [_hall(1, 'Principal', hidden: true), _hall(2, 'Terraza')],
      hallsCalls: hallsCalls,
      loadSummary: ({required token, required hallId, required date}) async {
        summaryCalls.add((token: token, hallId: hallId, date: date));
        return summary;
      },
      loadSales: ({required token, required hallId, int limit = 50}) async {
        salesCalls.add((token: token, hallId: hallId, limit: limit));
        return sales;
      },
    );

    expect(hallsCalls, ['admin-token']);
    expect(summaryCalls, [(token: 'admin-token', hallId: 1, date: _utcDay)]);
    expect(salesCalls, [(token: 'admin-token', hallId: 1, limit: 50)]);
    expect(find.text('Principal (oculto)'), findsOneWidget);
    expect(find.text(_utcDay), findsOneWidget);

    expect(_inside('reports-summary-orders', find.text('2')), findsOneWidget);
    expect(
      _inside('reports-summary-total', find.text(r'$18 000')),
      findsOneWidget,
    );
    expect(
      _inside('reports-summary-payments', find.text(r'4 · $18 000')),
      findsOneWidget,
    );
    expect(
      _inside('reports-summary-average', find.text(r'$9 000')),
      findsOneWidget,
    );
    expect(
      _inside('reports-summary-methods', find.text('card')),
      findsOneWidget,
    );
    expect(
      _inside('reports-summary-methods', find.text(r'$6 000')),
      findsOneWidget,
    );
    expect(
      _inside('reports-summary-methods', find.text('cash')),
      findsOneWidget,
    );
    expect(
      _inside('reports-summary-methods', find.text(r'$12 000')),
      findsOneWidget,
    );
    expect(
      _inside('reports-summary-top-products', find.text('Café')),
      findsOneWidget,
    );
    expect(
      _inside('reports-summary-top-products', find.text(r'$14 000')),
      findsOneWidget,
    );
    expect(
      _inside('reports-summary-top-products', find.text('Pan')),
      findsOneWidget,
    );

    expect(
      _inside('reports-sale-7', find.textContaining('Mesa 3')),
      findsOneWidget,
    );
    expect(
      _inside('reports-sale-7', find.text(r'Total: $8 000')),
      findsOneWidget,
    );
    expect(
      _inside('reports-sale-7', find.text(r'Cobrado: $8 000')),
      findsOneWidget,
    );
    expect(
      _inside('reports-sale-8', find.textContaining('Externo · Ana')),
      findsOneWidget,
    );
    expect(
      _inside('reports-sale-9', find.textContaining('Pedido #9')),
      findsOneWidget,
    );
    expect(find.text(r'cash $5 000'), findsOneWidget);
    expect(find.text(r'card $3 000'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('shows day and per-sale tips separately from sold totals', (
    tester,
  ) async {
    await _pumpPage(
      tester,
      halls: [_hall(1, 'Principal')],
      loadSummary: ({required token, required hallId, required date}) async =>
          _summary(hallId: hallId, date: date, total: 18000, tip: 1500),
      loadSales: ({required token, required hallId, int limit = 50}) async =>
          HallSales(
            hallId: hallId,
            sales: [
              _sale(orderId: 7, tableId: 3, total: 8000, tip: 500),
              _sale(orderId: 8, total: 5000),
            ],
          ),
    );

    expect(
      _inside('reports-summary-total', find.text(r'$18 000')),
      findsOneWidget,
    );
    expect(
      _inside('reports-summary-tip', find.text(r'$1 500')),
      findsOneWidget,
    );
    expect(
      _inside('reports-sale-7', find.text(r'Propina: $500')),
      findsOneWidget,
    );
    expect(
      _inside('reports-sale-8', find.textContaining('Propina')),
      findsNothing,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('changing the hall reloads summary and sales', (tester) async {
    final summaryCalls = <({String token, int hallId, String date})>[];
    final salesCalls = <({String token, int hallId, int limit})>[];

    await _pumpPage(
      tester,
      halls: [_hall(1, 'Principal'), _hall(2, 'Terraza')],
      loadSummary: ({required token, required hallId, required date}) async {
        summaryCalls.add((token: token, hallId: hallId, date: date));
        return _summary(hallId: hallId, date: date, total: hallId * 10000);
      },
      loadSales: ({required token, required hallId, int limit = 50}) async {
        salesCalls.add((token: token, hallId: hallId, limit: limit));
        return HallSales(hallId: hallId, sales: const []);
      },
    );

    expect(find.text(r'$10 000'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('reports-hall-selector')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Terraza').last);
    await tester.pumpAndSettle();

    expect(summaryCalls, [
      (token: 'admin-token', hallId: 1, date: _utcDay),
      (token: 'admin-token', hallId: 2, date: _utcDay),
    ]);
    expect(salesCalls, [
      (token: 'admin-token', hallId: 1, limit: 50),
      (token: 'admin-token', hallId: 2, limit: 50),
    ]);
    expect(
      _inside('reports-summary-total', find.text(r'$20 000')),
      findsOneWidget,
    );
    expect(
      _inside('reports-summary-total', find.text(r'$10 000')),
      findsNothing,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('changing the date reloads both resources', (tester) async {
    final summaryCalls = <({String token, int hallId, String date})>[];
    final salesCalls = <({String token, int hallId, int limit})>[];

    await _pumpPage(
      tester,
      halls: [_hall(1, 'Principal')],
      pickDate: (_, _) async => DateTime.utc(2026, 11, 20),
      loadSummary: ({required token, required hallId, required date}) async {
        summaryCalls.add((token: token, hallId: hallId, date: date));
        return _summary(hallId: hallId, date: date);
      },
      loadSales: ({required token, required hallId, int limit = 50}) async {
        salesCalls.add((token: token, hallId: hallId, limit: limit));
        return HallSales(hallId: hallId, sales: const []);
      },
    );

    await tester.tap(find.byKey(const ValueKey('reports-date-button')));
    await tester.pumpAndSettle();

    expect(summaryCalls, [
      (token: 'admin-token', hallId: 1, date: _utcDay),
      (token: 'admin-token', hallId: 1, date: '2026-11-20'),
    ]);
    expect(salesCalls, hasLength(2));
    expect(find.text('2026-11-20'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('empty summary and sales render zeros and empty states', (
    tester,
  ) async {
    await _pumpPage(
      tester,
      halls: [_hall(1, 'Principal')],
      loadSummary: ({required token, required hallId, required date}) async =>
          _summary(
            hallId: hallId,
            date: date,
            orders: 0,
            total: 0,
            paymentCount: 0,
            byMethod: const {},
            topProducts: const [],
          ),
      loadSales: ({required token, required hallId, int limit = 50}) async =>
          HallSales(hallId: hallId, sales: const []),
    );

    expect(_inside('reports-summary-orders', find.text('0')), findsOneWidget);
    expect(_inside('reports-summary-total', find.text(r'$0')), findsOneWidget);
    expect(_inside('reports-summary-tip', find.text(r'$0')), findsOneWidget);
    expect(
      _inside('reports-summary-payments', find.text(r'0 · $0')),
      findsOneWidget,
    );
    expect(
      _inside('reports-summary-average', find.text(r'$0')),
      findsOneWidget,
    );
    expect(
      _inside('reports-summary-methods', find.text('Sin pagos registrados.')),
      findsOneWidget,
    );
    expect(
      _inside(
        'reports-summary-top-products',
        find.text('Sin productos vendidos.'),
      ),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('reports-sales-empty')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('summary error is visible and retry loads the data', (
    tester,
  ) async {
    var attempts = 0;

    await _pumpPage(
      tester,
      halls: [_hall(1, 'Principal')],
      loadSummary: ({required token, required hallId, required date}) async {
        attempts++;
        if (attempts == 1) {
          throw const ReportsApiException('HTTP_503', statusCode: 503);
        }
        return _summary(hallId: hallId, date: date);
      },
      loadSales: ({required token, required hallId, int limit = 50}) async =>
          HallSales(hallId: hallId, sales: const []),
    );

    expect(find.byKey(const ValueKey('reports-error')), findsOneWidget);
    expect(find.byKey(const ValueKey('reports-summary')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('reports-retry')));
    await tester.pumpAndSettle();

    expect(attempts, 2);
    expect(find.byKey(const ValueKey('reports-error')), findsNothing);
    expect(find.byKey(const ValueKey('reports-summary')), findsOneWidget);
    expect(find.text(r'$18 000'), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('halls error is distinct and retry reloads the halls', (
    tester,
  ) async {
    var hallAttempts = 0;
    final hallsCalls = <String>[];

    await _pumpPage(
      tester,
      halls: [_hall(1, 'Principal')],
      hallsCalls: hallsCalls,
      loadHalls: (_) async {
        hallAttempts++;
        if (hallAttempts == 1) {
          throw const OperationApiException('HTTP_503', statusCode: 503);
        }
        return [_hall(1, 'Principal')];
      },
      loadSummary: ({required token, required hallId, required date}) async =>
          _summary(hallId: hallId, date: date),
      loadSales: ({required token, required hallId, int limit = 50}) async =>
          HallSales(hallId: hallId, sales: const []),
    );

    expect(find.text('No se pudieron cargar los salones.'), findsOneWidget);
    expect(find.byKey(const ValueKey('reports-hall-selector')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('reports-retry')));
    await tester.pumpAndSettle();

    expect(hallsCalls, ['admin-token', 'admin-token']);
    expect(find.byKey(const ValueKey('reports-error')), findsNothing);
    expect(find.byKey(const ValueKey('reports-hall-selector')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a stale response from another hall is discarded', (
    tester,
  ) async {
    final firstHall = Completer<ReportSummary>();
    final secondHall = Completer<ReportSummary>();

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ReportsPage(
            spanish: true,
            token: 'admin-token',
            today: DateTime.utc(2026, 11, 26),
            loadHalls: (_) async => [
              _hall(1, 'Principal'),
              _hall(2, 'Terraza'),
            ],
            loadSummary: ({required token, required hallId, required date}) =>
                hallId == 1 ? firstHall.future : secondHall.future,
            loadSales:
                ({required token, required hallId, int limit = 50}) async =>
                    HallSales(hallId: hallId, sales: const []),
            pickDate: (_, _) async => null,
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();

    await tester.tap(find.byKey(const ValueKey('reports-hall-selector')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('Terraza').last);
    await tester.pump();

    secondHall.complete(_summary(hallId: 2, total: 20000));
    await tester.pumpAndSettle();
    expect(
      _inside('reports-summary-total', find.text(r'$20 000')),
      findsOneWidget,
    );

    firstHall.complete(_summary(hallId: 1, total: 10000));
    await tester.pump();
    await tester.pumpAndSettle();

    expect(
      _inside('reports-summary-total', find.text(r'$20 000')),
      findsOneWidget,
    );
    expect(
      _inside('reports-summary-total', find.text(r'$10 000')),
      findsNothing,
    );
    expect(tester.takeException(), isNull);
  });

  for (final size in const [Size(360, 800), Size(800, 600)]) {
    testWidgets('renders without overflow at ${size.width.toInt()}x'
        '${size.height.toInt()}', (tester) async {
      await tester.binding.setSurfaceSize(size);
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await _pumpPage(
        tester,
        halls: [_hall(1, 'Principal')],
        loadSummary: ({required token, required hallId, required date}) async =>
            _summary(
              hallId: hallId,
              date: date,
              topProducts: const [
                ReportTopProduct(
                  productId: 5,
                  name: 'Café con leche',
                  quantity: 4,
                  total: 14000,
                ),
                ReportTopProduct(
                  productId: 6,
                  name: 'Pan',
                  quantity: 4,
                  total: 4000,
                ),
              ],
            ),
        loadSales: ({required token, required hallId, int limit = 50}) async =>
            HallSales(
              hallId: hallId,
              sales: [
                _sale(orderId: 21, tableId: 3, total: 8000),
                _sale(
                  orderId: 22,
                  external: true,
                  customerName: 'Ana',
                  total: 5000,
                ),
                _sale(orderId: 23, total: 3000),
              ],
            ),
      );

      expect(tester.takeException(), isNull);
      expect(find.byKey(const ValueKey('reports-summary')), findsOneWidget);
      expect(find.byKey(const ValueKey('reports-sales')), findsOneWidget);
      expect(find.byKey(const ValueKey('reports-sale-21')), findsOneWidget);
      expect(find.byKey(const ValueKey('reports-sale-22')), findsOneWidget);
      expect(find.byKey(const ValueKey('reports-sale-23')), findsOneWidget);
    });
  }

  testWidgets('dashboard shows tips as a separate metric', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1200, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        home: AdminDashboard(
          strings: AppStrings.fromLocale(const Locale('en')),
          onLogout: () {},
          loadActivities: (_) async => const [],
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Tips today'), findsOneWidget);
    expect(find.text('Separate from sales'), findsOneWidget);
    expect(find.text('Sales today'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 11));
    await tester.pumpAndSettle();
  });

  testWidgets('admin navigation opens the reports section', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1200, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        home: AdminDashboard(
          strings: AppStrings.fromLocale(const Locale('en')),
          onLogout: () {},
          loadActivities: (_) async => const [],
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Reports'), findsOneWidget);
    await tester.tap(find.text('Reports'));
    await tester.pump();

    expect(find.byType(ReportsPage), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 11));
    await tester.pumpAndSettle();
  });
}
