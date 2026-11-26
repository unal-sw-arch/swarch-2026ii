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
  late int status;

  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({});
    requests = [];
    status = 200;
    responses = {};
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
        return http.Response(jsonEncode(body), status);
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
    'getHistoryRooms adapts OperationApi.halls with zero statistics',
    () async {
      responses['/api/v1/operation/halls'] = {
        'halls': [
          {'id': 7, 'name': 'Terraza', 'hidden': false},
          {'id': 8, 'name': 'Salón', 'hidden': true},
        ],
      };

      final rooms = await getHistoryRooms(token, identity: identity);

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
