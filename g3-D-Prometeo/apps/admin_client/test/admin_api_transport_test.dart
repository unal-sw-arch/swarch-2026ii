import 'dart:convert';

import 'package:device_auth/device_auth.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:restaurante_admin/services/admin_api.dart';
import 'package:restaurante_admin/services/admin_session_store.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late List<http.Request> requests;
  late IdentityClient identity;
  late String token;
  late Map<String, Object?> responses;
  late Map<String, int> statuses;
  late int status;

  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({});
    requests = [];
    status = 200;
    responses = {};
    statuses = {};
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
              'token': 'admin-transport-token',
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
        final body = responses[request.url.path];
        return http.Response(
          jsonEncode(body),
          statuses[request.url.path] ?? status,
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
    'getAdminOverview uses ReportsApi.overview and maps the metrics',
    () async {
      responses['/api/v1/reports/overview'] = {
        'period': 'month',
        'range': 6,
        'salesToday': 42000,
        'tipToday': 800,
        'ordersToday': 6,
        'averageTicket': 7000,
        'points': [
          {'label': 'Oct', 'value': 12000},
          {'label': 'Nov', 'value': 30000},
        ],
        'topProduct': {'name': 'Café', 'value': 14000, 'quantity': 4},
        'categories': [
          {'name': 'Bebidas', 'value': 14000},
        ],
      };

      final metrics = await getAdminOverview(
        token,
        period: 'month',
        range: 6,
        identity: identity,
      );

      expect(metrics.salesToday, 42000);
      expect(metrics.tipToday, 800);
      expect(metrics.ordersToday, 6);
      expect(metrics.averageTicket, 7000);
      expect(metrics.points.map((point) => point.label), ['Oct', 'Nov']);
      expect(metrics.points.map((point) => point.value), [12000, 30000]);
      expect(metrics.topProduct?.name, 'Café');
      expect(metrics.topProduct?.quantity, 4);
      expect(metrics.categories.single.name, 'Bebidas');
      expect(metrics.categories.single.value, 14000);

      final request = requests.last;
      expect(request.method, 'GET');
      expect(request.url.path, '/api/v1/reports/overview');
      expect(request.url.query, 'period=month&range=6');
      expect(request.headers['Authorization'], 'DPoP $token');
      expect(
        dpopClaims(request)['htu'],
        'https://localhost:8443/api/v1/reports/overview',
      );
    },
  );

  test('getAdminOverview defaults a missing tipToday to zero', () async {
    responses['/api/v1/reports/overview'] = {
      'period': 'day',
      'range': 7,
      'salesToday': 42000,
      'ordersToday': 6,
      'averageTicket': 7000,
      'points': <Object>[],
      'topProduct': null,
      'categories': <Object>[],
    };

    final metrics = await getAdminOverview(token, identity: identity);

    expect(metrics.salesToday, 42000);
    expect(metrics.tipToday, 0);
  });

  test(
    'getAdminActivities uses OperationApi.activities and maps entries',
    () async {
      responses['/api/v1/operation/activities'] = {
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

      final activities = await getAdminActivities(token, identity: identity);

      expect(activities.map((entry) => entry.id), [12, 11]);
      expect(activities.first.author, 'Administrator');
      expect(activities.first.type, 'Pedidos');
      expect(activities.first.modification, 'Cerró el pedido 8');
      expect(activities.first.roomId, 3);
      expect(activities.first.createdAt.isUtc, isTrue);
      expect(activities.first.createdAt, DateTime.utc(2026, 11, 26, 12));
      expect(activities.last.roomId, isNull);

      final request = requests.last;
      expect(request.url.path, '/api/v1/operation/activities');
      expect(request.url.query, 'limit=100');
      expect(request.headers['Authorization'], 'DPoP $token');
    },
  );

  test('getOrderHistorySummary uses OperationApi.historySummary', () async {
    responses['/api/v1/operation/halls/7/orders/history/summary'] = {
      'hallId': 7,
      'waiting': 2,
      'eating': 1,
      'closed': 9,
    };

    final summary = await getOrderHistorySummary(
      token: token,
      roomId: 7,
      identity: identity,
    );

    expect(summary.waiting, 2);
    expect(summary.eating, 1);
    expect(summary.closed, 9);
    expect(summary.countFor('closed'), 9);
    expect(
      requests.last.url.path,
      '/api/v1/operation/halls/7/orders/history/summary',
    );
  });

  test(
    'getOrderHistoryEntries reads all statuses and adapts snapshots',
    () async {
      responses['/api/v1/operation/halls/7/orders/history'] = {
        'hallId': 7,
        'orders': [
          {
            'id': 9,
            'hallId': 7,
            'tableId': 3,
            'external': false,
            'customerName': null,
            'status': 'waiting',
            'openedBy': 4,
            'openedAt': '2026-11-26T12:00:00Z',
            'closedAt': null,
            'items': <Object>[],
            'total': 0,
            'payments': <Object>[],
            'totalPaid': 0,
            'remaining': 0,
          },
          {
            'id': 8,
            'hallId': 7,
            'tableId': null,
            'external': true,
            'customerName': 'Ana',
            'status': 'closed',
            'openedBy': 4,
            'openedAt': '2026-11-26T11:00:00Z',
            'closedAt': '2026-11-26T13:00:00Z',
            'items': [
              {
                'id': 81,
                'productId': 5,
                'name': 'Café',
                'unitValue': 7000,
                'quantity': 1,
                'deliveredQuantity': 1,
              },
            ],
            'total': 7000,
            'payments': [
              {
                'id': 801,
                'method': 'card',
                'amount': 7000,
                'createdBy': 9,
                'createdAt': '2026-11-26T13:00:00Z',
              },
            ],
            'totalPaid': 7000,
            'remaining': 0,
          },
        ],
      };

      final entries = await getOrderHistoryEntries(
        token: token,
        roomId: 7,
        limit: 20,
        identity: identity,
      );

      expect(entries.map((entry) => entry.id), [9, 8]);
      expect(entries.first.label, 'Mesa 3');
      expect(entries.first.status, 'waiting');
      expect(entries.first.totalValue, 0);
      expect(entries.first.paymentMethod, isNull);
      expect(entries.first.updatedAt, DateTime.utc(2026, 11, 26, 12));
      expect(entries.last.label, 'Ana');
      expect(entries.last.status, 'closed');
      expect(entries.last.totalValue, 7000);
      expect(entries.last.paymentMethod, 'card');
      expect(entries.last.updatedAt, DateTime.utc(2026, 11, 26, 13));

      final request = requests.last;
      expect(request.url.path, '/api/v1/operation/halls/7/orders/history');
      expect(request.url.query, 'status=all&limit=20');
    },
  );

  test(
    'getOperationRooms adapts OperationApi.halls with zero statistics',
    () async {
      responses['/api/v1/operation/halls'] = {
        'halls': [
          {'id': 7, 'name': 'Terraza', 'hidden': false},
          {'id': 8, 'name': 'Salón', 'hidden': true},
        ],
      };

      final rooms = await getOperationRooms(token, identity: identity);

      expect(rooms.map((room) => room.name), ['Terraza', 'Salón']);
      expect(rooms.map((room) => room.id), [7, 8]);
      for (final room in rooms) {
        expect(room.tableCount, 0);
        expect(room.orderCount, 0);
        expect(room.totalSales, 0);
        expect(room.averageSale, 0);
      }
      expect(requests.last.url.path, '/api/v1/operation/halls');
    },
  );

  test(
    'getEmployeeRooms uses OperationApi.halls with zero statistics',
    () async {
      responses['/api/v1/operation/halls'] = {
        'halls': [
          {'id': 7, 'name': 'Terraza', 'hidden': false},
          {'id': 8, 'name': 'Salón', 'hidden': true},
        ],
      };

      final rooms = await getEmployeeRooms(token, identity: identity);

      expect(rooms.map((room) => room.id), [7, 8]);
      expect(rooms.map((room) => room.name), ['Terraza', 'Salón']);
      for (final room in rooms) {
        expect(room.tableCount, 0);
        expect(room.orderCount, 0);
        expect(room.totalSales, 0);
        expect(room.averageSale, 0);
      }
      expect(requests.last.url.path, '/api/v1/operation/halls');
      expect(requests.last.headers['Authorization'], 'DPoP $token');
    },
  );

  Map<String, Object?> employeeJson({
    int id = 3,
    String fullName = 'Ana Torres',
    String username = 'ana',
    String role = 'waiter',
    bool active = true,
  }) => {
    'id': id,
    'fullName': fullName,
    'username': username,
    'role': role,
    'active': active,
  };

  test('getEmployees combines identity accounts with assignments', () async {
    responses['/api/v1/identity/admin/employees'] = {
      'employees': [
        employeeJson(id: 3),
        employeeJson(id: 9, username: 'luis', active: false),
      ],
    };
    responses['/api/v1/operation/employees'] = {
      'employees': [
        {
          'userId': 3,
          'hallIds': [7, 8],
        },
      ],
    };

    final employees = await getEmployees(token, identity: identity);

    expect(employees.map((employee) => employee.id), [3, 9]);
    expect(employees.first.roomIds, [7, 8]);
    expect(employees.first.active, isTrue);
    expect(employees.last.roomIds, isEmpty);
    expect(employees.last.active, isFalse);
    final identityRequest = requests.singleWhere(
      (request) => request.url.path == '/api/v1/identity/admin/employees',
    );
    expect(identityRequest.headers['Authorization'], 'DPoP $token');
    expect(dpopClaims(identityRequest)['htm'], 'GET');
    expect(
      requests.map((request) => request.url.path),
      contains('/api/v1/operation/employees'),
    );
  });

  test('createEmployee creates in identity and assigns every room', () async {
    responses['/api/v1/identity/admin/employees'] = {
      'employee': employeeJson(id: 21),
    };
    statuses['/api/v1/identity/admin/employees'] = 201;
    for (final hallId in [7, 8]) {
      statuses['/api/v1/operation/halls/$hallId/employees'] = 204;
    }

    final created = await createEmployee(
      token: token,
      fullName: 'Ana Torres',
      username: 'ana',
      password: 'longpassword12',
      role: 'waiter',
      roomIds: [8, 7],
      identity: identity,
    );

    expect(created.id, 21);
    expect(created.active, isTrue);
    expect(created.roomIds, [7, 8]);
    final identityRequest = requests.singleWhere(
      (request) =>
          request.url.path == '/api/v1/identity/admin/employees' &&
          request.method == 'POST',
    );
    expect(jsonDecode(identityRequest.body), {
      'fullName': 'Ana Torres',
      'username': 'ana',
      'password': 'longpassword12',
      'role': 'waiter',
    });
    for (final hallId in [7, 8]) {
      final assignment = requests.singleWhere(
        (request) =>
            request.url.path == '/api/v1/operation/halls/$hallId/employees' &&
            request.method == 'POST',
      );
      expect(jsonDecode(assignment.body), {'userId': 21});
    }
  });

  test('createEmployee reports USERNAME_EXISTS from identity', () async {
    responses['/api/v1/identity/admin/employees'] = {
      'error': 'USERNAME_EXISTS',
    };
    statuses['/api/v1/identity/admin/employees'] = 409;

    await expectLater(
      createEmployee(
        token: token,
        fullName: 'Ana Torres',
        username: 'ana',
        password: 'longpassword12',
        role: 'waiter',
        roomIds: const [],
        identity: identity,
      ),
      throwsA(
        isA<AdminRegistrationException>()
            .having((error) => error.code, 'code', 'USERNAME_EXISTS')
            .having((error) => error.statusCode, 'status', 409),
      ),
    );
    expect(
      requests.where(
        (request) => request.url.path.startsWith('/api/v1/operation/'),
      ),
      isEmpty,
    );
  });

  test(
    'createEmployee reports a failed assignment and keeps the account',
    () async {
      responses['/api/v1/identity/admin/employees'] = {
        'employee': employeeJson(id: 21),
      };
      statuses['/api/v1/identity/admin/employees'] = 201;
      responses['/api/v1/operation/halls/7/employees'] = {
        'error': 'HALL_NOT_FOUND',
      };
      statuses['/api/v1/operation/halls/7/employees'] = 404;
      statuses['/api/v1/operation/halls/8/employees'] = 204;

      await expectLater(
        createEmployee(
          token: token,
          fullName: 'Ana Torres',
          username: 'ana',
          password: 'longpassword12',
          role: 'waiter',
          roomIds: [7, 8],
          identity: identity,
        ),
        throwsA(
          isA<AdminRegistrationException>()
              .having(
                (error) => error.code,
                'code',
                'EMPLOYEE_ASSIGNMENT_FAILED',
              )
              .having((error) => error.statusCode, 'status', 404),
        ),
      );
      expect(
        requests.where(
          (request) =>
              request.url.path == '/api/v1/operation/halls/8/employees',
        ),
        isEmpty,
      );
      expect(
        requests.where(
          (request) =>
              request.url.path == '/api/v1/identity/admin/employees/21',
        ),
        isEmpty,
      );
    },
  );

  test('updateEmployee applies only the assignment difference', () async {
    responses['/api/v1/identity/admin/employees/9'] = {
      'employee': employeeJson(id: 9, role: 'admin'),
    };
    responses['/api/v1/operation/employees'] = {
      'employees': [
        {
          'userId': 9,
          'hallIds': [7, 8],
        },
      ],
    };
    for (final hallId in [7, 8, 10]) {
      statuses['/api/v1/operation/halls/$hallId/employees/9'] = 204;
      statuses['/api/v1/operation/halls/$hallId/employees'] = 204;
    }

    final updated = await updateEmployee(
      token: token,
      id: 9,
      role: 'admin',
      roomIds: [8, 10],
      password: 'anotherpassword',
      identity: identity,
    );

    expect(updated.roomIds, [8, 10]);
    expect(updated.role, 'admin');
    final patch = requests.singleWhere(
      (request) =>
          request.url.path == '/api/v1/identity/admin/employees/9' &&
          request.method == 'PATCH',
    );
    final patchBody = jsonDecode(patch.body) as Map<String, dynamic>;
    expect(patchBody, {'role': 'admin', 'password': 'anotherpassword'});
    expect(patchBody.containsKey('username'), isFalse);
    expect(
      requests.where(
        (request) =>
            request.method == 'DELETE' &&
            request.url.path == '/api/v1/operation/halls/7/employees/9',
      ),
      hasLength(1),
    );
    expect(
      requests.where(
        (request) =>
            request.method == 'POST' &&
            request.url.path == '/api/v1/operation/halls/10/employees',
      ),
      hasLength(1),
    );
    expect(
      requests.where(
        (request) =>
            request.url.path == '/api/v1/operation/halls/8/employees/9',
      ),
      isEmpty,
    );
  });

  test('deleteEmployee deactivates and removes current assignments', () async {
    statuses['/api/v1/identity/admin/employees/9'] = 204;
    responses['/api/v1/identity/admin/employees/9'] = '';
    responses['/api/v1/operation/employees'] = {
      'employees': [
        {
          'userId': 9,
          'hallIds': [7, 8],
        },
      ],
    };
    statuses['/api/v1/operation/halls/7/employees/9'] = 204;
    statuses['/api/v1/operation/halls/8/employees/9'] = 204;

    await deleteEmployee(token: token, id: 9, identity: identity);

    expect(
      requests.where(
        (request) =>
            request.method == 'DELETE' &&
            request.url.path == '/api/v1/identity/admin/employees/9',
      ),
      hasLength(1),
    );
    for (final hallId in [7, 8]) {
      expect(
        requests.where(
          (request) =>
              request.method == 'DELETE' &&
              request.url.path == '/api/v1/operation/halls/$hallId/employees/9',
        ),
        hasLength(1),
      );
    }
  });

  test('deleteEmployee keeps SELF_DEACTIVATION and LAST_ADMIN', () async {
    for (final (statusCode, code) in [
      (409, 'SELF_DEACTIVATION'),
      (409, 'LAST_ADMIN'),
    ]) {
      requests.clear();
      responses['/api/v1/identity/admin/employees/1'] = {'error': code};
      statuses['/api/v1/identity/admin/employees/1'] = statusCode;

      await expectLater(
        deleteEmployee(token: token, id: 1, identity: identity),
        throwsA(
          isA<AdminRegistrationException>()
              .having((error) => error.code, 'code', code)
              .having((error) => error.statusCode, 'status', statusCode),
        ),
      );
      expect(
        requests.where(
          (request) => request.url.path.startsWith('/api/v1/operation/'),
        ),
        isEmpty,
      );
    }
  });

  test('deleteEmployee reports a failed assignment cleanup', () async {
    statuses['/api/v1/identity/admin/employees/9'] = 204;
    responses['/api/v1/operation/employees'] = {
      'employees': [
        {
          'userId': 9,
          'hallIds': [7],
        },
      ],
    };
    responses['/api/v1/operation/halls/7/employees/9'] = {
      'error': 'DATABASE_UNAVAILABLE',
    };
    statuses['/api/v1/operation/halls/7/employees/9'] = 503;

    await expectLater(
      deleteEmployee(token: token, id: 9, identity: identity),
      throwsA(
        isA<AdminRegistrationException>()
            .having((error) => error.code, 'code', 'EMPLOYEE_ASSIGNMENT_FAILED')
            .having((error) => error.statusCode, 'status', 503),
      ),
    );
    expect(
      requests.where(
        (request) =>
            request.method == 'DELETE' &&
            request.url.path == '/api/v1/identity/admin/employees/9',
      ),
      hasLength(1),
    );
  });

  test('admin reads keep the server error code and status', () async {
    status = 503;
    responses['/api/v1/operation/activities'] = {
      'error': 'DATABASE_UNAVAILABLE',
    };

    await expectLater(
      getAdminActivities(token, identity: identity),
      throwsA(
        isA<AdminRegistrationException>()
            .having((error) => error.code, 'code', 'DATABASE_UNAVAILABLE')
            .having((error) => error.statusCode, 'status', 503),
      ),
    );
  });
}
