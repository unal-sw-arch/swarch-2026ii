import 'dart:convert';

import 'package:device_auth/device_auth.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:restaurante_admin/services/admin_api.dart';
import 'package:restaurante_admin/services/admin_identity.dart';
import 'package:restaurante_admin/services/admin_session_store.dart';
import 'package:restaurante_admin/services/operation_api/operation_api.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late List<http.Request> requests;
  late IdentityClient identity;
  late String token;
  late int status;
  late Object? responseBody;

  Map<String, Object?> orderJson({
    int id = 8,
    int hallId = 1,
    int? tableId = 3,
    bool external = false,
    String? customerName,
    String status = 'closed',
    int total = 8000,
    String? closedAt = '2026-11-26T13:00:00Z',
  }) {
    final closed = status == 'closed';
    return {
      'id': id,
      'hallId': hallId,
      'tableId': tableId,
      'external': external,
      'customerName': customerName,
      'status': status,
      'openedBy': 9,
      'openedAt': '2026-11-26T12:00:00Z',
      'closedAt': closed ? closedAt : null,
      'items': [
        {
          'id': id * 10 + 1,
          'productId': 5,
          'name': 'Café',
          'unitValue': total,
          'quantity': 1,
          'deliveredQuantity': 1,
        },
      ],
      'total': total,
      'payments': closed
          ? [
              {
                'id': id * 100 + 1,
                'method': 'cash',
                'amount': total,
                'createdBy': 9,
                'createdAt': closedAt ?? '2026-11-26T13:00:00Z',
              },
            ]
          : <Object>[],
      'totalPaid': closed ? total : 0,
      'remaining': closed ? 0 : total,
    };
  }

  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({});
    requests = [];
    status = 200;
    responseBody = const {'halls': <Object>[]};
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
              'token': 'operation-token',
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
    expect(request.headers['X-Prometeo-Client'], 'admin');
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

  test(
    'versions requests the hall route with fresh DPoP and typed versions',
    () async {
      responseBody = {
        'hallId': 7,
        'layoutVersion': 12,
        'permissionsVersion': 3,
        'ordersVersion': 5,
      };
      final api = OperationApi(token: token, identity: identity);
      final versions = await api.versions(7);
      expect(versions.hallId, 7);
      expect(versions.layoutVersion, 12);
      expect(versions.permissionsVersion, 3);
      expect(versions.ordersVersion, 5);
      final first = requests.last.headers['DPoP'];
      await api.versions(7);
      expect(requests.last.url.path, '/api/v1/operation/halls/7/versions');
      expect(requests.last.method, 'GET');
      expect(requests.last.headers['Authorization'], 'DPoP $token');
      expect(requests.last.headers['DPoP'], isNot(first));
      expect(
        dpopClaims(requests.last)['htu'],
        'https://localhost:8443/api/v1/operation/halls/7/versions',
      );
    },
  );

  test('versions rejects an inconsistent hall id', () async {
    responseBody = {
      'hallId': 8,
      'layoutVersion': 12,
      'permissionsVersion': 3,
      'ordersVersion': 5,
    };
    await expectLater(
      OperationApi(token: token, identity: identity).versions(7),
      throwsA(isA<OperationApiException>()),
    );
  });

  for (final code in [403, 404]) {
    test('versions preserves HTTP $code and its domain error', () async {
      status = code;
      responseBody = {
        'error': code == 403 ? 'HALL_FORBIDDEN' : 'HALL_NOT_FOUND',
      };
      await expectLater(
        OperationApi(token: token, identity: identity).versions(7),
        throwsA(
          isA<OperationApiException>().having(
            (error) => error.statusCode,
            'status',
            code,
          ),
        ),
      );
    });
  }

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
        responseBody = payload is Map<String, dynamic>
            ? {'layoutVersion': 7, 'permissionsVersion': 2, ...payload}
            : payload;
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

  test(
    'activities requests the limit and parses strict entries in UTC',
    () async {
      responseBody = {
        'activities': [
          {
            'id': 12,
            'authorId': 4,
            'author': 'Administrator',
            'type': 'Pedidos',
            'modification': 'Cerró el pedido 8',
            'hallId': 3,
            'createdAt': '2026-11-26T14:00:00+02:00',
          },
          {
            'id': 11,
            'authorId': 5,
            'author': 'System',
            'type': 'Catálogo',
            'modification': 'Actualizó un producto',
            'hallId': null,
            'createdAt': '2026-11-26T12:00:00Z',
          },
        ],
      };

      final entries = await OperationApi(
        token: token,
        identity: identity,
      ).activities(limit: 25);

      expect(entries.map((entry) => entry.id), [12, 11]);
      expect(entries.first.authorId, 4);
      expect(entries.first.author, 'Administrator');
      expect(entries.first.type, 'Pedidos');
      expect(entries.first.modification, 'Cerró el pedido 8');
      expect(entries.first.hallId, 3);
      expect(entries.first.createdAt.isUtc, isTrue);
      expect(entries.first.createdAt, DateTime.utc(2026, 11, 26, 12));
      expect(entries.last.hallId, isNull);

      final request = requests.last;
      expect(request.method, 'GET');
      expect(request.url.path, '/api/v1/operation/activities');
      expect(request.url.queryParameters, {'limit': '25'});
      expect(
        dpopClaims(request)['htu'],
        'https://localhost:8443/api/v1/operation/activities',
      );

      responseBody = {'activities': <Object>[]};
      expect(
        await OperationApi(token: token, identity: identity).activities(),
        isEmpty,
      );
      expect(requests.last.url.queryParameters, {'limit': '100'});
    },
  );

  test('activities rejects malformed 200 payloads', () async {
    final valid = {
      'id': 12,
      'authorId': 4,
      'author': 'Administrator',
      'type': 'Pedidos',
      'modification': 'Cerró el pedido 8',
      'hallId': 3,
      'createdAt': '2026-11-26T12:00:00Z',
    };
    final cases = <Object?>[
      'not json',
      <Object>[],
      <String, Object?>{},
      {'activities': 'none'},
      {
        'activities': [
          {...valid, 'id': 0},
        ],
      },
      {
        'activities': [
          {...valid, 'authorId': -1},
        ],
      },
      {
        'activities': [
          {...valid, 'author': '  '},
        ],
      },
      {
        'activities': [
          {...valid, 'type': ''},
        ],
      },
      {
        'activities': [
          {...valid, 'modification': ''},
        ],
      },
      {
        'activities': [
          {...valid, 'hallId': 0},
        ],
      },
      {
        'activities': [
          {...valid, 'createdAt': 'not a date'},
        ],
      },
    ];
    for (final payload in cases) {
      responseBody = payload;
      await expectLater(
        OperationApi(token: token, identity: identity).activities(),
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

  test('activities validates the limit before sending', () async {
    requests.clear();
    for (final limit in [0, -1, 101]) {
      await expectLater(
        OperationApi(token: token, identity: identity).activities(limit: limit),
        throwsArgumentError,
      );
    }
    expect(requests, isEmpty);
  });

  test('historySummary reads the exact route and parses counts', () async {
    responseBody = {'hallId': 7, 'waiting': 2, 'eating': 1, 'closed': 9};

    final summary = await OperationApi(
      token: token,
      identity: identity,
    ).historySummary(7);

    expect(summary.hallId, 7);
    expect(summary.waiting, 2);
    expect(summary.eating, 1);
    expect(summary.closed, 9);
    final request = requests.last;
    expect(request.method, 'GET');
    expect(
      request.url.toString(),
      'https://localhost:8443/api/v1/operation/halls/7/orders/history/summary',
    );
    expect(dpopClaims(request)['htm'], 'GET');
  });

  test(
    'historySummary rejects an inconsistent hall and invalid counts',
    () async {
      final cases = <Object?>[
        {'hallId': 8, 'waiting': 0, 'eating': 0, 'closed': 0},
        {'hallId': 7, 'waiting': -1, 'eating': 0, 'closed': 0},
        {'hallId': 7, 'waiting': 0, 'eating': '1', 'closed': 0},
        {'hallId': 7, 'waiting': 0, 'eating': 0},
      ];
      for (final payload in cases) {
        responseBody = payload;
        await expectLater(
          OperationApi(token: token, identity: identity).historySummary(7),
          throwsA(isA<OperationApiException>()),
        );
      }
      await expectLater(
        OperationApi(token: token, identity: identity).historySummary(0),
        throwsArgumentError,
      );
    },
  );

  test('history sends status and limit and accepts open orders', () async {
    responseBody = {
      'hallId': 7,
      'orders': [
        orderJson(id: 9, hallId: 7, status: 'waiting', total: 3500),
        orderJson(
          id: 8,
          hallId: 7,
          status: 'closed',
          external: true,
          tableId: null,
          customerName: 'Ana',
        ),
      ],
    };

    final history = await OperationApi(
      token: token,
      identity: identity,
    ).history(7, limit: 20, status: 'all');

    expect(history.hallId, 7);
    expect(history.orders.map((order) => order.id), [9, 8]);
    expect(history.orders.first.isWaiting, isTrue);
    expect(history.orders.last.isClosed, isTrue);
    final request = requests.last;
    expect(request.method, 'GET');
    expect(request.url.path, '/api/v1/operation/halls/7/orders/history');
    expect(request.url.query, 'status=all&limit=20');
    expect(
      dpopClaims(request)['htu'],
      'https://localhost:8443/api/v1/operation/halls/7/orders/history',
    );
  });

  test(
    'history filters by each status and rejects invalid arguments',
    () async {
      final api = OperationApi(token: token, identity: identity);
      for (final status in ['waiting', 'eating', 'closed', 'all']) {
        responseBody = {'hallId': 7, 'orders': <Object>[]};
        await api.history(7, status: status);
        expect(requests.last.url.queryParameters, {
          'status': status,
          'limit': '50',
        });
      }

      requests.clear();
      for (final status in ['', 'pending', 'ALL']) {
        await expectLater(api.history(7, status: status), throwsArgumentError);
      }
      for (final limit in [0, 201]) {
        await expectLater(api.history(7, limit: limit), throwsArgumentError);
      }
      await expectLater(api.history(0), throwsArgumentError);
      expect(requests, isEmpty);
    },
  );

  test(
    'orderHistory still keeps only closed orders and its old query',
    () async {
      responseBody = {
        'hallId': 7,
        'orders': [orderJson(id: 8, hallId: 7)],
      };
      final history = await OperationApi(
        token: token,
        identity: identity,
      ).orderHistory(7);
      expect(history.orders.single.isClosed, isTrue);
      expect(requests.last.url.queryParameters, {'limit': '50'});

      responseBody = {
        'hallId': 7,
        'orders': [orderJson(id: 9, hallId: 7, status: 'waiting')],
      };
      await expectLater(
        OperationApi(token: token, identity: identity).orderHistory(7),
        throwsA(
          isA<OperationApiException>().having(
            (error) => error.code,
            'code',
            'INVALID_RESPONSE',
          ),
        ),
      );
    },
  );

  test('uses the shared administrative identity client', () {
    expect(OperationApi(token: token).identity, same(adminIdentity));
  });

  test(
    'updateTableGeometry PATCHes only the supplied fields with DPoP',
    () async {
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

      expect(jsonDecode(requests.last.body), {'x': 12.5, 'width': 80});
      expect(requests.last.method, 'PATCH');
      expect(
        requests.last.url.toString(),
        'https://localhost:8443/api/v1/operation/halls/7/tables/11',
      );
      expect(requests.last.headers['Content-Type'], 'application/json');
      expect(requests.last.headers['Authorization'], 'DPoP $token');
      expect(requests.last.headers['Authorization'], isNot(contains('Bearer')));
      final claims = dpopClaims(requests.last);
      expect(claims['htm'], 'PATCH');
      expect(
        claims['htu'],
        'https://localhost:8443/api/v1/operation/halls/7/tables/11',
      );
      expect(claims['ath'], isNotEmpty);

      expect(update.layoutVersion, 5);
      expect(update.table.id, 11);
      expect(update.table.identifier, 'M1');
      expect(update.table.x, 12.5);
      expect(update.table.y, 20.5);
      expect(update.table.width, 80);
      expect(update.table.height, 40);
      expect(update.table.rotation, 90);
    },
  );

  test(
    'updateTableGeometry includes the optional version when known',
    () async {
      responseBody = {
        'table': {
          'id': 11,
          'identifier': 'M1',
          'x': 12.5,
          'y': 20.5,
          'width': 30,
          'height': 40,
          'rotation': 90,
        },
        'layoutVersion': 6,
      };

      await OperationApi(
        token: token,
        identity: identity,
      ).updateTableGeometry(7, 11, x: 12.5, version: 4);

      expect(jsonDecode(requests.last.body), {'x': 12.5, 'version': 4});
    },
  );

  test(
    'updateWallGeometry PATCHes the wall route and parses the version',
    () async {
      responseBody = {
        'wall': {
          'id': 5,
          'x': 1,
          'y': 2,
          'width': 250,
          'height': 10,
          'rotation': 0,
        },
        'layoutVersion': 9,
      };

      final update = await OperationApi(
        token: token,
        identity: identity,
      ).updateWallGeometry(7, 5, width: 250);

      expect(jsonDecode(requests.last.body), {'width': 250});
      expect(requests.last.method, 'PATCH');
      expect(
        requests.last.url.toString(),
        'https://localhost:8443/api/v1/operation/halls/7/walls/5',
      );
      expect(dpopClaims(requests.last)['htm'], 'PATCH');
      expect(update.layoutVersion, 9);
      expect(update.wall.id, 5);
      expect(update.wall.width, 250);
    },
  );

  test('malformed geometry update payloads are rejected', () async {
    final validTable = {
      'id': 11,
      'identifier': 'M1',
      'x': 1,
      'y': 2,
      'width': 3,
      'height': 4,
      'rotation': 0,
    };
    final validWall = {
      'id': 5,
      'x': 1,
      'y': 2,
      'width': 3,
      'height': 4,
      'rotation': 0,
    };
    final cases = <Object?>[
      <Object>[],
      {'table': validTable},
      {'layoutVersion': 5},
      {'table': validTable, 'layoutVersion': '5'},
      {
        'table': {...validTable, 'x': '1'},
        'layoutVersion': 5,
      },
      {'wall': validWall, 'layoutVersion': null},
      {
        'wall': {...validWall, 'rotation': true},
        'layoutVersion': 5,
      },
    ];

    for (final payload in cases) {
      responseBody = payload;
      final api = OperationApi(token: token, identity: identity);
      final expectsTable = payload is Map && payload.containsKey('table');
      await expectLater(
        expectsTable
            ? api.updateTableGeometry(7, 11, x: 1)
            : api.updateWallGeometry(7, 5, x: 1),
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

  test('geometry updates keep the server error codes and statuses', () async {
    final cases = {
      400: 'VALIDATION_ERROR',
      401: 'INVALID_SESSION',
      403: 'ADMIN_REQUIRED',
      404: 'TABLE_NOT_FOUND',
      409: 'RESOURCE_IN_USE',
      503: 'DATABASE_UNAVAILABLE',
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
      ).updateWallGeometry(7, 5, x: 1),
      throwsA(
        isA<OperationApiException>()
            .having((error) => error.code, 'code', 'WALL_NOT_FOUND')
            .having((error) => error.code, 'code', isNot('HALL_FORBIDDEN'))
            .having((error) => error.statusCode, 'status', 404),
      ),
    );
  });

  test('createHall POSTs the name and parses the 201 summary', () async {
    status = 201;
    responseBody = {'id': 9, 'name': 'Nueva sala', 'hidden': false};

    final hall = await OperationApi(
      token: token,
      identity: identity,
    ).createHall('Nueva sala');

    expect(hall.id, 9);
    expect(hall.name, 'Nueva sala');
    expect(hall.hidden, isFalse);
    final request = requests.last;
    expect(request.method, 'POST');
    expect(
      request.url.toString(),
      'https://localhost:8443/api/v1/operation/halls',
    );
    expect(jsonDecode(request.body), {'name': 'Nueva sala'});
    expect(request.headers['Authorization'], 'DPoP $token');
    expect(request.headers['Authorization'], isNot(contains('Bearer')));
    final claims = dpopClaims(request);
    expect(claims['htm'], 'POST');
    expect(claims['htu'], 'https://localhost:8443/api/v1/operation/halls');
    expect(claims['ath'], isNotEmpty);
  });

  test('setHallHidden PATCHes hidden and parses the 200 summary', () async {
    responseBody = {'id': 7, 'name': 'Salón', 'hidden': true};

    final hall = await OperationApi(
      token: token,
      identity: identity,
    ).setHallHidden(7, true);

    expect(hall.id, 7);
    expect(hall.hidden, isTrue);
    final request = requests.last;
    expect(request.method, 'PATCH');
    expect(
      request.url.toString(),
      'https://localhost:8443/api/v1/operation/halls/7',
    );
    expect(jsonDecode(request.body), {'hidden': true});
    expect(dpopClaims(request)['htm'], 'PATCH');
  });

  test('employees GETs and parses the ordered userIds list', () async {
    responseBody = {
      'userIds': [3, 9, 12],
    };

    final userIds = await OperationApi(
      token: token,
      identity: identity,
    ).employees(7);

    expect(userIds, [3, 9, 12]);
    final request = requests.last;
    expect(request.method, 'GET');
    expect(
      request.url.toString(),
      'https://localhost:8443/api/v1/operation/halls/7/employees',
    );
    expect(dpopClaims(request)['htm'], 'GET');
    expect(dpopClaims(request)['ath'], isNotEmpty);
  });

  test('employees accepts an empty list', () async {
    responseBody = {'userIds': <Object>[]};
    expect(
      await OperationApi(token: token, identity: identity).employees(7),
      isEmpty,
    );
  });

  test('employees rejects malformed payloads', () async {
    final cases = <Object?>[
      'not json',
      <Object>[],
      <String, Object?>{},
      {'userIds': null},
      {'userIds': '3'},
      {
        'userIds': [3, '9'],
      },
      {
        'userIds': [3, 4.5],
      },
    ];

    for (final payload in cases) {
      responseBody = payload;
      await expectLater(
        OperationApi(token: token, identity: identity).employees(7),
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

  test('employeeAssignments GETs and parses userIds with hallIds', () async {
    responseBody = {
      'employees': [
        {
          'userId': 3,
          'hallIds': [7, 9],
        },
        {'userId': 12, 'hallIds': <int>[]},
      ],
    };

    final assignments = await OperationApi(
      token: token,
      identity: identity,
    ).employeeAssignments();

    expect(assignments.keys, [3, 12]);
    expect(assignments[3], [7, 9]);
    expect(assignments[12], isEmpty);
    final request = requests.last;
    expect(request.method, 'GET');
    expect(
      request.url.toString(),
      'https://localhost:8443/api/v1/operation/employees',
    );
    expect(dpopClaims(request)['htm'], 'GET');
    expect(dpopClaims(request)['ath'], isNotEmpty);
  });

  test('employeeAssignments rejects malformed payloads', () async {
    final cases = <Object?>[
      'not json',
      <Object>[],
      <String, Object?>{},
      {'employees': null},
      {'employees': '3'},
      {
        'employees': [
          {'userId': 3, 'hallIds': '7'},
        ],
      },
      {
        'employees': [
          {
            'userId': 3,
            'hallIds': [7, '9'],
          },
        ],
      },
      {
        'employees': [
          {
            'userId': 0,
            'hallIds': [7],
          },
        ],
      },
      {
        'employees': [
          {
            'userId': 3,
            'hallIds': [7, 7],
          },
        ],
      },
      {
        'employees': [
          {
            'userId': 3,
            'hallIds': [7],
          },
          {
            'userId': 3,
            'hallIds': [9],
          },
        ],
      },
    ];

    for (final payload in cases) {
      responseBody = payload;
      await expectLater(
        OperationApi(token: token, identity: identity).employeeAssignments(),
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

  test('employeeAssignments keeps the server error code', () async {
    status = 403;
    responseBody = {'error': 'ADMIN_REQUIRED'};

    await expectLater(
      OperationApi(token: token, identity: identity).employeeAssignments(),
      throwsA(
        isA<OperationApiException>()
            .having((error) => error.code, 'code', 'ADMIN_REQUIRED')
            .having((error) => error.statusCode, 'status', 403),
      ),
    );
  });

  test('assignEmployee POSTs userId and accepts 204', () async {
    status = 204;
    responseBody = '';

    await OperationApi(token: token, identity: identity).assignEmployee(7, 9);

    final request = requests.last;
    expect(request.method, 'POST');
    expect(
      request.url.toString(),
      'https://localhost:8443/api/v1/operation/halls/7/employees',
    );
    expect(jsonDecode(request.body), {'userId': 9});
    expect(request.headers['Authorization'], 'DPoP $token');
    expect(dpopClaims(request)['htm'], 'POST');
  });

  test('removeEmployee DELETEs the assignment and accepts 204', () async {
    status = 204;
    responseBody = '';

    await OperationApi(token: token, identity: identity).removeEmployee(7, 9);

    final request = requests.last;
    expect(request.method, 'DELETE');
    expect(
      request.url.toString(),
      'https://localhost:8443/api/v1/operation/halls/7/employees/9',
    );
    expect(dpopClaims(request)['htm'], 'DELETE');
  });

  test('createHall rejects malformed 201 payloads', () async {
    final valid = {'id': 9, 'name': 'Nueva', 'hidden': false};
    final cases = <Object?>[
      <Object>[],
      <String, Object?>{},
      {...valid, 'id': '9'},
      {...valid, 'name': 9},
      {...valid, 'hidden': null},
    ];

    for (final payload in cases) {
      status = 201;
      responseBody = payload;
      await expectLater(
        OperationApi(token: token, identity: identity).createHall('Nueva'),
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

  test('management calls keep the server error codes and statuses', () async {
    final calls = <(int, String, Future<void> Function(OperationApi))>[
      (400, 'VALIDATION_ERROR', (api) => api.createHall('')),
      (403, 'ADMIN_REQUIRED', (api) => api.setHallHidden(7, true)),
      (404, 'HALL_NOT_FOUND', (api) => api.employees(7)),
      (409, 'HALL_EXISTS', (api) => api.createHall('Salón')),
      (400, 'INVALID_JSON', (api) => api.assignEmployee(7, 9)),
      (404, 'HALL_NOT_FOUND', (api) => api.removeEmployee(7, 9)),
    ];

    for (final (statusCode, code, call) in calls) {
      status = statusCode;
      responseBody = {'error': code};
      await expectLater(
        call(OperationApi(token: token, identity: identity)),
        throwsA(
          isA<OperationApiException>()
              .having((error) => error.code, 'code', code)
              .having((error) => error.statusCode, 'status', statusCode),
        ),
      );
    }
  });

  test('createTable POSTs strict geometry and parses 201', () async {
    status = 201;
    responseBody = {
      'id': 11,
      'identifier': 'M1',
      'x': 1.5,
      'y': 2,
      'width': 80,
      'height': 40,
      'rotation': 90,
    };

    final table = await OperationApi(token: token, identity: identity)
        .createTable(
          7,
          identifier: ' M1 ',
          x: 1.5,
          y: 2,
          width: 80,
          height: 40,
          rotation: 90,
        );

    expect(table.id, 11);
    expect(table.identifier, 'M1');
    expect(table.rotation, 90);
    final request = requests.last;
    expect(request.method, 'POST');
    expect(
      request.url.toString(),
      'https://localhost:8443/api/v1/operation/halls/7/tables',
    );
    expect(jsonDecode(request.body), {
      'identifier': 'M1',
      'x': 1.5,
      'y': 2,
      'width': 80,
      'height': 40,
      'rotation': 90,
    });
    expect(request.headers['Authorization'], 'DPoP $token');
    expect(dpopClaims(request)['htm'], 'POST');
    expect(
      dpopClaims(request)['htu'],
      'https://localhost:8443/api/v1/operation/halls/7/tables',
    );
  });

  test('createTable validates identifiers and geometry locally', () async {
    requests.clear();
    final api = OperationApi(token: token, identity: identity);
    await expectLater(
      api.createTable(0, identifier: 'M1', x: 0, y: 0, width: 1, height: 1),
      throwsArgumentError,
    );
    await expectLater(
      api.createTable(7, identifier: '   ', x: 0, y: 0, width: 1, height: 1),
      throwsArgumentError,
    );
    await expectLater(
      api.createTable(
        7,
        identifier: 'M\u00001',
        x: 0,
        y: 0,
        width: 1,
        height: 1,
      ),
      throwsArgumentError,
    );
    await expectLater(
      api.createTable(7, identifier: 'M1', x: 0, y: 0, width: 0, height: 1),
      throwsArgumentError,
    );
    await expectLater(
      api.createTable(7, identifier: 'M1', x: 0, y: 0, width: 1, height: -1),
      throwsArgumentError,
    );
    await expectLater(
      api.createTable(
        7,
        identifier: 'M1',
        x: double.nan,
        y: 0,
        width: 1,
        height: 1,
      ),
      throwsArgumentError,
    );
    await expectLater(
      api.createTable(
        7,
        identifier: 'M1',
        x: 0,
        y: 0,
        width: 1,
        height: 1,
        rotation: 360,
      ),
      throwsArgumentError,
    );
    expect(requests, isEmpty);
  });

  test('createWall POSTs geometry without identifier and parses 201', () async {
    status = 201;
    responseBody = {
      'id': 5,
      'x': 0,
      'y': 0,
      'width': 200,
      'height': 10,
      'rotation': 0,
    };

    final wall = await OperationApi(
      token: token,
      identity: identity,
    ).createWall(7, x: 0, y: 0, width: 200, height: 10);

    expect(wall.id, 5);
    final request = requests.last;
    expect(request.method, 'POST');
    expect(request.url.path, '/api/v1/operation/halls/7/walls');
    expect(jsonDecode(request.body), {
      'x': 0.0,
      'y': 0.0,
      'width': 200.0,
      'height': 10.0,
    });
    expect(dpopClaims(request)['htm'], 'POST');
  });

  test('createGroup POSTs the visible identifier and parses 201', () async {
    status = 201;
    responseBody = {'id': 3, 'visibleIdentifier': 'G1', 'tableIds': <Object>[]};

    final group = await OperationApi(
      token: token,
      identity: identity,
    ).createGroup(7, ' G1 ');

    expect(group.id, 3);
    expect(group.visibleIdentifier, 'G1');
    expect(group.tableIds, isEmpty);
    final request = requests.last;
    expect(request.method, 'POST');
    expect(request.url.path, '/api/v1/operation/halls/7/groups');
    expect(jsonDecode(request.body), {'visibleIdentifier': 'G1'});
    expect(dpopClaims(request)['htm'], 'POST');
  });

  test('createGroup rejects an empty visible identifier locally', () async {
    requests.clear();
    await expectLater(
      OperationApi(token: token, identity: identity).createGroup(7, '  '),
      throwsArgumentError,
    );
    expect(requests, isEmpty);
  });

  test(
    'structural deletes and group links accept 204 on exact routes',
    () async {
      status = 204;
      responseBody = '';
      final api = OperationApi(token: token, identity: identity);

      await api.deleteTable(7, 11);
      expect(requests.last.method, 'DELETE');
      expect(
        requests.last.url.toString(),
        'https://localhost:8443/api/v1/operation/halls/7/tables/11',
      );

      await api.deleteWall(7, 5);
      expect(requests.last.method, 'DELETE');
      expect(
        requests.last.url.toString(),
        'https://localhost:8443/api/v1/operation/halls/7/walls/5',
      );

      await api.deleteGroup(7, 3);
      expect(requests.last.method, 'DELETE');
      expect(
        requests.last.url.toString(),
        'https://localhost:8443/api/v1/operation/halls/7/groups/3',
      );

      await api.addTableToGroup(7, 3, 11);
      expect(requests.last.method, 'POST');
      expect(
        requests.last.url.toString(),
        'https://localhost:8443/api/v1/operation/halls/7/groups/3/tables',
      );
      expect(jsonDecode(requests.last.body), {'tableId': 11});

      await api.removeTableFromGroup(7, 3, 11);
      expect(requests.last.method, 'DELETE');
      expect(
        requests.last.url.toString(),
        'https://localhost:8443/api/v1/operation/halls/7/groups/3/tables/11',
      );
    },
  );

  test('structural calls validate positive ids before sending', () async {
    requests.clear();
    final api = OperationApi(token: token, identity: identity);
    final calls = <Future<void> Function()>[
      () => api.deleteTable(0, 11),
      () => api.deleteWall(7, 0),
      () => api.deleteGroup(7, 0),
      () => api.addTableToGroup(7, 0, 11),
      () => api.addTableToGroup(7, 3, 0),
      () => api.removeTableFromGroup(7, 0, 11),
    ];
    for (final call in calls) {
      await expectLater(Future.sync(call), throwsArgumentError);
    }
    expect(requests, isEmpty);
  });

  test('malformed structural create payloads are rejected', () async {
    final validTable = {
      'id': 11,
      'identifier': 'M1',
      'x': 1,
      'y': 2,
      'width': 3,
      'height': 4,
      'rotation': 0,
    };
    final cases = <Object?>[
      <Object>[],
      {...validTable, 'x': '1'},
      {...validTable, 'rotation': null},
    ];
    for (final payload in cases) {
      status = 201;
      responseBody = payload;
      await expectLater(
        OperationApi(
          token: token,
          identity: identity,
        ).createTable(7, identifier: 'M1', x: 1, y: 2, width: 3, height: 4),
        throwsA(
          isA<OperationApiException>().having(
            (error) => error.code,
            'code',
            'INVALID_RESPONSE',
          ),
        ),
      );
    }

    status = 201;
    responseBody = {'id': 3, 'visibleIdentifier': 'G1', 'tableIds': 'none'};
    await expectLater(
      OperationApi(token: token, identity: identity).createGroup(7, 'G1'),
      throwsA(
        isA<OperationApiException>().having(
          (error) => error.code,
          'code',
          'INVALID_RESPONSE',
        ),
      ),
    );
  });

  test('structural calls keep server error codes and statuses', () async {
    final calls = <(int, String, Future<void> Function(OperationApi))>[
      (
        400,
        'VALIDATION_ERROR',
        (api) async {
          await api.createWall(7, x: 0, y: 0, width: 1, height: 1);
        },
      ),
      (403, 'ADMIN_REQUIRED', (api) => api.deleteTable(7, 11)),
      (404, 'TABLE_NOT_FOUND', (api) => api.deleteTable(7, 11)),
      (404, 'WALL_NOT_FOUND', (api) => api.deleteWall(7, 5)),
      (404, 'GROUP_NOT_FOUND', (api) => api.deleteGroup(7, 3)),
      (
        409,
        'TABLE_EXISTS',
        (api) async {
          await api.createTable(
            7,
            identifier: 'M1',
            x: 0,
            y: 0,
            width: 1,
            height: 1,
          );
        },
      ),
      (
        409,
        'GROUP_EXISTS',
        (api) async {
          await api.createGroup(7, 'G1');
        },
      ),
      (409, 'RESOURCE_IN_USE', (api) => api.addTableToGroup(7, 3, 11)),
      (
        503,
        'DATABASE_UNAVAILABLE',
        (api) => api.removeTableFromGroup(7, 3, 11),
      ),
    ];

    for (final (statusCode, code, call) in calls) {
      status = statusCode;
      responseBody = {'error': code};
      await expectLater(
        call(OperationApi(token: token, identity: identity)),
        throwsA(
          isA<OperationApiException>()
              .having((error) => error.code, 'code', code)
              .having((error) => error.statusCode, 'status', statusCode),
        ),
      );
    }
  });
}
