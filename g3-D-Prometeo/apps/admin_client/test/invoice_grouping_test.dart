import 'package:flutter_test/flutter_test.dart';
import 'package:restaurante_admin/features/operation_reads/parts/invoice_grouping.dart';
import 'package:restaurante_admin/services/operation_api/operation_api.dart';

OperationOrder _order(List<OrderItem> items) => OperationOrder(
  id: 7,
  hallId: 1,
  tableId: 3,
  external: false,
  customerName: null,
  status: OperationOrderStatus.waiting,
  openedBy: 9,
  openedAt: DateTime.utc(2026, 11, 26, 12),
  closedAt: null,
  items: items,
  total: items.fold(0, (sum, item) => sum + item.unitValue * item.quantity),
  payments: const [],
  totalPaid: 0,
  remaining: items.fold(0, (sum, item) => sum + item.unitValue * item.quantity),
);

void main() {
  test('orders parents before children and keeps orphans', () {
    final order = _order(const [
      OrderItem(
        id: 12,
        productId: 6,
        name: 'Extra',
        unitValue: 500,
        quantity: 1,
        deliveredQuantity: 0,
        parentOrderItemId: 11,
        categorySpecial: true,
      ),
      OrderItem(
        id: 11,
        productId: 5,
        name: 'Café',
        unitValue: 3500,
        quantity: 2,
        deliveredQuantity: 0,
      ),
      OrderItem(
        id: 13,
        productId: 9,
        name: 'Huérfano',
        unitValue: 100,
        quantity: 1,
        deliveredQuantity: 0,
        parentOrderItemId: 99,
      ),
    ]);

    expect(orderedOrderItems(order).map((item) => item.id), [11, 12, 13]);
  });

  test('groups identical lines by product, note, removed and parent', () {
    final order = _order(const [
      OrderItem(
        id: 11,
        productId: 5,
        name: 'Café',
        unitValue: 3500,
        quantity: 1,
        deliveredQuantity: 0,
      ),
      OrderItem(
        id: 12,
        productId: 5,
        name: 'Café',
        unitValue: 3500,
        quantity: 2,
        deliveredQuantity: 0,
      ),
      OrderItem(
        id: 13,
        productId: 5,
        name: 'Café',
        unitValue: 3500,
        quantity: 1,
        deliveredQuantity: 0,
        specifications: 'Sin azúcar',
      ),
      OrderItem(
        id: 14,
        productId: 5,
        name: 'Café',
        unitValue: 3500,
        quantity: 1,
        deliveredQuantity: 0,
        removedIngredientIds: [2],
      ),
      OrderItem(
        id: 15,
        productId: 6,
        name: 'Extra',
        unitValue: 500,
        quantity: 1,
        deliveredQuantity: 0,
        parentOrderItemId: 11,
        categorySpecial: true,
      ),
    ]);

    final groups = invoiceGroups(order);

    expect(groups, hasLength(4));
    expect(groups[0].quantity, 3);
    expect(groups[0].total, 10500);
    expect(groups[1].parentOrderItemId, 11);
    expect(groups[2].specifications, 'Sin azúcar');
    expect(groups[3].removedIngredientIds, [2]);
    expect(invoiceTotal(order), 18000);
  });
}
