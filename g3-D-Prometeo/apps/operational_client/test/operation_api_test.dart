import 'dart:convert';

import 'package:device_auth/device_auth.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:restaurante_operational/services/client_auth_api.dart';
import 'package:restaurante_operational/services/client_session_store.dart';
import 'package:restaurante_operational/services/operation_api/operation_api.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late List<http.Request> requests;
  late IdentityClient identity;
  late String token;
  late int status;
  late Object? responseBody;

  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({});
    requests = [];
    status = 200;
    responseBody = const {'halls': <Object>[]};
    identity = IdentityClient(
      origin: Uri.parse('https://localhost:8443'),
      clientName: 'operational',
      expectedRole: 'waiter',
      storage: clientSessionStorage,
      httpClient: MockClient((request) async {
        requests.add(request);
        if (request.url.path == '/api/v1/auth/login') {
          return http.Response(
            jsonEncode({
              'token': 'operation-token',
              'token_type': 'DPoP',
              'expiresAt': DateTime.now()
                  .toUtc()
                  .add(const Duration(hours: 12))
                  .toIso8601String(),
              'user': {
                'id': 7,
                'fullName': 'Carlos Ruiz',
                'username': 'carlos',
                'role': 'waiter',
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
    token = (await loginClient('carlos', 'password', identity: identity)).token;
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

  test('halls parses summaries and requests the route with DPoP', () async {
    responseBody = {
      'halls': [
        {'id': 2, 'name': 'Terraza', 'hidden': true},
        {'id': 1, 'name': 'Salón', 'hidden': false},
      ],
    };
    final halls = await OperationApi(token: token, identity: identity).halls();

    expect(halls.map((hall) => '${hall.id}:${hall.name}:${hall.hidden}'), [
      '2:Terraza:true',
      '1:Salón:false',
    ]);
    final request = requests.last;
    expect(request.method, 'GET');
    expect(
      request.url.toString(),
      'https://localhost:8443/api/v1/operation/halls',
    );
    expect(request.headers['Authorization'], 'DPoP $token');
    expect(request.headers['Authorization'], isNot(contains('Bearer')));
    expect(request.headers['X-Prometeo-Client'], 'operational');
    final claims = dpopClaims(request);
    expect(claims['htm'], 'GET');
    expect(claims['htu'], 'https://localhost:8443/api/v1/operation/halls');
    expect(claims['ath'], isNotEmpty);
  });

  test('halls accepts an empty array', () async {
    expect(
      await OperationApi(token: token, identity: identity).halls(),
      isEmpty,
    );
  });

  test('layout parses hall, tables, walls and groups', () async {
    responseBody = {
      'layoutVersion': 7,
      'permissionsVersion': 2,
      'hall': {'id': 7, 'name': 'Salón principal', 'hidden': false},
      'tables': [
        {
          'id': 11,
          'identifier': 'M1',
          'x': 10,
          'y': 20.5,
          'width': 30,
          'height': 40,
          'rotation': 90,
        },
      ],
      'walls': [
        {'id': 5, 'x': 0, 'y': 0, 'width': 200, 'height': 10, 'rotation': 0},
      ],
      'groups': [
        {
          'id': 3,
          'visibleIdentifier': 'G1',
          'tableIds': [11, 12],
        },
      ],
    };
    final layout = await OperationApi(
      token: token,
      identity: identity,
    ).layout(7);

    expect(layout.hall.id, 7);
    expect(layout.hall.name, 'Salón principal');
    expect(layout.hall.hidden, isFalse);
    expect(layout.tables.single.id, 11);
    expect(layout.tables.single.identifier, 'M1');
    expect(layout.tables.single.x, 10.0);
    expect(layout.tables.single.y, 20.5);
    expect(layout.tables.single.rotation, 90.0);
    expect(layout.walls.single.width, 200.0);
    expect(layout.groups.single.visibleIdentifier, 'G1');
    expect(layout.groups.single.tableIds, [11, 12]);

    final request = requests.last;
    expect(request.method, 'GET');
    expect(
      request.url.toString(),
      'https://localhost:8443/api/v1/operation/halls/7/layout',
    );
    expect(request.headers['Authorization'], 'DPoP $token');
    expect(request.headers['Authorization'], isNot(contains('Bearer')));
    final claims = dpopClaims(request);
    expect(claims['htm'], 'GET');
    expect(
      claims['htu'],
      'https://localhost:8443/api/v1/operation/halls/7/layout',
    );
    expect(claims['ath'], isNotEmpty);
  });

  test('layout accepts empty collections', () async {
    responseBody = {
      'layoutVersion': 1,
      'permissionsVersion': 1,
      'hall': {'id': 1, 'name': 'Vacío', 'hidden': true},
      'tables': <Object>[],
      'walls': <Object>[],
      'groups': <Object>[],
    };
    final layout = await OperationApi(
      token: token,
      identity: identity,
    ).layout(1);
    expect(layout.tables, isEmpty);
    expect(layout.walls, isEmpty);
    expect(layout.groups, isEmpty);
  });

  test(
    'versions reads the typed positive versions endpoint with DPoP',
    () async {
      responseBody = {
        'hallId': 7,
        'layoutVersion': 12,
        'permissionsVersion': 3,
        'ordersVersion': 4,
      };
      final versions = await OperationApi(
        token: token,
        identity: identity,
      ).versions(7);
      expect(versions.hallId, 7);
      expect(versions.layoutVersion, 12);
      expect(versions.permissionsVersion, 3);
      expect(versions.ordersVersion, 4);
      expect(requests.last.url.path, '/api/v1/operation/halls/7/versions');
      expect(
        dpopClaims(requests.last)['htu'],
        'https://localhost:8443/api/v1/operation/halls/7/versions',
      );
    },
  );

  test(
    'snapshot and versions reject missing/nonpositive version fields',
    () async {
      final api = OperationApi(token: token, identity: identity);
      for (final bad in [null, 0, -1, '1', 1.5]) {
        responseBody = {
          'hallId': 7,
          'layoutVersion': bad,
          'permissionsVersion': 1,
          'ordersVersion': 1,
        };
        await expectLater(
          api.versions(7),
          throwsA(isA<OperationApiException>()),
        );
        responseBody = {
          'hallId': 7,
          'layoutVersion': 1,
          'permissionsVersion': 1,
          'ordersVersion': bad,
        };
        await expectLater(
          api.versions(7),
          throwsA(isA<OperationApiException>()),
        );
        responseBody = {
          'hall': {'id': 7, 'name': 'Hall', 'hidden': false},
          'tables': [],
          'walls': [],
          'groups': [],
          'layoutVersion': 1,
          'permissionsVersion': bad,
        };
        await expectLater(api.layout(7), throwsA(isA<OperationApiException>()));
      }
      responseBody = {
        'hall': {'id': 7, 'name': 'Hall', 'hidden': false},
        'tables': [],
        'walls': [],
        'groups': [],
      };
      await expectLater(api.layout(7), throwsA(isA<OperationApiException>()));
    },
  );

  test(
    'malformed halls payloads are rejected with the typed exception',
    () async {
      final cases = <Object?>[
        'not json',
        <Object>[],
        {
          'halls': [
            {'id': 1, 'name': 'Sin hidden'},
          ],
        },
        {
          'halls': [
            {'id': '1', 'name': 'Tipo erróneo', 'hidden': false},
          ],
        },
        {
          'halls': [
            {'id': 1, 'name': 2, 'hidden': false},
          ],
        },
        {
          'halls': [
            {'id': 1, 'name': 'Bool erróneo', 'hidden': 'false'},
          ],
        },
      ];

      for (final payload in cases) {
        responseBody = payload;
        await expectLater(
          OperationApi(token: token, identity: identity).halls(),
          throwsA(
            isA<OperationApiException>().having(
              (error) => error.code,
              'code',
              'INVALID_RESPONSE',
            ),
          ),
        );
      }
    },
  );

  test(
    'malformed layout payloads are rejected with the typed exception',
    () async {
      final validHall = {'id': 1, 'name': 'Salón', 'hidden': false};
      final cases = <Object?>[
        <Object>[],
        {'hall': validHall, 'tables': <Object>[], 'walls': <Object>[]},
        {
          'hall': {'id': 1, 'name': 'Salón'},
          'tables': <Object>[],
          'walls': <Object>[],
          'groups': <Object>[],
        },
        {
          'hall': validHall,
          'tables': [
            {
              'id': 1,
              'identifier': 'M1',
              'x': '1',
              'y': 1,
              'width': 1,
              'height': 1,
              'rotation': 0,
            },
          ],
          'walls': <Object>[],
          'groups': <Object>[],
        },
        {
          'hall': validHall,
          'tables': [
            {
              'id': 1,
              'identifier': 'M1',
              'x': 1,
              'y': 1,
              'width': 1,
              'height': 1,
            },
          ],
          'walls': <Object>[],
          'groups': <Object>[],
        },
        {
          'hall': validHall,
          'tables': <Object>[],
          'walls': [
            {
              'id': 1,
              'x': 0,
              'y': 0,
              'width': 1,
              'height': 1,
              'rotation': null,
            },
          ],
          'groups': <Object>[],
        },
        {
          'hall': validHall,
          'tables': <Object>[],
          'walls': <Object>[],
          'groups': [
            {
              'id': 1,
              'visibleIdentifier': 'G1',
              'tableIds': ['1'],
            },
          ],
        },
      ];

      for (final payload in cases) {
        responseBody = payload;
        await expectLater(
          OperationApi(token: token, identity: identity).layout(1),
          throwsA(
            isA<OperationApiException>().having(
              (error) => error.code,
              'code',
              'INVALID_RESPONSE',
            ),
          ),
        );
      }
    },
  );

  test('maps 401, 403, 404, 409 and 503 with their server codes', () async {
    final cases = {
      401: 'INVALID_SESSION',
      403: 'HALL_FORBIDDEN',
      404: 'HALL_NOT_FOUND',
      409: 'HALL_EXISTS',
      503: 'DATABASE_UNAVAILABLE',
    };
    for (final entry in cases.entries) {
      status = entry.key;
      responseBody = {'error': entry.value};
      await expectLater(
        OperationApi(token: token, identity: identity).halls(),
        throwsA(
          isA<OperationApiException>()
              .having((error) => error.code, 'code', entry.value)
              .having((error) => error.statusCode, 'status', entry.key),
        ),
      );
    }

    status = 404;
    responseBody = {'error': 'HALL_NOT_FOUND'};
    Object? notFound;
    try {
      await OperationApi(token: token, identity: identity).layout(9);
    } on OperationApiException catch (error) {
      notFound = error;
    }
    expect(notFound, isA<OperationApiException>());
    final error = notFound! as OperationApiException;
    expect(error.statusCode, 404);
    expect(error.code, 'HALL_NOT_FOUND');
    expect(error.code, isNot('HALL_FORBIDDEN'));
  });

  test('wraps a session rejected by the transport as a typed 401', () async {
    await expectLater(
      OperationApi(token: 'stale-token', identity: identity).halls(),
      throwsA(
        isA<OperationApiException>()
            .having((error) => error.code, 'code', 'INVALID_SESSION')
            .having((error) => error.statusCode, 'status', 401),
      ),
    );
  });

  test('reuses the shared operational identity client without duplication', () {
    expect(OperationApi(token: token).identity, same(clientIdentity));
  });

  Map<String, dynamic> requestBody(http.Request request) =>
      jsonDecode(request.body) as Map<String, dynamic>;

  test('updateTableGeometry PATCHes only supplied fields with DPoP', () async {
    responseBody = {
      'table': {
        'id': 11,
        'identifier': 'M1',
        'x': 12.5,
        'y': 20.5,
        'width': 80,
        'height': 40,
        'rotation': 90,
      },
      'layoutVersion': 5,
    };
    final update = await OperationApi(
      token: token,
      identity: identity,
    ).updateTableGeometry(7, 11, x: 12.5, width: 80);

    expect(update.table.id, 11);
    expect(update.table.identifier, 'M1');
    expect(update.table.x, 12.5);
    expect(update.table.y, 20.5);
    expect(update.table.width, 80.0);
    expect(update.table.rotation, 90.0);
    expect(update.layoutVersion, 5);

    final request = requests.last;
    expect(request.method, 'PATCH');
    expect(
      request.url.toString(),
      'https://localhost:8443/api/v1/operation/halls/7/tables/11',
    );
    expect(request.headers['Authorization'], 'DPoP $token');
    expect(request.headers['Authorization'], isNot(contains('Bearer')));
    expect(request.headers['X-Prometeo-Client'], 'operational');
    expect(request.headers['Content-Type'], startsWith('application/json'));
    expect(requestBody(request), {'x': 12.5, 'width': 80});
    final claims = dpopClaims(request);
    expect(claims['htm'], 'PATCH');
    expect(
      claims['htu'],
      'https://localhost:8443/api/v1/operation/halls/7/tables/11',
    );
    expect(claims['ath'], isNotEmpty);
  });

  test('updateWallGeometry sends version only when provided', () async {
    responseBody = {
      'wall': {
        'id': 5,
        'x': 0,
        'y': 0,
        'width': 250,
        'height': 10,
        'rotation': 0,
      },
      'layoutVersion': 9,
    };
    final update = await OperationApi(
      token: token,
      identity: identity,
    ).updateWallGeometry(7, 5, width: 250, rotation: 0, version: 4);

    expect(update.wall.id, 5);
    expect(update.wall.width, 250.0);
    expect(update.wall.height, 10.0);
    expect(update.layoutVersion, 9);

    final request = requests.last;
    expect(request.method, 'PATCH');
    expect(
      request.url.toString(),
      'https://localhost:8443/api/v1/operation/halls/7/walls/5',
    );
    expect(requestBody(request), {'width': 250, 'rotation': 0, 'version': 4});
    final claims = dpopClaims(request);
    expect(claims['htm'], 'PATCH');
    expect(
      claims['htu'],
      'https://localhost:8443/api/v1/operation/halls/7/walls/5',
    );
    expect(claims['ath'], isNotEmpty);
  });

  test('omits version when it is not known', () async {
    responseBody = {
      'wall': {
        'id': 5,
        'x': 0,
        'y': 0,
        'width': 200,
        'height': 10,
        'rotation': 0,
      },
      'layoutVersion': 2,
    };
    await OperationApi(
      token: token,
      identity: identity,
    ).updateWallGeometry(3, 5, x: 0);

    expect(requestBody(requests.last), {'x': 0});
  });

  test('rejects malformed geometry update responses strictly', () async {
    final table = {
      'id': 11,
      'identifier': 'M1',
      'x': 1,
      'y': 2,
      'width': 3,
      'height': 4,
      'rotation': 0,
    };
    final wall = {'id': 5, 'x': 0, 'y': 0, 'width': 200, 'height': 10};
    final tableCases = <Object?>[
      'not json',
      <Object>[],
      {'table': table},
      {'layoutVersion': 5},
      {
        'table': {...table, 'x': '1'},
        'layoutVersion': 5,
      },
      {
        'table': {...table, 'identifier': 7},
        'layoutVersion': 5,
      },
      {'table': <Object>[], 'layoutVersion': 5},
      {'table': table, 'layoutVersion': '5'},
      {'table': table, 'layoutVersion': 5.5},
      {'table': table, 'layoutVersion': true},
    ];
    for (final payload in tableCases) {
      responseBody = payload;
      await expectLater(
        OperationApi(
          token: token,
          identity: identity,
        ).updateTableGeometry(7, 11, x: 1),
        throwsA(
          isA<OperationApiException>().having(
            (error) => error.code,
            'code',
            'INVALID_RESPONSE',
          ),
        ),
      );
    }

    final wallCases = <Object?>[
      'not json',
      {
        'wall': {...wall, 'rotation': null},
        'layoutVersion': 9,
      },
      {'wall': wall, 'layoutVersion': 9},
      {'wall': wall, 'layoutVersion': '9'},
      {
        'wall': {...wall, 'rotation': 0},
        'layoutVersion': null,
      },
    ];
    for (final payload in wallCases) {
      responseBody = payload;
      await expectLater(
        OperationApi(
          token: token,
          identity: identity,
        ).updateWallGeometry(7, 5, x: 0),
        throwsA(
          isA<OperationApiException>().having(
            (error) => error.code,
            'code',
            'INVALID_RESPONSE',
          ),
        ),
      );
    }
  });

  Map<String, Object?> paymentJson({
    int id = 31,
    String method = 'cash',
    int amount = 3000,
    int createdBy = 9,
    String createdAt = '2026-11-26T12:30:00Z',
    int? accountId,
    int tip = 0,
    int? tendered,
    int? change,
  }) => {
    'id': id,
    'method': method,
    'amount': amount,
    'createdBy': createdBy,
    'createdAt': createdAt,
    'accountId': accountId,
    'tip': tip,
    'tendered': tendered,
    'change': change,
  };

  Map<String, Object?> accountJson({
    int id = 1,
    String kind = 'products',
    int? amount,
    List<Map<String, Object?>> items = const [
      {'itemId': 21, 'quantity': 1},
    ],
    int? subtotal,
    String status = 'open',
    String? paidAt,
  }) => {
    'id': id,
    'kind': kind,
    if (kind == 'amount') 'amount': amount,
    if (kind == 'products') 'items': items,
    'subtotal': subtotal ?? (kind == 'amount' ? amount : 3500),
    'status': status,
    'paidAt': paidAt,
  };

  Map<String, Object?> orderJson({
    int id = 7,
    int hallId = 7,
    int? tableId = 11,
    bool external = false,
    String? customerName,
    String status = 'waiting',
    int quantity = 2,
    int delivered = 1,
    String? closedAt,
    List<Map<String, Object?>> accounts = const [],
    List<Map<String, Object?>> payments = const [],
    int? accountsTotal,
    int? unassigned,
    int? totalTip,
  }) {
    final items = [
      {
        'id': 21,
        'productId': 5,
        'name': 'Café',
        'unitValue': 3500,
        'quantity': quantity,
        'deliveredQuantity': delivered,
      },
    ];
    final total = 3500 * quantity;
    final computedAccountsTotal = accounts.fold<int>(
      0,
      (sum, account) => sum + (account['subtotal']! as int),
    );
    final totalPaid = payments.fold<int>(
      0,
      (sum, payment) => sum + (payment['amount']! as int),
    );
    final computedTip = payments.fold<int>(
      0,
      (sum, payment) => sum + ((payment['tip'] as int?) ?? 0),
    );
    return {
      'id': id,
      'hallId': hallId,
      'tableId': tableId,
      'external': external,
      'customerName': customerName,
      'status': status,
      'openedBy': 9,
      'openedAt': '2026-11-26T12:00:00Z',
      'closedAt': closedAt,
      'items': items,
      'total': total,
      'accounts': accounts,
      'accountsTotal': accountsTotal ?? computedAccountsTotal,
      'unassigned': unassigned ?? total - computedAccountsTotal,
      'payments': payments,
      'totalPaid': totalPaid,
      'remaining': total - totalPaid,
      'totalTip': totalTip ?? computedTip,
    };
  }

  Map<String, Object?> orderEnvelope([Map<String, Object?>? order]) => {
    'order': order ?? orderJson(),
  };

  test('orders parses the snapshot with its own positive version', () async {
    responseBody = {
      'hallId': 7,
      'ordersVersion': 12,
      'orders': [orderJson()],
    };
    final snapshot = await OperationApi(
      token: token,
      identity: identity,
    ).orders(7);

    expect(snapshot.hallId, 7);
    expect(snapshot.ordersVersion, 12);
    final order = snapshot.orders.single;
    expect(order.id, 7);
    expect(order.tableId, 11);
    expect(order.external, isFalse);
    expect(order.status, OrderStatus.waiting);
    expect(order.items.single.name, 'Café');
    expect(order.items.single.unitValue, 3500);
    expect(order.items.single.deliveredQuantity, 1);
    expect(order.total, 7000);
    expect(order.payments, isEmpty);
    expect(order.totalPaid, 0);
    expect(order.remaining, 7000);
    expect(order.pendingQuantity, 1);

    final request = requests.last;
    expect(request.method, 'GET');
    expect(
      request.url.toString(),
      'https://localhost:8443/api/v1/operation/halls/7/orders',
    );
    expect(
      dpopClaims(request)['htu'],
      'https://localhost:8443/api/v1/operation/halls/7/orders',
    );
  });

  test('orders rejects incoherent totals and malformed order fields', () async {
    final api = OperationApi(token: token, identity: identity);
    final valid = orderJson();
    final cases = <Object?>[
      'not json',
      {'hallId': 7, 'orders': <Object>[]},
      {'hallId': 7, 'ordersVersion': 0, 'orders': <Object>[]},
      {'hallId': 7, 'ordersVersion': 1, 'orders': 'nope'},
      {
        'hallId': 7,
        'ordersVersion': 1,
        'orders': [
          {...valid, 'total': 1},
        ],
      },
      {
        'hallId': 7,
        'ordersVersion': 1,
        'orders': [
          {...valid, 'status': 'unknown'},
        ],
      },
      {
        'hallId': 7,
        'ordersVersion': 1,
        'orders': [
          {...valid, 'external': true},
        ],
      },
      {
        'hallId': 7,
        'ordersVersion': 1,
        'orders': [
          {...valid, 'tableId': null},
        ],
      },
      {
        'hallId': 7,
        'ordersVersion': 1,
        'orders': [
          {
            ...valid,
            'items': [
              {
                'id': 21,
                'productId': 5,
                'name': 'Café',
                'unitValue': 3500,
                'quantity': 2,
                'deliveredQuantity': 3,
              },
            ],
          },
        ],
      },
      {
        'hallId': 7,
        'ordersVersion': 1,
        'orders': [
          {...valid, 'openedAt': 'not a date'},
        ],
      },
      {
        'hallId': 7,
        'ordersVersion': 1,
        'orders': [Map.of(valid)..remove('payments')],
      },
      {
        'hallId': 7,
        'ordersVersion': 1,
        'orders': [
          {...valid, 'totalPaid': 1},
        ],
      },
      {
        'hallId': 7,
        'ordersVersion': 1,
        'orders': [
          {...valid, 'remaining': 6999},
        ],
      },
      {
        'hallId': 7,
        'ordersVersion': 1,
        'orders': [
          {
            ...valid,
            'payments': [paymentJson(amount: 8000)],
            'totalPaid': 8000,
            'remaining': -1000,
          },
        ],
      },
      {
        'hallId': 7,
        'ordersVersion': 1,
        'orders': [
          {
            ...valid,
            'payments': [paymentJson(amount: 0)],
            'totalPaid': 0,
            'remaining': 7000,
          },
        ],
      },
      {
        'hallId': 7,
        'ordersVersion': 1,
        'orders': [
          {
            ...valid,
            'payments': [paymentJson(method: '  ')],
            'totalPaid': 3000,
            'remaining': 4000,
          },
        ],
      },
      {
        'hallId': 7,
        'ordersVersion': 1,
        'orders': [
          {
            ...valid,
            'payments': [paymentJson(), paymentJson()],
            'totalPaid': 6000,
            'remaining': 1000,
          },
        ],
      },
      {
        'hallId': 7,
        'ordersVersion': 1,
        'orders': [
          {
            ...valid,
            'status': 'closed',
            'closedAt': '2026-11-26T13:00:00Z',
            'payments': [paymentJson(amount: 3000)],
            'totalPaid': 3000,
            'remaining': 4000,
          },
        ],
      },
    ];
    for (final payload in cases) {
      responseBody = payload;
      await expectLater(
        api.orders(7),
        throwsA(
          isA<OperationApiException>().having(
            (error) => error.code,
            'code',
            'INVALID_RESPONSE',
          ),
        ),
      );
    }
  });

  test('products parses the hall projection and validates its hall', () async {
    responseBody = {
      'hallId': 7,
      'products': [
        {'id': 5, 'name': 'Café', 'value': 3500},
      ],
    };
    final snapshot = await OperationApi(
      token: token,
      identity: identity,
    ).products(7);
    expect(snapshot.hallId, 7);
    expect(snapshot.products.single.id, 5);
    expect(snapshot.products.single.name, 'Café');
    expect(snapshot.products.single.value, 3500);
    expect(
      requests.last.url.toString(),
      'https://localhost:8443/api/v1/operation/halls/7/products',
    );

    responseBody = {
      'products': [
        {'id': 5, 'name': 'Café', 'value': 3500},
      ],
    };
    expect(
      (await OperationApi(
        token: token,
        identity: identity,
      ).products(7)).products,
      hasLength(1),
    );
  });

  test('products rejects a wrong hall and malformed products', () async {
    final api = OperationApi(token: token, identity: identity);
    final cases = <Object?>[
      'not json',
      {'hallId': 8, 'products': <Object>[]},
      {'hallId': 7, 'products': 'nope'},
      {
        'hallId': 7,
        'products': [
          {'id': 5, 'name': 'Café'},
        ],
      },
      {
        'hallId': 7,
        'products': [
          {'id': 0, 'name': 'Café', 'value': 1},
        ],
      },
      {
        'hallId': 7,
        'products': [
          {'id': 5, 'name': 'Café', 'value': -1},
        ],
      },
    ];
    for (final payload in cases) {
      responseBody = payload;
      await expectLater(
        api.products(7),
        throwsA(
          isA<OperationApiException>().having(
            (error) => error.code,
            'code',
            'INVALID_RESPONSE',
          ),
        ),
      );
    }
  });

  test('createTableOrder POSTs an empty body and accepts 201', () async {
    status = 201;
    responseBody = orderEnvelope();
    final order = await OperationApi(
      token: token,
      identity: identity,
    ).createTableOrder(7, 11);

    expect(order.id, 7);
    final request = requests.last;
    expect(request.method, 'POST');
    expect(
      request.url.toString(),
      'https://localhost:8443/api/v1/operation/halls/7/tables/11/orders',
    );
    expect(requestBody(request), isEmpty);
    expect(dpopClaims(request)['htm'], 'POST');
  });

  test('createExternalOrder sends only the optional customer name', () async {
    status = 201;
    responseBody = orderEnvelope(
      orderJson(
        id: 8,
        tableId: null,
        external: true,
        customerName: 'Mostrador',
      ),
    );
    final api = OperationApi(token: token, identity: identity);
    final order = await api.createExternalOrder(7, '  Mostrador  ');
    expect(order.external, isTrue);
    expect(order.customerName, 'Mostrador');
    expect(requests.last.url.path, '/api/v1/operation/halls/7/orders');
    expect(requestBody(requests.last), {
      'external': true,
      'customerName': 'Mostrador',
    });

    responseBody = orderEnvelope(
      orderJson(id: 9, tableId: null, external: true),
    );
    final anonymous = await api.createExternalOrder(7, '   ');
    expect(anonymous.customerName, isNull);
    expect(requestBody(requests.last), {'external': true});
  });

  test('order mutations use their exact routes and bodies', () async {
    responseBody = orderEnvelope();
    final api = OperationApi(token: token, identity: identity);

    await api.addOrderItem(7, 5, 2);
    expect(requests.last.method, 'POST');
    expect(requests.last.url.path, '/api/v1/operation/orders/7/items');
    expect(requestBody(requests.last), {'productId': 5, 'quantity': 2});

    await api.updateOrderItemQuantity(7, 21, 3);
    expect(requests.last.method, 'PATCH');
    expect(requests.last.url.path, '/api/v1/operation/orders/7/items/21');
    expect(requestBody(requests.last), {'quantity': 3});

    await api.removeOrderItem(7, 21);
    expect(requests.last.method, 'DELETE');
    expect(requests.last.url.path, '/api/v1/operation/orders/7/items/21');
    expect(requests.last.body, isEmpty);

    await api.deliverOrderItem(7, 21, 1);
    expect(requests.last.method, 'POST');
    expect(
      requests.last.url.path,
      '/api/v1/operation/orders/7/items/21/deliver',
    );
    expect(requestBody(requests.last), {'quantity': 1});

    await api.deliverAll(7);
    expect(requests.last.method, 'POST');
    expect(requests.last.url.path, '/api/v1/operation/orders/7/deliver-all');

    await api.transferOrder(7, 12);
    expect(requests.last.method, 'POST');
    expect(requests.last.url.path, '/api/v1/operation/orders/7/transfer');
    expect(requestBody(requests.last), {'tableId': 12});

    await api.closeOrder(7, paymentMethod: ' cash ');
    expect(requests.last.method, 'POST');
    expect(requests.last.url.path, '/api/v1/operation/orders/7/close');
    expect(requestBody(requests.last), {'paymentMethod': 'cash'});

    await api.closeOrder(7);
    expect(requestBody(requests.last), isEmpty);
  });

  test('closeOrder parses the closed order with closedAt', () async {
    responseBody = orderEnvelope(
      orderJson(
        status: 'closed',
        closedAt: '2026-11-26T13:00:00Z',
        delivered: 2,
        payments: [paymentJson(amount: 7000)],
      ),
    );
    final order = await OperationApi(
      token: token,
      identity: identity,
    ).closeOrder(7, paymentMethod: 'cash');
    expect(order.status, OrderStatus.closed);
    expect(order.closedAt, DateTime.utc(2026, 11, 26, 13));
  });

  test('payOrder sends method and amount and parses partial balance', () async {
    responseBody = orderEnvelope(
      orderJson(payments: [paymentJson(id: 31, method: 'card', amount: 3000)]),
    );
    final order = await OperationApi(
      token: token,
      identity: identity,
    ).payOrder(7, ' card ', 3000);

    expect(requests.last.method, 'POST');
    expect(
      requests.last.url.toString(),
      'https://localhost:8443/api/v1/operation/orders/7/payments',
    );
    expect(requestBody(requests.last), {'method': 'card', 'amount': 3000});
    expect(order.total, 7000);
    expect(order.payments.single.method, 'card');
    expect(order.payments.single.amount, 3000);
    expect(order.payments.single.createdBy, 9);
    expect(order.payments.single.createdAt, DateTime.utc(2026, 11, 26, 12, 30));
    expect(order.totalPaid, 3000);
    expect(order.remaining, 4000);
    expect(dpopClaims(requests.last)['htm'], 'POST');
  });

  test(
    'payOrder rejects empty methods and nonpositive amounts locally',
    () async {
      final api = OperationApi(token: token, identity: identity);
      final before = requests.length;
      for (final method in ['', '   ', 'x' * 41]) {
        await expectLater(api.payOrder(7, method, 1), throwsArgumentError);
      }
      for (final amount in [0, -1]) {
        await expectLater(
          api.payOrder(7, 'cash', amount),
          throwsA(isA<RangeError>()),
        );
      }
      expect(requests.length, before);
    },
  );

  test('orders parses split accounts, tips and cash change', () async {
    final accounts = [
      accountJson(id: 4),
      accountJson(
        id: 5,
        kind: 'amount',
        amount: 3500,
        subtotal: 3500,
        status: 'paid',
        paidAt: '2026-11-26T12:30:00Z',
      ),
    ];
    final payments = [
      paymentJson(
        id: 31,
        accountId: 4,
        amount: 3500,
        tip: 500,
        tendered: 5000,
        change: 1000,
      ),
    ];
    responseBody = {
      'hallId': 7,
      'ordersVersion': 3,
      'orders': [
        orderJson(
          accounts: accounts,
          payments: payments,
          accountsTotal: 7000,
          unassigned: 0,
          totalTip: 500,
        ),
      ],
    };
    final order = (await OperationApi(
      token: token,
      identity: identity,
    ).orders(7)).orders.single;

    expect(order.accounts.length, 2);
    expect(order.accounts.first.kind, OrderAccountKind.products);
    expect(order.accounts.first.items.single.itemId, 21);
    expect(order.accounts.first.items.single.quantity, 1);
    expect(order.accounts.first.subtotal, 3500);
    expect(order.accounts.first.status, OrderAccountStatus.open);
    expect(order.accounts.last.kind, OrderAccountKind.amount);
    expect(order.accounts.last.amount, 3500);
    expect(order.accounts.last.status, OrderAccountStatus.paid);
    expect(order.accounts.last.paidAt, DateTime.utc(2026, 11, 26, 12, 30));
    expect(order.accountsTotal, 7000);
    expect(order.unassigned, 0);
    expect(order.totalTip, 500);
    expect(order.assignedQuantity(21), 1);
    expect(order.tipForAccount(4), 500);
    final payment = order.payments.single;
    expect(payment.accountId, 4);
    expect(payment.tip, 500);
    expect(payment.tendered, 5000);
    expect(payment.change, 1000);
  });

  test(
    'orders defaults missing account and tip fields for old payloads',
    () async {
      final legacy = orderJson()
        ..remove('accounts')
        ..remove('accountsTotal')
        ..remove('unassigned')
        ..remove('totalTip');
      final legacyPayment = paymentJson(amount: 3000)
        ..remove('accountId')
        ..remove('tip')
        ..remove('tendered')
        ..remove('change');
      responseBody = {
        'hallId': 7,
        'ordersVersion': 1,
        'orders': [
          {
            ...legacy,
            'payments': [legacyPayment],
            'totalPaid': 3000,
            'remaining': 4000,
          },
        ],
      };
      final order = (await OperationApi(
        token: token,
        identity: identity,
      ).orders(7)).orders.single;

      expect(order.accounts, isEmpty);
      expect(order.accountsTotal, 0);
      expect(order.unassigned, 7000);
      expect(order.totalTip, 0);
      expect(order.payments.single.tip, 0);
      expect(order.payments.single.accountId, isNull);
      expect(order.payments.single.change, isNull);
    },
  );

  test('orders rejects incoherent accounts, tips and change', () async {
    final api = OperationApi(token: token, identity: identity);
    final validAccounts = [accountJson(id: 4)];
    final valid = orderJson(
      accounts: validAccounts,
      accountsTotal: 3500,
      unassigned: 3500,
      totalTip: 0,
    );
    final cases = <Map<String, Object?>>[
      {...valid, 'accountsTotal': 0},
      {...valid, 'unassigned': 7000},
      {...valid, 'totalTip': 1},
      {
        ...valid,
        'accounts': [accountJson(id: 4, subtotal: 1)],
        'accountsTotal': 1,
        'unassigned': 6999,
      },
      {
        ...valid,
        'accounts': [
          accountJson(
            id: 4,
            items: const [
              {'itemId': 21, 'quantity': 3},
            ],
            subtotal: 10500,
          ),
        ],
        'accountsTotal': 10500,
        'unassigned': -3500,
      },
      {
        ...valid,
        'accounts': [
          accountJson(
            id: 4,
            items: const [
              {'itemId': 99, 'quantity': 1},
            ],
          ),
        ],
      },
      {
        ...valid,
        'accounts': [accountJson(id: 4), accountJson(id: 4)],
        'accountsTotal': 7000,
        'unassigned': 0,
      },
      {
        ...valid,
        'accounts': [
          {
            ...accountJson(id: 4, kind: 'amount', amount: 3500),
            'items': const [
              {'itemId': 21, 'quantity': 1},
            ],
          },
        ],
      },
      {
        ...valid,
        'accounts': [
          {...accountJson(id: 4), 'items': <Object>[]},
        ],
      },
      {
        ...valid,
        'accounts': [
          {...accountJson(id: 4), 'amount': 3500},
        ],
      },
      {
        ...valid,
        'accounts': [accountJson(id: 4, kind: 'amount', amount: 0)],
      },
      {
        ...valid,
        'payments': [paymentJson(accountId: 4, amount: 3500, tip: -1)],
        'totalPaid': 3500,
        'remaining': 3500,
        'totalTip': -1,
      },
      {
        ...valid,
        'payments': [
          paymentJson(accountId: 4, amount: 3500, tendered: 5000, change: 200),
        ],
        'totalPaid': 3500,
        'remaining': 3500,
      },
      {
        ...valid,
        'payments': [paymentJson(accountId: 9, amount: 3500)],
        'totalPaid': 3500,
        'remaining': 3500,
      },
      {
        ...valid,
        'payments': [paymentJson(accountId: 4, amount: 3000)],
        'totalPaid': 3000,
        'remaining': 4000,
      },
    ];
    for (final payload in cases) {
      responseBody = {
        'hallId': 7,
        'ordersVersion': 1,
        'orders': [payload],
      };
      await expectLater(
        api.orders(7),
        throwsA(
          isA<OperationApiException>().having(
            (error) => error.code,
            'code',
            'INVALID_RESPONSE',
          ),
        ),
        reason: 'payload: $payload',
      );
    }
  });

  test('account commands use their exact routes and bodies', () async {
    responseBody = orderEnvelope();
    final api = OperationApi(token: token, identity: identity);

    await api.createOrderAccount(
      7,
      kind: OrderAccountKind.products,
      items: const [
        OrderAccountItem(itemId: 21, quantity: 1),
        OrderAccountItem(itemId: 22, quantity: 2),
      ],
    );
    expect(requests.last.method, 'POST');
    expect(requests.last.url.path, '/api/v1/operation/orders/7/accounts');
    expect(requestBody(requests.last), {
      'kind': 'products',
      'items': [
        {'itemId': 21, 'quantity': 1},
        {'itemId': 22, 'quantity': 2},
      ],
    });

    await api.createOrderAccount(
      7,
      kind: OrderAccountKind.amount,
      amount: 1500,
    );
    expect(requests.last.url.path, '/api/v1/operation/orders/7/accounts');
    expect(requestBody(requests.last), {'kind': 'amount', 'amount': 1500});

    await api.deleteOrderAccount(7, 4);
    expect(requests.last.method, 'DELETE');
    expect(requests.last.url.path, '/api/v1/operation/orders/7/accounts/4');
    expect(requests.last.body, isEmpty);

    await api.payOrderAccount(7, 4, ' cash ', tip: 500, tendered: 5000);
    expect(requests.last.method, 'POST');
    expect(requests.last.url.path, '/api/v1/operation/orders/7/accounts/4/pay');
    expect(requestBody(requests.last), {
      'method': 'cash',
      'tip': 500,
      'tendered': 5000,
    });

    await api.payOrderAccount(7, 4, 'card');
    expect(requestBody(requests.last), {'method': 'card'});
    expect(dpopClaims(requests.last)['htm'], 'POST');
  });

  test('account commands validate locally before sending', () async {
    final api = OperationApi(token: token, identity: identity);
    final before = requests.length;
    const item = OrderAccountItem(itemId: 21, quantity: 1);
    await expectLater(
      api.createOrderAccount(7, kind: OrderAccountKind.products),
      throwsArgumentError,
    );
    await expectLater(
      api.createOrderAccount(
        7,
        kind: OrderAccountKind.products,
        items: const [item],
        amount: 1,
      ),
      throwsArgumentError,
    );
    await expectLater(
      api.createOrderAccount(7, kind: OrderAccountKind.amount, amount: 0),
      throwsArgumentError,
    );
    await expectLater(
      api.createOrderAccount(
        7,
        kind: OrderAccountKind.amount,
        items: const [item],
        amount: 100,
      ),
      throwsArgumentError,
    );
    await expectLater(
      api.createOrderAccount(
        7,
        kind: OrderAccountKind.products,
        items: const [OrderAccountItem(itemId: 21, quantity: 0)],
      ),
      throwsRangeError,
    );
    await expectLater(
      api.createOrderAccount(
        7,
        kind: OrderAccountKind.products,
        items: const [item, item],
      ),
      throwsArgumentError,
    );
    for (final method in ['', '   ', 'x' * 41]) {
      await expectLater(api.payOrderAccount(7, 4, method), throwsArgumentError);
    }
    await expectLater(
      api.payOrderAccount(7, 4, 'cash', tip: -1),
      throwsRangeError,
    );
    await expectLater(
      api.payOrderAccount(7, 4, 'cash', tendered: 0),
      throwsRangeError,
    );
    expect(requests.length, before);
  });

  test('payOrder and closeOrder send optional tip and tendered', () async {
    responseBody = orderEnvelope();
    final api = OperationApi(token: token, identity: identity);

    await api.payOrder(7, 'cash', 2000, tip: 100, tendered: 3000);
    expect(requestBody(requests.last), {
      'method': 'cash',
      'amount': 2000,
      'tip': 100,
      'tendered': 3000,
    });

    await api.payOrder(7, 'card', 1500);
    expect(requestBody(requests.last), {'method': 'card', 'amount': 1500});

    await api.closeOrder(7, paymentMethod: 'cash', tip: 250, tendered: 4000);
    expect(requestBody(requests.last), {
      'paymentMethod': 'cash',
      'tip': 250,
      'tendered': 4000,
    });

    await api.closeOrder(7);
    expect(requestBody(requests.last), isEmpty);
  });

  test('orderHistory requests the limit and parses closed orders', () async {
    final closed = orderJson(
      status: 'closed',
      closedAt: '2026-11-26T13:00:00Z',
      delivered: 2,
      payments: [paymentJson(amount: 7000)],
    );
    responseBody = {
      'hallId': 7,
      'orders': [closed],
    };
    final history = await OperationApi(
      token: token,
      identity: identity,
    ).orderHistory(7, limit: 20);

    expect(requests.last.method, 'GET');
    expect(
      requests.last.url.toString(),
      'https://localhost:8443/api/v1/operation/halls/7/orders/history?limit=20',
    );
    expect(history.hallId, 7);
    final order = history.orders.single;
    expect(order.status, OrderStatus.closed);
    expect(order.total, 7000);
    expect(order.totalPaid, 7000);
    expect(order.remaining, 0);
    expect(order.payments.single.method, 'cash');
    // DPoP `htu` excludes the query string (RFC 9449).
    expect(
      dpopClaims(requests.last)['htu'],
      'https://localhost:8443/api/v1/operation/halls/7/orders/history',
    );
  });

  test('orderHistory validates the limit and strict closed history', () async {
    final api = OperationApi(token: token, identity: identity);
    final before = requests.length;
    for (final limit in [0, 201]) {
      await expectLater(api.orderHistory(7, limit: limit), throwsRangeError);
    }
    expect(requests.length, before);

    final closed = orderJson(
      status: 'closed',
      closedAt: '2026-11-26T13:00:00Z',
      payments: [paymentJson(amount: 7000)],
    );
    final open = orderJson();
    final wrongHall = {...closed, 'hallId': 8};
    final cases = <Object?>[
      'not json',
      {
        'orders': [closed],
      },
      {'hallId': 7, 'orders': 'nope'},
      {
        'hallId': 8,
        'orders': [wrongHall],
      },
      {
        'hallId': 7,
        'orders': [open],
      },
      {
        'hallId': 7,
        'orders': [closed, closed],
      },
      {
        'hallId': 7,
        'orders': [Map.of(closed)..remove('closedAt')],
      },
    ];
    for (final payload in cases) {
      responseBody = payload;
      await expectLater(
        api.orderHistory(7),
        throwsA(
          isA<OperationApiException>().having(
            (error) => error.code,
            'code',
            'INVALID_RESPONSE',
          ),
        ),
      );
    }
  });

  test('order mutations preserve HTTP errors and server codes', () async {
    final cases = {
      403: 'HALL_FORBIDDEN',
      404: 'ORDER_NOT_FOUND',
      409: 'ITEM_ALREADY_DELIVERED',
      422: 'INVALID_DELIVERY',
      503: 'DATABASE_UNAVAILABLE',
    };
    for (final entry in cases.entries) {
      status = entry.key;
      responseBody = {'error': entry.value};
      await expectLater(
        OperationApi(
          token: token,
          identity: identity,
        ).deliverOrderItem(7, 21, 1),
        throwsA(
          isA<OperationApiException>()
              .having((error) => error.code, 'code', entry.value)
              .having((error) => error.statusCode, 'status', entry.key),
        ),
      );
    }
  });

  test('order commands reject quantities outside 1..99 locally', () async {
    final api = OperationApi(token: token, identity: identity);
    final before = requests.length;
    for (final quantity in [0, 100]) {
      await expectLater(
        api.addOrderItem(7, 5, quantity),
        throwsA(isA<RangeError>()),
      );
      await expectLater(
        api.deliverOrderItem(7, 21, quantity),
        throwsA(isA<RangeError>()),
      );
    }
    expect(requests.length, before);
  });

  test('maps geometry update 400, 403, 404 and 401 failures', () async {
    final cases = {
      400: 'VALIDATION_ERROR',
      403: 'HALL_FORBIDDEN',
      404: 'TABLE_NOT_FOUND',
      401: 'INVALID_SESSION',
    };
    for (final entry in cases.entries) {
      status = entry.key;
      responseBody = {'error': entry.value};
      await expectLater(
        OperationApi(
          token: token,
          identity: identity,
        ).updateTableGeometry(7, 11, x: 1),
        throwsA(
          isA<OperationApiException>()
              .having((error) => error.code, 'code', entry.value)
              .having((error) => error.statusCode, 'status', entry.key),
        ),
      );
    }

    status = 404;
    responseBody = {'error': 'WALL_NOT_FOUND'};
    await expectLater(
      OperationApi(
        token: token,
        identity: identity,
      ).updateWallGeometry(7, 5, x: 0),
      throwsA(
        isA<OperationApiException>()
            .having((error) => error.code, 'code', 'WALL_NOT_FOUND')
            .having((error) => error.statusCode, 'status', 404),
      ),
    );
  });

  Map<String, Object?> itemJson({
    int id = 21,
    int productId = 5,
    String name = 'Café',
    int unitValue = 3500,
    int quantity = 1,
    int delivered = 0,
    String? specifications,
    int? parentOrderItemId,
    List<int> removedIngredientIds = const [],
    String categoryName = 'Bebidas',
    bool categorySpecial = false,
  }) => {
    'id': id,
    'productId': productId,
    'name': name,
    'unitValue': unitValue,
    'quantity': quantity,
    'deliveredQuantity': delivered,
    'specifications': specifications,
    'parentOrderItemId': parentOrderItemId,
    'removedIngredientIds': removedIngredientIds,
    'categoryName': categoryName,
    'categorySpecial': categorySpecial,
  };

  Map<String, Object?> orderWithItems(
    List<Map<String, Object?>> items, {
    String? description,
  }) {
    final total = items.fold<int>(
      0,
      (sum, item) =>
          sum + (item['unitValue']! as int) * (item['quantity']! as int),
    );
    return {
      ...orderJson(quantity: 1),
      'description': description,
      'items': items,
      'total': total,
      'unassigned': total,
      'remaining': total,
    };
  }

  test(
    'products parse description, category, special flag and ingredients',
    () async {
      responseBody = {
        'hallId': 7,
        'products': [
          {
            'id': 5,
            'name': 'Café',
            'value': 3500,
            'description': '  Con leche  ',
            'categoryName': 'Bebidas calientes',
            'categorySpecial': true,
            'ingredients': [
              {'id': 2, 'name': 'Leche'},
              {'id': 3, 'name': 'Azúcar'},
            ],
          },
        ],
      };
      final product = (await OperationApi(
        token: token,
        identity: identity,
      ).products(7)).products.single;
      expect(product.description, 'Con leche');
      expect(product.categoryName, 'Bebidas calientes');
      expect(product.categorySpecial, isTrue);
      expect(product.ingredients.map((value) => '${value.id}:${value.name}'), [
        '2:Leche',
        '3:Azúcar',
      ]);
    },
  );

  test(
    'products accept old snapshots and reject malformed customization',
    () async {
      responseBody = {
        'hallId': 7,
        'products': [
          {'id': 5, 'name': 'Café', 'value': 3500},
        ],
      };
      final old = (await OperationApi(
        token: token,
        identity: identity,
      ).products(7)).products.single;
      expect(old.description, isNull);
      expect(old.categoryName, isEmpty);
      expect(old.categorySpecial, isFalse);
      expect(old.ingredients, isEmpty);

      final api = OperationApi(token: token, identity: identity);
      final valid = {
        'id': 5,
        'name': 'Café',
        'value': 3500,
        'description': 'Con leche',
        'categoryName': 'Bebidas',
        'categorySpecial': false,
        'ingredients': [
          {'id': 2, 'name': 'Leche'},
        ],
      };
      final cases = <Object?>[
        {
          'hallId': 7,
          'products': [
            {...valid, 'description': 7},
          ],
        },
        {
          'hallId': 7,
          'products': [
            {...valid, 'categoryName': 3},
          ],
        },
        {
          'hallId': 7,
          'products': [
            {...valid, 'categorySpecial': 'yes'},
          ],
        },
        {
          'hallId': 7,
          'products': [
            {
              ...valid,
              'ingredients': [
                {'id': 0, 'name': 'Leche'},
              ],
            },
          ],
        },
        {
          'hallId': 7,
          'products': [
            {
              ...valid,
              'ingredients': [
                {'id': 2, 'name': 9},
              ],
            },
          ],
        },
      ];
      for (final payload in cases) {
        responseBody = payload;
        await expectLater(
          api.products(7),
          throwsA(
            isA<OperationApiException>().having(
              (error) => error.code,
              'code',
              'INVALID_RESPONSE',
            ),
          ),
        );
      }
    },
  );

  test('orders parse note, line customization and parent hierarchy', () async {
    responseBody = {
      'hallId': 7,
      'ordersVersion': 1,
      'orders': [
        orderWithItems([
          itemJson(id: 21, quantity: 2, specifications: 'Sin hielo'),
          itemJson(
            id: 22,
            productId: 6,
            name: 'Extra queso',
            unitValue: 500,
            parentOrderItemId: 21,
            removedIngredientIds: [3],
            categorySpecial: true,
          ),
        ], description: '  Mesa junto a la ventana '),
      ],
    };
    final order = (await OperationApi(
      token: token,
      identity: identity,
    ).orders(7)).orders.single;
    expect(order.description, 'Mesa junto a la ventana');
    expect(order.items.first.specifications, 'Sin hielo');
    expect(order.items.first.removedIngredientIds, isEmpty);
    expect(order.items.last.parentOrderItemId, 21);
    expect(order.items.last.removedIngredientIds, [3]);
    expect(order.items.last.categorySpecial, isTrue);
  });

  test('orders accept old snapshots without v1.3 line fields', () async {
    responseBody = {
      'hallId': 7,
      'ordersVersion': 1,
      'orders': [orderJson()],
    };
    final order = (await OperationApi(
      token: token,
      identity: identity,
    ).orders(7)).orders.single;
    expect(order.description, isNull);
    final item = order.items.single;
    expect(item.specifications, isNull);
    expect(item.parentOrderItemId, isNull);
    expect(item.removedIngredientIds, isEmpty);
    expect(item.categoryName, isEmpty);
    expect(item.categorySpecial, isFalse);
  });

  test('orders reject malformed or incoherent customization', () async {
    final api = OperationApi(token: token, identity: identity);
    final parent = itemJson(id: 21);
    final special = itemJson(
      id: 22,
      productId: 6,
      parentOrderItemId: 21,
      categorySpecial: true,
    );
    final cases = <Object?>[
      {
        'hallId': 7,
        'ordersVersion': 1,
        'orders': [
          orderWithItems([
            {...parent, 'specifications': 'x' * 1001},
          ]),
        ],
      },
      {
        'hallId': 7,
        'ordersVersion': 1,
        'orders': [
          orderWithItems([
            {
              ...parent,
              'removedIngredientIds': [3, 3],
            },
          ]),
        ],
      },
      {
        'hallId': 7,
        'ordersVersion': 1,
        'orders': [
          orderWithItems([
            {
              ...parent,
              'removedIngredientIds': [0],
            },
          ]),
        ],
      },
      {
        'hallId': 7,
        'ordersVersion': 1,
        'orders': [
          orderWithItems([
            {...special, 'parentOrderItemId': 999},
          ]),
        ],
      },
      {
        'hallId': 7,
        'ordersVersion': 1,
        'orders': [
          orderWithItems([
            {...special, 'parentOrderItemId': null},
          ]),
        ],
      },
      {
        'hallId': 7,
        'ordersVersion': 1,
        'orders': [
          orderWithItems([
            {...parent, 'categorySpecial': true},
            {...special, 'parentOrderItemId': 21},
          ]),
        ],
      },
      {
        'hallId': 7,
        'ordersVersion': 1,
        'orders': [
          orderWithItems([
            {...parent, 'parentOrderItemId': 22},
            {...special, 'parentOrderItemId': 21},
          ]),
        ],
      },
    ];
    for (final payload in cases) {
      responseBody = payload;
      await expectLater(
        api.orders(7),
        throwsA(
          isA<OperationApiException>().having(
            (error) => error.code,
            'code',
            'INVALID_RESPONSE',
          ),
        ),
      );
    }
  });

  test('addOrderItem sends note, removed ingredients and parent', () async {
    responseBody = orderEnvelope();
    final api = OperationApi(token: token, identity: identity);
    await api.addOrderItem(
      7,
      6,
      2,
      specifications: '  Sin sal  ',
      removedIngredientIds: const [3, 2],
      parentItemId: 21,
    );
    expect(requests.last.method, 'POST');
    expect(requests.last.url.path, '/api/v1/operation/orders/7/items');
    expect(requestBody(requests.last), {
      'productId': 6,
      'quantity': 2,
      'specifications': 'Sin sal',
      'removedIngredientIds': [3, 2],
      'parentItemId': 21,
    });

    await api.addOrderItem(7, 5, 1, specifications: '   ');
    expect(requestBody(requests.last), {'productId': 5, 'quantity': 1});
  });

  test('addOrderItemsBatch sends the atomic batch with parentIndex', () async {
    responseBody = orderEnvelope();
    final api = OperationApi(token: token, identity: identity);
    await api.addOrderItemsBatch(7, const [
      OrderItemBatchEntry(
        productId: 5,
        quantity: 2,
        specifications: 'Sin hielo',
      ),
      OrderItemBatchEntry(
        productId: 6,
        quantity: 1,
        removedIngredientIds: [2],
        parentIndex: 0,
      ),
    ], description: '  Ventana  ');
    expect(requests.last.method, 'POST');
    expect(requests.last.url.path, '/api/v1/operation/orders/7/items/batch');
    expect(requestBody(requests.last), {
      'description': 'Ventana',
      'items': [
        {'productId': 5, 'quantity': 2, 'specifications': 'Sin hielo'},
        {
          'productId': 6,
          'quantity': 1,
          'removedIngredientIds': [2],
          'parentIndex': 0,
        },
      ],
    });
  });

  test('batch and line commands reject invalid local values', () async {
    final api = OperationApi(token: token, identity: identity);
    final before = requests.length;
    await expectLater(api.addOrderItemsBatch(7, const []), throwsArgumentError);
    await expectLater(
      api.addOrderItemsBatch(7, const [
        OrderItemBatchEntry(productId: 5, quantity: 1),
        OrderItemBatchEntry(productId: 6, quantity: 1, parentIndex: 2),
      ]),
      throwsArgumentError,
    );
    await expectLater(
      api.addOrderItem(7, 5, 1, specifications: 'x' * 1001),
      throwsArgumentError,
    );
    await expectLater(
      api.addOrderItem(7, 5, 1, removedIngredientIds: const [3, 3]),
      throwsArgumentError,
    );
    expect(requests.length, before);
  });

  test(
    'updateOrderItem sends only present fields and explicit clears',
    () async {
      responseBody = orderEnvelope();
      final api = OperationApi(token: token, identity: identity);
      await api.updateOrderItem(
        7,
        21,
        quantity: 3,
        specifications: 'Sin sal',
        removedIngredientIds: const [3],
        parentItemId: 20,
      );
      expect(requests.last.method, 'PATCH');
      expect(requests.last.url.path, '/api/v1/operation/orders/7/items/21');
      expect(requestBody(requests.last), {
        'quantity': 3,
        'specifications': 'Sin sal',
        'removedIngredientIds': [3],
        'parentItemId': 20,
      });

      await api.updateOrderItem(
        7,
        21,
        clearSpecifications: true,
        clearParent: true,
        removedIngredientIds: const [],
      );
      expect(requestBody(requests.last), {
        'specifications': null,
        'removedIngredientIds': <Object?>[],
        'parentItemId': null,
      });

      await expectLater(api.updateOrderItem(7, 21), throwsArgumentError);
    },
  );

  test('undoDelivery and order note use their dedicated routes', () async {
    responseBody = orderEnvelope();
    final api = OperationApi(token: token, identity: identity);
    await api.undoDelivery(7, 21);
    expect(requests.last.method, 'POST');
    expect(
      requests.last.url.path,
      '/api/v1/operation/orders/7/items/21/undo-delivery',
    );
    expect(requests.last.body, isEmpty);

    await api.updateOrderDescription(7, '  Ventana  ');
    expect(requests.last.method, 'PATCH');
    expect(requests.last.url.path, '/api/v1/operation/orders/7');
    expect(requestBody(requests.last), {'description': 'Ventana'});

    await api.updateOrderDescription(7, null);
    expect(requestBody(requests.last), {'description': null});
  });

  test('orderHistory sends UTC bounds and payment method', () async {
    final closed = orderJson(
      status: 'closed',
      closedAt: '2026-11-26T13:00:00Z',
      delivered: 2,
      payments: [paymentJson(amount: 7000)],
    );
    responseBody = {
      'hallId': 7,
      'orders': [closed],
    };
    final from = DateTime(2026, 11, 26, 8);
    final to = DateTime(2026, 11, 26, 16);
    final history = await OperationApi(
      token: token,
      identity: identity,
    ).orderHistory(7, limit: 20, from: from, to: to, paymentMethod: ' cash ');
    final uri = requests.last.url;
    expect(uri.path, '/api/v1/operation/halls/7/orders/history');
    expect(uri.queryParameters['limit'], '20');
    expect(uri.queryParameters['from'], from.toUtc().toIso8601String());
    expect(uri.queryParameters['to'], to.toUtc().toIso8601String());
    expect(uri.queryParameters['paymentMethod'], 'cash');
    expect(history.orders.single.id, 7);

    final api = OperationApi(token: token, identity: identity);
    final before = requests.length;
    await expectLater(
      api.orderHistory(7, from: to, to: from),
      throwsArgumentError,
    );
    await expectLater(
      api.orderHistory(7, paymentMethod: 'x' * 41),
      throwsArgumentError,
    );
    expect(requests.length, before);
  });
}
