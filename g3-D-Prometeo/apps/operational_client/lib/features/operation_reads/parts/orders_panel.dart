import 'package:flutter/material.dart';

import '../../../services/operation_api/operation_api.dart';
import 'invoice_grouping.dart';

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
    required this.onAddBatch,
    required this.onEditNote,
    required this.onEditQuantity,
    required this.onRemoveItem,
    required this.onDeliverItem,
    required this.onUndoDelivery,
    required this.onDeliverAll,
    required this.onTransfer,
    required this.onAccounts,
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
  final ValueChanged<OperationOrder> onAddBatch;
  final Future<String?> Function(OperationOrder order, String? note) onEditNote;
  final void Function(OperationOrder order, OrderItem item) onEditQuantity;
  final void Function(OperationOrder order, OrderItem item) onRemoveItem;
  final void Function(OperationOrder order, OrderItem item) onDeliverItem;
  final void Function(OperationOrder order, OrderItem item) onUndoDelivery;
  final ValueChanged<OperationOrder> onDeliverAll;
  final ValueChanged<OperationOrder> onTransfer;
  final ValueChanged<OperationOrder> onAccounts;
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
                onAddBatch: () => onAddBatch(order),
                onEditNote: (note) => onEditNote(order, note),
                onEditQuantity: (item) => onEditQuantity(order, item),
                onRemoveItem: (item) => onRemoveItem(order, item),
                onDeliverItem: (item) => onDeliverItem(order, item),
                onUndoDelivery: (item) => onUndoDelivery(order, item),
                onDeliverAll: () => onDeliverAll(order),
                onTransfer: () => onTransfer(order),
                onAccounts: () => onAccounts(order),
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
    required this.onAddBatch,
    required this.onEditNote,
    required this.onEditQuantity,
    required this.onRemoveItem,
    required this.onDeliverItem,
    required this.onUndoDelivery,
    required this.onDeliverAll,
    required this.onTransfer,
    required this.onAccounts,
    required this.onPay,
  });

  final OperationOrder order;
  final bool spanish;
  final Map<int, String> tableIdentifiers;
  final VoidCallback onAddProduct;
  final VoidCallback onAddBatch;
  final Future<String?> Function(String? note) onEditNote;
  final ValueChanged<OrderItem> onEditQuantity;
  final ValueChanged<OrderItem> onRemoveItem;
  final ValueChanged<OrderItem> onDeliverItem;
  final ValueChanged<OrderItem> onUndoDelivery;
  final VoidCallback onDeliverAll;
  final VoidCallback onTransfer;
  final VoidCallback onAccounts;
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

  String _paymentLabel(OrderPayment payment) {
    final buffer = StringBuffer('${payment.method} · ${payment.amount}');
    if (payment.tip > 0) {
      buffer.write(' · ${spanish ? 'propina' : 'tip'} ${payment.tip}');
    }
    final change = payment.change;
    if (change != null && change > 0) {
      buffer.write(' · ${spanish ? 'cambio' : 'change'} $change');
    }
    return buffer.toString();
  }

  String _accountLabel(OrderAccount account) {
    final kind = account.kind == OrderAccountKind.products
        ? (spanish ? 'Productos' : 'Products')
        : (spanish ? 'Importe' : 'Amount');
    final status = account.status == OrderAccountStatus.open
        ? (spanish ? 'Abierta' : 'Open')
        : (spanish ? 'Pagada' : 'Paid');
    final tip = order.tipForAccount(account.id);
    final tipText = tip > 0 ? ' · ${spanish ? 'propina' : 'tip'} $tip' : '';
    return '${spanish ? 'Cuenta' : 'Account'} #${account.id} · $kind · '
        '${account.subtotal} · $status$tipText';
  }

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
              Text(
                '${spanish ? 'Cuentas' : 'Accounts'}: ${order.accountsTotal}',
                key: ValueKey('order-accounts-total-${order.id}'),
                style: const TextStyle(color: _ordersMuted),
              ),
              Text(
                '${spanish ? 'Sin asignar' : 'Unassigned'}: '
                '${order.unassigned}',
                key: ValueKey('order-unassigned-${order.id}'),
                style: const TextStyle(color: _ordersMuted),
              ),
              Text(
                '${spanish ? 'Propina' : 'Tip'}: ${order.totalTip}',
                key: ValueKey('order-total-tip-${order.id}'),
                style: const TextStyle(color: _ordersMuted),
              ),
            ],
          ),
          if (order.payments.isNotEmpty) ...[
            const SizedBox(height: 6),
            for (final payment in order.payments)
              Text(
                _paymentLabel(payment),
                key: ValueKey('order-payment-${order.id}-${payment.id}'),
                style: const TextStyle(color: _ordersMuted),
              ),
          ],
          if (order.accounts.isNotEmpty) ...[
            const SizedBox(height: 6),
            for (final account in order.accounts)
              Text(
                _accountLabel(account),
                key: ValueKey('order-account-${order.id}-${account.id}'),
                style: const TextStyle(color: _ordersMuted),
              ),
            Text(
              spanish
                  ? 'Las cuentas bloquean las líneas y el cobro directo.'
                  : 'Accounts lock the lines and the direct charge.',
              key: ValueKey('order-accounts-locked-${order.id}'),
              style: const TextStyle(color: _ordersMuted, fontSize: 12),
            ),
          ],
          const SizedBox(height: 8),
          _OrderNoteField(
            spanish: spanish,
            initialNote: order.description,
            onSubmit: onEditNote,
          ),
          const SizedBox(height: 8),
          for (final item in orderedOrderItems(order)) _itemRow(item),
          const SizedBox(height: 8),
          _invoiceSection(),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              OutlinedButton.icon(
                key: ValueKey('order-add-${order.id}'),
                onPressed: order.accounts.isEmpty ? onAddProduct : null,
                icon: const Icon(Icons.add, size: 18),
                label: Text(spanish ? 'Añadir producto' : 'Add product'),
              ),
              OutlinedButton.icon(
                key: const ValueKey('order-add-batch'),
                onPressed: order.accounts.isEmpty ? onAddBatch : null,
                icon: const Icon(Icons.playlist_add, size: 18),
                label: Text(spanish ? 'Añadir por lote' : 'Add batch'),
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
              OutlinedButton.icon(
                key: ValueKey('order-accounts-${order.id}'),
                onPressed: onAccounts,
                icon: const Icon(Icons.call_split, size: 18),
                label: Text(spanish ? 'Cuentas' : 'Accounts'),
              ),
              FilledButton.icon(
                key: ValueKey('order-pay-${order.id}'),
                onPressed: order.accounts.isEmpty ? onPay : null,
                icon: const Icon(Icons.payments_outlined, size: 18),
                label: Text(spanish ? 'Cobrar' : 'Charge'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _itemRow(OrderItem item) {
    final isChild = item.parentOrderItemId != null;
    final details = <Widget>[
      if (item.categoryName.isNotEmpty)
        Text(
          item.categoryName,
          style: const TextStyle(color: _ordersMuted, fontSize: 12),
        ),
      if (item.specifications != null)
        Text(
          '${spanish ? 'Nota' : 'Note'}: ${item.specifications}',
          key: ValueKey('order-item-spec-${order.id}-${item.id}'),
          style: const TextStyle(color: _ordersMuted, fontSize: 12),
        ),
      if (item.removedIngredientIds.isNotEmpty)
        Text(
          '${spanish ? 'Sin' : 'Without'}: '
          '${item.removedIngredientIds.join(', ')}',
          style: const TextStyle(color: _ordersMuted, fontSize: 12),
        ),
    ];
    final row = Row(
      key: ValueKey('order-item-${order.id}-${item.id}'),
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '${isChild ? '↳ ' : ''}'
                '${item.name} · ${item.quantity} × ${item.unitValue}',
                style: const TextStyle(color: _ordersInk),
              ),
              ...details,
            ],
          ),
        ),
        Text(
          '${item.deliveredQuantity}/${item.quantity}',
          key: ValueKey('order-delivered-${order.id}-${item.id}'),
          style: const TextStyle(color: _ordersMuted),
        ),
        if (item.deliveredQuantity > 0)
          IconButton(
            key: ValueKey('order-item-undo-delivery-${item.id}'),
            tooltip: spanish ? 'Deshacer entrega' : 'Undo delivery',
            icon: const Icon(Icons.undo, size: 18),
            onPressed: () => onUndoDelivery(item),
          ),
        IconButton(
          key: ValueKey('order-edit-${order.id}-${item.id}'),
          tooltip: spanish ? 'Editar línea' : 'Edit line',
          icon: const Icon(Icons.edit_outlined, size: 18),
          onPressed: order.accounts.isEmpty ? () => onEditQuantity(item) : null,
        ),
        IconButton(
          key: ValueKey('order-remove-${order.id}-${item.id}'),
          tooltip: spanish ? 'Quitar línea' : 'Remove line',
          icon: const Icon(Icons.delete_outline, size: 18),
          onPressed: order.accounts.isEmpty ? () => onRemoveItem(item) : null,
        ),
        if (item.pendingQuantity > 0)
          TextButton(
            key: ValueKey('order-deliver-${order.id}-${item.id}'),
            onPressed: () => onDeliverItem(item),
            child: Text(spanish ? 'Entregar' : 'Deliver'),
          ),
      ],
    );
    if (!isChild) return row;
    return Padding(
      key: ValueKey('order-parent-${item.id}'),
      padding: const EdgeInsets.only(left: 24),
      child: row,
    );
  }

  Widget _invoiceSection() {
    final groups = invoiceGroups(order);
    if (groups.isEmpty) return const SizedBox.shrink();
    return Container(
      key: ValueKey('order-invoice-${order.id}'),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: _ordersLine),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            spanish ? 'Factura agrupada' : 'Grouped invoice',
            style: const TextStyle(
              color: _ordersInk,
              fontWeight: FontWeight.w600,
            ),
          ),
          for (var index = 0; index < groups.length; index++)
            Text(
              _groupLabel(groups[index]),
              key: ValueKey('invoice-group-$index'),
              style: const TextStyle(color: _ordersInk),
            ),
          Text(
            '${spanish ? 'Total factura' : 'Invoice total'}: '
            '${invoiceTotal(order)}',
            key: ValueKey('invoice-total-${order.id}'),
            style: const TextStyle(
              color: _ordersInk,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }

  String _groupLabel(InvoiceGroup group) {
    final extras = <String>[
      if (group.specifications != null) group.specifications!,
      if (group.removedIngredientIds.isNotEmpty)
        '${spanish ? 'sin' : 'without'} '
            '${group.removedIngredientIds.join(', ')}',
      if (group.parentOrderItemId != null)
        '${spanish ? 'hijo de' : 'child of'} #${group.parentOrderItemId}',
    ];
    return '${group.quantity} × ${group.name} · ${group.total}'
        '${extras.isEmpty ? '' : ' · ${extras.join(' · ')}'}';
  }
}

/// Campo de nota general del pedido; guarda al pulsar el botón o Intro.
class _OrderNoteField extends StatefulWidget {
  const _OrderNoteField({
    required this.spanish,
    required this.initialNote,
    required this.onSubmit,
  });

  final bool spanish;
  final String? initialNote;
  final Future<String?> Function(String? note) onSubmit;

  @override
  State<_OrderNoteField> createState() => _OrderNoteFieldState();
}

class _OrderNoteFieldState extends State<_OrderNoteField> {
  late final _controller = TextEditingController(text: widget.initialNote);
  bool _saving = false;
  String? _error;

  @override
  void didUpdateWidget(covariant _OrderNoteField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.initialNote != widget.initialNote && !_saving) {
      _controller.text = widget.initialNote ?? '';
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving) return;
    final note = _controller.text.trim();
    if (note.length > 1000) {
      setState(
        () => _error = widget.spanish
            ? 'La nota admite como máximo 1000 caracteres.'
            : 'The note accepts at most 1000 characters.',
      );
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    final error = await widget.onSubmit(note.isEmpty ? null : note);
    if (!mounted) return;
    setState(() {
      _saving = false;
      _error = error;
    });
  }

  @override
  Widget build(BuildContext context) => TextField(
    key: const ValueKey('order-note'),
    controller: _controller,
    maxLength: 1000,
    enabled: !_saving,
    onSubmitted: (_) => _save(),
    decoration: InputDecoration(
      labelText: widget.spanish ? 'Nota general' : 'General note',
      errorText: _error,
      suffixIcon: IconButton(
        key: const ValueKey('order-note-save'),
        tooltip: widget.spanish ? 'Guardar nota' : 'Save note',
        icon: const Icon(Icons.save_outlined, size: 18),
        onPressed: _saving ? null : _save,
      ),
    ),
  );
}
