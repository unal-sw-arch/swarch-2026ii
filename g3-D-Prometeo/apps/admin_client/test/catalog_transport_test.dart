import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:restaurante_admin/services/admin_api.dart';
import 'package:restaurante_admin/features/dashboard/menus/catalog_models.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'catalog preserves payloads/errors with installation-bound DPoP on all routes',
    () async {
      FlutterSecureStorage.setMockInitialValues({});
      final requests = <http.Request>[];
      var failure = false;
      await http.runWithClient(
        () async {
          final session = await loginAdmin(
            username: 'administrator',
            password: 'password',
          );
          final token = session.token;
          expect((await getCatalog(token)).menus, isEmpty);
          await createIngredient(token: token, name: 'Salt', categoryId: 1);
          await createIngredientCategory(token: token, name: 'Spices');
          await createMenu(
            token: token,
            name: 'Lunch',
            hallAssignments: const [],
          );
          await createMenuCategory(token: token, menuId: 1, name: 'Main');
          await createMenuProduct(
            token: token,
            menuId: 1,
            name: 'Soup',
            description: 'Hot',
            value: 12345,
            categoryId: 1,
            ingredientIds: [1],
            hallIds: [2],
          );
          await updateMenuProduct(
            token: token,
            productId: 1,
            name: 'Soup',
            description: 'Hot',
            value: 12345,
            ingredientIds: [1],
            hallIds: [2],
          );
          await updateRoomMenus(
            token: token,
            roomId: 2,
            configuration: const RoomMenuConfiguration(
              primaryMenuId: 1,
              secondaryMenus: [],
            ),
          );
          await reorderMenuProducts(
            token: token,
            categoryId: 1,
            productIds: [1],
          );
          await reorderMenuCategories(
            token: token,
            menuId: 1,
            parentCategoryId: null,
            categoryIds: [1],
          );
          await renameMenuCategory(
            token: token,
            categoryId: 1,
            name: 'Renamed',
          );
          await deactivateMenuProduct(token: token, productId: 1);
          final resources = requests.skip(1).toList();
          expect(resources.map((r) => '${r.method} ${r.url.path}'), [
            'GET /api/v1/catalog',
            'POST /api/v1/catalog/admin/ingredients',
            'POST /api/v1/catalog/admin/ingredient-categories',
            'POST /api/v1/catalog/admin/menus',
            'POST /api/v1/catalog/admin/menus/1/categories',
            'POST /api/v1/catalog/admin/menus/1/products',
            'PATCH /api/v1/catalog/admin/products/1',
            'PUT /api/v1/catalog/admin/halls/2/menus',
            'PUT /api/v1/catalog/admin/categories/1/product-order',
            'PUT /api/v1/catalog/admin/menus/1/category-order',
            'PATCH /api/v1/catalog/admin/categories/1',
            'DELETE /api/v1/catalog/admin/products/1',
          ]);
          final ids = <String>{};
          for (final request in resources) {
            expect(request.headers['Authorization'], 'DPoP $token');
            expect(request.headers['X-Prometeo-Client'], 'admin');
            expect(request.followRedirects, isFalse);
            final claims =
                jsonDecode(
                      utf8.decode(
                        base64Url.decode(
                          base64Url.normalize(
                            request.headers['DPoP']!.split('.')[1],
                          ),
                        ),
                      ),
                    )
                    as Map<String, dynamic>;
            expect(claims['htm'], request.method);
            expect(claims['htu'], request.url.toString());
            expect(claims['ath'], isNotEmpty);
            expect(ids.add(claims['jti'] as String), isTrue);
          }
          expect(jsonDecode(resources[5].body)['value'], 12345);
          failure = true;
          await expectLater(
            getCatalog(token),
            throwsA(
              isA<AdminRegistrationException>()
                  .having((e) => e.code, 'code', 'CATEGORY_NOT_FOUND')
                  .having((e) => e.statusCode, 'status', 404),
            ),
          );
          await expectLater(
            deactivateMenuProduct(token: token, productId: 1),
            throwsA(
              isA<AdminRegistrationException>().having(
                (e) => e.code,
                'code',
                'PRODUCT_DEACTIVATION_FAILED',
              ),
            ),
          );
        },
        () => MockClient((request) async {
          requests.add(request);
          if (request.url.path.endsWith('/login')) {
            return http.Response(
              jsonEncode({
                'token': 'catalog-token',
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
          if (failure) {
            return http.Response('{"error":"CATEGORY_NOT_FOUND"}', 404);
          }
          if (request.method == 'DELETE') return http.Response('', 204);
          return http.Response(
            jsonEncode({
              'menus': [],
              'ingredients': [],
              'ingredient': {'id': 1, 'name': 'Salt', 'categoryId': 1},
              'category': {
                'id': 1,
                'name': 'Main',
                'menuId': 1,
                'ingredients': [],
                'products': [],
              },
              'menu': {
                'id': 1,
                'name': 'Lunch',
                'hallAssignments': [],
                'categories': [],
              },
              'product': {
                'id': 1,
                'name': 'Soup',
                'value': 12345,
                'menuId': 1,
                'categoryId': 1,
                'ingredientIds': [1],
                'hallIds': [2],
              },
            }),
            request.method == 'POST' ? 201 : 200,
          );
        }),
      );
    },
  );
}
