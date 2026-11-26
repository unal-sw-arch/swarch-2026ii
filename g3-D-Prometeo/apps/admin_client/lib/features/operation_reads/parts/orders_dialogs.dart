import 'package:flutter/material.dart';

import '../../../services/operation_api/operation_api.dart';
import '../../../utils/money.dart';
import 'orders_messages.dart';

/// Crea un pedido externo con nombre de cliente opcional (1..80).
class ExternalOrderDialog extends StatefulWidget {
  const ExternalOrderDialog({
    super.key,
    required this.spanish,
    required this.onSubmit,
  });

  final bool spanish;
  final Future<void> Function(String? name) onSubmit;

  @override
  State<ExternalOrderDialog> createState() => _ExternalOrderDialogState();
}

class _ExternalOrderDialogState extends State<ExternalOrderDialog> {
  final _name = TextEditingController();
  bool _busy = false;
  String? _error;

  bool get _es => widget.spanish;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final raw = _name.text.trim();
    if (raw.length > 80) {
      setState(() {
        _error = _es
            ? 'El nombre no puede superar 80 caracteres.'
            : 'The name cannot exceed 80 characters.';
      });
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.onSubmit(raw.isEmpty ? null : raw);
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } on Object catch (error) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = ordersErrorMessage(error, _es);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      key: const ValueKey('orders-external-dialog'),
      title: Text(_es ? 'Pedido externo' : 'External order'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextField(
            key: const ValueKey('orders-external-name'),
            controller: _name,
            enabled: !_busy,
            maxLength: 80,
            decoration: InputDecoration(
              labelText: _es ? 'Nombre (opcional)' : 'Name (optional)',
            ),
          ),
          if (_error != null)
            Text(
              _error!,
              key: const ValueKey('orders-dialog-error'),
              style: const TextStyle(color: Color(0xFFB64A4A)),
            ),
        ],
      ),
      actions: [
        TextButton(
          key: const ValueKey('orders-external-cancel'),
          onPressed: _busy ? null : () => Navigator.of(context).pop(false),
          child: Text(_es ? 'Cancelar' : 'Cancel'),
        ),
        FilledButton(
          key: const ValueKey('orders-external-submit'),
          onPressed: _busy ? null : _submit,
          child: Text(_es ? 'Crear' : 'Create'),
        ),
      ],
    );
  }
}

/// Traslada el pedido a una mesa libre del mismo salón.
class TransferOrderDialog extends StatefulWidget {
  const TransferOrderDialog({
    super.key,
    required this.spanish,
    required this.freeTables,
    required this.onSubmit,
  });

  final bool spanish;
  final List<HallTable> freeTables;
  final Future<void> Function(int tableId) onSubmit;

  @override
  State<TransferOrderDialog> createState() => _TransferOrderDialogState();
}

class _TransferOrderDialogState extends State<TransferOrderDialog> {
  int? _tableId;
  bool _busy = false;
  String? _error;

  bool get _es => widget.spanish;

  @override
  void initState() {
    super.initState();
    _tableId = widget.freeTables.isEmpty ? null : widget.freeTables.first.id;
  }

  Future<void> _submit() async {
    final tableId = _tableId;
    if (tableId == null) {
      setState(() {
        _error = _es
            ? 'No hay mesas libres en este salón.'
            : 'There are no free tables in this hall.';
      });
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.onSubmit(tableId);
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } on Object catch (error) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = ordersErrorMessage(error, _es);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      key: const ValueKey('orders-transfer-dialog'),
      title: Text(_es ? 'Trasladar pedido' : 'Transfer order'),
      content: widget.freeTables.isEmpty
          ? Text(
              _es
                  ? 'No hay mesas libres en este salón.'
                  : 'There are no free tables in this hall.',
            )
          : Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                DropdownButtonFormField<int>(
                  key: const ValueKey('orders-transfer-field'),
                  initialValue: _tableId,
                  decoration: InputDecoration(
                    labelText: _es ? 'Mesa libre' : 'Free table',
                  ),
                  items: [
                    for (final table in widget.freeTables)
                      DropdownMenuItem(
                        value: table.id,
                        child: Text('${table.identifier} · #${table.id}'),
                      ),
                  ],
                  onChanged: _busy
                      ? null
                      : (value) => setState(() => _tableId = value),
                ),
                if (_error != null) ...[
                  const SizedBox(height: 12),
                  Text(
                    _error!,
                    key: const ValueKey('orders-dialog-error'),
                    style: const TextStyle(color: Color(0xFFB64A4A)),
                  ),
                ],
              ],
            ),
      actions: [
        TextButton(
          key: const ValueKey('orders-transfer-cancel'),
          onPressed: _busy ? null : () => Navigator.of(context).pop(false),
          child: Text(_es ? 'Cancelar' : 'Cancel'),
        ),
        if (widget.freeTables.isNotEmpty)
          FilledButton(
            key: const ValueKey('orders-transfer-submit'),
            onPressed: _busy ? null : _submit,
            child: Text(_es ? 'Trasladar' : 'Transfer'),
          ),
      ],
    );
  }
}

/// Cobra y cierra el pedido con un medio de pago opcional (1..40).
class CloseOrderDialog extends StatefulWidget {
  const CloseOrderDialog({
    super.key,
    required this.spanish,
    required this.total,
    required this.remaining,
    required this.onSubmit,
  });

  final bool spanish;
  final int total;
  final int remaining;
  final Future<void> Function(String? paymentMethod) onSubmit;

  @override
  State<CloseOrderDialog> createState() => _CloseOrderDialogState();
}

class _CloseOrderDialogState extends State<CloseOrderDialog> {
  final _method = TextEditingController();
  bool _busy = false;
  String? _error;

  bool get _es => widget.spanish;

  @override
  void dispose() {
    _method.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final raw = _method.text.trim();
    if (raw.length > 40) {
      setState(() {
        _error = _es
            ? 'El medio de pago no puede superar 40 caracteres.'
            : 'The payment method cannot exceed 40 characters.';
      });
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.onSubmit(raw.isEmpty ? null : raw);
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } on Object catch (error) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = ordersErrorMessage(error, _es);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      key: const ValueKey('orders-close-dialog'),
      title: Text(_es ? 'Cobrar y cerrar' : 'Charge and close'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            '${_es ? 'Total' : 'Total'}: ${formatPesos(widget.total)}',
            style: const TextStyle(fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 4),
          Text(
            '${_es ? 'Restante' : 'Remaining'}: '
            '${formatPesos(widget.remaining)}',
            key: const ValueKey('orders-close-remaining'),
            style: const TextStyle(color: Color(0xFF7A7D82)),
          ),
          const SizedBox(height: 12),
          TextField(
            key: const ValueKey('orders-payment-method'),
            controller: _method,
            enabled: !_busy,
            maxLength: 40,
            decoration: InputDecoration(
              labelText: widget.remaining > 0
                  ? (_es ? 'Medio de pago (obligatorio)' : 'Payment (required)')
                  : (_es ? 'Medio de pago (opcional)' : 'Payment (optional)'),
            ),
          ),
          if (_error != null)
            Text(
              _error!,
              key: const ValueKey('orders-dialog-error'),
              style: const TextStyle(color: Color(0xFFB64A4A)),
            ),
        ],
      ),
      actions: [
        TextButton(
          key: const ValueKey('orders-close-cancel'),
          onPressed: _busy ? null : () => Navigator.of(context).pop(false),
          child: Text(_es ? 'Cancelar' : 'Cancel'),
        ),
        FilledButton(
          key: const ValueKey('orders-close-submit'),
          onPressed: _busy ? null : _submit,
          child: Text(_es ? 'Cobrar y cerrar' : 'Charge and close'),
        ),
      ],
    );
  }
}

/// Registra un pago parcial o total sobre el pedido.
///
/// El importe por defecto es el restante y puede bajarse para dejar varios
/// pagos. El backend decide si el pago cubre el total, si lo supera o si el
/// medio de pago falta; sus códigos se muestran dentro del diálogo.
class PaymentDialog extends StatefulWidget {
  const PaymentDialog({
    super.key,
    required this.spanish,
    required this.remaining,
    required this.onSubmit,
  });

  final bool spanish;
  final int remaining;
  final Future<void> Function(String method, int amount) onSubmit;

  @override
  State<PaymentDialog> createState() => _PaymentDialogState();
}

class _PaymentDialogState extends State<PaymentDialog> {
  late final TextEditingController _amount = TextEditingController(
    text: '${widget.remaining}',
  );
  final _method = TextEditingController();
  bool _busy = false;
  String? _error;

  bool get _es => widget.spanish;

  @override
  void dispose() {
    _amount.dispose();
    _method.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final method = _method.text.trim();
    if (method.isEmpty || method.length > 40) {
      setState(() {
        _error = _es
            ? 'El medio de pago es obligatorio (1..40 caracteres).'
            : 'A payment method is required (1..40 characters).';
      });
      return;
    }
    final amount = int.tryParse(_amount.text.trim());
    if (amount == null || amount <= 0) {
      setState(() {
        _error = _es
            ? 'El importe debe ser un entero positivo.'
            : 'The amount must be a positive integer.';
      });
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.onSubmit(method, amount);
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } on Object catch (error) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = ordersErrorMessage(error, _es);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      key: const ValueKey('orders-payment-dialog'),
      title: Text(_es ? 'Registrar pago' : 'Register payment'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            '${_es ? 'Restante' : 'Remaining'}: '
            '${formatPesos(widget.remaining)}',
            key: const ValueKey('orders-payment-remaining'),
            style: const TextStyle(fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 4),
          Text(
            _es
                ? 'El pedido se cierra automáticamente al cubrir el restante.'
                : 'The order closes automatically when the balance is paid.',
            style: const TextStyle(color: Color(0xFF7A7D82)),
          ),
          const SizedBox(height: 12),
          TextField(
            key: const ValueKey('orders-payment-method-field'),
            controller: _method,
            enabled: !_busy,
            maxLength: 40,
            decoration: InputDecoration(
              labelText: _es ? 'Medio de pago' : 'Payment method',
            ),
          ),
          const SizedBox(height: 8),
          TextField(
            key: const ValueKey('orders-payment-amount-field'),
            controller: _amount,
            enabled: !_busy,
            keyboardType: TextInputType.number,
            decoration: InputDecoration(labelText: _es ? 'Importe' : 'Amount'),
          ),
          if (_error != null) ...[
            const SizedBox(height: 12),
            Text(
              _error!,
              key: const ValueKey('orders-dialog-error'),
              style: const TextStyle(color: Color(0xFFB64A4A)),
            ),
          ],
        ],
      ),
      actions: [
        TextButton(
          key: const ValueKey('orders-payment-cancel'),
          onPressed: _busy ? null : () => Navigator.of(context).pop(false),
          child: Text(_es ? 'Cancelar' : 'Cancel'),
        ),
        FilledButton(
          key: const ValueKey('orders-payment-submit'),
          onPressed: _busy ? null : _submit,
          child: Text(_es ? 'Registrar pago' : 'Register payment'),
        ),
      ],
    );
  }
}
