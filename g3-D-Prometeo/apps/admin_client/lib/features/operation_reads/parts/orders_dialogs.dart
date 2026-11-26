import 'package:flutter/material.dart';

import '../../../services/operation_api/operation_api.dart';
import '../../../utils/money.dart';
import 'orders_messages.dart';

/// Añade una línea al pedido con un producto del salón y cantidad 1..99.
class AddOrderItemDialog extends StatefulWidget {
  const AddOrderItemDialog({
    super.key,
    required this.spanish,
    required this.products,
    required this.onSubmit,
  });

  final bool spanish;
  final List<HallProduct> products;
  final Future<void> Function(int productId, int quantity) onSubmit;

  @override
  State<AddOrderItemDialog> createState() => _AddOrderItemDialogState();
}

class _AddOrderItemDialogState extends State<AddOrderItemDialog> {
  final _quantity = TextEditingController(text: '1');
  int? _productId;
  bool _busy = false;
  String? _error;

  bool get _es => widget.spanish;

  @override
  void initState() {
    super.initState();
    _productId = widget.products.isEmpty ? null : widget.products.first.id;
  }

  @override
  void dispose() {
    _quantity.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final productId = _productId;
    final quantity = int.tryParse(_quantity.text.trim());
    if (productId == null) {
      setState(() {
        _error = _es ? 'Selecciona un producto.' : 'Select a product.';
      });
      return;
    }
    if (quantity == null || quantity < 1 || quantity > 99) {
      setState(() {
        _error = _es
            ? 'La cantidad debe ser un entero entre 1 y 99.'
            : 'Quantity must be an integer between 1 and 99.';
      });
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.onSubmit(productId, quantity);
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
      key: const ValueKey('orders-product-dialog'),
      title: Text(_es ? 'Añadir producto' : 'Add product'),
      content: widget.products.isEmpty
          ? Text(
              _es
                  ? 'No hay productos disponibles en este salón.'
                  : 'No products are available in this hall.',
            )
          : Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                DropdownButtonFormField<int>(
                  key: const ValueKey('orders-product-field'),
                  initialValue: _productId,
                  decoration: InputDecoration(
                    labelText: _es ? 'Producto' : 'Product',
                  ),
                  items: [
                    for (final product in widget.products)
                      DropdownMenuItem(
                        value: product.id,
                        child: Text(
                          '${product.name} · ${formatPesos(product.value)}',
                        ),
                      ),
                  ],
                  onChanged: _busy
                      ? null
                      : (value) => setState(() => _productId = value),
                ),
                const SizedBox(height: 12),
                TextField(
                  key: const ValueKey('orders-quantity-field'),
                  controller: _quantity,
                  enabled: !_busy,
                  keyboardType: TextInputType.number,
                  decoration: InputDecoration(
                    labelText: _es ? 'Cantidad (1..99)' : 'Quantity (1..99)',
                  ),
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
          key: const ValueKey('orders-product-cancel'),
          onPressed: _busy ? null : () => Navigator.of(context).pop(false),
          child: Text(_es ? 'Cancelar' : 'Cancel'),
        ),
        if (widget.products.isNotEmpty)
          FilledButton(
            key: const ValueKey('orders-product-submit'),
            onPressed: _busy ? null : _submit,
            child: Text(_es ? 'Añadir' : 'Add'),
          ),
      ],
    );
  }
}

/// Cambia la cantidad pedida de una línea sin bajar de lo ya entregado.
class EditOrderItemDialog extends StatefulWidget {
  const EditOrderItemDialog({
    super.key,
    required this.spanish,
    required this.item,
    required this.onSubmit,
  });

  final bool spanish;
  final OrderItem item;
  final Future<void> Function(int quantity) onSubmit;

  @override
  State<EditOrderItemDialog> createState() => _EditOrderItemDialogState();
}

class _EditOrderItemDialogState extends State<EditOrderItemDialog> {
  late final TextEditingController _quantity = TextEditingController(
    text: '${widget.item.quantity}',
  );
  bool _busy = false;
  String? _error;

  bool get _es => widget.spanish;

  @override
  void dispose() {
    _quantity.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final quantity = int.tryParse(_quantity.text.trim());
    if (quantity == null || quantity < 1 || quantity > 99) {
      setState(() {
        _error = _es
            ? 'La cantidad debe ser un entero entre 1 y 99.'
            : 'Quantity must be an integer between 1 and 99.';
      });
      return;
    }
    if (quantity < widget.item.deliveredQuantity) {
      setState(() {
        _error = _es
            ? 'La cantidad no puede ser menor que las unidades entregadas '
                  '(${widget.item.deliveredQuantity}).'
            : 'Quantity cannot be lower than the delivered units '
                  '(${widget.item.deliveredQuantity}).';
      });
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.onSubmit(quantity);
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
      key: const ValueKey('orders-edit-item-dialog'),
      title: Text(
        _es ? 'Editar ${widget.item.name}' : 'Edit ${widget.item.name}',
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            _es
                ? 'Entregado: ${widget.item.deliveredQuantity} de '
                      '${widget.item.quantity}.'
                : 'Delivered: ${widget.item.deliveredQuantity} of '
                      '${widget.item.quantity}.',
            style: const TextStyle(color: Color(0xFF7A7D82)),
          ),
          const SizedBox(height: 12),
          TextField(
            key: const ValueKey('orders-edit-quantity'),
            controller: _quantity,
            enabled: !_busy,
            keyboardType: TextInputType.number,
            decoration: InputDecoration(
              labelText: _es
                  ? 'Cantidad (1..99, mínimo entregado)'
                  : 'Quantity (1..99, at least delivered)',
            ),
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
          key: const ValueKey('orders-edit-quantity-cancel'),
          onPressed: _busy ? null : () => Navigator.of(context).pop(false),
          child: Text(_es ? 'Cancelar' : 'Cancel'),
        ),
        FilledButton(
          key: const ValueKey('orders-edit-quantity-submit'),
          onPressed: _busy ? null : _submit,
          child: Text(_es ? 'Guardar' : 'Save'),
        ),
      ],
    );
  }
}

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
    required this.onSubmit,
  });

  final bool spanish;
  final int total;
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
          const SizedBox(height: 12),
          TextField(
            key: const ValueKey('orders-payment-method'),
            controller: _method,
            enabled: !_busy,
            maxLength: 40,
            decoration: InputDecoration(
              labelText: _es ? 'Medio de pago (opcional)' : 'Payment (optional)',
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
