import 'package:flutter/material.dart';

import '../../../services/operation_api/operation_api.dart';

const _ordersInk = Color(0xFF222326);
const _ordersError = Color(0xFFB64A4A);

/// Diálogo de pedido externo con nombre opcional de 1..80 caracteres.
class ExternalOrderDialog extends StatefulWidget {
  const ExternalOrderDialog({
    super.key,
    required this.spanish,
    required this.onSubmit,
  });

  final bool spanish;
  final Future<String?> Function(String? name) onSubmit;

  @override
  State<ExternalOrderDialog> createState() => _ExternalOrderDialogState();
}

class _ExternalOrderDialogState extends State<ExternalOrderDialog> {
  final _name = TextEditingController();
  bool _submitting = false;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_submitting) return;
    final name = _name.text.trim();
    if (name.length > 80) {
      setState(
        () => _error = widget.spanish
            ? 'El nombre admite como máximo 80 caracteres.'
            : 'The name accepts at most 80 characters.',
      );
      return;
    }
    setState(() {
      _submitting = true;
      _error = null;
    });
    final error = await widget.onSubmit(name.isEmpty ? null : name);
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
    key: const ValueKey('orders-external-dialog'),
    title: Text(widget.spanish ? 'Pedido externo' : 'External order'),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        TextField(
          key: const ValueKey('orders-external-name'),
          controller: _name,
          maxLength: 80,
          decoration: InputDecoration(
            labelText: widget.spanish ? 'Nombre (opcional)' : 'Name (optional)',
          ),
        ),
        if (_error != null)
          Text(
            _error!,
            key: const ValueKey('orders-external-error'),
            style: const TextStyle(color: _ordersError),
          ),
      ],
    ),
    actions: [
      TextButton(
        key: const ValueKey('orders-external-cancel'),
        onPressed: _submitting ? null : () => Navigator.of(context).pop(),
        child: Text(widget.spanish ? 'Cancelar' : 'Cancel'),
      ),
      FilledButton(
        key: const ValueKey('orders-external-submit'),
        onPressed: _submitting ? null : _submit,
        child: Text(widget.spanish ? 'Crear' : 'Create'),
      ),
    ],
  );
}

/// Selector de producto y cantidad 1..99 para añadir una línea.
class ProductPickerDialog extends StatefulWidget {
  const ProductPickerDialog({
    super.key,
    required this.spanish,
    required this.products,
    required this.onSubmit,
  });

  final bool spanish;
  final List<HallProduct> products;
  final Future<String?> Function(int productId, int quantity) onSubmit;

  @override
  State<ProductPickerDialog> createState() => _ProductPickerDialogState();
}

class _ProductPickerDialogState extends State<ProductPickerDialog> {
  final _quantity = TextEditingController(text: '1');
  int? _productId;
  bool _submitting = false;
  String? _error;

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
    if (_submitting) return;
    final productId = _productId;
    final quantity = int.tryParse(_quantity.text.trim());
    if (productId == null) {
      setState(
        () => _error = widget.spanish
            ? 'Selecciona un producto.'
            : 'Select a product.',
      );
      return;
    }
    if (quantity == null || quantity < 1 || quantity > 99) {
      setState(
        () => _error = widget.spanish
            ? 'La cantidad debe estar entre 1 y 99.'
            : 'The quantity must be between 1 and 99.',
      );
      return;
    }
    setState(() {
      _submitting = true;
      _error = null;
    });
    final error = await widget.onSubmit(productId, quantity);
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
    key: const ValueKey('orders-products-dialog'),
    title: Text(widget.spanish ? 'Añadir producto' : 'Add product'),
    content: SizedBox(
      width: 360,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (widget.products.isEmpty)
              Text(
                widget.spanish
                    ? 'No hay productos disponibles en este salón.'
                    : 'No products are available in this hall.',
              )
            else
              RadioGroup<int>(
                groupValue: _productId,
                onChanged: _submitting
                    ? (_) {}
                    : (value) => setState(() => _productId = value),
                child: Column(
                  children: [
                    for (final product in widget.products)
                      RadioListTile<int>(
                        key: ValueKey('orders-product-${product.id}'),
                        value: product.id,
                        enabled: !_submitting,
                        title: Text(product.name),
                        subtitle: Text('${product.value}'),
                        dense: true,
                      ),
                  ],
                ),
              ),
            const SizedBox(height: 8),
            TextField(
              key: const ValueKey('orders-quantity'),
              controller: _quantity,
              keyboardType: TextInputType.number,
              decoration: InputDecoration(
                labelText: widget.spanish ? 'Cantidad' : 'Quantity',
              ),
            ),
            if (_error != null)
              Text(
                _error!,
                key: const ValueKey('orders-products-error'),
                style: const TextStyle(color: _ordersError),
              ),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        key: const ValueKey('orders-products-cancel'),
        onPressed: _submitting ? null : () => Navigator.of(context).pop(),
        child: Text(widget.spanish ? 'Cancelar' : 'Cancel'),
      ),
      FilledButton(
        key: const ValueKey('orders-add-submit'),
        onPressed: _submitting ? null : _submit,
        child: Text(widget.spanish ? 'Añadir' : 'Add'),
      ),
    ],
  );
}

/// Traslado a una mesa libre del mismo salón.
class TransferOrderDialog extends StatefulWidget {
  const TransferOrderDialog({
    super.key,
    required this.spanish,
    required this.tables,
    required this.tableIdentifiers,
    required this.onSubmit,
  });

  final bool spanish;
  final List<int> tables;
  final Map<int, String> tableIdentifiers;
  final Future<String?> Function(int tableId) onSubmit;

  @override
  State<TransferOrderDialog> createState() => _TransferOrderDialogState();
}

class _TransferOrderDialogState extends State<TransferOrderDialog> {
  int? _tableId;
  bool _submitting = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _tableId = widget.tables.isEmpty ? null : widget.tables.first;
  }

  Future<void> _submit() async {
    if (_submitting) return;
    final tableId = _tableId;
    if (tableId == null) {
      setState(
        () => _error = widget.spanish
            ? 'Selecciona una mesa libre.'
            : 'Select a free table.',
      );
      return;
    }
    setState(() {
      _submitting = true;
      _error = null;
    });
    final error = await widget.onSubmit(tableId);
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
    key: const ValueKey('orders-transfer-dialog'),
    title: Text(widget.spanish ? 'Trasladar pedido' : 'Transfer order'),
    content: SizedBox(
      width: 320,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (widget.tables.isEmpty)
              Text(
                widget.spanish
                    ? 'No hay mesas libres en este salón.'
                    : 'There are no free tables in this hall.',
              )
            else
              RadioGroup<int>(
                groupValue: _tableId,
                onChanged: _submitting
                    ? (_) {}
                    : (value) => setState(() => _tableId = value),
                child: Column(
                  children: [
                    for (final table in widget.tables)
                      RadioListTile<int>(
                        key: ValueKey('orders-transfer-table-$table'),
                        value: table,
                        enabled: !_submitting,
                        title: Text(
                          widget.tableIdentifiers[table] ?? 'Mesa $table',
                        ),
                        dense: true,
                      ),
                  ],
                ),
              ),
            if (_error != null)
              Text(
                _error!,
                key: const ValueKey('orders-transfer-error'),
                style: const TextStyle(color: _ordersError),
              ),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        key: const ValueKey('orders-transfer-cancel'),
        onPressed: _submitting ? null : () => Navigator.of(context).pop(),
        child: Text(widget.spanish ? 'Cancelar' : 'Cancel'),
      ),
      FilledButton(
        key: const ValueKey('orders-transfer-submit'),
        onPressed: _submitting ? null : _submit,
        child: Text(widget.spanish ? 'Trasladar' : 'Transfer'),
      ),
    ],
  );
}

/// Cobro y cierre con medio de pago opcional de 1..40 caracteres.
class CloseOrderDialog extends StatefulWidget {
  const CloseOrderDialog({
    super.key,
    required this.spanish,
    required this.total,
    required this.onSubmit,
  });

  final bool spanish;
  final int total;
  final Future<String?> Function(String? paymentMethod) onSubmit;

  @override
  State<CloseOrderDialog> createState() => _CloseOrderDialogState();
}

class _CloseOrderDialogState extends State<CloseOrderDialog> {
  final _payment = TextEditingController();
  bool _submitting = false;
  String? _error;

  @override
  void dispose() {
    _payment.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_submitting) return;
    final payment = _payment.text.trim();
    if (payment.isNotEmpty && payment.length > 40) {
      setState(
        () => _error = widget.spanish
            ? 'El medio de pago admite como máximo 40 caracteres.'
            : 'The payment method accepts at most 40 characters.',
      );
      return;
    }
    setState(() {
      _submitting = true;
      _error = null;
    });
    final error = await widget.onSubmit(payment.isEmpty ? null : payment);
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
    key: const ValueKey('orders-close-dialog'),
    title: Text(widget.spanish ? 'Cobrar y cerrar' : 'Charge and close'),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          '${widget.spanish ? 'Total' : 'Total'}: ${widget.total}',
          style: const TextStyle(
            color: _ordersInk,
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 8),
        TextField(
          key: const ValueKey('orders-close-payment'),
          controller: _payment,
          maxLength: 40,
          decoration: InputDecoration(
            labelText: widget.spanish
                ? 'Medio de pago (opcional)'
                : 'Payment method (optional)',
          ),
        ),
        if (_error != null)
          Text(
            _error!,
            key: const ValueKey('orders-close-error'),
            style: const TextStyle(color: _ordersError),
          ),
      ],
    ),
    actions: [
      TextButton(
        key: const ValueKey('orders-close-cancel'),
        onPressed: _submitting ? null : () => Navigator.of(context).pop(),
        child: Text(widget.spanish ? 'Cancelar' : 'Cancel'),
      ),
      FilledButton(
        key: const ValueKey('orders-close-submit'),
        onPressed: _submitting ? null : _submit,
        child: Text(widget.spanish ? 'Cobrar' : 'Charge'),
      ),
    ],
  );
}

/// Cambio de cantidad de una línea (1..99 y nunca menor que lo entregado).
class EditQuantityDialog extends StatefulWidget {
  const EditQuantityDialog({
    super.key,
    required this.spanish,
    required this.initialQuantity,
    required this.deliveredQuantity,
    required this.onSubmit,
  });

  final bool spanish;
  final int initialQuantity;
  final int deliveredQuantity;
  final Future<String?> Function(int quantity) onSubmit;

  @override
  State<EditQuantityDialog> createState() => _EditQuantityDialogState();
}

class _EditQuantityDialogState extends State<EditQuantityDialog> {
  late final _quantity = TextEditingController(
    text: '${widget.initialQuantity}',
  );
  bool _submitting = false;
  String? _error;

  @override
  void dispose() {
    _quantity.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_submitting) return;
    final quantity = int.tryParse(_quantity.text.trim());
    if (quantity == null) {
      setState(
        () => _error = widget.spanish
            ? 'Introduce una cantidad entera.'
            : 'Enter a whole quantity.',
      );
      return;
    }
    if (quantity < 1 || quantity > 99) {
      setState(
        () => _error = widget.spanish
            ? 'La cantidad debe estar entre 1 y 99.'
            : 'The quantity must be between 1 and 99.',
      );
      return;
    }
    if (quantity < widget.deliveredQuantity) {
      setState(
        () => _error = widget.spanish
            ? 'La cantidad no puede ser menor que las unidades entregadas '
                  '(${widget.deliveredQuantity}).'
            : 'The quantity cannot be lower than the delivered units '
                  '(${widget.deliveredQuantity}).',
      );
      return;
    }
    setState(() {
      _submitting = true;
      _error = null;
    });
    final error = await widget.onSubmit(quantity);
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
    key: const ValueKey('orders-quantity-dialog'),
    title: Text(widget.spanish ? 'Cambiar cantidad' : 'Change quantity'),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          '${widget.spanish ? 'Entregado' : 'Delivered'}: '
          '${widget.deliveredQuantity}',
          style: const TextStyle(color: _ordersInk),
        ),
        const SizedBox(height: 8),
        TextField(
          key: const ValueKey('orders-quantity-edit'),
          controller: _quantity,
          keyboardType: TextInputType.number,
          decoration: InputDecoration(
            labelText: widget.spanish ? 'Cantidad (1..99)' : 'Quantity (1..99)',
          ),
        ),
        if (_error != null)
          Text(
            _error!,
            key: const ValueKey('orders-quantity-error'),
            style: const TextStyle(color: _ordersError),
          ),
      ],
    ),
    actions: [
      TextButton(
        key: const ValueKey('orders-quantity-cancel'),
        onPressed: _submitting ? null : () => Navigator.of(context).pop(),
        child: Text(widget.spanish ? 'Cancelar' : 'Cancel'),
      ),
      FilledButton(
        key: const ValueKey('orders-quantity-submit'),
        onPressed: _submitting ? null : _submit,
        child: Text(widget.spanish ? 'Guardar' : 'Save'),
      ),
    ],
  );
}

/// Confirmación de borrado de una línea; el backend decide si ya se entregó.
class RemoveOrderItemDialog extends StatefulWidget {
  const RemoveOrderItemDialog({
    super.key,
    required this.spanish,
    required this.itemName,
    required this.onSubmit,
  });

  final bool spanish;
  final String itemName;
  final Future<String?> Function() onSubmit;

  @override
  State<RemoveOrderItemDialog> createState() => _RemoveOrderItemDialogState();
}

class _RemoveOrderItemDialogState extends State<RemoveOrderItemDialog> {
  bool _submitting = false;
  String? _error;

  Future<void> _submit() async {
    if (_submitting) return;
    setState(() {
      _submitting = true;
      _error = null;
    });
    final error = await widget.onSubmit();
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
    key: const ValueKey('orders-remove-dialog'),
    title: Text(widget.spanish ? 'Quitar línea' : 'Remove line'),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          widget.spanish
              ? '¿Quitar «${widget.itemName}» del pedido?'
              : 'Remove “${widget.itemName}” from the order?',
          style: const TextStyle(color: _ordersInk),
        ),
        if (_error != null)
          Text(
            _error!,
            key: const ValueKey('orders-remove-error'),
            style: const TextStyle(color: _ordersError),
          ),
      ],
    ),
    actions: [
      TextButton(
        key: const ValueKey('orders-remove-cancel'),
        onPressed: _submitting ? null : () => Navigator.of(context).pop(),
        child: Text(widget.spanish ? 'Cancelar' : 'Cancel'),
      ),
      FilledButton(
        key: const ValueKey('orders-remove-submit'),
        onPressed: _submitting ? null : _submit,
        child: Text(widget.spanish ? 'Quitar' : 'Remove'),
      ),
    ],
  );
}

/// Mensaje de error de pedidos sin diálogo; usado por la vista.
String ordersErrorText(Object error, bool spanish) {
  if (error is OperationApiException) {
    switch (error.code) {
      case 'HALL_FORBIDDEN':
        return spanish
            ? 'No tienes acceso a este salón.'
            : 'You cannot access this hall.';
      case 'HALL_NOT_FOUND':
      case 'ORDER_NOT_FOUND':
      case 'TABLE_NOT_FOUND':
      case 'ITEM_NOT_FOUND':
        return spanish
            ? 'El pedido o su mesa ya no existe.'
            : 'The order or its table no longer exists.';
      case 'PRODUCT_UNAVAILABLE':
        return spanish
            ? 'El producto no está disponible en este salón.'
            : 'The product is not available in this hall.';
      case 'ITEM_ALREADY_DELIVERED':
        return spanish
            ? 'La línea ya tiene unidades entregadas.'
            : 'The line already has delivered units.';
      case 'INVALID_DELIVERY':
        return spanish
            ? 'No se pueden entregar más unidades de las pedidas.'
            : 'You cannot deliver more units than ordered.';
      case 'TABLE_OCCUPIED':
        return spanish
            ? 'La mesa destino ya tiene un pedido abierto.'
            : 'The target table already has an open order.';
      case 'INVALID_SESSION':
        return spanish
            ? 'La sesión no es válida. Vuelve a iniciar sesión.'
            : 'The session is invalid. Sign in again.';
      case 'VALIDATION_ERROR':
        return spanish
            ? 'Los datos no son válidos para el servidor.'
            : 'The data is not valid for the server.';
      case 'DATABASE_UNAVAILABLE':
        return spanish
            ? 'El servicio no está disponible. Inténtalo de nuevo.'
            : 'The service is unavailable. Try again.';
    }
    if (error.statusCode == 503) {
      return spanish
          ? 'El servicio no está disponible. Inténtalo de nuevo.'
          : 'The service is unavailable. Try again.';
    }
  }
  return spanish
      ? 'No se pudo completar la operación de pedidos.'
      : 'The order operation could not be completed.';
}
