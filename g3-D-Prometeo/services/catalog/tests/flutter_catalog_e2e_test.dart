// Independent acceptance harness, copied into a temporary Flutter workspace.
// Only secure-storage plugin access is mocked; all HTTP/TLS is real.
import 'dart:convert';
import 'dart:io';

import 'package:device_auth/device_auth.dart';
import 'package:device_auth/src/device_key.dart';
import 'package:device_auth/src/transport_io.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';
import 'package:restaurante_admin/services/admin_api.dart';
import 'package:restaurante_admin/services/admin_identity.dart';
import 'package:restaurante_admin/services/admin_session_store.dart';
import 'package:restaurante_admin/features/dashboard/menus/catalog_models.dart';

const origin = String.fromEnvironment('RESTAURANT_API_URL');
const directory = String.fromEnvironment('E2E_FIXTURE_DIR');
const phase = String.fromEnvironment('E2E_PHASE');

class RealSockets extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) =>
      super.createHttpClient(context);
}

class MemoryStorage implements SessionStorage {
  String? value;
  @override
  Future<String?> read() async => value;
  @override
  Future<void> write(String record) async { value = record; }
  @override
  Future<void> delete() async { value = null; }
}

Map<String, dynamic> json(http.Response response) =>
    jsonDecode(response.body) as Map<String, dynamic>;

Future<http.Response> raw(http.Client client, String path,
    {String? token, String? proof, String scheme = 'DPoP'}) {
  return client.get(Uri.parse('$origin$path'), headers: {
    if (token != null) 'Authorization': '$scheme $token',
    if (proof != null) 'DPoP': proof,
    'X-Prometeo-Client': 'admin',
  });
}

DeviceKey installationKey(String record) =>
    DeviceKey.restore((jsonDecode(record) as Map<String, dynamic>)['key'] as String);

Future<void> initial(http.Client transport) async {
  expect((await raw(transport, '/api/v1/catalog/health')).statusCode, 200);
  final untrusted = IOClient(HttpClient(
      context: SecurityContext(withTrustedRoots: false)));
  try {
    await expectLater(raw(untrusted, '/api/v1/catalog/health'),
        throwsA(isA<HandshakeException>()));
  } finally {
    untrusted.close();
  }
  final session = await loginAdmin(username: 'admin', password: 'admin');
  final token = session.token;
  expect((await adminIdentity.restore())?.user['role'], 'admin');
  final category = await createIngredientCategory(token: token, name: 'E2E verduras');
  final ingredient = await createIngredient(
      token: token, name: 'E2E tomate', categoryId: category.id);
  final menu = await createMenu(token: token, name: 'E2E menú', hallAssignments: []);
  final primary = await createMenu(token: token, name: 'E2E primario', hallAssignments: []);
  final first = await createMenuCategory(token: token, menuId: menu.id, name: 'E2E entradas');
  final second = await createMenuCategory(token: token, menuId: menu.id, name: 'E2E fuertes');
  Future<CatalogProduct> product(String name, int value) => createMenuProduct(
      token: token, menuId: menu.id, name: name, description: 'Real Flutter HTTPS',
      value: value, categoryId: first.id, ingredientIds: [ingredient.id], hallIds: []);
  final one = await product('E2E plato uno', 2147483648);
  final two = await product('E2E plato dos', 1000);
  expect(one.value, 2147483648);
  final updated = await updateMenuProduct(
      token: token, productId: one.id, name: one.name, description: 'Máximo seguro',
      value: 9007199254740991, ingredientIds: [ingredient.id], hallIds: []);
  expect(updated.value, 9007199254740991);
  for (final invalid in [-1, 9007199254740992]) {
    await expectLater(
      updateMenuProduct(token: token, productId: one.id, name: one.name,
          description: 'Inválido', value: invalid,
          ingredientIds: [ingredient.id], hallIds: []),
      throwsA(isA<AdminRegistrationException>()
          .having((e) => e.statusCode, 'status', 422)
          .having((e) => e.code, 'code', 'INVALID_PRODUCT')),
    );
  }
  await reorderMenuCategories(token: token, menuId: menu.id,
      parentCategoryId: null, categoryIds: [second.id, first.id]);
  await reorderMenuProducts(token: token, categoryId: first.id,
      productIds: [two.id, one.id]);
  await renameMenuCategory(token: token, categoryId: first.id, name: 'E2E renombrada');
  await updateRoomMenus(token: token, roomId: 12345,
      configuration: RoomMenuConfiguration(primaryMenuId: primary.id,
          secondaryMenus: [SecondaryRoomMenuSelection(menuId: menu.id,
              productIds: [one.id, two.id])]));
  var snapshot = await getCatalog(token);
  var persisted = snapshot.menus.singleWhere((m) => m.id == menu.id);
  expect(persisted.categories.map((c) => c.id), [second.id, first.id]);
  expect(persisted.categories.last.name, 'E2E renombrada');
  expect(persisted.categories.last.products.map((p) => p.id), [two.id, one.id]);
  expect(persisted.secondaryHallIds, [12345]);
  expect(persisted.products.singleWhere((p) => p.id == one.id).hallIds, [12345]);
  await deactivateMenuProduct(token: token, productId: two.id);
  snapshot = await getCatalog(token);
  persisted = snapshot.menus.singleWhere((m) => m.id == menu.id);
  expect(persisted.products.map((p) => p.id), [one.id]);
  for (final path in ['/api/v1/catalog/menus', '/api/v1/catalog/menus/${menu.id}']) {
    expect((await adminIdentity.authenticatedRequest(
        token: token, method: 'GET', path: path)).statusCode, 200);
  }

  final record = (await adminSessionStorage.read())!;
  final key = installationKey(record);
  String proof(String path) => key.proof(
      method: 'GET', uri: Uri.parse('$origin$path'), token: token, now: DateTime.now());
  final resourceProof = proof('/api/v1/catalog');
  final wrongResource = await raw(transport, '/api/v1/catalog/menus',
      token: token, proof: resourceProof);
  expect(wrongResource.statusCode, 401);
  expect(json(wrongResource)['error'], 'INVALID_DPOP_PROOF');
  expect((await raw(transport, '/api/v1/catalog', token: token, proof: resourceProof)).statusCode, 200);
  expect((await raw(transport, '/api/v1/catalog', token: token, proof: resourceProof)).statusCode, 401);
  expect((await raw(transport, '/api/v1/catalog', token: token,
      proof: proof('/api/v1/catalog'), scheme: 'Bearer')).statusCode, 401);
  final waiterTransport = createTransport();
  final wrongClientTransport = createTransport();
  try {
    final waiter = IdentityClient(origin: Uri.parse(origin), clientName: 'operational',
        expectedRole: 'waiter', storage: MemoryStorage(), httpClient: waiterTransport);
    final waiterSession = await waiter.login('daguilastro', '1234567890@Bc');
    final denied = await waiter.authenticatedRequest(
        token: waiterSession.token, method: 'GET', path: '/api/v1/catalog');
    expect(denied.statusCode, 401);
    expect(json(denied)['error'], 'INVALID_SESSION');
    final wrongClient = IdentityClient(origin: Uri.parse(origin), clientName: 'admin',
        expectedRole: 'admin', storage: MemoryStorage(), httpClient: wrongClientTransport);
    await expectLater(wrongClient.login('daguilastro', '1234567890@Bc'),
        throwsA(isA<IdentityException>()
            .having((e) => e.statusCode, 'status', 403)
            .having((e) => e.code, 'code', 'CLIENT_NOT_ALLOWED')));
  } finally {
    waiterTransport.close();
    wrongClientTransport.close();
  }
  final restartProof = proof('/api/v1/catalog');
  expect((await raw(transport, '/api/v1/catalog', token: token, proof: restartProof)).statusCode, 200);
  await File('$directory/session.json').writeAsString(jsonEncode({
    'installation': record, 'token': token, 'menuId': menu.id,
    'productId': one.id, 'deletedProductId': two.id, 'replay': restartProof,
    'savedAt': DateTime.now().toUtc().toIso8601String(),
  }));
  print('E2E phase1: real admin login + CRUD/order/delete/BIGINT; resource binding/replay/Bearer 401; waiter catalog 401 and admin login 403');
}

Future<void> restored(http.Client transport) async {
  final state = jsonDecode(await File('$directory/session.json').readAsString())
      as Map<String, dynamic>;
  expect(DateTime.now().difference(DateTime.parse(state['savedAt'] as String)).inSeconds,
      lessThan(300), reason: 'Replay must still be fresh, not rejected merely by age');
  await adminSessionStorage.write(state['installation'] as String);
  expect((await adminIdentity.restore())?.user['role'], 'admin');
  final token = state['token'] as String;
  final snapshot = await getCatalog(token);
  final menu = snapshot.menus.singleWhere((m) => m.id == state['menuId']);
  expect(menu.products.singleWhere((p) => p.id == state['productId']).value, 9007199254740991);
  expect(menu.products.where((p) => p.id == state['deletedProductId']), isEmpty);
  final replay = await raw(transport, '/api/v1/catalog',
      token: token, proof: state['replay'] as String);
  expect(replay.statusCode, 401);
  expect(json(replay)['error'], 'INVALID_DPOP_PROOF');
  final key = installationKey(state['installation'] as String);
  final proof = key.proof(method: 'GET', uri: Uri.parse('$origin/api/v1/catalog'),
      token: token, now: DateTime.now());
  expect((await raw(transport, '/api/v1/catalog', token: token, proof: proof)).statusCode, 200);
  print('E2E phase2: identity session, exact BIGINT, logical delete and fresh replay survive catalog + PostgreSQL restart');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('real Flutter admin/device_auth -> verified NGINX TLS -> Drogon -> PostgreSQL', () async {
    FlutterSecureStorage.setMockInitialValues({});
    await HttpOverrides.runWithHttpOverrides(() async {
      final transport = createTransport();
      try {
        if (phase == 'initial') { await initial(transport); }
        else if (phase == 'restored') { await restored(transport); }
        else { fail('Explicit E2E_PHASE required'); }
      } finally {
        transport.close();
      }
    }, RealSockets());
  }, timeout: const Timeout(Duration(minutes: 3)));
}
