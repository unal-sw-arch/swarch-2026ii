import 'dart:async';

import 'package:flutter/material.dart';

import '../../../services/operation_api/operation_api.dart';
import 'orders_controller.dart';
import 'orders_dialogs.dart';

const _historyInk = Color(0xFF222326);
const _historyMuted = Color(0xFF7A7D82);
const _historyLine = Color(0xFFE3E4E4);
const _historyError = Color(0xFFB64A4A);

/// Pedidos cerrados recientes del salón, cargados al abrir el diálogo.
class OrderHistoryDialog extends StatefulWidget {
  const OrderHistoryDialog({
    super.key,
    required this.spanish,
    required this.controller,
    required this.tableIdentifiers,
  });

  final bool spanish;
  final OrdersController controller;
  final Map<int, String> tableIdentifiers;

  @override
  State<OrderHistoryDialog> createState() => _OrderHistoryDialogState();
}

class _OrderHistoryDialogState extends State<OrderHistoryDialog> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(widget.controller.history());
    });
  }

  @override
  void dispose() {
    final controller = widget.controller;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      controller.clearHistory();
    });
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: widget.controller,
    builder: (context, _) {
      final failure = widget.controller.historyError;
      return AlertDialog(
        key: const ValueKey('orders-history-dialog'),
        title: Text(widget.spanish ? 'Historial' : 'History'),
        content: SizedBox(
          width: 480,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (widget.controller.historyLoading)
                  const Center(
                    child: Padding(
                      padding: EdgeInsets.all(16),
                      child: CircularProgressIndicator(
                        key: ValueKey('orders-history-loading'),
                        strokeWidth: 2,
                      ),
                    ),
                  )
                else if (failure != null)
                  _error(failure)
                else if (widget.controller.historyOrders.isEmpty)
                  Text(
                    widget.spanish
                        ? 'No hay pedidos cerrados recientes.'
                        : 'No recent closed orders.',
                    key: const ValueKey('orders-history-empty'),
                    style: const TextStyle(color: _historyMuted),
                  )
                else
                  for (final order in widget.controller.historyOrders)
                    _HistoryOrderTile(
                      order: order,
                      spanish: widget.spanish,
                      tableIdentifiers: widget.tableIdentifiers,
                    ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            key: const ValueKey('orders-history-close'),
            onPressed: () => Navigator.of(context).pop(),
            child: Text(widget.spanish ? 'Cerrar' : 'Close'),
          ),
        ],
      );
    },
  );

  Widget _error(Object failure) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 8),
    child: Row(
      children: [
        Expanded(
          child: Text(
            ordersErrorText(failure, widget.spanish),
            key: const ValueKey('orders-history-error'),
            style: const TextStyle(color: _historyError),
          ),
        ),
        TextButton(
          key: const ValueKey('orders-history-retry'),
          onPressed: () => unawaited(widget.controller.history()),
          child: Text(widget.spanish ? 'Reintentar' : 'Retry'),
        ),
      ],
    ),
  );
}

class _HistoryOrderTile extends StatelessWidget {
  const _HistoryOrderTile({
    required this.order,
    required this.spanish,
    required this.tableIdentifiers,
  });

  final OperationOrder order;
  final bool spanish;
  final Map<int, String> tableIdentifiers;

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

  @override
  Widget build(BuildContext context) {
    return Container(
      key: ValueKey('order-history-${order.id}'),
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFFFAFAFA),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: _historyLine),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '$_origin · #${order.id}',
            style: const TextStyle(
              color: _historyInk,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            '${spanish ? 'Total' : 'Total'}: ${order.total} · '
            '${spanish ? 'Pagado' : 'Paid'}: ${order.totalPaid}',
            key: ValueKey('order-history-total-${order.id}'),
            style: const TextStyle(color: _historyInk),
          ),
          if (order.payments.isNotEmpty) const SizedBox(height: 4),
          for (final payment in order.payments)
            Text(
              '${payment.method} · ${payment.amount}',
              key: ValueKey('order-history-payment-${order.id}-${payment.id}'),
              style: const TextStyle(color: _historyMuted),
            ),
        ],
      ),
    );
  }
}
