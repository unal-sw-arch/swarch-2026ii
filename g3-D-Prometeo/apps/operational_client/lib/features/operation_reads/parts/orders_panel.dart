import 'package:flutter/material.dart';

import '../../../services/operation_api/operation_api.dart';

const _ordersInk = Color(0xFF222326);
const _ordersMuted = Color(0xFF7A7D82);
const _ordersLine = Color(0xFFE3E4E4);
const _ordersError = Color(0xFFB64A4A);

/// Panel funcional de pedidos abiertos de un salón.
///
/// Solo presenta el estado que ya calculó el controlador; las mutaciones y los
/// errores del backend los resuelve la vista.
class OrdersPanel extends StatelessWidget {
  const OrdersPanel({
    super.key,
    required this.orders,
    required this.ordersVersion,
    required this.syncing,
    required this.error,
    required this.spanish,
    required this.tableIdentifiers,
    required this.onRetry,
    required this.onExternal,
    required this.onHistory,
    required this.onAddProduct,
    required this.onEditQuantity,
    required this.onRemoveItem,
    required this.onDeliverItem,
    required this.onDeliverAll,
    required this.onTransfer,
    required this.onPay,
  });

  final List<OperationOrder> orders;
  final int ordersVersion;
  final bool syncing;
  final String? error;
  final bool spanish;
  final Map<int, String> tableIdentifiers;
  final VoidCallback onRetry;
  final VoidCallback onExternal;
  final VoidCallback onHistory;
  final ValueChanged<OperationOrder> onAddProduct;
  final void Function(OperationOrder order, OrderItem item) onEditQuantity;
  final void Function(OperationOrder order, OrderItem item) onRemoveItem;
  final void Function(OperationOrder order, OrderItem item) onDeliverItem;
  final ValueChanged<OperationOrder> onDeliverAll;
  final ValueChanged<OperationOrder> onTransfer;
  final ValueChanged<OperationOrder> onPay;

  @override
  Widget build(BuildContext context) {
    final failure = error;
    return Container(
      key: const ValueKey('operation-orders'),
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: _ordersLine),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 12,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                spanish ? 'Pedidos' : 'Orders',
                style: const TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.w700,
                  color: _ordersInk,
                ),
              ),
              Text(
                '${spanish ? 'Versión' : 'Version'}: $ordersVersion',
                key: const ValueKey('orders-version'),
                style: const TextStyle(color: _ordersMuted),
              ),
              if (syncing)
                const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(
                    key: ValueKey('orders-syncing'),
                    strokeWidth: 2,
                  ),
                ),
            ],
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 10,
            runSpacing: 8,
            children: [
              OutlinedButton.icon(
                key: const ValueKey('orders-external'),
                onPressed: onExternal,
                icon: const Icon(Icons.person_add_alt_outlined, size: 18),
                label: Text(spanish ? 'Pedido externo' : 'External order'),
              ),
              OutlinedButton.icon(
                key: const ValueKey('orders-history'),
                onPressed: onHistory,
                icon: const Icon(Icons.history_outlined, size: 18),
                label: Text(spanish ? 'Historial' : 'History'),
              ),
            ],
          ),
          const SizedBox(height: 12),
          if (failure != null) _error(failure),
          if (orders.isEmpty)
            Text(
              spanish ? 'No hay pedidos abiertos.' : 'No open orders.',
              key: const ValueKey('orders-empty'),
              style: const TextStyle(color: _ordersMuted),
            )
          else
            for (final order in orders) ...[
              _OrderCard(
                order: order,
                spanish: spanish,
                tableIdentifiers: tableIdentifiers,
                onAddProduct: () => onAddProduct(order),
                onEditQuantity: (item) => onEditQuantity(order, item),
                onRemoveItem: (item) => onRemoveItem(order, item),
                onDeliverItem: (item) => onDeliverItem(order, item),
                onDeliverAll: () => onDeliverAll(order),
                onTransfer: () => onTransfer(order),
                onPay: () => onPay(order),
              ),
              const SizedBox(height: 10),
            ],
        ],
      ),
    );
  }

  Widget _error(String message) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: Row(
      children: [
        Expanded(
          child: Text(
            message,
            key: const ValueKey('orders-error'),
            style: const TextStyle(color: _ordersError),
          ),
        ),
        TextButton(
          key: const ValueKey('orders-retry'),
          onPressed: onRetry,
          child: Text(spanish ? 'Reintentar' : 'Retry'),
        ),
      ],
    ),
  );
}

class _OrderCard extends StatelessWidget {
  const _OrderCard({
    required this.order,
    required this.spanish,
    required this.tableIdentifiers,
    required this.onAddProduct,
    required this.onEditQuantity,
    required this.onRemoveItem,
    required this.onDeliverItem,
    required this.onDeliverAll,
    required this.onTransfer,
    required this.onPay,
  });

  final OperationOrder order;
  final bool spanish;
  final Map<int, String> tableIdentifiers;
  final VoidCallback onAddProduct;
  final ValueChanged<OrderItem> onEditQuantity;
  final ValueChanged<OrderItem> onRemoveItem;
  final ValueChanged<OrderItem> onDeliverItem;
  final VoidCallback onDeliverAll;
  final VoidCallback onTransfer;
  final VoidCallback onPay;

  String get _origin {
    if (order.external) {
      final name = order.customerName;
      return name == null
          ? (spanish ? 'Externo' : 'External')
          : '${spanish ? 'Externo' : 'External'} · $name';
    }
    final table = order.tableId;
    final identifier = table == null ? null : tableIdentifiers[table];
    return spanish
        ? 'Mesa ${identifier ?? table ?? '?'}'
        : 'Table ${identifier ?? table ?? '?'}';
  }

  String get _status => switch (order.status) {
    OrderStatus.waiting => spanish ? 'Pendiente' : 'Waiting',
    OrderStatus.eating => spanish ? 'Servido' : 'Eating',
    OrderStatus.closed => spanish ? 'Cobrado' : 'Closed',
  };

  @override
  Widget build(BuildContext context) {
    final pending = order.pendingQuantity;
    return Container(
      key: ValueKey('order-card-${order.id}'),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFFFAFAFA),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: _ordersLine),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 10,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                '$_origin · #${order.id}',
                style: const TextStyle(
                  color: _ordersInk,
                  fontWeight: FontWeight.w600,
                ),
              ),
              Text(_status, style: const TextStyle(color: _ordersMuted)),
              Text(
                '${spanish ? 'Total' : 'Total'}: ${order.total}',
                key: ValueKey('order-total-${order.id}'),
                style: const TextStyle(
                  color: _ordersInk,
                  fontWeight: FontWeight.w600,
                ),
              ),
              Text(
                '${spanish ? 'Pagado' : 'Paid'}: ${order.totalPaid}',
                key: ValueKey('order-paid-${order.id}'),
                style: const TextStyle(color: _ordersMuted),
              ),
              Text(
                '${spanish ? 'Restante' : 'Remaining'}: ${order.remaining}',
                key: ValueKey('order-remaining-${order.id}'),
                style: const TextStyle(
                  color: _ordersInk,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
          if (order.payments.isNotEmpty) ...[
            const SizedBox(height: 6),
            for (final payment in order.payments)
              Text(
                '${payment.method} · ${payment.amount}',
                key: ValueKey('order-payment-${order.id}-${payment.id}'),
                style: const TextStyle(color: _ordersMuted),
              ),
          ],
          const SizedBox(height: 8),
          for (final item in order.items)
            Row(
              key: ValueKey('order-item-${order.id}-${item.id}'),
              children: [
                Expanded(
                  child: Text(
                    '${item.name} · ${item.quantity} × ${item.unitValue}',
                    style: const TextStyle(color: _ordersInk),
                  ),
                ),
                Text(
                  '${item.deliveredQuantity}/${item.quantity}',
                  key: ValueKey('order-delivered-${order.id}-${item.id}'),
                  style: const TextStyle(color: _ordersMuted),
                ),
                IconButton(
                  key: ValueKey('order-edit-${order.id}-${item.id}'),
                  tooltip: spanish ? 'Cambiar cantidad' : 'Change quantity',
                  icon: const Icon(Icons.edit_outlined, size: 18),
                  onPressed: () => onEditQuantity(item),
                ),
                IconButton(
                  key: ValueKey('order-remove-${order.id}-${item.id}'),
                  tooltip: spanish ? 'Quitar línea' : 'Remove line',
                  icon: const Icon(Icons.delete_outline, size: 18),
                  onPressed: () => onRemoveItem(item),
                ),
                if (item.pendingQuantity > 0)
                  TextButton(
                    key: ValueKey('order-deliver-${order.id}-${item.id}'),
                    onPressed: () => onDeliverItem(item),
                    child: Text(spanish ? 'Entregar' : 'Deliver'),
                  ),
              ],
            ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              OutlinedButton.icon(
                key: ValueKey('order-add-${order.id}'),
                onPressed: onAddProduct,
                icon: const Icon(Icons.add, size: 18),
                label: Text(spanish ? 'Añadir producto' : 'Add product'),
              ),
              if (pending > 0)
                OutlinedButton.icon(
                  key: ValueKey('order-deliver-all-${order.id}'),
                  onPressed: onDeliverAll,
                  icon: const Icon(Icons.done_all, size: 18),
                  label: Text(spanish ? 'Entregar todo' : 'Deliver all'),
                ),
              if (!order.external)
                OutlinedButton.icon(
                  key: ValueKey('order-transfer-${order.id}'),
                  onPressed: onTransfer,
                  icon: const Icon(Icons.swap_horiz, size: 18),
                  label: Text(spanish ? 'Trasladar' : 'Transfer'),
                ),
              FilledButton.icon(
                key: ValueKey('order-pay-${order.id}'),
                onPressed: onPay,
                icon: const Icon(Icons.payments_outlined, size: 18),
                label: Text(spanish ? 'Cobrar' : 'Charge'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
