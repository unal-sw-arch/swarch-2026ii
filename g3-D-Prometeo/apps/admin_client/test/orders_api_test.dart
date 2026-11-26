import 'dart:convert';

import 'package:device_auth/device_auth.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:restaurante_admin/services/admin_api.dart';
import 'package:restaurante_admin/services/admin_session_store.dart';
import 'package:restaurante_admin/services/operation_api/operation_api.dart';

Map<String, Object?> orderJson({
  int id = 7,
  int hallId = 1,
  int? tableId = 3,
  bool external = false,
  String? customerName,
  String status = 'waiting',
  List<Map<String, Object?>>? items,
  int? total,
  String? closedAt,
  List<Map<String, Object?>>? payments,
  int? totalPaid,
  int? remaining,
}) {
  final lines =
      items ??
      [
        {
          'id': 11,
          'productId': 5,
          'name': 'Café',
          'unitValue': 3500,
          'quantity': 2,
          'deliveredQuantity': 1,
        },
      ];
  final computed = lines.fold<int>(
    0,
    (sum, item) =>
        sum + (item['unitValue']! as int) * (item['quantity']! as int),
  );
  final paymentLines =
      payments ??
      (status == 'closed' && computed > 0
          ? [
              {
                'id': id * 100 + 1,
                'method': 'cash',
                'amount': computed,
                'createdBy': 9,
                'createdAt': closedAt ?? '2026-11-26T13:00:00Z',
              },
            ]
          : const <Map<String, Object?>>[]);
  final paid =
      totalPaid ??
      paymentLines.fold<int>(
        0,
        (sum, payment) => sum + (payment['amount']! as int),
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
    'items': lines,
    'total': total ?? computed,
    'payments': paymentLines,
    'totalPaid': paid,
    'remaining': remaining ?? computed - paid,
  };
}

Map<String, Object?> productJson({int id = 5, String name = 'Café'}) => {
  'id': id,
  'name': name,
  'value': 3500,
};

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

  OperationApi api() => OperationApi(token: token, identity: identity);

  test('orders parses the open-order snapshot with coherent totals', () async {
    responseBody = {
      'hallId': 1,
      'ordersVersion': 12,
      'orders': [orderJson()],
    };

    final snapshot = await api().orders(1);

    expect(snapshot.hallId, 1);
    expect(snapshot.ordersVersion, 12);
    final order = snapshot.orders.single;
    expect(order.id, 7);
    expect(order.hallId, 1);
    expect(order.tableId, 3);
    expect(order.external, isFalse);
    expect(order.customerName, isNull);
    expect(order.status, OperationOrderStatus.waiting);
    expect(order.openedBy, 9);
    expect(order.openedAt, DateTime.utc(2026, 11, 26, 12));
    expect(order.closedAt, isNull);
    expect(order.total, 7000);
    final item = order.items.single;
    expect(item.id, 11);
    expect(item.productId, 5);
    expect(item.name, 'Café');
    expect(item.unitValue, 3500);
    expect(item.quantity, 2);
    expect(item.deliveredQuantity, 1);
    expect(item.pendingQuantity, 1);

    final request = requests.last;
    expect(request.method, 'GET');
    expect(request.url.path, '/api/v1/operation/halls/1/orders');
    expect(request.headers['Authorization'], 'DPoP $token');
    expect(
      dpopClaims(request)['htu'],
      'https://localhost:8443/api/v1/operation/halls/1/orders',
    );
  });

  test('orders accepts an empty snapshot', () async {
    responseBody = {'hallId': 2, 'ordersVersion': 1, 'orders': <Object>[]};
    final snapshot = await api().orders(2);
    expect(snapshot.orders, isEmpty);
    expect(snapshot.ordersVersion, 1);
  });

  test('orders rejects an inconsistent hall id', () async {
    responseBody = {
      'hallId': 2,
      'ordersVersion': 4,
      'orders': [orderJson(hallId: 3)],
    };
    await expectLater(api().orders(2), throwsA(isA<OperationApiException>()));
  });

  test('orders rejects malformed snapshots and lines', () async {
    final invalid = <Object?>[
      {'hallId': 1, 'orders': <Object>[]},
      {'hallId': 1, 'ordersVersion': 0, 'orders': <Object>[]},
      {'hallId': 1, 'ordersVersion': '4', 'orders': <Object>[]},
      {'hallId': 1, 'ordersVersion': 4, 'orders': 'none'},
      {
        'hallId': 1,
        'ordersVersion': 4,
        'orders': [orderJson(total: 1)],
      },
      {
        'hallId': 1,
        'ordersVersion': 4,
        'orders': [
          orderJson(
            items: [
              {
                'id': 11,
                'productId': 5,
                'name': 'Café',
                'unitValue': 3500,
                'quantity': 2,
                'deliveredQuantity': 3,
              },
            ],
          ),
        ],
      },
      {
        'hallId': 1,
        'ordersVersion': 4,
        'orders': [
          orderJson(
            items: [
              {
                'id': 11,
                'productId': 5,
                'name': 'Café',
                'unitValue': 3500,
                'quantity': 0,
                'deliveredQuantity': 0,
              },
            ],
          ),
        ],
      },
      {
        'hallId': 1,
        'ordersVersion': 4,
        'orders': [orderJson(external: true, tableId: 3)],
      },
      {
        'hallId': 1,
        'ordersVersion': 4,
        'orders': [orderJson(status: 'closed')],
      },
      {
        'hallId': 1,
        'ordersVersion': 4,
        'orders': [orderJson(status: 'unknown')],
      },
    ];
    for (final body in invalid) {
      responseBody = body;
      await expectLater(
        api().orders(1),
        throwsA(isA<OperationApiException>()),
        reason: '$body',
      );
    }
  });

  test('products parses the hall projection', () async {
    responseBody = {
      'hallId': 1,
      'products': [productJson(), productJson(id: 6, name: 'Té')],
    };

    final snapshot = await api().products(1);

    expect(snapshot.hallId, 1);
    expect(snapshot.products, hasLength(2));
    expect(snapshot.products.first.id, 5);
    expect(snapshot.products.first.name, 'Café');
    expect(snapshot.products.first.value, 3500);
    final request = requests.last;
    expect(request.method, 'GET');
    expect(request.url.path, '/api/v1/operation/halls/1/products');
    expect(
      dpopClaims(request)['htu'],
      'https://localhost:8443/api/v1/operation/halls/1/products',
    );
  });

  test('products rejects malformed projections', () async {
    final invalid = <Object?>[
      {'products': <Object>[]},
      {'hallId': 0, 'products': <Object>[]},
      {'hallId': 1, 'products': 'none'},
      {
        'hallId': 1,
        'products': [
          {'id': 5, 'name': 'Café'},
        ],
      },
      {
        'hallId': 1,
        'products': [
          {'id': 5, 'name': '', 'value': 1},
        ],
      },
      {
        'hallId': 1,
        'products': [
          {'id': 5, 'name': 'Café', 'value': -1},
        ],
      },
    ];
    for (final body in invalid) {
      responseBody = body;
      await expectLater(
        api().products(1),
        throwsA(isA<OperationApiException>()),
        reason: '$body',
      );
    }
  });

  test('createTableOrder accepts 201 and 200 reusing the response', () async {
    for (final code in [201, 200]) {
      requests.clear();
      status = code;
      responseBody = {'order': orderJson()};
      final order = await api().createTableOrder(1, 3);
      expect(order.id, 7);
      final request = requests.single;
      expect(request.method, 'POST');
      expect(request.url.path, '/api/v1/operation/halls/1/tables/3/orders');
      expect(jsonDecode(request.body), <String, Object?>{});
    }
  });

  test('createExternalOrder sends the optional customer name', () async {
    status = 201;
    responseBody = {
      'order': orderJson(
        tableId: null,
        external: true,
        customerName: 'Mostrador',
      ),
    };
    final order = await api().createExternalOrder(1, 'Mostrador');
    expect(order.external, isTrue);
    expect(order.tableId, isNull);
    expect(order.customerName, 'Mostrador');
    final request = requests.last;
    expect(request.url.path, '/api/v1/operation/halls/1/orders');
    expect(jsonDecode(request.body), {
      'external': true,
      'customerName': 'Mostrador',
    });

    responseBody = {'order': orderJson(tableId: null, external: true)};
    await api().createExternalOrder(1);
    expect(jsonDecode(requests.last.body), {'external': true});
  });

  test('createExternalOrder rejects names outside 1..80 characters', () async {
    for (final name in ['', '   ', 'x' * 81]) {
      await expectLater(
        api().createExternalOrder(1, name),
        throwsArgumentError,
      );
    }
  });

  test('addOrderItem posts product and quantity', () async {
    responseBody = {'order': orderJson()};
    final order = await api().addOrderItem(7, 5, 2);
    expect(order.total, 7000);
    final request = requests.last;
    expect(request.method, 'POST');
    expect(request.url.path, '/api/v1/operation/orders/7/items');
    expect(jsonDecode(request.body), {'productId': 5, 'quantity': 2});
  });

  test('line mutations keep paths, bodies and error codes', () async {
    responseBody = {'order': orderJson()};
    await api().updateOrderItemQuantity(7, 11, 3);
    expect(requests.last.method, 'PATCH');
    expect(requests.last.url.path, '/api/v1/operation/orders/7/items/11');
    expect(jsonDecode(requests.last.body), {'quantity': 3});

    await api().removeOrderItem(7, 11);
    expect(requests.last.method, 'DELETE');
    expect(requests.last.url.path, '/api/v1/operation/orders/7/items/11');
    expect(requests.last.body, isEmpty);

    status = 409;
    responseBody = {'error': 'ITEM_ALREADY_DELIVERED'};
    await expectLater(
      api().removeOrderItem(7, 11),
      throwsA(
        isA<OperationApiException>()
            .having((error) => error.code, 'code', 'ITEM_ALREADY_DELIVERED')
            .having((error) => error.statusCode, 'status', 409),
      ),
    );

    status = 422;
    responseBody = {'error': 'PRODUCT_UNAVAILABLE'};
    await expectLater(
      api().addOrderItem(7, 99, 1),
      throwsA(
        isA<OperationApiException>().having(
          (error) => error.code,
          'code',
          'PRODUCT_UNAVAILABLE',
        ),
      ),
    );
  });

  test('delivery, transfer and close use the order routes', () async {
    responseBody = {'order': orderJson()};
    await api().deliverOrderItem(7, 11, 1);
    expect(
      requests.last.url.path,
      '/api/v1/operation/orders/7/items/11/deliver',
    );
    expect(jsonDecode(requests.last.body), {'quantity': 1});

    await api().deliverAll(7);
    expect(requests.last.url.path, '/api/v1/operation/orders/7/deliver-all');
    expect(requests.last.body, isNot(contains('quantity')));

    await api().transferOrder(7, 4);
    expect(requests.last.url.path, '/api/v1/operation/orders/7/transfer');
    expect(jsonDecode(requests.last.body), {'tableId': 4});

    responseBody = {
      'order': orderJson(status: 'closed', closedAt: '2026-11-26T13:00:00Z'),
    };
    final closed = await api().closeOrder(7);
    expect(closed.status, OperationOrderStatus.closed);
    expect(closed.closedAt, DateTime.utc(2026, 11, 26, 13));
    expect(requests.last.url.path, '/api/v1/operation/orders/7/close');
    expect(requests.last.body, isNot(contains('paymentMethod')));

    await api().closeOrder(7, paymentMethod: 'cash');
    expect(jsonDecode(requests.last.body), {'paymentMethod': 'cash'});
  });

  test('close rejects payment methods outside 1..40 characters', () async {
    for (final method in ['', '   ', 'x' * 41]) {
      await expectLater(
        api().closeOrder(7, paymentMethod: method),
        throwsArgumentError,
      );
    }
  });

  test('mutations reject non-positive ids and quantities locally', () async {
    requests.clear();
    for (final call in <Future<Object?> Function()>[
      () => api().orders(0),
      () => api().products(-1),
      () => api().createTableOrder(1, 0),
      () => api().createExternalOrder(0),
      () => api().addOrderItem(7, 5, 0),
      () => api().addOrderItem(7, 5, 100),
      () => api().updateOrderItemQuantity(7, 11, 0),
      () => api().deliverOrderItem(7, 11, 0),
      () => api().transferOrder(7, 0),
      () => api().closeOrder(0),
    ]) {
      await expectLater(call(), throwsArgumentError);
    }
    expect(requests, isEmpty);
  });

  test(
    'invalid order responses keep the server error or report invalid',
    () async {
      status = 200;
      responseBody = {'order': orderJson(total: 1)};
      await expectLater(
        api().deliverAll(7),
        throwsA(
          isA<OperationApiException>().having(
            (error) => error.code,
            'code',
            'INVALID_RESPONSE',
          ),
        ),
      );

      status = 404;
      responseBody = {'error': 'ORDER_NOT_FOUND'};
      await expectLater(
        api().deliverAll(7),
        throwsA(
          isA<OperationApiException>()
              .having((error) => error.code, 'code', 'ORDER_NOT_FOUND')
              .having((error) => error.statusCode, 'status', 404),
        ),
      );
    },
  );

  test('orders parses payments and the remaining balance', () async {
    responseBody = {
      'hallId': 1,
      'ordersVersion': 12,
      'orders': [
        orderJson(
          payments: [
            {
              'id': 21,
              'method': 'cash',
              'amount': 1500,
              'createdBy': 9,
              'createdAt': '2026-11-26T12:30:00Z',
            },
          ],
        ),
      ],
    };

    final order = (await api().orders(1)).orders.single;

    expect(order.total, 7000);
    expect(order.totalPaid, 1500);
    expect(order.remaining, 5500);
    expect(order.isPaid, isFalse);
    final payment = order.payments.single;
    expect(payment.id, 21);
    expect(payment.method, 'cash');
    expect(payment.amount, 1500);
    expect(payment.createdBy, 9);
    expect(payment.createdAt, DateTime.utc(2026, 11, 26, 12, 30));
  });

  test('orders rejects incoherent payments and balances', () async {
    final payment = {
      'id': 21,
      'method': 'cash',
      'amount': 1500,
      'createdBy': 9,
      'createdAt': '2026-11-26T12:30:00Z',
    };
    final invalid = <Object?>[
      {
        'hallId': 1,
        'ordersVersion': 4,
        'orders': [
          orderJson(payments: [payment], totalPaid: 1400),
        ],
      },
      {
        'hallId': 1,
        'ordersVersion': 4,
        'orders': [
          orderJson(payments: [payment], remaining: 6000),
        ],
      },
      {
        'hallId': 1,
        'ordersVersion': 4,
        'orders': [orderJson(totalPaid: 8000, remaining: -1000)],
      },
      {
        'hallId': 1,
        'ordersVersion': 4,
        'orders': [
          orderJson(
            payments: [
              {...payment, 'amount': 0},
            ],
            totalPaid: 0,
          ),
        ],
      },
      {
        'hallId': 1,
        'ordersVersion': 4,
        'orders': [
          orderJson(
            payments: [
              payment,
              {...payment, 'amount': 100},
            ],
            totalPaid: 1600,
          ),
        ],
      },
      {
        'hallId': 1,
        'ordersVersion': 4,
        'orders': [
          orderJson(
            payments: [
              {...payment, 'method': ''},
            ],
          ),
        ],
      },
      {
        'hallId': 1,
        'ordersVersion': 4,
        'orders': [
          orderJson(
            status: 'closed',
            closedAt: '2026-11-26T13:00:00Z',
            payments: [payment],
          ),
        ],
      },
    ];
    for (final body in invalid) {
      responseBody = body;
      await expectLater(
        api().orders(1),
        throwsA(isA<OperationApiException>()),
        reason: '$body',
      );
    }
  });

  test(
    'payOrder posts the method and amount and keeps server errors',
    () async {
      responseBody = {
        'order': orderJson(
          payments: [
            {
              'id': 21,
              'method': 'cash',
              'amount': 3500,
              'createdBy': 9,
              'createdAt': '2026-11-26T12:30:00Z',
            },
          ],
        ),
      };

      final order = await api().payOrder(7, ' cash ', 3500);

      expect(order.totalPaid, 3500);
      expect(order.remaining, 3500);
      final request = requests.last;
      expect(request.method, 'POST');
      expect(request.url.path, '/api/v1/operation/orders/7/payments');
      expect(jsonDecode(request.body), {'method': 'cash', 'amount': 3500});

      status = 422;
      responseBody = {'error': 'PAYMENT_EXCEEDS_TOTAL'};
      await expectLater(
        api().payOrder(7, 'cash', 9000),
        throwsA(
          isA<OperationApiException>()
              .having((error) => error.code, 'code', 'PAYMENT_EXCEEDS_TOTAL')
              .having((error) => error.statusCode, 'status', 422),
        ),
      );
    },
  );

  test('payOrder rejects invalid methods and amounts locally', () async {
    requests.clear();
    for (final method in ['', '   ', 'x' * 41]) {
      await expectLater(api().payOrder(7, method, 100), throwsArgumentError);
    }
    for (final amount in [0, -1]) {
      await expectLater(api().payOrder(7, 'cash', amount), throwsArgumentError);
    }
    expect(requests, isEmpty);
  });

  test('orderHistory reads the limit and parses closed orders', () async {
    responseBody = {
      'hallId': 1,
      'orders': [
        orderJson(
          id: 8,
          tableId: null,
          external: true,
          customerName: 'Mostrador',
          status: 'closed',
          closedAt: '2026-11-26T13:00:00Z',
          payments: [
            {
              'id': 31,
              'method': 'card',
              'amount': 7000,
              'createdBy': 9,
              'createdAt': '2026-11-26T13:00:00Z',
            },
          ],
        ),
      ],
    };

    final history = await api().orderHistory(1, limit: 10);

    expect(history.hallId, 1);
    final order = history.orders.single;
    expect(order.id, 8);
    expect(order.isClosed, isTrue);
    expect(order.totalPaid, 7000);
    expect(order.remaining, 0);
    expect(order.payments.single.method, 'card');
    final request = requests.last;
    expect(request.method, 'GET');
    expect(request.url.path, '/api/v1/operation/halls/1/orders/history');
    expect(request.url.queryParameters, {'limit': '10'});
    expect(
      dpopClaims(request)['htu'],
      'https://localhost:8443/api/v1/operation/halls/1/orders/history',
    );

    responseBody = {'hallId': 1, 'orders': <Object>[]};
    final empty = await api().orderHistory(1);
    expect(empty.orders, isEmpty);
    expect(requests.last.url.queryParameters, {'limit': '50'});
  });

  test('orderHistory rejects invalid limits and incoherent pages', () async {
    requests.clear();
    for (final limit in [0, 201]) {
      await expectLater(
        api().orderHistory(1, limit: limit),
        throwsArgumentError,
      );
    }
    expect(requests, isEmpty);

    final invalid = <Object?>[
      {'hallId': 2, 'orders': <Object>[]},
      {
        'hallId': 1,
        'orders': [orderJson()],
      },
      {
        'hallId': 1,
        'orders': [
          orderJson(
            id: 8,
            status: 'closed',
            closedAt: '2026-11-26T13:00:00Z',
            hallId: 2,
          ),
        ],
      },
      {
        'hallId': 1,
        'orders': [
          orderJson(id: 8, status: 'closed', closedAt: '2026-11-26T13:00:00Z'),
          orderJson(id: 8, status: 'closed', closedAt: '2026-11-26T13:00:00Z'),
        ],
      },
    ];
    for (final body in invalid) {
      responseBody = body;
      await expectLater(
        api().orderHistory(1),
        throwsA(isA<OperationApiException>()),
        reason: '$body',
      );
    }
  });

  test(
    'products parse customization fields with compatible defaults',
    () async {
      responseBody = {
        'hallId': 1,
        'products': [
          {
            'id': 5,
            'name': 'Café',
            'value': 3500,
            'description': '  Caliente  ',
            'categoryName': 'Bebidas - Calientes',
            'categorySpecial': false,
            'ingredients': [
              {'id': 2, 'name': 'Leche'},
              {'id': 3, 'name': 'Azúcar'},
            ],
          },
          {'id': 6, 'name': 'Té', 'value': 2500},
        ],
      };

      final snapshot = await api().products(1);

      final coffee = snapshot.products.first;
      expect(coffee.description, 'Caliente');
      expect(coffee.categoryName, 'Bebidas - Calientes');
      expect(coffee.categorySpecial, isFalse);
      expect(coffee.ingredients.map((value) => '${value.id}:${value.name}'), [
        '2:Leche',
        '3:Azúcar',
      ]);
      final tea = snapshot.products.last;
      expect(tea.description, isNull);
      expect(tea.categoryName, '');
      expect(tea.categorySpecial, isFalse);
      expect(tea.ingredients, isEmpty);

      final invalid = <Object?>[
        {
          'hallId': 1,
          'products': [
            {'id': 5, 'name': 'Café', 'value': 1, 'description': 'x' * 501},
          ],
        },
        {
          'hallId': 1,
          'products': [
            {'id': 5, 'name': 'Café', 'value': 1, 'categoryName': 3},
          ],
        },
        {
          'hallId': 1,
          'products': [
            {
              'id': 5,
              'name': 'Café',
              'value': 1,
              'ingredients': [
                {'id': 2, 'name': 'Leche'},
                {'id': 2, 'name': 'Leche'},
              ],
            },
          ],
        },
        {
          'hallId': 1,
          'products': [
            {
              'id': 5,
              'name': 'Café',
              'value': 1,
              'ingredients': [
                {'id': 0, 'name': 'Leche'},
              ],
            },
          ],
        },
      ];
      for (final body in invalid) {
        responseBody = body;
        await expectLater(
          api().products(1),
          throwsA(isA<OperationApiException>()),
          reason: '$body',
        );
      }
    },
  );

  test('orders parse notes, customization and parent/child grouping', () async {
    responseBody = {
      'hallId': 1,
      'ordersVersion': 3,
      'orders': [
        {
          ...orderJson(
            items: [
              {
                'id': 11,
                'productId': 5,
                'name': 'Café',
                'unitValue': 3500,
                'quantity': 2,
                'deliveredQuantity': 1,
                'specifications': '  Sin hielo  ',
                'parentOrderItemId': null,
                'removedIngredientIds': [3, 2],
                'categoryName': 'Bebidas',
                'categorySpecial': false,
              },
              {
                'id': 12,
                'productId': 6,
                'name': 'Extra',
                'unitValue': 500,
                'quantity': 1,
                'deliveredQuantity': 0,
                'parentOrderItemId': 11,
                'categorySpecial': true,
                'categoryName': 'Adiciones',
              },
            ],
          ),
          'description': '  Mesa para dos  ',
        },
      ],
    };

    final order = (await api().orders(1)).orders.single;

    expect(order.description, 'Mesa para dos');
    expect(order.items.first.specifications, 'Sin hielo');
    expect(order.items.first.removedIngredientIds, [3, 2]);
    expect(order.items.first.categoryName, 'Bebidas');
    expect(order.items.first.categorySpecial, isFalse);
    expect(order.items.last.parentOrderItemId, 11);
    expect(order.items.last.categorySpecial, isTrue);

    final invalid = <Object?>[
      {
        'hallId': 1,
        'ordersVersion': 3,
        'orders': [
          orderJson(
            items: [
              {
                'id': 12,
                'productId': 6,
                'name': 'Extra',
                'unitValue': 500,
                'quantity': 1,
                'deliveredQuantity': 0,
                'categorySpecial': true,
              },
            ],
          ),
        ],
      },
      {
        'hallId': 1,
        'ordersVersion': 3,
        'orders': [
          orderJson(
            items: [
              {
                'id': 11,
                'productId': 5,
                'name': 'Café',
                'unitValue': 500,
                'quantity': 1,
                'deliveredQuantity': 0,
              },
              {
                'id': 12,
                'productId': 6,
                'name': 'Extra',
                'unitValue': 500,
                'quantity': 1,
                'deliveredQuantity': 0,
                'parentOrderItemId': 99,
                'categorySpecial': true,
              },
            ],
          ),
        ],
      },
    ];
    for (final body in invalid) {
      responseBody = body;
      await expectLater(
        api().orders(1),
        throwsA(isA<OperationApiException>()),
        reason: '$body',
      );
    }
  });

  test('addOrderItem sends notes, removed ingredients and parent', () async {
    responseBody = {'order': orderJson()};
    await api().addOrderItem(
      7,
      5,
      2,
      specifications: '  Sin hielo  ',
      removedIngredientIds: [3, 2],
      parentItemId: 11,
    );

    expect(jsonDecode(requests.last.body), {
      'productId': 5,
      'quantity': 2,
      'specifications': 'Sin hielo',
      'removedIngredientIds': [3, 2],
      'parentItemId': 11,
    });
  });

  test('batch add sends description, parents and item customization', () async {
    responseBody = {'order': orderJson()};
    await api().addOrderItemsBatch(7, const [
      OrderItemBatchEntry(productId: 5, quantity: 1),
      OrderItemBatchEntry(
        productId: 6,
        quantity: 2,
        specifications: 'Extra',
        removedIngredientIds: [1],
        parentIndex: 0,
      ),
    ], description: '  Nota general  ');

    final request = requests.last;
    expect(request.url.path, '/api/v1/operation/orders/7/items/batch');
    expect(jsonDecode(request.body), {
      'description': 'Nota general',
      'items': [
        {'productId': 5, 'quantity': 1},
        {
          'productId': 6,
          'quantity': 2,
          'specifications': 'Extra',
          'removedIngredientIds': [1],
          'parentIndex': 0,
        },
      ],
    });

    await expectLater(
      api().addOrderItemsBatch(7, const []),
      throwsArgumentError,
    );
    await expectLater(
      api().addOrderItemsBatch(7, const [
        OrderItemBatchEntry(productId: 5, quantity: 1),
        OrderItemBatchEntry(productId: 6, quantity: 1, parentIndex: 1),
      ]),
      throwsArgumentError,
    );
  });

  test(
    'updateOrderItem sends only present fields and explicit nulls',
    () async {
      responseBody = {'order': orderJson()};
      await api().updateOrderItem(
        7,
        11,
        quantity: 3,
        specifications: '',
        removedIngredientIds: [2],
        clearParent: true,
      );

      expect(jsonDecode(requests.last.body), {
        'quantity': 3,
        'specifications': null,
        'removedIngredientIds': [2],
        'parentItemId': null,
      });

      await expectLater(api().updateOrderItem(7, 11), throwsArgumentError);
      await expectLater(
        api().updateOrderItem(7, 11, quantity: 0),
        throwsArgumentError,
      );
      await expectLater(
        api().updateOrderItem(7, 11, removedIngredientIds: [2, 2]),
        throwsArgumentError,
      );
    },
  );

  test('undo delivery and order note use their routes', () async {
    responseBody = {'order': orderJson()};
    await api().undoDelivery(7, 11);
    expect(
      requests.last.url.path,
      '/api/v1/operation/orders/7/items/11/undo-delivery',
    );

    await api().updateOrderDescription(7, '  Nueva nota  ');
    expect(requests.last.method, 'PATCH');
    expect(requests.last.url.path, '/api/v1/operation/orders/7');
    expect(jsonDecode(requests.last.body), {'description': 'Nueva nota'});

    await api().updateOrderDescription(7, '');
    expect(jsonDecode(requests.last.body), {'description': ''});
  });

  test('history sends UTC limits and payment method', () async {
    responseBody = {'hallId': 1, 'orders': <Object>[]};
    final from = DateTime.utc(2026, 11, 26, 0);
    final to = DateTime.utc(2026, 11, 27, 0);
    await api().orderHistory(
      1,
      limit: 10,
      from: from,
      to: to,
      paymentMethod: '  cash  ',
    );

    expect(requests.last.url.queryParameters, {
      'limit': '10',
      'from': '2026-11-26T00:00:00.000Z',
      'to': '2026-11-27T00:00:00.000Z',
      'paymentMethod': 'cash',
    });

    responseBody = {'hallId': 1, 'orders': <Object>[]};
    await api().history(1, status: 'closed', from: from, to: to);
    expect(requests.last.url.queryParameters, {
      'status': 'closed',
      'limit': '50',
      'from': '2026-11-26T00:00:00.000Z',
      'to': '2026-11-27T00:00:00.000Z',
    });

    requests.clear();
    await expectLater(
      api().orderHistory(1, from: to, to: from),
      throwsArgumentError,
    );
    await expectLater(
      api().orderHistory(1, paymentMethod: ' '),
      throwsArgumentError,
    );
    expect(requests, isEmpty);
  });
}
