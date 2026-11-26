import '../../../services/operation_api/operation_api.dart';

/// Línea agregada de factura: agrupa líneas idénticas del pedido.
class InvoiceGroup {
  const InvoiceGroup({
    required this.productId,
    required this.name,
    required this.unitValue,
    required this.quantity,
    required this.total,
    required this.specifications,
    required this.removedIngredientIds,
    required this.parentOrderItemId,
    required this.categoryName,
    required this.categorySpecial,
  });

  final int productId;
  final String name;
  final int unitValue;
  final int quantity;
  final int total;
  final String? specifications;
  final List<int> removedIngredientIds;
  final int? parentOrderItemId;
  final String categoryName;
  final bool categorySpecial;
}

/// Ordena las líneas con cada padre seguido de sus hijos.
///
/// Las líneas huérfanas se conservan al final para no ocultar datos.
List<OrderItem> orderedOrderItems(OperationOrder order) {
  final children = <int?, List<OrderItem>>{};
  for (final item in order.items) {
    children.putIfAbsent(item.parentOrderItemId, () => []).add(item);
  }
  final visited = <int>{};
  final result = <OrderItem>[];
  void visit(OrderItem item) {
    if (!visited.add(item.id)) return;
    result.add(item);
    for (final child in children[item.id] ?? const <OrderItem>[]) {
      visit(child);
    }
  }

  for (final root in children[null] ?? const <OrderItem>[]) {
    visit(root);
  }
  for (final item in order.items) {
    visit(item);
  }
  return List.unmodifiable(result);
}

/// Agrupa líneas idénticas por producto, nota, ingredientes retirados y padre.
///
/// El total agregado es `Σ unitValue * quantity`; el orden sigue la factura
/// visible (padres antes que hijos).
List<InvoiceGroup> invoiceGroups(OperationOrder order) {
  final grouped = <String, InvoiceGroup>{};
  for (final item in orderedOrderItems(order)) {
    final removed = [...item.removedIngredientIds]..sort();
    final key = [
      item.productId,
      item.specifications ?? '',
      removed.join(','),
      item.parentOrderItemId ?? 'root',
    ].join('\u0000');
    final current = grouped[key];
    if (current == null) {
      grouped[key] = InvoiceGroup(
        productId: item.productId,
        name: item.name,
        unitValue: item.unitValue,
        quantity: item.quantity,
        total: item.unitValue * item.quantity,
        specifications: item.specifications,
        removedIngredientIds: List.unmodifiable(removed),
        parentOrderItemId: item.parentOrderItemId,
        categoryName: item.categoryName,
        categorySpecial: item.categorySpecial,
      );
      continue;
    }
    grouped[key] = InvoiceGroup(
      productId: current.productId,
      name: current.name,
      unitValue: current.unitValue,
      quantity: current.quantity + item.quantity,
      total: current.total + item.unitValue * item.quantity,
      specifications: current.specifications,
      removedIngredientIds: current.removedIngredientIds,
      parentOrderItemId: current.parentOrderItemId,
      categoryName: current.categoryName,
      categorySpecial: current.categorySpecial,
    );
  }
  return List.unmodifiable(grouped.values);
}

/// Total facturado de un pedido a partir de sus líneas.
int invoiceTotal(OperationOrder order) =>
    order.items.fold(0, (sum, item) => sum + item.unitValue * item.quantity);
