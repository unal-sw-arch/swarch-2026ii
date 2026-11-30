import 'dart:convert';

import 'package:device_auth/device_auth.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:restaurante_admin/services/admin_api.dart';
import 'package:restaurante_admin/services/admin_identity.dart';
import 'package:restaurante_admin/services/admin_session_store.dart';
import 'package:restaurante_admin/services/reports_api/reports_api.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late List<http.Request> requests;
  late IdentityClient identity;
  late String token;
  late int status;
  late Object? responseBody;

  Map<String, dynamic> summaryJson() => {
    'hallId': 1,
    'date': '2026-11-26',
    'orders': 2,
    'total': 18000,
    'tip': 1200,
    'payments': {
      'count': 4,
      'total': 18000,
      'byMethod': {'card': 6000, 'cash': 12000},
    },
    'topProducts': [
      {'productId': 5, 'name': 'Café', 'quantity': 4, 'total': 14000},
      {'productId': 6, 'name': 'Pan', 'quantity': 4, 'total': 4000},
    ],
  };

  Map<String, dynamic> overviewJson() => {
    'period': 'day',
    'range': 7,
    'salesToday': 42000,
    'tipToday': 800,
    'ordersToday': 6,
    'averageTicket': 7000,
    'points': [
      {'label': 'Lun', 'value': 12000},
      {'label': 'Mar', 'value': 30000},
    ],
    'topProduct': {'name': 'Café', 'value': 14000, 'quantity': 4},
    'categories': [
      {'name': 'Bebidas', 'value': 14000},
    ],
  };

  Map<String, dynamic> orderJson({
    int id = 7,
    int hallId = 1,
    String status = 'closed',
    bool external = false,
    Object? tableId = 3,
    Object? customerName,
    int total = 8000,
    String closedAt = '2026-11-26T12:00:00Z',
  }) => {
    'id': id,
    'hallId': hallId,
    'tableId': tableId,
    'external': external,
    'customerName': customerName,
    'status': status,
    'openedBy': 9,
    'openedAt': '2026-11-26T11:00:00Z',
    'closedAt': closedAt,
    'items': <Object>[],
    'total': total,
    'totalPaid': total,
    'remaining': 0,
    'payments': <Object>[],
  };

  Map<String, dynamic> saleJson({
    int orderId = 7,
    int hallId = 1,
    String status = 'closed',
    bool external = false,
    Object? tableId = 3,
    Object? customerName,
    int total = 8000,
    Object? tip = 0,
    int totalPaid = 8000,
    String closedAt = '2026-11-26T12:00:00Z',
    List<Map<String, Object?>>? payments,
  }) => {
    'order': orderJson(
      id: orderId,
      hallId: hallId,
      status: status,
      external: external,
      tableId: tableId,
      customerName: customerName,
      total: total,
      closedAt: closedAt,
    ),
    'total': total,
    'tip': tip,
    'totalPaid': totalPaid,
    'payments':
        payments ??
        [
          {'method': 'cash', 'amount': 5000},
          {'method': 'card', 'amount': 3000},
        ],
  };

  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({});
    requests = [];
    status = 200;
    responseBody = summaryJson();
    identity = IdentityClient(
      origin: Uri.parse('https://localhost:8443'),
      clientName: 'admin',
      expectedRole: 'admin',
      storage: adminSessionStorage,
      httpClient: MockClient((request) async {
        requests.add(request);
        if (request.url.path == '/api/v1/auth/login') {
          return http.Response(
            jsonEncode({
              'token': 'reports-token',
              'token_type': 'DPoP',
              'expiresAt': DateTime.now()
                  .toUtc()
                  .add(const Duration(hours: 12))
                  .toIso8601String(),
              'user': {
                'id': 1,
                'fullName': 'Administrator',
                'username': 'administrator',
                'role': 'admin',
              },
            }),
            200,
          );
        }
        return http.Response(
          responseBody is String
              ? responseBody as String
              : jsonEncode(responseBody),
          status,
        );
      }),
    );
    token = (await loginAdmin(
      username: 'administrator',
      password: 'password',
      identity: identity,
    )).token;
  });

  Map<String, dynamic> dpopClaims(http.Request request) {
    final proof = request.headers['DPoP']!;
    return jsonDecode(
          utf8.decode(
            base64Url.decode(base64Url.normalize(proof.split('.')[1])),
          ),
        )
        as Map<String, dynamic>;
  }

  test(
    'summary sends the exact route and query and parses every field',
    () async {
      responseBody = summaryJson();

      final summary = await ReportsApi(
        token: token,
        identity: identity,
      ).summary(hallId: 1, date: '2026-11-26');

      expect(summary.hallId, 1);
      expect(summary.date, '2026-11-26');
      expect(summary.orders, 2);
      expect(summary.total, 18000);
      expect(summary.tip, 1200);
      expect(summary.payments.count, 4);
      expect(summary.payments.total, 18000);
      expect(summary.payments.byMethod, {'card': 6000, 'cash': 12000});
      expect(summary.topProducts.map((product) => product.productId), [5, 6]);
      expect(summary.topProducts.first.name, 'Café');
      expect(summary.topProducts.first.quantity, 4);
      expect(summary.topProducts.first.total, 14000);

      final request = requests.last;
      expect(request.method, 'GET');
      expect(request.url.path, '/api/v1/reports/summary');
      expect(request.url.queryParameters, {
        'hallId': '1',
        'date': '2026-11-26',
      });
      expect(
        request.url.toString(),
        'https://localhost:8443/api/v1/reports/summary'
        '?hallId=1&date=2026-11-26',
      );
      expect(request.headers['Authorization'], 'DPoP $token');
      expect(request.headers['Authorization'], isNot(contains('Bearer')));
      expect(request.headers['X-Prometeo-Client'], 'admin');
      final claims = dpopClaims(request);
      expect(claims['htm'], 'GET');
      expect(claims['htu'], 'https://localhost:8443/api/v1/reports/summary');
      expect(claims['ath'], isNotEmpty);
    },
  );

  test('summary accepts an empty aggregate', () async {
    responseBody = {
      'hallId': 1,
      'date': '2026-11-26',
      'orders': 0,
      'total': 0,
      'payments': {'count': 0, 'total': 0, 'byMethod': <String, int>{}},
      'topProducts': <Object>[],
    };

    final summary = await ReportsApi(
      token: token,
      identity: identity,
    ).summary(hallId: 1, date: '2026-11-26');

    expect(summary.orders, 0);
    expect(summary.total, 0);
    expect(summary.payments.count, 0);
    expect(summary.payments.total, 0);
    expect(summary.payments.byMethod, isEmpty);
    expect(summary.topProducts, isEmpty);
  });

  test('missing tip fields default to zero for old snapshots', () async {
    final api = ReportsApi(token: token, identity: identity);

    responseBody = {
      'hallId': 1,
      'date': '2026-11-26',
      'orders': 1,
      'total': 8000,
      'payments': {
        'count': 1,
        'total': 8000,
        'byMethod': {'cash': 8000},
      },
      'topProducts': <Object>[],
    };
    expect(
      (await api.summary(hallId: 1, date: '2026-11-26')).tip,
      0,
    );

    responseBody = {
      'period': 'day',
      'range': 7,
      'salesToday': 8000,
      'ordersToday': 1,
      'averageTicket': 8000,
      'points': <Object>[],
      'topProduct': null,
      'categories': <Object>[],
    };
    expect((await api.overview()).tipToday, 0);

    responseBody = {
      'hallId': 1,
      'sales': [
        {
          'order': orderJson(),
          'total': 8000,
          'totalPaid': 8000,
          'payments': [
            {'method': 'cash', 'amount': 5000},
            {'method': 'card', 'amount': 3000},
          ],
        },
      ],
    };
    expect((await api.sales(hallId: 1)).sales.single.tip, 0);
  });

  test(
    'overview sends the exact route, query and DPoP and parses every field',
    () async {
      responseBody = overviewJson();

      final overview = await ReportsApi(
        token: token,
        identity: identity,
      ).overview();

      expect(overview.period, 'day');
      expect(overview.range, 7);
      expect(overview.salesToday, 42000);
      expect(overview.tipToday, 800);
      expect(overview.ordersToday, 6);
      expect(overview.averageTicket, 7000);
      expect(overview.points.map((point) => point.label), ['Lun', 'Mar']);
      expect(overview.points.map((point) => point.value), [12000, 30000]);
      expect(overview.topProduct?.name, 'Café');
      expect(overview.topProduct?.value, 14000);
      expect(overview.topProduct?.quantity, 4);
      expect(overview.categories.single.name, 'Bebidas');
      expect(overview.categories.single.value, 14000);

      final request = requests.last;
      expect(request.method, 'GET');
      expect(request.url.path, '/api/v1/reports/overview');
      expect(request.url.queryParameters, {'period': 'day', 'range': '7'});
      expect(
        request.url.toString(),
        'https://localhost:8443/api/v1/reports/overview?period=day&range=7',
      );
      expect(request.headers['Authorization'], 'DPoP $token');
      expect(request.headers['Authorization'], isNot(contains('Bearer')));
      expect(request.headers['X-Prometeo-Client'], 'admin');
      final claims = dpopClaims(request);
      expect(claims['htm'], 'GET');
      expect(claims['htu'], 'https://localhost:8443/api/v1/reports/overview');
      expect(claims['ath'], isNotEmpty);
    },
  );

  test('overview accepts a null top product and empty categories', () async {
    responseBody = {
      ...overviewJson(),
      'period': 'hour',
      'range': 24,
      'points': <Object>[],
      'topProduct': null,
      'categories': <Object>[],
    };

    final overview = await ReportsApi(
      token: token,
      identity: identity,
    ).overview(period: 'hour', range: 24);

    expect(overview.period, 'hour');
    expect(overview.range, 24);
    expect(overview.points, isEmpty);
    expect(overview.topProduct, isNull);
    expect(overview.categories, isEmpty);
    expect(requests.last.url.queryParameters, {
      'period': 'hour',
      'range': '24',
    });
  });

  test('overview validates period and range before sending', () async {
    final api = ReportsApi(token: token, identity: identity);
    final sent = requests.length;

    for (final period in ['', 'week', 'DAY']) {
      await expectLater(api.overview(period: period), throwsArgumentError);
    }
    for (final range in [0, 1, -1, 31]) {
      await expectLater(
        api.overview(period: 'minute', range: range),
        throwsArgumentError,
      );
    }
    for (final range in [1, 32, 40]) {
      await expectLater(
        api.overview(period: 'day', range: range),
        throwsArgumentError,
      );
    }
    for (final range in [1, 25]) {
      await expectLater(
        api.overview(period: 'month', range: range),
        throwsArgumentError,
      );
    }
    for (final range in [1, 11]) {
      await expectLater(
        api.overview(period: 'year', range: range),
        throwsArgumentError,
      );
    }
    expect(requests.length, sent);
  });

  test(
    'overview rejects malformed 200 payloads and keeps server errors',
    () async {
      final valid = overviewJson();
      final cases = <Object?>[
        'not json',
        <Object>[],
        <String, Object?>{},
        {...valid, 'period': 'week'},
        {...valid, 'period': 'month'},
        {...valid, 'range': 8},
        {...valid, 'range': -1},
        {...valid, 'salesToday': -1},
        {...valid, 'tipToday': -1},
        {...valid, 'tipToday': '800'},
        {...valid, 'ordersToday': 1.5},
        {...valid, 'averageTicket': -1},
        {
          ...valid,
          'points': [
            {'label': '', 'value': 1},
          ],
        },
        {
          ...valid,
          'points': [
            {'label': 'Lun', 'value': -1},
          ],
        },
        {
          ...valid,
          'topProduct': {'name': '', 'value': 1, 'quantity': 1},
        },
        {
          ...valid,
          'topProduct': {'name': 'Café', 'value': -1, 'quantity': 1},
        },
        {
          ...valid,
          'categories': [
            {'name': '', 'value': 1},
          ],
        },
      ];
      for (final payload in cases) {
        responseBody = payload;
        await expectLater(
          ReportsApi(token: token, identity: identity).overview(),
          throwsA(
            isA<ReportsApiException>().having(
              (error) => error.code,
              'code',
              'INVALID_RESPONSE',
            ),
          ),
        );
      }

      status = 400;
      responseBody = {'error': 'INVALID_QUERY'};
      await expectLater(
        ReportsApi(token: token, identity: identity).overview(),
        throwsA(
          isA<ReportsApiException>()
              .having((error) => error.code, 'code', 'INVALID_QUERY')
              .having((error) => error.statusCode, 'status', 400),
        ),
      );
    },
  );

  test(
    'sales sends the exact limit and parses table and external sales in UTC',
    () async {
      responseBody = {
        'hallId': 1,
        'sales': [
          saleJson(tip: 500),
          saleJson(
            orderId: 8,
            external: true,
            tableId: null,
            customerName: 'Ana',
            total: 12000,
            totalPaid: 12000,
            closedAt: '2026-11-26T14:00:00+02:00',
            payments: [
              {'method': 'card', 'amount': 12000},
            ],
          ),
        ],
      };

      final api = ReportsApi(token: token, identity: identity);
      final result = await api.sales(hallId: 1, limit: 7);

      expect(result.hallId, 1);
      expect(result.sales, hasLength(2));
      final table = result.sales.first;
      expect(table.orderId, 7);
      expect(table.hallId, 1);
      expect(table.tableId, 3);
      expect(table.external, isFalse);
      expect(table.customerName, isNull);
      expect(table.closedAt.isUtc, isTrue);
      expect(table.closedAt, DateTime.utc(2026, 11, 26, 12));
      expect(table.total, 8000);
      expect(table.tip, 500);
      expect(table.totalPaid, 8000);
      expect(table.payments.map((payment) => payment.method), ['cash', 'card']);
      expect(table.payments.map((payment) => payment.amount), [5000, 3000]);

      final external = result.sales.last;
      expect(external.orderId, 8);
      expect(external.tableId, isNull);
      expect(external.external, isTrue);
      expect(external.customerName, 'Ana');
      expect(external.closedAt, DateTime.utc(2026, 11, 26, 12));
      expect(external.tip, 0);

      final request = requests.last;
      expect(request.method, 'GET');
      expect(request.url.path, '/api/v1/reports/sales');
      expect(request.url.queryParameters, {'hallId': '1', 'limit': '7'});
      expect(
        request.url.toString(),
        'https://localhost:8443/api/v1/reports/sales?hallId=1&limit=7',
      );
      expect(request.headers['Authorization'], 'DPoP $token');
      expect(request.headers['Authorization'], isNot(contains('Bearer')));
      expect(request.headers['X-Prometeo-Client'], 'admin');
      final claims = dpopClaims(request);
      expect(claims['htm'], 'GET');
      expect(claims['htu'], 'https://localhost:8443/api/v1/reports/sales');

      responseBody = {'hallId': 1, 'sales': <Object>[]};
      expect((await api.sales(hallId: 1)).sales, isEmpty);
    },
  );

  test(
    'accepts a zero-total closed sale without payments and rejects a paid one',
    () async {
      responseBody = {
        'hallId': 1,
        'sales': [
          saleJson(total: 0, totalPaid: 0, payments: <Map<String, Object?>>[]),
        ],
      };

      final api = ReportsApi(token: token, identity: identity);
      final result = await api.sales(hallId: 1);

      expect(result.sales.single.total, 0);
      expect(result.sales.single.totalPaid, 0);
      expect(result.sales.single.payments, isEmpty);

      responseBody = {
        'hallId': 1,
        'sales': [saleJson(payments: <Map<String, Object?>>[])],
      };

      await expectLater(
        api.sales(hallId: 1),
        throwsA(
          isA<ReportsApiException>().having(
            (error) => error.code,
            'code',
            'INVALID_RESPONSE',
          ),
        ),
      );
    },
  );

  test('accepts top product names without a length limit', () async {
    final name = 'Producto ${'muy ' * 80}largo';
    responseBody = {
      ...summaryJson(),
      'topProducts': [
        {'productId': 5, 'name': name, 'quantity': 1, 'total': 100},
      ],
    };

    final summary = await ReportsApi(
      token: token,
      identity: identity,
    ).summary(hallId: 1, date: '2026-11-26');

    expect(summary.topProducts.single.name, name);
    expect(summary.topProducts.single.name.length, greaterThan(200));
  });

  test('maps server errors to typed codes and statuses', () async {
    final cases = <(int, String)>[
      (400, 'INVALID_QUERY'),
      (401, 'INVALID_DPOP_PROOF'),
      (401, 'INVALID_SESSION'),
      (503, 'DATABASE_UNAVAILABLE'),
    ];
    for (final (statusCode, code) in cases) {
      status = statusCode;
      responseBody = {'error': code};
      await expectLater(
        ReportsApi(
          token: token,
          identity: identity,
        ).summary(hallId: 1, date: '2026-11-26'),
        throwsA(
          isA<ReportsApiException>()
              .having((error) => error.code, 'code', code)
              .having((error) => error.statusCode, 'status', statusCode),
        ),
      );
    }

    status = 400;
    responseBody = 'not json';
    await expectLater(
      ReportsApi(
        token: token,
        identity: identity,
      ).summary(hallId: 1, date: '2026-11-26'),
      throwsA(
        isA<ReportsApiException>()
            .having((error) => error.code, 'code', 'HTTP_400')
            .having((error) => error.statusCode, 'status', 400),
      ),
    );
  });

  test('rejects 200 payloads that violate the summary contract', () async {
    final cases = <Map<String, dynamic>>[
      {...summaryJson(), 'hallId': 2},
      {...summaryJson(), 'date': '2026-11-25'},
      {...summaryJson(), 'orders': -1},
      {...summaryJson(), 'total': -1},
      {...summaryJson(), 'tip': -1},
      {...summaryJson(), 'tip': '1200'},
      {
        ...summaryJson(),
        'payments': {
          'count': -1,
          'total': 18000,
          'byMethod': {'cash': 18000},
        },
      },
      {
        ...summaryJson(),
        'payments': {
          'count': 1,
          'total': 18000,
          'byMethod': {'cash': -1},
        },
      },
      {
        ...summaryJson(),
        'payments': {
          'count': 1,
          'total': 18000,
          'byMethod': {'cash': '18000'},
        },
      },
      {
        ...summaryJson(),
        'topProducts': [
          {'productId': 0, 'name': 'Café', 'quantity': 1, 'total': 0},
        ],
      },
      {
        ...summaryJson(),
        'topProducts': [
          {'productId': 5, 'name': '', 'quantity': 1, 'total': 0},
        ],
      },
      {
        ...summaryJson(),
        'topProducts': [
          {'productId': 5, 'name': 'Café', 'quantity': 0, 'total': 0},
        ],
      },
      {
        ...summaryJson(),
        'topProducts': [
          {'productId': 5, 'name': 'Café', 'quantity': 1, 'total': -1},
        ],
      },
    ];

    for (final payload in cases) {
      responseBody = payload;
      await expectLater(
        ReportsApi(
          token: token,
          identity: identity,
        ).summary(hallId: 1, date: '2026-11-26'),
        throwsA(
          isA<ReportsApiException>().having(
            (error) => error.code,
            'code',
            'INVALID_RESPONSE',
          ),
        ),
      );
    }
  });

  test('rejects 200 payloads that violate the sales contract', () async {
    final cases = <Map<String, dynamic>>[
      {
        'hallId': 2,
        'sales': [saleJson()],
      },
      {
        'hallId': 1,
        'sales': [saleJson(hallId: 2)],
      },
      {
        'hallId': 1,
        'sales': [saleJson(status: 'waiting')],
      },
      {
        'hallId': 1,
        'sales': [saleJson(external: true, tableId: 3)],
      },
      {
        'hallId': 1,
        'sales': [saleJson(external: false, tableId: null)],
      },
      {
        'hallId': 1,
        'sales': [saleJson(tip: -1)],
      },
      {
        'hallId': 1,
        'sales': [saleJson(tip: '500')],
      },
      {
        'hallId': 1,
        'sales': [saleJson(totalPaid: 9000)],
      },
      {
        'hallId': 1,
        'sales': [
          saleJson(
            total: -1,
            totalPaid: -1,
            payments: [
              {'method': 'cash', 'amount': 1},
            ],
          ),
        ],
      },
      {
        'hallId': 1,
        'sales': [
          saleJson(
            totalPaid: -1,
            payments: [
              {'method': 'cash', 'amount': 1},
            ],
          ),
        ],
      },
      {
        'hallId': 1,
        'sales': [saleJson(payments: <Map<String, Object?>>[])],
      },
      {
        'hallId': 1,
        'sales': [
          saleJson(
            payments: [
              {'method': 'cash', 'amount': 0},
            ],
          ),
        ],
      },
      {
        'hallId': 1,
        'sales': [
          {
            ...saleJson(),
            'total': 9000,
            'totalPaid': 9000,
            'payments': [
              {'method': 'cash', 'amount': 9000},
            ],
          },
        ],
      },
      {
        'hallId': 1,
        'sales': [saleJson(), saleJson()],
      },
    ];

    for (final payload in cases) {
      responseBody = payload;
      await expectLater(
        ReportsApi(token: token, identity: identity).sales(hallId: 1),
        throwsA(
          isA<ReportsApiException>().having(
            (error) => error.code,
            'code',
            'INVALID_RESPONSE',
          ),
        ),
      );
    }
  });

  test('rejects invalid arguments before sending any request', () async {
    final api = ReportsApi(token: token, identity: identity);
    final sent = requests.length;

    await expectLater(
      api.summary(hallId: 0, date: '2026-11-26'),
      throwsArgumentError,
    );
    await expectLater(
      api.summary(hallId: -1, date: '2026-11-26'),
      throwsArgumentError,
    );
    for (final date in [
      '',
      '2026-02-30',
      '2026-13-01',
      '26-11-2026',
      '2026-11-26T00:00:00Z',
    ]) {
      await expectLater(
        api.summary(hallId: 1, date: date),
        throwsArgumentError,
      );
    }
    await expectLater(api.sales(hallId: 0), throwsArgumentError);
    await expectLater(api.sales(hallId: 1, limit: 0), throwsArgumentError);
    await expectLater(api.sales(hallId: 1, limit: 201), throwsArgumentError);
    expect(requests.length, sent);
  });

  test('uses the shared administrative identity client', () {
    expect(ReportsApi(token: token).identity, same(adminIdentity));
  });
}
