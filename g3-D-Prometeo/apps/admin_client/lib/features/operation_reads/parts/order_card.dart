import 'package:flutter/material.dart';

import '../../../services/operation_api/operation_api.dart';
import '../../../utils/money.dart';
import 'invoice_grouping.dart';

const _ink = Color(0xFF222326);
const _muted = Color(0xFF7A7D82);
const _accent = Color(0xFF71859B);
const _line = Color(0xFFE3E4E4);
const _danger = Color(0xFFB64A4A);

class OrderCard extends StatelessWidget {
  const OrderCard({
    super.key,
    required this.order,
    required this.title,
    required this.status,
    required this.spanish,
    required this.busy,
    required this.onAddItem,
    required this.onAddBatch,
    required this.onEditNote,
    required this.onEditItem,
    required this.onRemoveItem,
    required this.onUndoDelivery,
    required this.onDeliverItem,
    required this.onDeliverAll,
    required this.onTransfer,
    required this.onPay,
    required this.onClose,
  });

  final OperationOrder order;
  final String title;
  final String status;
  final bool spanish;
  final bool busy;
  final VoidCallback onAddItem;
  final VoidCallback onAddBatch;
  final Future<String?> Function(String? note) onEditNote;
  final ValueChanged<OrderItem> onEditItem;
  final ValueChanged<OrderItem> onRemoveItem;
  final ValueChanged<OrderItem> onUndoDelivery;
  final ValueChanged<OrderItem> onDeliverItem;
  final VoidCallback onDeliverAll;
  final VoidCallback onTransfer;
  final VoidCallback onPay;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final pending = order.items.any((item) => item.pendingQuantity > 0);
    return Container(
      key: ValueKey('orders-order-${order.id}'),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFFF7F8FA),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: _line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 10,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                title,
                style: const TextStyle(
                  fontWeight: FontWeight.w700,
                  color: _ink,
                ),
              ),
              _Chip(label: status),
              Text(
                '${spanish ? 'Total' : 'Total'}: '
                '${formatPesos(order.total)}',
                key: ValueKey('orders-total-${order.id}'),
                style: const TextStyle(
                  color: _ink,
                  fontWeight: FontWeight.w600,
                ),
              ),
              Text(
                '${spanish ? 'Pagado' : 'Paid'}: '
                '${formatPesos(order.totalPaid)}',
                key: ValueKey('orders-paid-${order.id}'),
                style: const TextStyle(color: _muted),
              ),
              Text(
                '${spanish ? 'Restante' : 'Remaining'}: '
                '${formatPesos(order.remaining)}',
                key: ValueKey('orders-remaining-${order.id}'),
                style: TextStyle(
                  color: order.isPaid ? _muted : _ink,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          _OrderNoteField(
            spanish: spanish,
            initialNote: order.description,
            onSubmit: onEditNote,
          ),
          if (order.items.isEmpty)
            Text(
              spanish ? 'Sin líneas todavía.' : 'No lines yet.',
              style: const TextStyle(color: _muted),
            ),
          for (final item in orderedOrderItems(order))
            KeyedSubtree(
              key: item.parentOrderItemId == null
                  ? ValueKey('orders-item-${order.id}-${item.id}')
                  : ValueKey('order-parent-${item.id}'),
              child: Padding(
                key: item.parentOrderItemId == null
                    ? null
                    : ValueKey('orders-item-${order.id}-${item.id}'),
                padding: EdgeInsets.only(
                  left: item.parentOrderItemId == null ? 0 : 22,
                  bottom: 4,
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (item.parentOrderItemId != null)
                      const Padding(
                        padding: EdgeInsets.only(top: 2, right: 4),
                        child: Icon(
                          Icons.subdirectory_arrow_right,
                          size: 16,
                          color: _muted,
                        ),
                      ),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '${item.name} · ${item.quantity} × '
                            '${formatPesos(item.unitValue)} · '
                            '${item.deliveredQuantity}/${item.quantity} '
                            '${spanish ? 'entregado' : 'delivered'}',
                            style: const TextStyle(color: _ink),
                          ),
                          if (item.categoryName.isNotEmpty)
                            Text(
                              item.categoryName,
                              style: const TextStyle(
                                color: _accent,
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          if (item.specifications != null)
                            Text(
                              item.specifications!,
                              key: ValueKey('order-item-note-text-${item.id}'),
                              style: const TextStyle(color: _muted),
                            ),
                          if (item.removedIngredientIds.isNotEmpty)
                            Text(
                              '${spanish ? 'Sin ingredientes' : 'Without ingredients'}: '
                              '#${item.removedIngredientIds.join(', #')}',
                              style: const TextStyle(
                                color: _danger,
                                fontSize: 12,
                              ),
                            ),
                        ],
                      ),
                    ),
                    if (item.deliveredQuantity > 0)
                      TextButton(
                        key: ValueKey('order-item-undo-delivery-${item.id}'),
                        onPressed: busy ? null : () => onUndoDelivery(item),
                        child: Text(spanish ? 'Deshacer' : 'Undo'),
                      ),
                    if (item.pendingQuantity > 0)
                      TextButton(
                        key: ValueKey(
                          'orders-deliver-item-${order.id}-${item.id}',
                        ),
                        onPressed: busy ? null : () => onDeliverItem(item),
                        child: Text(spanish ? 'Entregar 1' : 'Deliver 1'),
                      ),
                    IconButton(
                      key: ValueKey('orders-edit-item-${order.id}-${item.id}'),
                      tooltip: spanish ? 'Editar línea' : 'Edit line',
                      visualDensity: VisualDensity.compact,
                      icon: const Icon(Icons.edit_outlined, size: 18),
                      onPressed: busy ? null : () => onEditItem(item),
                    ),
                    IconButton(
                      key: ValueKey(
                        'orders-remove-item-${order.id}-${item.id}',
                      ),
                      tooltip: spanish ? 'Quitar línea' : 'Remove line',
                      visualDensity: VisualDensity.compact,
                      icon: const Icon(Icons.delete_outline, size: 18),
                      onPressed: busy ? null : () => onRemoveItem(item),
                    ),
                  ],
                ),
              ),
            ),
          const SizedBox(height: 6),
          _invoiceSection(spanish),
          const SizedBox(height: 6),
          if (order.payments.isEmpty)
            Text(
              spanish ? 'Sin pagos registrados.' : 'No payments recorded.',
              key: ValueKey('orders-no-payments-${order.id}'),
              style: const TextStyle(color: _muted),
            )
          else
            for (final payment in order.payments)
              Text(
                '${spanish ? 'Pago' : 'Payment'} · ${payment.method} · '
                '${formatPesos(payment.amount)}',
                key: ValueKey('orders-payment-${order.id}-${payment.id}'),
                style: const TextStyle(color: _muted),
              ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              OutlinedButton.icon(
                key: ValueKey('orders-add-item-${order.id}'),
                onPressed: busy ? null : onAddItem,
                icon: const Icon(Icons.add_shopping_cart_outlined, size: 18),
                label: Text(spanish ? 'Añadir producto' : 'Add product'),
              ),
              OutlinedButton.icon(
                key: const ValueKey('order-add-batch'),
                onPressed: busy ? null : onAddBatch,
                icon: const Icon(Icons.playlist_add_outlined, size: 18),
                label: Text(spanish ? 'Editor por lote' : 'Batch editor'),
              ),
              OutlinedButton.icon(
                key: ValueKey('orders-deliver-all-${order.id}'),
                onPressed: busy || !pending ? null : onDeliverAll,
                icon: const Icon(Icons.done_all_outlined, size: 18),
                label: Text(spanish ? 'Entregar todo' : 'Deliver all'),
              ),
              OutlinedButton.icon(
                key: ValueKey('orders-transfer-${order.id}'),
                onPressed: busy ? null : onTransfer,
                icon: const Icon(Icons.swap_horiz_outlined, size: 18),
                label: Text(spanish ? 'Trasladar' : 'Transfer'),
              ),
              FilledButton.icon(
                key: ValueKey('orders-pay-${order.id}'),
                onPressed: busy || order.remaining <= 0 ? null : onPay,
                icon: const Icon(Icons.payments_outlined, size: 18),
                label: Text(spanish ? 'Añadir pago' : 'Add payment'),
              ),
              FilledButton.icon(
                key: ValueKey('orders-close-${order.id}'),
                onPressed: busy ? null : onClose,
                icon: const Icon(Icons.point_of_sale_outlined, size: 18),
                label: Text(spanish ? 'Cobrar y cerrar' : 'Charge and close'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _invoiceSection(bool spanish) {
    final groups = invoiceGroups(order);
    if (groups.isEmpty) return const SizedBox.shrink();
    return Container(
      key: ValueKey('order-invoice-${order.id}'),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: _line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            spanish ? 'Factura agrupada' : 'Grouped invoice',
            style: const TextStyle(color: _ink, fontWeight: FontWeight.w600),
          ),
          for (var index = 0; index < groups.length; index++)
            Text(
              _groupLabel(groups[index], spanish),
              key: ValueKey('invoice-group-$index'),
              style: const TextStyle(color: _ink),
            ),
          Text(
            '${spanish ? 'Total factura' : 'Invoice total'}: '
            '${formatPesos(invoiceTotal(order))}',
            key: ValueKey('invoice-total-${order.id}'),
            style: const TextStyle(color: _ink, fontWeight: FontWeight.w600),
          ),
        ],
      ),
    );
  }

  String _groupLabel(InvoiceGroup group, bool spanish) {
    final extras = <String>[
      if (group.specifications != null) group.specifications!,
      if (group.removedIngredientIds.isNotEmpty)
        '${spanish ? 'sin' : 'without'} '
            '${group.removedIngredientIds.join(', ')}',
      if (group.parentOrderItemId != null)
        '${spanish ? 'hijo de' : 'child of'} #${group.parentOrderItemId}',
    ];
    return '${group.quantity} × ${group.name} · ${formatPesos(group.total)}'
        '${extras.isEmpty ? '' : ' · ${extras.join(' · ')}'}';
  }
}

class _Chip extends StatelessWidget {
  const _Chip({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: _muted.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Text(
        label,
        style: const TextStyle(
          color: _muted,
          fontSize: 11,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}

/// Campo de nota general del pedido; guarda con el botón o Intro.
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
