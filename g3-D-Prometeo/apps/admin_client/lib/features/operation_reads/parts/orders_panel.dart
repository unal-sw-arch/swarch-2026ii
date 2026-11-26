import 'package:flutter/material.dart';

import '../../../services/operation_api/operation_api.dart';
import 'order_composer_dialog.dart';
import 'order_card.dart';
import 'order_history_dialog.dart';
import 'order_item_dialogs.dart';
import 'orders_controller.dart';
import 'orders_dialogs.dart';
import 'orders_messages.dart';

const _ink = Color(0xFF222326);
const _muted = Color(0xFF7A7D82);
const _accent = Color(0xFF71859B);
const _line = Color(0xFFE3E4E4);
const _danger = Color(0xFFB64A4A);

/// Panel de pedidos abiertos del salón seleccionado.
///
/// No aplica reglas de mesero: el admin opera también en salones ocultos. Las
/// mutaciones reflejan la respuesta del backend y el evento posterior sigue
/// siendo la fuente de convergencia.
class OrdersPanel extends StatefulWidget {
  const OrdersPanel({
    super.key,
    required this.spanish,
    required this.controller,
    required this.tables,
  });

  final bool spanish;
  final OrdersController controller;
  final List<HallTable> tables;

  @override
  State<OrdersPanel> createState() => _OrdersPanelState();
}

class _OrdersPanelState extends State<OrdersPanel> {
  bool _busy = false;
  String? _actionError;

  bool get _es => widget.spanish;
  OrdersController get _controller => widget.controller;

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _actionError = null;
    });
    try {
      await action();
    } on Object catch (error) {
      if (!mounted) return;
      setState(() => _actionError = ordersErrorMessage(error, _es));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _createExternal() async {
    await showDialog<bool>(
      context: context,
      builder: (_) => ExternalOrderDialog(
        spanish: _es,
        onSubmit: (name) async {
          await _controller.createExternalOrder(name);
        },
      ),
    );
  }

  Future<void> _addItem(OperationOrder order) async {
    await showDialog<bool>(
      context: context,
      builder: (_) => AddOrderItemDialog(
        spanish: _es,
        products: _controller.products,
        parentOptions: _parentOptions(order),
        onSubmit: (draft) async {
          await _controller.addItem(
            order.id,
            draft.productId,
            draft.quantity,
            specifications: draft.specifications,
            removedIngredientIds: draft.removedIngredientIds,
            parentItemId: draft.parentItemId,
          );
        },
      ),
    );
  }

  Future<void> _addBatch(OperationOrder order) async {
    await showDialog<bool>(
      context: context,
      builder: (_) => OrderComposerDialog(
        spanish: _es,
        products: _controller.products,
        initialDescription: order.description,
        onSubmit: (description, items) async {
          await _controller.addItemsBatch(
            order.id,
            items,
            description: description,
          );
        },
      ),
    );
  }

  Future<String?> _saveNote(OperationOrder order, String? note) async {
    try {
      await _controller.updateDescription(order.id, note);
      return null;
    } on Object catch (error) {
      return ordersErrorMessage(error, _es);
    }
  }

  Future<void> _transfer(OperationOrder order) async {
    await showDialog<bool>(
      context: context,
      builder: (_) => TransferOrderDialog(
        spanish: _es,
        freeTables: _freeTables,
        onSubmit: (tableId) async {
          await _controller.transfer(order.id, tableId);
        },
      ),
    );
  }

  Future<void> _close(OperationOrder order) async {
    await showDialog<bool>(
      context: context,
      builder: (_) => CloseOrderDialog(
        spanish: _es,
        total: order.total,
        remaining: order.remaining,
        onSubmit: (paymentMethod) async {
          await _controller.close(order.id, paymentMethod: paymentMethod);
        },
      ),
    );
  }

  Future<void> _pay(OperationOrder order) async {
    if (order.remaining <= 0) return;
    await showDialog<bool>(
      context: context,
      builder: (_) => PaymentDialog(
        spanish: _es,
        remaining: order.remaining,
        onSubmit: (method, amount) async {
          await _controller.payOrder(order.id, method, amount);
          if (!mounted) return;
          setState(() {});
        },
      ),
    );
  }

  Future<void> _history() async {
    await showDialog<void>(
      context: context,
      builder: (_) => OrdersHistoryDialog(
        spanish: _es,
        controller: _controller,
        tables: widget.tables,
      ),
    );
  }

  Future<void> _editItem(OperationOrder order, OrderItem item) async {
    if (_actionError != null) setState(() => _actionError = null);
    await showDialog<bool>(
      context: context,
      builder: (_) => EditOrderItemDialog(
        spanish: _es,
        item: item,
        product: _productFor(item.productId),
        parentOptions: _parentOptions(order),
        onSubmit: (quantity, specifications, removed, parentItemId) async {
          await _controller.updateItem(
            order.id,
            item.id,
            quantity: quantity,
            specifications: specifications,
            clearSpecifications: specifications == null,
            removedIngredientIds: removed,
            parentItemId: parentItemId,
            clearParent: parentItemId == null,
          );
        },
      ),
    );
  }

  Future<void> _removeItem(OperationOrder order, OrderItem item) async {
    if (item.deliveredQuantity > 0) {
      setState(() {
        _actionError = _es
            ? 'No se puede quitar una línea con unidades entregadas.'
            : 'A line with delivered units cannot be removed.';
      });
      return;
    }
    final hasChildren = order.items.any(
      (candidate) => candidate.parentOrderItemId == item.id,
    );
    if (hasChildren) {
      setState(() {
        _actionError = ordersErrorMessage(
          const OperationApiException('ITEM_HAS_CHILDREN', statusCode: 409),
          _es,
        );
      });
      return;
    }
    await _run(() async {
      await _controller.removeItem(order.id, item.id);
    });
  }

  Future<void> _undoDelivery(OperationOrder order, OrderItem item) =>
      _run(() async {
        await _controller.undoDelivery(order.id, item.id);
      });

  List<OrderItem> _parentOptions(OperationOrder order) => [
    for (final item in order.items)
      if (!item.categorySpecial) item,
  ];

  HallProduct? _productFor(int productId) {
    for (final product in _controller.products) {
      if (product.id == productId) return product;
    }
    return null;
  }

  List<HallTable> get _freeTables {
    final occupied = <int>{
      for (final order in _controller.orders)
        if (order.tableId != null) order.tableId!,
    };
    return [
      for (final table in widget.tables)
        if (!occupied.contains(table.id)) table,
    ];
  }

  String _orderTitle(OperationOrder order) {
    if (order.external) {
      final name = order.customerName;
      return name == null
          ? (_es ? 'Externo' : 'External')
          : '${_es ? 'Externo' : 'External'} · $name';
    }
    final tableId = order.tableId;
    for (final table in widget.tables) {
      if (table.id == tableId) {
        return _es ? 'Mesa ${table.identifier}' : 'Table ${table.identifier}';
      }
    }
    return _es ? 'Mesa #$tableId' : 'Table #$tableId';
  }

  String _statusLabel(OperationOrder order) => switch (order.status) {
    OperationOrderStatus.waiting => _es ? 'Pendiente' : 'Waiting',
    OperationOrderStatus.eating => _es ? 'Entregado' : 'Served',
    OperationOrderStatus.closed => _es ? 'Cerrado' : 'Closed',
  };

  @override
  Widget build(BuildContext context) {
    final orders = _controller.orders;
    return Container(
      key: const ValueKey('orders-panel'),
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: _line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 12,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              const Text(
                'Pedidos',
                style: TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.w700,
                  color: _ink,
                ),
              ),
              if (_controller.ordersVersion != null)
                _Chip(
                  key: const ValueKey('orders-version'),
                  label: 'v${_controller.ordersVersion}',
                ),
              if (_controller.live)
                _Chip(
                  key: const ValueKey('orders-live'),
                  label: _es ? 'En vivo' : 'Live',
                  color: _accent,
                ),
              OutlinedButton.icon(
                key: const ValueKey('orders-history-button'),
                onPressed: _busy ? null : _history,
                icon: const Icon(Icons.history_outlined, size: 18),
                label: Text(_es ? 'Historial' : 'History'),
              ),
              OutlinedButton.icon(
                key: const ValueKey('orders-external-button'),
                onPressed: _busy ? null : _createExternal,
                icon: const Icon(Icons.takeout_dining_outlined, size: 18),
                label: Text(_es ? 'Pedido externo' : 'External order'),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            _es
                ? 'Pedidos abiertos del salón; el total se cobra al cerrar.'
                : 'Open orders in the hall; the total is charged on close.',
            style: const TextStyle(color: _muted),
          ),
          if (_controller.error != null) ...[
            const SizedBox(height: 10),
            Text(
              ordersErrorMessage(_controller.error!, _es),
              key: const ValueKey('orders-error'),
              style: const TextStyle(color: _danger),
            ),
          ],
          if (_actionError != null) ...[
            const SizedBox(height: 10),
            Text(
              _actionError!,
              key: const ValueKey('orders-action-error'),
              style: const TextStyle(color: _danger),
            ),
          ],
          if (_controller.syncing) ...[
            const SizedBox(height: 12),
            Text(
              _es ? 'Sincronizando pedidos…' : 'Synchronizing orders…',
              key: const ValueKey('orders-syncing'),
              style: const TextStyle(color: _muted),
            ),
          ],
          const SizedBox(height: 14),
          if (orders.isEmpty)
            Text(
              _es ? 'No hay pedidos abiertos.' : 'No open orders.',
              style: const TextStyle(color: _muted),
            )
          else
            for (final order in orders) ...[
              OrderCard(
                order: order,
                title: _orderTitle(order),
                status: _statusLabel(order),
                spanish: _es,
                busy: _busy,
                onAddItem: () => _addItem(order),
                onAddBatch: () => _addBatch(order),
                onEditNote: (note) => _saveNote(order, note),
                onEditItem: (item) => _editItem(order, item),
                onRemoveItem: (item) => _removeItem(order, item),
                onUndoDelivery: (item) => _undoDelivery(order, item),
                onDeliverItem: (item) => _run(() async {
                  await _controller.deliverItem(order.id, item.id, 1);
                }),
                onDeliverAll: () => _run(() async {
                  await _controller.deliverAll(order.id);
                }),
                onTransfer: () => _transfer(order),
                onPay: () => _pay(order),
                onClose: () => _close(order),
              ),
              const SizedBox(height: 12),
            ],
        ],
      ),
    );
  }
}

class _Chip extends StatelessWidget {
  const _Chip({super.key, required this.label, this.color = _muted});

  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Text(
        label,
        style: TextStyle(
          color: color,
          fontSize: 11,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}
