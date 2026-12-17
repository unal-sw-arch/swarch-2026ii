import '../../../services/operation_api/operation_api.dart';

/// Borrador de una línea antes de enviarla al backend.
class ProductLineDraft {
  const ProductLineDraft({
    required this.productId,
    required this.quantity,
    this.specifications,
    this.removedIngredientIds = const [],
    this.parentItemId,
  });

  final int productId;
  final int quantity;
  final String? specifications;
  final List<int> removedIngredientIds;
  final int? parentItemId;
}

/// Producto de un borrador con su copia de catálogo para pintarlo.
class DraftProductLine {
  const DraftProductLine({
    required this.product,
    required this.quantity,
    this.specifications,
    this.removedIngredientIds = const [],
    this.parentIndex,
    this.parentItemId,
  });

  final HallProduct product;
  final int quantity;
  final String? specifications;
  final List<int> removedIngredientIds;

  /// Índice de otra línea del mismo lote (solo en el editor por lote).
  final int? parentIndex;

  /// Línea ya guardada del pedido (solo al editar una línea existente).
  final int? parentItemId;

  int get total => product.value * quantity;
}
