import 'package:flutter/material.dart';

import '../../../services/operation_api/operation_api.dart';
import 'account_mutation.dart';
import 'account_create_dialogs.dart';
import 'account_payment_dialog.dart';

const _accountsInk = Color(0xFF222326);
const _accountsMuted = Color(0xFF7A7D82);
const _accountsLine = Color(0xFFE3E4E4);
const _accountsError = Color(0xFFB64A4A);

/// Gestión de cuentas de un pedido: alta por líneas o importe, listado,
/// borrado de cuentas abiertas y cobro de cada cuenta.
class AccountsDialog extends StatefulWidget {
  const AccountsDialog({
    super.key,
    required this.spanish,
    required this.order,
    required this.onCreateProducts,
    required this.onCreateAmount,
    required this.onDelete,
    required this.onPay,
  });

  final bool spanish;
  final OperationOrder order;
  final Future<AccountMutation> Function(List<OrderAccountItem> items)
  onCreateProducts;
  final Future<AccountMutation> Function(int amount) onCreateAmount;
  final Future<AccountMutation> Function(OrderAccount account) onDelete;
  final Future<AccountMutation> Function(
    OrderAccount account,
    String method,
    int tip,
    int? tendered,
  )
  onPay;

  @override
  State<AccountsDialog> createState() => _AccountsDialogState();
}

class _AccountsDialogState extends State<AccountsDialog> {
  late OperationOrder _order = widget.order;
  String? _error;

  bool get _hasAvailableUnits => _order.items.any(
    (item) => _order.assignedQuantity(item.id) < item.quantity,
  );

  Future<void> _createProducts() async {
    final mutation = await showDialog<AccountMutation>(
      context: context,
      builder: (_) => CreateProductsAccountDialog(
        spanish: widget.spanish,
        order: _order,
        onSubmit: widget.onCreateProducts,
      ),
    );
    _apply(mutation);
  }

  Future<void> _createAmount() async {
    final mutation = await showDialog<AccountMutation>(
      context: context,
      builder: (_) => CreateAmountAccountDialog(
        spanish: widget.spanish,
        unassigned: _order.unassigned,
        onSubmit: widget.onCreateAmount,
      ),
    );
    _apply(mutation);
  }

  Future<void> _delete(OrderAccount account) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        key: const ValueKey('account-delete-dialog'),
        title: Text(widget.spanish ? 'Eliminar cuenta' : 'Delete account'),
        content: Text(
          widget.spanish
              ? '¿Eliminar la cuenta #${account.id} por ${account.subtotal}?'
              : 'Delete account #${account.id} for ${account.subtotal}?',
        ),
        actions: [
          TextButton(
            key: const ValueKey('account-delete-cancel'),
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(widget.spanish ? 'Cancelar' : 'Cancel'),
          ),
          FilledButton(
            key: const ValueKey('account-delete-confirm'),
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(widget.spanish ? 'Eliminar' : 'Delete'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    _apply(await widget.onDelete(account));
  }

  Future<void> _pay(OrderAccount account) async {
    final mutation = await showDialog<AccountMutation>(
      context: context,
      builder: (_) => AccountPaymentDialog(
        spanish: widget.spanish,
        account: account,
        onSubmit: (method, tip, tendered) =>
            widget.onPay(account, method, tip, tendered),
      ),
    );
    _apply(mutation);
  }

  void _apply(AccountMutation? mutation) {
    if (mutation == null) return;
    setState(() {
      final order = mutation.order;
      if (order != null) {
        _order = order;
        _error = null;
      } else {
        _error = mutation.error;
      }
    });
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    key: const ValueKey('accounts-dialog'),
    title: Text(
      widget.spanish
          ? 'Cuentas del pedido #${_order.id}'
          : 'Order #${_order.id} accounts',
    ),
    content: SizedBox(
      width: 460,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _totals(),
            if (_error != null)
              Text(
                _error!,
                key: const ValueKey('accounts-error'),
                style: const TextStyle(color: _accountsError),
              ),
            const SizedBox(height: 8),
            if (_order.accounts.isEmpty)
              Text(
                widget.spanish
                    ? 'Todavía no hay cuentas en este pedido.'
                    : 'This order has no accounts yet.',
                key: const ValueKey('accounts-empty'),
                style: const TextStyle(color: _accountsMuted),
              )
            else
              for (final account in _order.accounts) _accountRow(account),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                OutlinedButton.icon(
                  key: const ValueKey('accounts-create-products'),
                  onPressed: _hasAvailableUnits ? _createProducts : null,
                  icon: const Icon(Icons.call_split, size: 18),
                  label: Text(
                    widget.spanish ? 'Cuenta por productos' : 'Product account',
                  ),
                ),
                OutlinedButton.icon(
                  key: const ValueKey('accounts-create-amount'),
                  onPressed: _order.unassigned > 0 ? _createAmount : null,
                  icon: const Icon(Icons.attach_money, size: 18),
                  label: Text(
                    widget.spanish ? 'Cuenta por importe' : 'Amount account',
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        key: const ValueKey('accounts-close'),
        onPressed: () => Navigator.of(context).pop(),
        child: Text(widget.spanish ? 'Cerrar' : 'Close'),
      ),
    ],
  );

  Widget _totals() => Wrap(
    spacing: 14,
    runSpacing: 4,
    children: [
      Text(
        '${widget.spanish ? 'Total' : 'Total'}: ${_order.total}',
        key: const ValueKey('accounts-order-total'),
        style: const TextStyle(color: _accountsInk),
      ),
      Text(
        '${widget.spanish ? 'Cuentas' : 'Accounts'}: ${_order.accountsTotal}',
        key: const ValueKey('accounts-accounts-total'),
        style: const TextStyle(color: _accountsInk),
      ),
      Text(
        '${widget.spanish ? 'Sin asignar' : 'Unassigned'}: '
        '${_order.unassigned}',
        key: const ValueKey('accounts-unassigned'),
        style: const TextStyle(color: _accountsInk),
      ),
      Text(
        '${widget.spanish ? 'Propina' : 'Tip'}: ${_order.totalTip}',
        key: const ValueKey('accounts-total-tip'),
        style: const TextStyle(color: _accountsInk),
      ),
    ],
  );

  Widget _accountRow(OrderAccount account) {
    final open = account.status == OrderAccountStatus.open;
    return Container(
      key: ValueKey('account-row-${account.id}'),
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: const Color(0xFFFAFAFA),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: _accountsLine),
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
                '${widget.spanish ? 'Cuenta' : 'Account'} #${account.id} · '
                '${account.kind == OrderAccountKind.products ? (widget.spanish ? 'Productos' : 'Products') : (widget.spanish ? 'Importe' : 'Amount')}',
                style: const TextStyle(
                  color: _accountsInk,
                  fontWeight: FontWeight.w600,
                ),
              ),
              Text(
                open
                    ? (widget.spanish ? 'Abierta' : 'Open')
                    : (widget.spanish ? 'Pagada' : 'Paid'),
                key: ValueKey('account-status-${account.id}'),
                style: TextStyle(
                  color: open ? _accountsMuted : const Color(0xFF3F7A52),
                ),
              ),
              Text(
                '${widget.spanish ? 'Subtotal' : 'Subtotal'}: '
                '${account.subtotal}',
                key: ValueKey('account-subtotal-${account.id}'),
                style: const TextStyle(color: _accountsInk),
              ),
              Text(
                '${widget.spanish ? 'Propina' : 'Tip'}: '
                '${_order.tipForAccount(account.id)}',
                key: ValueKey('account-tip-${account.id}'),
                style: const TextStyle(color: _accountsMuted),
              ),
            ],
          ),
          if (account.kind == OrderAccountKind.products)
            for (final assignment in account.items)
              Text(
                '${_itemName(assignment.itemId)} · '
                '${assignment.quantity}',
                key: ValueKey(
                  'account-${account.id}-item-${assignment.itemId}',
                ),
                style: const TextStyle(color: _accountsMuted),
              ),
          if (open)
            Wrap(
              spacing: 8,
              children: [
                TextButton(
                  key: ValueKey('account-pay-${account.id}'),
                  onPressed: () => _pay(account),
                  child: Text(widget.spanish ? 'Cobrar' : 'Charge'),
                ),
                TextButton(
                  key: ValueKey('account-delete-${account.id}'),
                  onPressed: () => _delete(account),
                  child: Text(widget.spanish ? 'Eliminar' : 'Delete'),
                ),
              ],
            ),
        ],
      ),
    );
  }

  String _itemName(int itemId) {
    for (final item in _order.items) {
      if (item.id == itemId) return item.name;
    }
    return '${widget.spanish ? 'Línea' : 'Line'} $itemId';
  }
}
