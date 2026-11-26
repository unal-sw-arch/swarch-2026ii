import 'package:flutter/material.dart';

import '../../../services/operation_api/operation_api.dart';
import 'order_line_draft.dart';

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

/// Selector de producto con nota, ingredientes retirables y padre especial.
class ProductPickerDialog extends StatefulWidget {
  const ProductPickerDialog({
    super.key,
    required this.spanish,
    required this.products,
    required this.onSubmit,
    this.parentOptions = const [],
  });

  final bool spanish;
  final List<HallProduct> products;
  final List<OrderItem> parentOptions;
  final Future<String?> Function(ProductLineDraft draft) onSubmit;

  @override
  State<ProductPickerDialog> createState() => _ProductPickerDialogState();
}

class _ProductPickerDialogState extends State<ProductPickerDialog> {
  final _quantity = TextEditingController(text: '1');
  final _note = TextEditingController();
  int? _productId;
  int? _parentId;
  final Set<int> _removed = {};
  bool _submitting = false;
  String? _error;

  HallProduct? get _product {
    for (final product in widget.products) {
      if (product.id == _productId) return product;
    }
    return null;
  }

  List<OrderItem> get _parents => [
    for (final item in widget.parentOptions)
      if (!item.categorySpecial) item,
  ];

  @override
  void initState() {
    super.initState();
    _productId = widget.products.isEmpty ? null : widget.products.first.id;
  }

  @override
  void dispose() {
    _quantity.dispose();
    _note.dispose();
    super.dispose();
  }

  void _selectProduct(int? value) {
    setState(() {
      _productId = value;
      _removed.clear();
      _parentId = null;
      _error = null;
    });
  }

  Future<void> _submit() async {
    if (_submitting) return;
    final productId = _productId;
    final quantity = int.tryParse(_quantity.text.trim());
    final product = _product;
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
    final note = _note.text.trim();
    if (note.length > 1000) {
      setState(
        () => _error = widget.spanish
            ? 'La nota admite como máximo 1000 caracteres.'
            : 'The note accepts at most 1000 characters.',
      );
      return;
    }
    if (product != null && product.categorySpecial && _parentId == null) {
      setState(
        () => _error = widget.spanish
            ? 'Un producto especial debe colgar de una línea padre.'
            : 'A special product must hang from a parent line.',
      );
      return;
    }
    setState(() {
      _submitting = true;
      _error = null;
    });
    final error = await widget.onSubmit(
      ProductLineDraft(
        productId: productId,
        quantity: quantity,
        specifications: note.isEmpty ? null : note,
        removedIngredientIds: List.unmodifiable(_removed),
        parentItemId: _parentId,
      ),
    );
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
  Widget build(BuildContext context) {
    final product = _product;
    return AlertDialog(
      key: const ValueKey('orders-products-dialog'),
      title: Text(widget.spanish ? 'Añadir producto' : 'Add product'),
      content: SizedBox(
        width: 400,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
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
                  onChanged: _submitting ? (_) {} : _selectProduct,
                  child: Column(
                    children: [
                      for (final product in widget.products)
                        RadioListTile<int>(
                          key: ValueKey('orders-product-${product.id}'),
                          value: product.id,
                          enabled: !_submitting,
                          title: Text(product.name),
                          subtitle: Text(
                            '${product.value} · '
                            '${product.categoryName.isEmpty ? (widget.spanish ? 'Sin categoría' : 'No category') : product.categoryName}'
                            '${product.categorySpecial ? (widget.spanish ? ' · especial' : ' · special') : ''}',
                          ),
                          dense: true,
                        ),
                    ],
                  ),
                ),
              if (product != null) ...[
                const SizedBox(height: 8),
                if (product.categoryName.isNotEmpty)
                  Text(
                    '${widget.spanish ? 'Categoría' : 'Category'}: '
                    '${product.categoryName}',
                    key: const ValueKey('order-product-category'),
                    style: const TextStyle(color: _ordersInk),
                  ),
                if (product.description != null)
                  Text(
                    product.description!,
                    key: const ValueKey('order-product-description'),
                    style: const TextStyle(color: _ordersInk),
                  ),
              ],
              const SizedBox(height: 8),
              TextField(
                key: const ValueKey('orders-quantity'),
                controller: _quantity,
                keyboardType: TextInputType.number,
                decoration: InputDecoration(
                  labelText: widget.spanish ? 'Cantidad' : 'Quantity',
                ),
              ),
              const SizedBox(height: 8),
              TextField(
                key: const ValueKey('order-item-note-new'),
                controller: _note,
                maxLength: 1000,
                decoration: InputDecoration(
                  labelText: widget.spanish ? 'Nota de línea' : 'Line note',
                ),
              ),
              if (product != null && product.ingredients.isNotEmpty) ...[
                Text(
                  widget.spanish ? 'Quitar ingredientes' : 'Remove ingredients',
                  style: const TextStyle(
                    color: _ordersInk,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                for (final ingredient in product.ingredients)
                  CheckboxListTile(
                    key: ValueKey(
                      'order-ingredient-${product.id}-${ingredient.id}',
                    ),
                    value: _removed.contains(ingredient.id),
                    dense: true,
                    title: Text(ingredient.name),
                    onChanged: _submitting
                        ? null
                        : (checked) => setState(() {
                            if (checked ?? false) {
                              _removed.add(ingredient.id);
                            } else {
                              _removed.remove(ingredient.id);
                            }
                          }),
                  ),
              ],
              if (product != null && product.categorySpecial) ...[
                DropdownButtonFormField<int?>(
                  key: const ValueKey('order-parent-new'),
                  initialValue: _parentId,
                  decoration: InputDecoration(
                    labelText: widget.spanish
                        ? 'Línea padre (no especial)'
                        : 'Parent line (not special)',
                  ),
                  items: [
                    DropdownMenuItem<int?>(
                      value: null,
                      child: Text(widget.spanish ? 'Sin padre' : 'No parent'),
                    ),
                    for (final item in _parents)
                      DropdownMenuItem<int?>(
                        key: ValueKey('order-parent-option-${item.id}'),
                        value: item.id,
                        child: Text('${item.name} · ${item.quantity}'),
                      ),
                  ],
                  onChanged: _submitting
                      ? null
                      : (value) => setState(() => _parentId = value),
                ),
              ],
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

/// Cambio de cantidad y personalización de una línea (1..99, nunca menor que
/// lo entregado, nota de hasta 1000, ingredientes del producto y padre).
class EditQuantityDialog extends StatefulWidget {
  const EditQuantityDialog({
    super.key,
    required this.spanish,
    required this.itemId,
    required this.initialQuantity,
    required this.deliveredQuantity,
    required this.onSubmit,
    this.product,
    this.parentOptions = const [],
    this.initialSpecifications,
    this.initialRemovedIngredientIds = const [],
    this.initialParentItemId,
  });

  final bool spanish;
  final int itemId;
  final int initialQuantity;
  final int deliveredQuantity;
  final HallProduct? product;
  final List<OrderItem> parentOptions;
  final String? initialSpecifications;
  final List<int> initialRemovedIngredientIds;
  final int? initialParentItemId;
  final Future<String?> Function(
    int quantity,
    String? specifications,
    List<int> removedIngredientIds,
    int? parentItemId,
  )
  onSubmit;

  @override
  State<EditQuantityDialog> createState() => _EditQuantityDialogState();
}

class _EditQuantityDialogState extends State<EditQuantityDialog> {
  late final _quantity = TextEditingController(
    text: '${widget.initialQuantity}',
  );
  late final _note = TextEditingController(text: widget.initialSpecifications);
  late final Set<int> _removed = {...widget.initialRemovedIngredientIds};
  int? _parentId;
  bool _submitting = false;
  String? _error;

  List<OrderItem> get _parents => [
    for (final item in widget.parentOptions)
      if (!item.categorySpecial && item.id != widget.itemId) item,
  ];

  @override
  void initState() {
    super.initState();
    _parentId = widget.initialParentItemId;
  }

  @override
  void dispose() {
    _quantity.dispose();
    _note.dispose();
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
    final note = _note.text.trim();
    if (note.length > 1000) {
      setState(
        () => _error = widget.spanish
            ? 'La nota admite como máximo 1000 caracteres.'
            : 'The note accepts at most 1000 characters.',
      );
      return;
    }
    final product = widget.product;
    if (product != null && product.categorySpecial && _parentId == null) {
      setState(
        () => _error = widget.spanish
            ? 'Un producto especial debe colgar de una línea padre.'
            : 'A special product must hang from a parent line.',
      );
      return;
    }
    setState(() {
      _submitting = true;
      _error = null;
    });
    final error = await widget.onSubmit(
      quantity,
      note.isEmpty ? null : note,
      List.unmodifiable(_removed),
      _parentId,
    );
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
  Widget build(BuildContext context) {
    final product = widget.product;
    return AlertDialog(
      key: const ValueKey('orders-quantity-dialog'),
      title: Text(widget.spanish ? 'Editar línea' : 'Edit line'),
      content: SizedBox(
        width: 400,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '${widget.spanish ? 'Entregado' : 'Delivered'}: '
                '${widget.deliveredQuantity}',
                style: const TextStyle(color: _ordersInk),
              ),
              if (product != null) ...[
                if (product.categoryName.isNotEmpty)
                  Text(
                    '${widget.spanish ? 'Categoría' : 'Category'}: '
                    '${product.categoryName}',
                    key: const ValueKey('order-item-category'),
                    style: const TextStyle(color: _ordersInk),
                  ),
                if (product.description != null)
                  Text(
                    product.description!,
                    key: const ValueKey('order-item-description'),
                    style: const TextStyle(color: _ordersInk),
                  ),
              ],
              const SizedBox(height: 8),
              TextField(
                key: const ValueKey('orders-quantity-edit'),
                controller: _quantity,
                keyboardType: TextInputType.number,
                decoration: InputDecoration(
                  labelText: widget.spanish
                      ? 'Cantidad (1..99)'
                      : 'Quantity (1..99)',
                ),
              ),
              const SizedBox(height: 8),
              TextField(
                key: ValueKey('order-item-note-${widget.itemId}'),
                controller: _note,
                maxLength: 1000,
                decoration: InputDecoration(
                  labelText: widget.spanish ? 'Nota de línea' : 'Line note',
                ),
              ),
              if (product != null && product.ingredients.isNotEmpty) ...[
                Text(
                  widget.spanish ? 'Quitar ingredientes' : 'Remove ingredients',
                  style: const TextStyle(
                    color: _ordersInk,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                for (final ingredient in product.ingredients)
                  CheckboxListTile(
                    key: ValueKey(
                      'order-ingredient-${product.id}-${ingredient.id}',
                    ),
                    value: _removed.contains(ingredient.id),
                    dense: true,
                    title: Text(ingredient.name),
                    onChanged: _submitting
                        ? null
                        : (checked) => setState(() {
                            if (checked ?? false) {
                              _removed.add(ingredient.id);
                            } else {
                              _removed.remove(ingredient.id);
                            }
                          }),
                  ),
              ],
              if (product != null && product.categorySpecial) ...[
                DropdownButtonFormField<int?>(
                  key: ValueKey('order-parent-${widget.itemId}'),
                  initialValue: _parentId,
                  decoration: InputDecoration(
                    labelText: widget.spanish
                        ? 'Línea padre (no especial)'
                        : 'Parent line (not special)',
                  ),
                  items: [
                    DropdownMenuItem<int?>(
                      value: null,
                      child: Text(widget.spanish ? 'Sin padre' : 'No parent'),
                    ),
                    for (final item in _parents)
                      DropdownMenuItem<int?>(
                        key: ValueKey('order-parent-option-${item.id}'),
                        value: item.id,
                        child: Text('${item.name} · ${item.quantity}'),
                      ),
                  ],
                  onChanged: _submitting
                      ? null
                      : (value) => setState(() => _parentId = value),
                ),
              ],
              if (_error != null)
                Text(
                  _error!,
                  key: const ValueKey('orders-quantity-error'),
                  style: const TextStyle(color: _ordersError),
                ),
            ],
          ),
        ),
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
      case 'ITEM_NOT_DELIVERED':
        return spanish
            ? 'La línea no tiene unidades entregadas que deshacer.'
            : 'The line has no delivered units to undo.';
      case 'ITEM_HAS_CHILDREN':
        return spanish
            ? 'Quita primero las líneas hijas de este producto especial.'
            : 'Remove the child lines of this special product first.';
      case 'INGREDIENT_NOT_IN_PRODUCT':
        return spanish
            ? 'Solo puedes quitar ingredientes que trae el producto.'
            : 'You can only remove ingredients the product includes.';
      case 'INVALID_PARENT':
        return spanish
            ? 'El producto especial debe colgar de una línea no especial.'
            : 'The special product must hang from a non-special line.';
      case 'INVALID_DELIVERY':
        return spanish
            ? 'No se pueden entregar más unidades de las pedidas.'
            : 'You cannot deliver more units than ordered.';
      case 'TABLE_OCCUPIED':
        return spanish
            ? 'La mesa destino ya tiene un pedido abierto.'
            : 'The target table already has an open order.';
      case 'PAYMENT_EXCEEDS_TOTAL':
        return spanish
            ? 'El importe supera lo que queda por pagar.'
            : 'The amount exceeds the remaining balance.';
      case 'PAYMENT_METHOD_REQUIRED':
        return spanish
            ? 'El método de pago es obligatorio.'
            : 'The payment method is required.';
      case 'ACCOUNT_NOT_FOUND':
        return spanish
            ? 'La cuenta ya no existe en el pedido.'
            : 'The account no longer exists in the order.';
      case 'ACCOUNT_PAID':
        return spanish
            ? 'La cuenta ya está pagada.'
            : 'The account is already paid.';
      case 'ACCOUNTS_EXIST':
        return spanish
            ? 'El pedido tiene cuentas: gestiona las líneas desde ellas.'
            : 'The order has accounts: manage the lines from them.';
      case 'ACCOUNTS_REQUIRED':
        return spanish
            ? 'Cobra cada cuenta del pedido en lugar del pago directo.'
            : 'Charge each order account instead of a direct payment.';
      case 'ACCOUNTS_OPEN':
        return spanish
            ? 'Quedan cuentas abiertas por cobrar.'
            : 'There are open accounts left to charge.';
      case 'ACCOUNTS_INCOMPLETE':
        return spanish
            ? 'Las cuentas no cubren todo el pedido.'
            : 'The accounts do not cover the whole order.';
      case 'ORDER_HAS_PAYMENTS':
        return spanish
            ? 'El pedido ya tiene pagos; no se pueden crear cuentas.'
            : 'The order already has payments; accounts cannot be created.';
      case 'ORDER_CLOSED':
        return spanish
            ? 'El pedido ya está cobrado y cerrado.'
            : 'The order is already charged and closed.';
      case 'INVALID_SESSION':
        return spanish
            ? 'La sesión no es válida. Vuelve a iniciar sesión.'
            : 'The session is invalid. Sign in again.';
      case 'VALIDATION_ERROR':
        return spanish
            ? 'Los datos no son válidos para el servidor.'
            : 'The data is not valid for the server.';
      case 'INVALID_JSON':
        return spanish
            ? 'El servidor rechazó los datos enviados.'
            : 'The server rejected the submitted data.';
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
