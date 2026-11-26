import 'package:flutter/material.dart';

const _paymentInk = Color(0xFF222326);
const _paymentError = Color(0xFFB64A4A);

/// Cobro de un pedido con importe libre entre 1 y el restante.
///
/// El método es obligatorio y cada envío registra un pago; si cubre el
/// restante, el backend cierra el pedido y el evento consecutivo lo retira.
class PayOrderDialog extends StatefulWidget {
  const PayOrderDialog({
    super.key,
    required this.spanish,
    required this.total,
    required this.totalPaid,
    required this.remaining,
    required this.onSubmit,
  });

  final bool spanish;
  final int total;
  final int totalPaid;
  final int remaining;
  final Future<String?> Function(String method, int amount) onSubmit;

  @override
  State<PayOrderDialog> createState() => _PayOrderDialogState();
}

class _PayOrderDialogState extends State<PayOrderDialog> {
  final _method = TextEditingController();
  late final _amount = TextEditingController(text: '${widget.remaining}');
  bool _submitting = false;
  String? _error;

  @override
  void dispose() {
    _method.dispose();
    _amount.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_submitting) return;
    final method = _method.text.trim();
    if (method.isEmpty) {
      setState(() {
        _error = widget.spanish
            ? 'El método de pago es obligatorio.'
            : 'The payment method is required.';
      });
      return;
    }
    if (method.length > 40) {
      setState(() {
        _error = widget.spanish
            ? 'El método de pago admite como máximo 40 caracteres.'
            : 'The payment method accepts at most 40 characters.';
      });
      return;
    }
    final amount = int.tryParse(_amount.text.trim());
    if (amount == null || amount <= 0) {
      setState(() {
        _error = widget.spanish
            ? 'Introduce un importe entero positivo.'
            : 'Enter a positive whole amount.';
      });
      return;
    }
    if (amount > widget.remaining) {
      setState(() {
        _error = widget.spanish
            ? 'El importe no puede superar el restante (${widget.remaining}).'
            : 'The amount cannot exceed the remaining '
                  '(${widget.remaining}).';
      });
      return;
    }
    setState(() {
      _submitting = true;
      _error = null;
    });
    final error = await widget.onSubmit(method, amount);
    if (!mounted || ModalRoute.of(context)?.isCurrent != true) return;
    if (error == null) {
      Navigator.of(context).pop();
      return;
    }
    setState(() {
      _submitting = false;
      _error = error;
    });
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    key: const ValueKey('orders-pay-dialog'),
    title: Text(widget.spanish ? 'Cobrar pedido' : 'Charge order'),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          '${widget.spanish ? 'Total' : 'Total'}: ${widget.total}',
          key: const ValueKey('orders-pay-total'),
          style: const TextStyle(color: _paymentInk),
        ),
        Text(
          '${widget.spanish ? 'Pagado' : 'Paid'}: ${widget.totalPaid}',
          key: const ValueKey('orders-pay-paid'),
          style: const TextStyle(color: _paymentInk),
        ),
        Text(
          '${widget.spanish ? 'Restante' : 'Remaining'}: ${widget.remaining}',
          key: const ValueKey('orders-pay-remaining'),
          style: const TextStyle(
            color: _paymentInk,
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 8),
        TextField(
          key: const ValueKey('orders-pay-method'),
          controller: _method,
          maxLength: 40,
          decoration: InputDecoration(
            labelText: widget.spanish ? 'Método de pago' : 'Payment method',
          ),
        ),
        TextField(
          key: const ValueKey('orders-pay-amount'),
          controller: _amount,
          keyboardType: TextInputType.number,
          decoration: InputDecoration(
            labelText: widget.spanish ? 'Importe' : 'Amount',
          ),
        ),
        if (_error != null)
          Text(
            _error!,
            key: const ValueKey('orders-pay-error'),
            style: const TextStyle(color: _paymentError),
          ),
      ],
    ),
    actions: [
      TextButton(
        key: const ValueKey('orders-pay-cancel'),
        onPressed: _submitting ? null : () => Navigator.of(context).pop(),
        child: Text(widget.spanish ? 'Cancelar' : 'Cancel'),
      ),
      FilledButton(
        key: const ValueKey('orders-pay-submit'),
        onPressed: _submitting ? null : _submit,
        child: Text(widget.spanish ? 'Cobrar' : 'Charge'),
      ),
    ],
  );
}
