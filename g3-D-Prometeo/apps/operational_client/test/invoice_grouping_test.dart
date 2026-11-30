import 'package:flutter_test/flutter_test.dart';
import 'package:restaurante_operational/features/operation_reads/parts/invoice_grouping.dart';
import 'package:restaurante_operational/services/operation_api/operation_api.dart';

OperationOrder _order(List<OrderItem> items) {
  final total = invoiceTotalFromItems(items);
  return OperationOrder(
    id: 1,
    hallId: 7,
    tableId: 11,
    external: false,
    customerName: null,
    status: OrderStatus.waiting,
    openedBy: 7,
    openedAt: DateTime.utc(2026, 11, 26, 12),
    closedAt: null,
    items: items,
    total: total,
    accounts: const [],
    accountsTotal: 0,
    unassigned: total,
    payments: const [],
    totalPaid: 0,
    remaining: total,
    totalTip: 0,
  );
}

int invoiceTotalFromItems(List<OrderItem> items) =>
    items.fold(0, (sum, item) => sum + item.unitValue * item.quantity);

void main() {
  test('groups identical lines by product, note, removed and parent', () {
    final order = _order(const [
      OrderItem(
        id: 1,
        productId: 5,
        name: 'Café',
        unitValue: 3500,
        quantity: 2,
        deliveredQuantity: 0,
        specifications: 'Sin hielo',
        removedIngredientIds: [3, 2],
      ),
      OrderItem(
        id: 2,
        productId: 5,
        name: 'Café',
        unitValue: 3500,
        quantity: 1,
        deliveredQuantity: 0,
        specifications: 'Sin hielo',
        removedIngredientIds: [2, 3],
      ),
      OrderItem(
        id: 3,
        productId: 5,
        name: 'Café',
        unitValue: 3500,
        quantity: 1,
        deliveredQuantity: 0,
      ),
      OrderItem(
        id: 4,
        productId: 6,
        name: 'Extra',
        unitValue: 500,
        quantity: 1,
        deliveredQuantity: 0,
        parentOrderItemId: 1,
        categorySpecial: true,
      ),
    ]);

    final groups = invoiceGroups(order);
    expect(groups, hasLength(3));
    expect(groups[0].quantity, 3);
    expect(groups[0].total, 10500);
    expect(groups[0].removedIngredientIds, [2, 3]);
    expect(groups[1].parentOrderItemId, 1);
    expect(groups[1].total, 500);
    expect(groups[2].quantity, 1);
    expect(groups[2].total, 3500);
    expect(groups[2].specifications, isNull);
    expect(invoiceTotal(order), 14500);
  });

  test('orders parents before their children and keeps orphans visible', () {
    final order = _order(const [
      OrderItem(
        id: 4,
        productId: 6,
        name: 'Extra',
        unitValue: 500,
        quantity: 1,
        deliveredQuantity: 0,
        parentOrderItemId: 1,
        categorySpecial: true,
      ),
      OrderItem(
        id: 1,
        productId: 5,
        name: 'Café',
        unitValue: 3500,
        quantity: 1,
        deliveredQuantity: 0,
      ),
      OrderItem(
        id: 9,
        productId: 7,
        name: 'Huérfano',
        unitValue: 100,
        quantity: 1,
        deliveredQuantity: 0,
        parentOrderItemId: 99,
      ),
    ]);
    expect(orderedOrderItems(order).map((item) => item.id), [1, 4, 9]);
    expect(invoiceGroups(order).map((group) => group.name), [
      'Café',
      'Extra',
      'Huérfano',
    ]);
  });
}
