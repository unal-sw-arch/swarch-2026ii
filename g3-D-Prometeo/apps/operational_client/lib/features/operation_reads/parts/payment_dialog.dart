import 'package:flutter/material.dart';

import 'payment_tip.dart';

const _paymentInk = Color(0xFF222326);
const _paymentMuted = Color(0xFF7A7D82);
const _paymentError = Color(0xFFB64A4A);

/// Cobro directo de un pedido sin cuentas.
///
/// El importe se aplica al total y la propina se informa aparte. En efectivo
/// (`cash`) se puede entregar de más y el cambio se muestra antes de enviar;
/// el resto de métodos cobran el importe exacto.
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
  final Future<String?> Function(
    String method,
    int amount,
    int tip,
    int? tendered,
  )
  onSubmit;

  @override
  State<PayOrderDialog> createState() => _PayOrderDialogState();
}

class _PayOrderDialogState extends State<PayOrderDialog> {
  final _method = TextEditingController();
  late final _amount = TextEditingController(text: '${widget.remaining}');
  final _tendered = TextEditingController();
  final _tip = TipSelection();
  bool _submitting = false;
  bool _tenderedEdited = false;
  bool _syncingTendered = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _method.addListener(_methodChanged);
    _amount.addListener(_amountChanged);
    _tendered.addListener(_tenderedChanged);
    _tip.addListener(_tipChanged);
  }

  @override
  void dispose() {
    _method.dispose();
    _amount.dispose();
    _tendered.dispose();
    _tip.dispose();
    super.dispose();
  }

  bool get _cash => _method.text.trim().toLowerCase() == 'cash';

  int get _amountValue => int.tryParse(_amount.text.trim()) ?? 0;

  int get _due => _amountValue + _tip.tipFor(_amountValue);

  int? get _tenderedValue => int.tryParse(_tendered.text.trim());

  int? get _change {
    if (!_cash) return null;
    final tendered = _tenderedValue;
    return tendered == null ? null : tendered - _due;
  }

  void _methodChanged() {
    _syncTendered();
    setState(() {});
  }

  void _amountChanged() {
    _syncTendered();
    setState(() {});
  }

  void _tipChanged() {
    _syncTendered();
    setState(() {});
  }

  void _tenderedChanged() {
    if (_syncingTendered) return;
    _tenderedEdited = true;
    setState(() {});
  }

  void _syncTendered() {
    if (!_cash || _tenderedEdited) return;
    final next = '$_due';
    if (_tendered.text == next) return;
    _syncingTendered = true;
    _tendered.text = next;
    _syncingTendered = false;
  }

  Future<void> _submit() async {
    if (_submitting) return;
    final rawMethod = _method.text.trim();
    final method = rawMethod.toLowerCase() == 'cash' ? 'cash' : rawMethod;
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
    final tipError = _tip.validate(widget.spanish);
    if (tipError != null) {
      setState(() => _error = tipError);
      return;
    }
    final tip = _tip.tipFor(amount);
    int? tendered;
    if (_cash) {
      final cash = int.tryParse(_tendered.text.trim());
      if (cash == null || cash <= 0) {
        setState(() {
          _error = widget.spanish
              ? 'Introduce un importe entregado entero positivo.'
              : 'Enter a positive whole tendered amount.';
        });
        return;
      }
      if (cash < amount + tip) {
        setState(() {
          _error = widget.spanish
              ? 'El efectivo entregado no puede ser menor que el importe más '
                    'la propina (${amount + tip}).'
              : 'The cash tendered cannot be lower than the amount plus the '
                    'tip (${amount + tip}).';
        });
        return;
      }
      tendered = cash;
    }
    setState(() {
      _submitting = true;
      _error = null;
    });
    final error = await widget.onSubmit(method, amount, tip, tendered);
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
    content: SingleChildScrollView(
      child: Column(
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
              helperText: widget.spanish
                  ? 'cash permite cambio; card y transfer son exactos.'
                  : 'cash allows change; card and transfer are exact.',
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
          const SizedBox(height: 8),
          TipFields(
            selection: _tip,
            spanish: widget.spanish,
            baseAmount: _amountValue,
          ),
          if (_cash) ...[
            TextField(
              key: const ValueKey('orders-pay-tendered'),
              controller: _tendered,
              keyboardType: TextInputType.number,
              decoration: InputDecoration(
                labelText: widget.spanish
                    ? 'Efectivo entregado'
                    : 'Cash tendered',
              ),
            ),
            Text(
              '${widget.spanish ? 'Cambio' : 'Change'}: ${_change ?? 0}',
              key: const ValueKey('orders-pay-change'),
              style: TextStyle(
                color: _change != null && _change! < 0
                    ? _paymentError
                    : _paymentMuted,
              ),
            ),
          ],
          if (_error != null)
            Text(
              _error!,
              key: const ValueKey('orders-pay-error'),
              style: const TextStyle(color: _paymentError),
            ),
        ],
      ),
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
