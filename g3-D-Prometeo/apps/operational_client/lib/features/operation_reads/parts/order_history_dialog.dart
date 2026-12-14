import 'dart:async';

import 'package:flutter/material.dart';

import '../../../services/operation_api/operation_api.dart';
import 'invoice_grouping.dart';
import 'orders_controller.dart';
import 'orders_dialogs.dart';

const _historyInk = Color(0xFF222326);
const _historyMuted = Color(0xFF7A7D82);
const _historyLine = Color(0xFFE3E4E4);
const _historyError = Color(0xFFB64A4A);

/// Pedidos cerrados recientes del salón, con filtros horarios y de pago.
///
/// Los límites se escriben en hora local (`HH:MM`, fecha y hora, o ISO 8601) y
/// se envían al controlador como UTC.
class OrderHistoryDialog extends StatefulWidget {
  const OrderHistoryDialog({
    super.key,
    required this.spanish,
    required this.controller,
    required this.tableIdentifiers,
    this.focusFilters = false,
  });

  final bool spanish;
  final OrdersController controller;
  final Map<int, String> tableIdentifiers;

  /// Enfoca el campo «Desde» al abrir desde el botón de filtros del canvas.
  final bool focusFilters;

  @override
  State<OrderHistoryDialog> createState() => _OrderHistoryDialogState();
}

class _OrderHistoryDialogState extends State<OrderHistoryDialog> {
  final _from = TextEditingController();
  final _to = TextEditingController();
  final _method = TextEditingController();
  String? _filterError;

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
    _from.dispose();
    _to.dispose();
    _method.dispose();
    super.dispose();
  }

  DateTime? _parseBound(String raw) {
    final text = raw.trim();
    if (text.isEmpty) return null;
    final time = RegExp(r'^(\d{2}):(\d{2})(?::(\d{2}))?$').firstMatch(text);
    if (time != null) {
      final now = DateTime.now();
      return DateTime(
        now.year,
        now.month,
        now.day,
        int.parse(time.group(1)!),
        int.parse(time.group(2)!),
        int.parse(time.group(3) ?? '0'),
      );
    }
    final parsed = DateTime.tryParse(text.replaceFirst(' ', 'T'));
    if (parsed == null) throw const FormatException('invalid date');
    return parsed;
  }

  void _apply() {
    try {
      final from = _parseBound(_from.text);
      final to = _parseBound(_to.text);
      if (from != null && to != null && !from.isBefore(to)) {
        throw const FormatException('range');
      }
      final method = _method.text.trim();
      if (method.length > 40) throw const FormatException('method');
      setState(() => _filterError = null);
      unawaited(
        widget.controller.history(
          from: from,
          to: to,
          paymentMethod: method.isEmpty ? null : method,
        ),
      );
    } on FormatException {
      setState(
        () => _filterError = widget.spanish
            ? 'Usa HH:MM, fecha y hora, o ISO 8601; el inicio debe ser '
                  'anterior al fin.'
            : 'Use HH:MM, date and time, or ISO 8601; start must precede end.',
      );
    }
  }

  void _clear() {
    setState(() {
      _from.clear();
      _to.clear();
      _method.clear();
      _filterError = null;
    });
    unawaited(widget.controller.history());
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: widget.controller,
    builder: (context, _) {
      final failure = widget.controller.historyError;
      final orders = widget.controller.historyOrders;
      final total = orders.fold<int>(
        0,
        (sum, order) => sum + invoiceTotal(order),
      );
      return AlertDialog(
        key: const ValueKey('orders-history-dialog'),
        title: Text(widget.spanish ? 'Historial' : 'History'),
        content: SizedBox(
          width: 560,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _filters(),
                const Divider(),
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
                else if (orders.isEmpty)
                  Text(
                    widget.spanish
                        ? 'No hay pedidos cerrados recientes.'
                        : 'No recent closed orders.',
                    key: const ValueKey('orders-history-empty'),
                    style: const TextStyle(color: _historyMuted),
                  )
                else ...[
                  Text(
                    '${widget.spanish ? 'Total historial' : 'History total'}: '
                    '$total',
                    key: const ValueKey('history-total'),
                    style: const TextStyle(
                      color: _historyInk,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 8),
                  for (final order in orders)
                    _HistoryOrderTile(
                      order: order,
                      spanish: widget.spanish,
                      tableIdentifiers: widget.tableIdentifiers,
                    ),
                ],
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

  Widget _filters() => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Row(
        children: [
          Expanded(
            child: TextField(
              key: const ValueKey('history-from'),
              controller: _from,
              autofocus: widget.focusFilters,
              decoration: InputDecoration(
                labelText: widget.spanish ? 'Desde (HH:MM)' : 'From (HH:MM)',
              ),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: TextField(
              key: const ValueKey('history-to'),
              controller: _to,
              decoration: InputDecoration(
                labelText: widget.spanish ? 'Hasta (HH:MM)' : 'To (HH:MM)',
              ),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: TextField(
              key: const ValueKey('history-method'),
              controller: _method,
              maxLength: 40,
              decoration: InputDecoration(
                labelText: widget.spanish ? 'Método' : 'Method',
              ),
            ),
          ),
        ],
      ),
      if (_filterError != null)
        Text(
          _filterError!,
          key: const ValueKey('history-filter-error'),
          style: const TextStyle(color: _historyError),
        ),
      Wrap(
        spacing: 8,
        children: [
          FilledButton(
            key: const ValueKey('history-apply'),
            onPressed: _apply,
            child: Text(widget.spanish ? 'Filtrar' : 'Filter'),
          ),
          TextButton(
            key: const ValueKey('history-clear'),
            onPressed: _clear,
            child: Text(widget.spanish ? 'Limpiar' : 'Clear'),
          ),
        ],
      ),
    ],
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
          onPressed: _apply,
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

  String _groupLabel(InvoiceGroup group) {
    final extras = <String>[
      if (group.specifications != null) group.specifications!,
      if (group.removedIngredientIds.isNotEmpty)
        '${spanish ? 'sin' : 'without'} '
            '${group.removedIngredientIds.join(', ')}',
    ];
    return '${group.quantity} × ${group.name} · ${group.total}'
        '${extras.isEmpty ? '' : ' · ${extras.join(' · ')}'}';
  }

  @override
  Widget build(BuildContext context) {
    final groups = invoiceGroups(order);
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
          for (var index = 0; index < groups.length; index++)
            Text(
              _groupLabel(groups[index]),
              key: ValueKey('invoice-group-history-${order.id}-$index'),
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
