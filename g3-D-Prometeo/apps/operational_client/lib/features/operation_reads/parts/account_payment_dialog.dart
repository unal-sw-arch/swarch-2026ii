import 'package:flutter/material.dart';

import '../../../services/operation_api/operation_api.dart';
import 'account_mutation.dart';
import 'payment_tip.dart';

const _accountInk = Color(0xFF222326);
const _accountMuted = Color(0xFF7A7D82);
const _accountError = Color(0xFFB64A4A);

/// Cobro de una cuenta completa con propina y cambio.
///
/// El importe aplicado es el subtotal de la cuenta; la propina se informa
/// aparte. En efectivo (`cash`) el importe entregado puede superar el total con
/// propina y el cambio se muestra antes de enviar.
class AccountPaymentDialog extends StatefulWidget {
  const AccountPaymentDialog({
    super.key,
    required this.spanish,
    required this.account,
    required this.onSubmit,
  });

  final bool spanish;
  final OrderAccount account;
  final Future<AccountMutation> Function(String method, int tip, int? tendered)
  onSubmit;

  @override
  State<AccountPaymentDialog> createState() => _AccountPaymentDialogState();
}

class _AccountPaymentDialogState extends State<AccountPaymentDialog> {
  final _method = TextEditingController();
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
    _tendered.addListener(_tenderedChanged);
    _tip.addListener(_tipChanged);
  }

  @override
  void dispose() {
    _method.dispose();
    _tendered.dispose();
    _tip.dispose();
    super.dispose();
  }

  bool get _cash => _method.text.trim().toLowerCase() == 'cash';

  int get _due =>
      widget.account.subtotal + _tip.tipFor(widget.account.subtotal);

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
    final tipError = _tip.validate(widget.spanish);
    if (tipError != null) {
      setState(() => _error = tipError);
      return;
    }
    final tip = _tip.tipFor(widget.account.subtotal);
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
      final due = widget.account.subtotal + tip;
      if (cash < due) {
        setState(() {
          _error = widget.spanish
              ? 'El efectivo entregado no puede ser menor que la cuenta más '
                    'la propina ($due).'
              : 'The cash tendered cannot be lower than the account plus the '
                    'tip ($due).';
        });
        return;
      }
      tendered = cash;
    }
    setState(() {
      _submitting = true;
      _error = null;
    });
    final mutation = await widget.onSubmit(method, tip, tendered);
    if (!mounted || ModalRoute.of(context)?.isCurrent != true) return;
    if (mutation.error == null) {
      Navigator.of(context).pop(mutation);
      return;
    }
    setState(() {
      _submitting = false;
      _error = mutation.error;
    });
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    key: const ValueKey('account-pay-dialog'),
    title: Text(
      widget.spanish
          ? 'Cobrar cuenta #${widget.account.id}'
          : 'Charge account #${widget.account.id}',
    ),
    content: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '${widget.spanish ? 'Subtotal' : 'Subtotal'}: '
            '${widget.account.subtotal}',
            key: const ValueKey('account-pay-subtotal'),
            style: const TextStyle(color: _accountInk),
          ),
          const SizedBox(height: 8),
          TextField(
            key: const ValueKey('account-pay-method'),
            controller: _method,
            maxLength: 40,
            decoration: InputDecoration(
              labelText: widget.spanish ? 'Método de pago' : 'Payment method',
              helperText: widget.spanish
                  ? 'cash permite cambio; card y transfer son exactos.'
                  : 'cash allows change; card and transfer are exact.',
            ),
          ),
          TipFields(
            selection: _tip,
            spanish: widget.spanish,
            baseAmount: widget.account.subtotal,
          ),
          Text(
            '${widget.spanish ? 'Total a pagar' : 'Total due'}: $_due',
            key: const ValueKey('account-pay-due'),
            style: const TextStyle(
              color: _accountInk,
              fontWeight: FontWeight.w600,
            ),
          ),
          if (_cash) ...[
            TextField(
              key: const ValueKey('account-pay-tendered'),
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
              key: const ValueKey('account-pay-change'),
              style: TextStyle(
                color: _change != null && _change! < 0
                    ? _accountError
                    : _accountMuted,
              ),
            ),
          ],
          if (_error != null)
            Text(
              _error!,
              key: const ValueKey('account-pay-error'),
              style: const TextStyle(color: _accountError),
            ),
        ],
      ),
    ),
    actions: [
      TextButton(
        key: const ValueKey('account-pay-cancel'),
        onPressed: _submitting ? null : () => Navigator.of(context).pop(),
        child: Text(widget.spanish ? 'Cancelar' : 'Cancel'),
      ),
      FilledButton(
        key: const ValueKey('account-pay-submit'),
        onPressed: _submitting ? null : _submit,
        child: Text(widget.spanish ? 'Cobrar cuenta' : 'Charge account'),
      ),
    ],
  );
}
