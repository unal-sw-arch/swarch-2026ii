import 'package:flutter/material.dart';

import '../../../services/operation_api/operation_api.dart';
import '../../../utils/money.dart';
import 'invoice_grouping.dart';
import 'orders_controller.dart';
import 'orders_messages.dart';

/// Historial diario de pedidos cerrados con filtros horarios y método de pago.
///
/// El rango se interpreta en hora local del dispositivo y se envía al backend
/// como límites UTC `[from, to)`. La factura de cada pedido se agrupa por
/// líneas idénticas (producto, nota, ingredientes retirados y padre).
class OrdersHistoryDialog extends StatefulWidget {
  const OrdersHistoryDialog({
    super.key,
    required this.spanish,
    required this.controller,
    required this.tables,
  });

  final bool spanish;
  final OrdersController controller;
  final List<HallTable> tables;

  @override
  State<OrdersHistoryDialog> createState() => _OrdersHistoryDialogState();
}

class _OrdersHistoryDialogState extends State<OrdersHistoryDialog> {
  final _from = TextEditingController(text: '0');
  final _to = TextEditingController(text: '24');
  final _method = TextEditingController();
  bool _busy = true;
  String? _filterError;

  bool get _es => widget.spanish;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _load();
    });
  }

  @override
  void dispose() {
    _from.dispose();
    _to.dispose();
    _method.dispose();
    widget.controller.clearHistory();
    super.dispose();
  }

  DateTime? _parseBound(String raw) {
    final text = raw.trim();
    if (text.isEmpty) return null;
    final hour = int.tryParse(text);
    if (hour != null) {
      if (hour < 0 || hour > 24) throw const FormatException('hour');
      final now = DateTime.now();
      return DateTime(now.year, now.month, now.day, hour);
    }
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

  Future<void> _load() async {
    final method = _method.text.trim();
    if (method.length > 40) {
      setState(() {
        _filterError = _es
            ? 'El método de pago no puede superar 40 caracteres.'
            : 'The payment method cannot exceed 40 characters.';
      });
      return;
    }
    final DateTime? from;
    final DateTime? to;
    try {
      from = _parseBound(_from.text);
      to = _parseBound(_to.text);
      if (from != null && to != null && !from.isBefore(to)) {
        throw const FormatException('range');
      }
    } on FormatException {
      setState(() {
        _filterError = _es
            ? 'Usa HH:MM o una fecha válida; el inicio debe ser anterior al '
                  'fin.'
            : 'Use HH:MM or a valid date; start must precede end.';
      });
      return;
    }
    if (mounted) {
      setState(() {
        _busy = true;
        _filterError = null;
      });
    }
    await widget.controller.history(
      from: from,
      to: to,
      paymentMethod: method.isEmpty ? null : method,
    );
    if (!mounted) return;
    setState(() => _busy = false);
  }

  void _clear() {
    _from.clear();
    _to.clear();
    _method.clear();
    setState(() => _filterError = null);
    _load();
  }

  String _title(OperationOrder order) {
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

  String _closedAt(DateTime value) {
    final local = value.toLocal();
    String two(int number) => number.toString().padLeft(2, '0');
    return '${local.year}-${two(local.month)}-${two(local.day)} '
        '${two(local.hour)}:${two(local.minute)}';
  }

  Widget _filters() => Wrap(
    spacing: 10,
    runSpacing: 8,
    crossAxisAlignment: WrapCrossAlignment.center,
    children: [
      SizedBox(
        width: 86,
        child: TextField(
          key: const ValueKey('history-from'),
          controller: _from,
          enabled: !_busy,
          keyboardType: TextInputType.number,
          decoration: InputDecoration(
            labelText: _es ? 'Desde (h)' : 'From (h)',
          ),
        ),
      ),
      SizedBox(
        width: 86,
        child: TextField(
          key: const ValueKey('history-to'),
          controller: _to,
          enabled: !_busy,
          keyboardType: TextInputType.number,
          decoration: InputDecoration(labelText: _es ? 'Hasta (h)' : 'To (h)'),
        ),
      ),
      SizedBox(
        width: 170,
        child: TextField(
          key: const ValueKey('history-method'),
          controller: _method,
          enabled: !_busy,
          maxLength: 40,
          decoration: InputDecoration(
            labelText: _es ? 'Método de pago' : 'Payment method',
          ),
        ),
      ),
      OutlinedButton(
        key: const ValueKey('history-apply'),
        onPressed: _busy ? null : _load,
        child: Text(_es ? 'Filtrar' : 'Filter'),
      ),
      TextButton(
        key: const ValueKey('history-clear'),
        onPressed: _busy ? null : _clear,
        child: Text(_es ? 'Limpiar' : 'Clear'),
      ),
    ],
  );

  Widget _invoice(OperationOrder order) {
    final groups = invoiceGroups(order);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (var index = 0; index < groups.length; index++)
          Padding(
            key: ValueKey('invoice-group-history-${order.id}-$index'),
            padding: const EdgeInsets.only(top: 2),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    '${groups[index].quantity} × ${groups[index].name}'
                    '${groups[index].unitValue > 0 ? ' · ${formatPesos(groups[index].unitValue)}' : ''}'
                    '${groups[index].specifications == null ? '' : ' · ${groups[index].specifications}'}'
                    '${groups[index].removedIngredientIds.isEmpty ? '' : ' · sin #${groups[index].removedIngredientIds.join(', #')}'}',
                    style: const TextStyle(color: Color(0xFF7A7D82)),
                  ),
                ),
                Text(
                  formatPesos(groups[index].total),
                  style: const TextStyle(color: Color(0xFF7A7D82)),
                ),
              ],
            ),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final orders = widget.controller.historyOrders;
    final error = widget.controller.historyError;
    return AlertDialog(
      key: const ValueKey('orders-history-dialog'),
      title: Text(_es ? 'Historial diario' : 'Daily history'),
      content: SizedBox(
        width: 640,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _filters(),
            if (_filterError != null)
              Text(
                _filterError!,
                key: const ValueKey('history-filter-error'),
                style: const TextStyle(color: Color(0xFFB64A4A)),
              ),
            const SizedBox(height: 8),
            if (_busy)
              const Padding(
                padding: EdgeInsets.all(24),
                child: Center(
                  child: CircularProgressIndicator(
                    key: ValueKey('orders-history-loading'),
                  ),
                ),
              )
            else if (error != null)
              Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    ordersErrorMessage(error, _es),
                    key: const ValueKey('orders-history-error'),
                    style: const TextStyle(color: Color(0xFFB64A4A)),
                  ),
                  const SizedBox(height: 12),
                  Align(
                    alignment: Alignment.centerRight,
                    child: OutlinedButton(
                      key: const ValueKey('orders-history-retry'),
                      onPressed: _load,
                      child: Text(_es ? 'Reintentar' : 'Retry'),
                    ),
                  ),
                ],
              )
            else if (orders.isEmpty)
              Text(
                _es
                    ? 'No hay pedidos cerrados recientes.'
                    : 'No recent closed orders.',
                style: const TextStyle(color: Color(0xFF7A7D82)),
              )
            else
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 400),
                child: ListView.separated(
                  shrinkWrap: true,
                  itemCount: orders.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 10),
                  itemBuilder: (context, index) {
                    final order = orders[index];
                    return Container(
                      key: ValueKey('orders-history-order-${order.id}'),
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: const Color(0xFFF7F8FA),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: const Color(0xFFE3E4E4)),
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
                                _title(order),
                                style: const TextStyle(
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              Text(
                                _closedAt(order.closedAt!),
                                style: const TextStyle(
                                  color: Color(0xFF7A7D82),
                                  fontSize: 12,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 6),
                          Text(
                            '${_es ? 'Total' : 'Total'}: '
                            '${formatPesos(order.total)} · '
                            '${_es ? 'Pagado' : 'Paid'}: '
                            '${formatPesos(order.totalPaid)}',
                            key: ValueKey('orders-history-total-${order.id}'),
                          ),
                          if (order.description != null)
                            Text(
                              order.description!,
                              key: ValueKey('orders-history-note-${order.id}'),
                              style: const TextStyle(color: Color(0xFF7A7D82)),
                            ),
                          const SizedBox(height: 4),
                          _invoice(order),
                          const SizedBox(height: 4),
                          if (order.payments.isEmpty)
                            Text(
                              _es
                                  ? 'Sin pagos registrados.'
                                  : 'No payments recorded.',
                              style: const TextStyle(color: Color(0xFF7A7D82)),
                            )
                          else
                            for (final payment in order.payments)
                              Text(
                                '${payment.method} · '
                                '${formatPesos(payment.amount)}',
                                key: ValueKey(
                                  'orders-history-payment-${order.id}-'
                                  '${payment.id}',
                                ),
                                style: const TextStyle(
                                  color: Color(0xFF7A7D82),
                                ),
                              ),
                        ],
                      ),
                    );
                  },
                ),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          key: const ValueKey('orders-history-close'),
          onPressed: () => Navigator.of(context).pop(),
          child: Text(_es ? 'Cerrar' : 'Close'),
        ),
      ],
    );
  }
}
