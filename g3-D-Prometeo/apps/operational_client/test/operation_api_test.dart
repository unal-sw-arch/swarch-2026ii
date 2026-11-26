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
      };
      final versions = await OperationApi(
        token: token,
        identity: identity,
      ).versions(7);
      expect(versions.hallId, 7);
      expect(versions.layoutVersion, 12);
      expect(versions.permissionsVersion, 3);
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
}
