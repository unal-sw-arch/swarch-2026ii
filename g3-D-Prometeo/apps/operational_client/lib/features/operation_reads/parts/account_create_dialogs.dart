import 'package:flutter/material.dart';

import '../../../services/operation_api/operation_api.dart';
import 'account_mutation.dart';

const _accountsInk = Color(0xFF222326);
const _accountsError = Color(0xFFB64A4A);

/// Alta de una cuenta por líneas y cantidades enteras.
class CreateProductsAccountDialog extends StatefulWidget {
  const CreateProductsAccountDialog({
    super.key,
    required this.spanish,
    required this.order,
    required this.onSubmit,
  });

  final bool spanish;
  final OperationOrder order;
  final Future<AccountMutation> Function(List<OrderAccountItem> items) onSubmit;

  @override
  State<CreateProductsAccountDialog> createState() =>
      _CreateProductsAccountDialogState();
}

class _CreateProductsAccountDialogState
    extends State<CreateProductsAccountDialog> {
  final _quantities = <int, TextEditingController>{};
  bool _submitting = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    for (final item in widget.order.items) {
      final controller = TextEditingController(text: '0');
      controller.addListener(_recalculate);
      _quantities[item.id] = controller;
    }
  }

  @override
  void dispose() {
    for (final controller in _quantities.values) {
      controller.dispose();
    }
    super.dispose();
  }

  void _recalculate() {
    if (mounted) setState(() {});
  }

  int _available(OrderItem item) =>
      item.quantity - widget.order.assignedQuantity(item.id);

  int _quantity(int itemId) =>
      int.tryParse(_quantities[itemId]?.text.trim() ?? '') ?? 0;

  int get _subtotal => widget.order.items.fold(
    0,
    (sum, item) => sum + item.unitValue * _quantity(item.id),
  );

  bool get _hasSelection =>
      widget.order.items.any((item) => _quantity(item.id) > 0);

  Future<void> _submit() async {
    if (_submitting) return;
    final items = <OrderAccountItem>[];
    for (final item in widget.order.items) {
      final raw = _quantities[item.id]?.text.trim() ?? '';
      final quantity = int.tryParse(raw);
      if (quantity == null || quantity < 0) {
        setState(() {
          _error = widget.spanish
              ? 'Las cantidades deben ser enteras y no negativas.'
              : 'Quantities must be whole and non-negative.';
        });
        return;
      }
      if (quantity > _available(item)) {
        setState(() {
          _error = widget.spanish
              ? 'La línea «${item.name}» solo tiene '
                    '${_available(item)} unidades disponibles.'
              : 'Line “${item.name}” only has ${_available(item)} units '
                    'available.';
        });
        return;
      }
      if (quantity > 0) {
        items.add(OrderAccountItem(itemId: item.id, quantity: quantity));
      }
    }
    if (items.isEmpty) {
      setState(() {
        _error = widget.spanish
            ? 'Selecciona al menos una unidad para la cuenta.'
            : 'Select at least one unit for the account.';
      });
      return;
    }
    setState(() {
      _submitting = true;
      _error = null;
    });
    final mutation = await widget.onSubmit(items);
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
    key: const ValueKey('account-create-products-dialog'),
    title: Text(widget.spanish ? 'Cuenta por productos' : 'Product account'),
    content: SizedBox(
      width: 420,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final item in widget.order.items)
              Row(
                key: ValueKey('account-create-item-${item.id}'),
                children: [
                  Expanded(
                    child: Text(
                      '${item.name} · ${item.unitValue} '
                      '(${widget.spanish ? 'quedan' : 'left'} '
                      '${_available(item)})',
                      style: const TextStyle(color: _accountsInk),
                    ),
                  ),
                  SizedBox(
                    width: 80,
                    child: TextField(
                      key: ValueKey('account-create-quantity-${item.id}'),
                      controller: _quantities[item.id],
                      enabled: _available(item) > 0 && !_submitting,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(labelText: 'Cant.'),
                    ),
                  ),
                ],
              ),
            const SizedBox(height: 8),
            Text(
              '${widget.spanish ? 'Subtotal' : 'Subtotal'}: $_subtotal',
              key: const ValueKey('account-create-products-subtotal'),
              style: const TextStyle(
                color: _accountsInk,
                fontWeight: FontWeight.w600,
              ),
            ),
            if (_error != null)
              Text(
                _error!,
                key: const ValueKey('account-create-products-error'),
                style: const TextStyle(color: _accountsError),
              ),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        key: const ValueKey('account-create-products-cancel'),
        onPressed: _submitting ? null : () => Navigator.of(context).pop(),
        child: Text(widget.spanish ? 'Cancelar' : 'Cancel'),
      ),
      FilledButton(
        key: const ValueKey('account-create-products-submit'),
        onPressed: _submitting || !_hasSelection ? null : _submit,
        child: Text(widget.spanish ? 'Crear cuenta' : 'Create account'),
      ),
    ],
  );
}

/// Alta de una cuenta por importe exacto dentro de lo no asignado.
class CreateAmountAccountDialog extends StatefulWidget {
  const CreateAmountAccountDialog({
    super.key,
    required this.spanish,
    required this.unassigned,
    required this.onSubmit,
  });

  final bool spanish;
  final int unassigned;
  final Future<AccountMutation> Function(int amount) onSubmit;

  @override
  State<CreateAmountAccountDialog> createState() =>
      _CreateAmountAccountDialogState();
}

class _CreateAmountAccountDialogState extends State<CreateAmountAccountDialog> {
  final _amount = TextEditingController();
  bool _submitting = false;
  String? _error;

  @override
  void dispose() {
    _amount.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_submitting) return;
    final amount = int.tryParse(_amount.text.trim());
    if (amount == null || amount <= 0) {
      setState(() {
        _error = widget.spanish
            ? 'Introduce un importe entero positivo.'
            : 'Enter a positive whole amount.';
      });
      return;
    }
    if (amount > widget.unassigned) {
      setState(() {
        _error = widget.spanish
            ? 'El importe no puede superar lo no asignado '
                  '(${widget.unassigned}).'
            : 'The amount cannot exceed the unassigned balance '
                  '(${widget.unassigned}).';
      });
      return;
    }
    setState(() {
      _submitting = true;
      _error = null;
    });
    final mutation = await widget.onSubmit(amount);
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
    key: const ValueKey('account-create-amount-dialog'),
    title: Text(widget.spanish ? 'Cuenta por importe' : 'Amount account'),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          '${widget.spanish ? 'Sin asignar' : 'Unassigned'}: '
          '${widget.unassigned}',
          key: const ValueKey('account-create-amount-unassigned'),
          style: const TextStyle(color: _accountsInk),
        ),
        TextField(
          key: const ValueKey('account-create-amount-value'),
          controller: _amount,
          keyboardType: TextInputType.number,
          decoration: InputDecoration(
            labelText: widget.spanish ? 'Importe' : 'Amount',
          ),
        ),
        if (_error != null)
          Text(
            _error!,
            key: const ValueKey('account-create-amount-error'),
            style: const TextStyle(color: _accountsError),
          ),
      ],
    ),
    actions: [
      TextButton(
        key: const ValueKey('account-create-amount-cancel'),
        onPressed: _submitting ? null : () => Navigator.of(context).pop(),
        child: Text(widget.spanish ? 'Cancelar' : 'Cancel'),
      ),
      FilledButton(
        key: const ValueKey('account-create-amount-submit'),
        onPressed: _submitting ? null : _submit,
        child: Text(widget.spanish ? 'Crear cuenta' : 'Create account'),
      ),
    ],
  );
}
