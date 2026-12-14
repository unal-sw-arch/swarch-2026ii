import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:restaurante_admin/features/dashboard/admin_dashboard.dart';
import 'package:restaurante_admin/features/auth/login_page.dart';
import 'package:restaurante_admin/services/admin_api.dart';
import 'package:restaurante_admin/features/dashboard/menus/catalog_models.dart';
import 'package:restaurante_admin/features/dashboard/menus/menus_page.dart';
import 'package:restaurante_admin/features/dashboard/halls/room_layout_models.dart';

const product = CatalogProduct(
  id: 7,
  name: 'Soup',
  description: 'Hot',
  value: 12000,
  menuId: 1,
  categoryId: 2,
  ingredientIds: [],
  hallIds: [9, 10],
);
const catalog = CatalogSnapshot(
  ingredients: [],
  menus: [
    RestaurantMenu(
      id: 1,
      name: 'Dinner',
      hallAssignments: [
        MenuHallAssignment(hallId: 9, isPrimary: false),
        MenuHallAssignment(hallId: 10, isPrimary: true),
      ],
      categories: [
        MenuCategory(id: 2, menuId: 1, name: 'Mains', products: [product]),
      ],
    ),
  ],
);
const room = RoomSummary(
  id: 9,
  name: 'Terrace',
  tableCount: 1,
  orderCount: 0,
  totalSales: 0,
  averageSale: 0,
);

Future<void> mount(WidgetTester tester, MenusPage page) async {
  await tester.binding.setSurfaceSize(const Size(1200, 900));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(MaterialApp(home: Scaffold(body: page)));
  await tester.pump();
}

Future<void> openCategory(WidgetTester tester) async {
  await tester.tap(find.byKey(const ValueKey('menu-card-1')));
  await tester.pumpAndSettle();
  await tester.tap(find.text('Mains'));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets(
    'catalog displays while halls are pending then fail and retry independently',
    (tester) async {
      final pending = Completer<List<RoomSummary>>();
      var roomLoads = 0;
      var catalogLoads = 0;
      await mount(
        tester,
        MenusPage(
          spanish: false,
          token: 'token',
          loadCatalog: (_) async {
            catalogLoads++;
            return catalog;
          },
          loadRooms: (_) {
            roomLoads++;
            return roomLoads == 1 ? pending.future : Future.value([room]);
          },
        ),
      );
      expect(find.text('Dinner'), findsOneWidget);
      pending.completeError(Exception('halls offline'));
      await tester.pumpAndSettle();
      expect(find.text('Dinner'), findsOneWidget);
      expect(find.byKey(const ValueKey('retry-menu-rooms')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('retry-menu-rooms')));
      await tester.pumpAndSettle();
      expect(catalogLoads, 1);
      expect(roomLoads, 2);
      expect(find.byKey(const ValueKey('retry-menu-rooms')), findsNothing);
      await tester.tap(find.byKey(const ValueKey('add-menu')));
      await tester.pumpAndSettle();
      expect(find.text('Terrace'), findsOneWidget);
    },
  );

  testWidgets(
    'catalog error and retry do not reload halls or hide their failure',
    (tester) async {
      var catalogLoads = 0;
      var roomLoads = 0;
      await mount(
        tester,
        MenusPage(
          spanish: false,
          token: 'token',
          loadCatalog: (_) async {
            catalogLoads++;
            if (catalogLoads == 1) throw Exception('catalog offline');
            return catalog;
          },
          loadRooms: (_) async {
            roomLoads++;
            throw Exception('halls offline');
          },
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('The catalog could not be loaded.'), findsOneWidget);
      expect(find.byKey(const ValueKey('retry-menu-rooms')), findsOneWidget);
      await tester.tap(find.text('The catalog could not be loaded.'));
      await tester.pumpAndSettle();
      expect(find.text('Dinner'), findsOneWidget);
      expect(roomLoads, 1);
      expect(catalogLoads, 2);
      expect(find.byKey(const ValueKey('retry-menu-rooms')), findsOneWidget);
    },
  );

  testWidgets(
    'editing with unavailable halls preserves IDs and menu assignments',
    (tester) async {
      List<int>? saved;
      await mount(
        tester,
        MenusPage(
          spanish: false,
          token: 'token',
          loadCatalog: (_) async => catalog,
          loadRooms: (_) async => throw Exception('halls offline'),
          updateProduct:
              ({
                required token,
                required productId,
                required name,
                required description,
                required value,
                required ingredientIds,
                required hallIds,
              }) async {
                expect(name, 'Soup renamed');
                saved = hallIds;
                return product;
              },
        ),
      );
      await tester.pumpAndSettle();
      await openCategory(tester);
      await tester.tap(find.byKey(const ValueKey('menu-product-7')));
      await tester.pumpAndSettle();
      expect(find.byType(CheckboxListTile), findsNothing);
      await tester.enterText(find.byType(TextField).first, 'Soup renamed');
      await tester.tap(find.byKey(const ValueKey('submit-product')));
      await tester.pumpAndSettle();
      expect(saved, [9, 10]);
      expect(catalog.menus.single.hallAssignments.map((a) => a.hallId), [
        9,
        10,
      ]);
      expect(find.byKey(const ValueKey('retry-menu-rooms')), findsOneWidget);
    },
  );

  testWidgets(
    'creating menu and product without halls sends no invented assignments',
    (tester) async {
      List<MenuHallAssignment>? menuAssignments;
      List<int>? productHalls;
      await mount(
        tester,
        MenusPage(
          spanish: false,
          token: 'token',
          loadCatalog: (_) async => catalog,
          loadRooms: (_) async => throw Exception('halls offline'),
          addMenu:
              ({
                required token,
                required name,
                required hallAssignments,
              }) async {
                menuAssignments = hallAssignments;
                return catalog.menus.single;
              },
          addProduct:
              ({
                required token,
                required menuId,
                required name,
                required description,
                required value,
                required categoryId,
                required ingredientIds,
                required hallIds,
              }) async {
                productHalls = hallIds;
                return product;
              },
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('add-menu')));
      await tester.pumpAndSettle();
      expect(
        find.byWidgetPredicate(
          (widget) => widget is DropdownButtonFormField<dynamic>,
        ),
        findsNothing,
      );
      expect(
        find.text(
          'Halls unavailable. You can create the menu without assignments.',
        ),
        findsOneWidget,
      );
      await tester.enterText(
        find.byKey(const ValueKey('new-menu-name')),
        'New menu',
      );
      await tester.tap(find.byKey(const ValueKey('submit-menu')));
      await tester.pumpAndSettle();
      expect(menuAssignments, isEmpty);
      await openCategory(tester);
      await tester.tap(find.byKey(const ValueKey('add-product')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).at(0), 'New soup');
      await tester.enterText(find.byType(TextField).at(2), '9000');
      await tester.tap(find.byKey(const ValueKey('submit-product')));
      await tester.pumpAndSettle();
      expect(productHalls, isEmpty);
    },
  );

  testWidgets(
    'hall recovery enables assignments without losing unlisted existing IDs',
    (tester) async {
      var roomLoads = 0;
      List<int>? saved;
      await mount(
        tester,
        MenusPage(
          spanish: false,
          token: 'token',
          loadCatalog: (_) async => catalog,
          loadRooms: (_) async {
            roomLoads++;
            if (roomLoads == 1) throw Exception('halls offline');
            return [room];
          },
          updateProduct:
              ({
                required token,
                required productId,
                required name,
                required description,
                required value,
                required ingredientIds,
                required hallIds,
              }) async {
                saved = hallIds;
                return product;
              },
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('retry-menu-rooms')));
      await tester.pumpAndSettle();
      await openCategory(tester);
      await tester.tap(find.byKey(const ValueKey('menu-product-7')));
      await tester.pumpAndSettle();
      expect(find.text('Terrace'), findsOneWidget);
      expect(
        tester.widget<CheckboxListTile>(find.byType(CheckboxListTile)).value,
        isTrue,
      );
      await tester.tap(find.byType(CheckboxListTile));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('submit-product')));
      await tester.pumpAndSettle();
      expect(saved, [10]); // Only the explicitly changed hall is removed.
      expect(
        roomLoads,
        2,
      ); // Saving reloads only catalog, not authoritative halls.
    },
  );

  testWidgets('recovering halls does not clear an independent catalog error', (
    tester,
  ) async {
    var roomLoads = 0;
    var catalogLoads = 0;
    await mount(
      tester,
      MenusPage(
        spanish: true,
        token: 'token',
        loadCatalog: (_) async {
          catalogLoads++;
          throw Exception('catalog offline');
        },
        loadRooms: (_) async {
          roomLoads++;
          if (roomLoads == 1) throw Exception('halls offline');
          return [room];
        },
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('retry-menu-rooms')));
    await tester.pumpAndSettle();
    expect(find.text('No se pudo cargar el catálogo.'), findsOneWidget);
    expect(find.byKey(const ValueKey('retry-menu-rooms')), findsNothing);
    expect(catalogLoads, 1);
  });

  testWidgets(
    'dashboard navigation reaches catalog despite old overview and activity failures',
    (tester) async {
      FlutterSecureStorage.setMockInitialValues({});
      final requested = <String>[];
      await http.runWithClient(
        () async {
          final session = await loginAdmin(
            username: 'admin',
            password: 'password',
          );
          await tester.binding.setSurfaceSize(const Size(1200, 900));
          addTearDown(() => tester.binding.setSurfaceSize(null));
          await tester.pumpWidget(
            MaterialApp(
              home: AdminDashboard(
                strings: AppStrings.fromLocale(const Locale('en')),
                sessionToken: session.token,
                onLogout: () {},
              ),
            ),
          );
          await tester.pumpAndSettle();
          await tester.tap(find.text('Manage menus').first);
          await tester.pumpAndSettle();
          expect(find.text('Dinner'), findsOneWidget);
          expect(
            find.byKey(const ValueKey('retry-menu-rooms')),
            findsOneWidget,
          );
          expect(requested, contains('/api/v1/catalog'));
          expect(requested.any((path) => path.contains('overview')), isTrue);
          expect(requested.any((path) => path.contains('activit')), isTrue);
          expect(tester.takeException(), isNull);
          await tester.pumpWidget(const SizedBox.shrink());
          // Existing realtime owns a 10s connection timeout; expire it after disposal.
          await tester.pump(const Duration(seconds: 11));
          await tester.pumpAndSettle();
        },
        () => MockClient((request) async {
          requested.add(request.url.path);
          if (request.url.path.endsWith('/login')) {
            return http.Response(
              jsonEncode({
                'token': 'catalog-dashboard-token',
                'token_type': 'DPoP',
                'expiresAt': DateTime.now()
                    .toUtc()
                    .add(const Duration(hours: 1))
                    .toIso8601String(),
                'user': {
                  'id': 1,
                  'fullName': 'Admin',
                  'username': 'admin',
                  'role': 'admin',
                },
              }),
              200,
            );
          }
          if (request.url.path == '/api/v1/catalog') {
            return http.Response(
              jsonEncode({
                'ingredients': [],
                'menus': [
                  {
                    'id': 1,
                    'name': 'Dinner',
                    'hallAssignments': [],
                    'categories': [],
                  },
                ],
              }),
              200,
            );
          }
          return http.Response('{"error":"NOT_FOUND"}', 404);
        }),
      );
    },
  );
}
