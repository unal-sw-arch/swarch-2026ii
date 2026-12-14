import 'package:flutter/material.dart';

import '../../../services/admin_api.dart';
import '../../../utils/money.dart';
import '../halls/room_layout_models.dart';
import 'catalog_models.dart';

part 'parts/catalog_views.dart';
part 'parts/catalog_ordering.dart';
part 'parts/page_components.dart';
part 'parts/catalog_actions.dart';
part 'parts/catalog_persistence.dart';
part 'parts/catalog_card.dart';
part 'parts/menu_dialog.dart';
part 'parts/category_dialog.dart';
part 'parts/ingredient_dialog.dart';
part 'parts/product_dialog.dart';

typedef LoadCatalog = Future<CatalogSnapshot> Function(String token);
typedef LoadMenuRooms = Future<List<RoomSummary>> Function(String token);
typedef AddMenu =
    Future<RestaurantMenu> Function({
      required String token,
      required String name,
      required List<MenuHallAssignment> hallAssignments,
    });
typedef AddIngredient =
    Future<CatalogIngredient> Function({
      required String token,
      required String name,
      required int categoryId,
      String? description,
    });
typedef AddCategory =
    Future<MenuCategory> Function({
      required String token,
      required int menuId,
      required String name,
      int? parentCategoryId,
      bool isSpecial,
    });
typedef AddProduct =
    Future<CatalogProduct> Function({
      required String token,
      required int menuId,
      required String name,
      required String description,
      required int value,
      required int categoryId,
      required List<int> ingredientIds,
      required List<int> hallIds,
    });
typedef UpdateProduct =
    Future<CatalogProduct> Function({
      required String token,
      required int productId,
      required String name,
      required String description,
      required int value,
      required List<int> ingredientIds,
      required List<int> hallIds,
    });
typedef DeactivateProduct =
    Future<void> Function({required String token, required int productId});
typedef ReorderProducts =
    Future<void> Function({
      required String token,
      required int categoryId,
      required List<int> productIds,
    });
typedef ReorderCategories =
    Future<void> Function({
      required String token,
      required int menuId,
      required int? parentCategoryId,
      required List<int> categoryIds,
    });
typedef RenameCategory =
    Future<void> Function({
      required String token,
      required int categoryId,
      required String name,
    });

class MenusPage extends StatefulWidget {
  const MenusPage({
    super.key,
    required this.spanish,
    required this.token,
    this.loadCatalog = getCatalog,
    this.loadRooms = getOperationRooms,
    this.addMenu = createMenu,
    this.addIngredient = createIngredient,
    this.addCategory = createMenuCategory,
    this.addProduct = createMenuProduct,
    this.updateProduct = updateMenuProduct,
    this.deactivateProduct = deactivateMenuProduct,
    this.reorderProducts = reorderMenuProducts,
    this.reorderCategories = reorderMenuCategories,
    this.renameCategory = renameMenuCategory,
  });
  final bool spanish;
  final String token;
  final LoadCatalog loadCatalog;
  final LoadMenuRooms loadRooms;
  final AddMenu addMenu;
  final AddIngredient addIngredient;
  final AddCategory addCategory;
  final AddProduct addProduct;
  final UpdateProduct updateProduct;
  final DeactivateProduct deactivateProduct;
  final ReorderProducts reorderProducts;
  final ReorderCategories reorderCategories;
  final RenameCategory renameCategory;
  @override
  State<MenusPage> createState() => _MenusPageState();
}

class _MenusPageState extends State<MenusPage> {
  CatalogSnapshot _catalog = const CatalogSnapshot(menus: [], ingredients: []);
  List<RoomSummary>? _rooms;
  bool _roomsLoading = true;
  String? _roomsError;
  bool get _roomsAvailable =>
      !_roomsLoading && _roomsError == null && _rooms != null;
  int? _menuId;
  int? _categoryId;
  final Map<int, List<CatalogProduct>> _productOrderOverrides = {};
  final Set<int> _savingProductOrder = {};
  final Map<String, List<MenuCategory>> _categoryOrderOverrides = {};
  final Set<String> _savingCategoryOrder = {};
  bool _loading = true;
  String? _error;
  bool get _es => widget.spanish;
  RestaurantMenu? get _menu =>
      _catalog.menus.where((item) => item.id == _menuId).firstOrNull;
  MenuCategory? get _category =>
      _findCategory(_menu?.categories ?? const [], _categoryId);

  MenuCategory? _findCategory(List<MenuCategory> categories, int? id) {
    if (id == null) return null;
    for (final category in categories) {
      if (category.id == id) return category;
      final nested = _findCategory(category.subcategories, id);
      if (nested != null) return nested;
    }
    return null;
  }

  @override
  void initState() {
    super.initState();
    _load();
    _loadRooms();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final catalog = await widget.loadCatalog(widget.token);
      if (!mounted) return;
      _catalog = catalog;
      _productOrderOverrides.clear();
      _categoryOrderOverrides.clear();
      if (_menuId != null && _menu == null) _resetNavigation();
    } on Object {
      _error = _es
          ? 'No se pudo cargar el catálogo.'
          : 'The catalog could not be loaded.';
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _loadRooms() async {
    setState(() {
      _roomsLoading = true;
      _roomsError = null;
    });
    try {
      final rooms = await widget.loadRooms(widget.token);
      if (!mounted) return;
      _rooms = rooms;
    } on Object {
      if (!mounted) return;
      _roomsError = _es
          ? 'No se pudieron cargar los salones. Las asignaciones existentes se conservan.'
          : 'Halls could not be loaded. Existing assignments are preserved.';
    } finally {
      if (mounted) setState(() => _roomsLoading = false);
    }
  }

  void _resetNavigation() {
    _menuId = null;
    _categoryId = null;
  }

  @override
  Widget build(BuildContext context) => Column(
    children: [
      if (_roomsLoading || _roomsError != null)
        Padding(
          padding: const EdgeInsets.fromLTRB(28, 12, 28, 0),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  _roomsError ??
                      (_es
                          ? 'Cargando salones; asignaciones no disponibles.'
                          : 'Loading halls; assignments unavailable.'),
                ),
              ),
              if (_roomsError != null)
                TextButton.icon(
                  key: const ValueKey('retry-menu-rooms'),
                  onPressed: _loadRooms,
                  icon: const Icon(Icons.refresh),
                  label: Text(_es ? 'Reintentar salones' : 'Retry halls'),
                ),
            ],
          ),
        ),
      Expanded(child: _catalogContent()),
    ],
  );

  Widget _catalogContent() {
    if (_loading) return const Center(child: CircularProgressIndicator());
    if (_error != null) {
      return Center(
        child: OutlinedButton.icon(
          onPressed: _load,
          icon: const Icon(Icons.refresh),
          label: Text(_error!),
        ),
      );
    }
    if (_category != null) return _categoryDetail(_category!);
    if (_menu != null) return _menuDetail(_menu!);
    return _overview();
  }
}
