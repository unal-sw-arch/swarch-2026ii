import 'package:flutter/material.dart';

import '../../../services/operation_api/operation_api.dart';
import '../../../utils/money.dart';
import 'order_line_draft.dart';
import 'orders_messages.dart';

/// Añade una línea con nota, ingredientes retirables y padre si es especial.
class AddOrderItemDialog extends StatefulWidget {
  const AddOrderItemDialog({
    super.key,
    required this.spanish,
    required this.products,
    required this.onSubmit,
    this.parentOptions = const [],
  });

  final bool spanish;
  final List<HallProduct> products;
  final List<OrderItem> parentOptions;
  final Future<void> Function(ProductLineDraft draft) onSubmit;

  @override
  State<AddOrderItemDialog> createState() => _AddOrderItemDialogState();
}

class _AddOrderItemDialogState extends State<AddOrderItemDialog> {
  final _quantity = TextEditingController(text: '1');
  final _note = TextEditingController();
  final Set<int> _removed = {};
  int? _productId;
  int? _parentId;
  bool _busy = false;
  String? _error;

  bool get _es => widget.spanish;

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
    final productId = _productId;
    final product = _product;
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
    final note = _note.text.trim();
    if (note.length > 1000) {
      setState(() {
        _error = _es
            ? 'La nota admite como máximo 1000 caracteres.'
            : 'The note accepts at most 1000 characters.';
      });
      return;
    }
    if (product != null && product.categorySpecial && _parentId == null) {
      setState(() {
        _error = _es
            ? 'Un producto especial debe colgar de una línea padre.'
            : 'A special product must hang from a parent line.';
      });
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.onSubmit(
        ProductLineDraft(
          productId: productId,
          quantity: quantity,
          specifications: note.isEmpty ? null : note,
          removedIngredientIds: List.unmodifiable(_removed),
          parentItemId: _parentId,
        ),
      );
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
    final product = _product;
    return AlertDialog(
      key: const ValueKey('orders-product-dialog'),
      title: Text(_es ? 'Añadir producto' : 'Add product'),
      content: widget.products.isEmpty
          ? Text(
              _es
                  ? 'No hay productos disponibles en este salón.'
                  : 'No products are available in this hall.',
            )
          : SizedBox(
              width: 420,
              child: SingleChildScrollView(
                child: Column(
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
                              '${product.name} · '
                              '${formatPesos(product.value)}',
                            ),
                          ),
                      ],
                      onChanged: _busy ? null : _selectProduct,
                    ),
                    if (product != null) ...[
                      const SizedBox(height: 8),
                      if (product.categoryName.isNotEmpty)
                        Text(
                          '${_es ? 'Categoría' : 'Category'}: '
                          '${product.categoryName}',
                          key: const ValueKey('order-product-category'),
                          style: const TextStyle(color: Color(0xFF7A7D82)),
                        ),
                      if (product.description != null)
                        Text(
                          product.description!,
                          key: const ValueKey('order-product-description'),
                          style: const TextStyle(color: Color(0xFF7A7D82)),
                        ),
                    ],
                    const SizedBox(height: 12),
                    TextField(
                      key: const ValueKey('orders-quantity-field'),
                      controller: _quantity,
                      enabled: !_busy,
                      keyboardType: TextInputType.number,
                      decoration: InputDecoration(
                        labelText: _es
                            ? 'Cantidad (1..99)'
                            : 'Quantity (1..99)',
                      ),
                    ),
                    const SizedBox(height: 8),
                    TextField(
                      key: const ValueKey('order-item-note-new'),
                      controller: _note,
                      enabled: !_busy,
                      maxLength: 1000,
                      decoration: InputDecoration(
                        labelText: _es ? 'Nota de línea' : 'Line note',
                      ),
                    ),
                    if (product != null && product.ingredients.isNotEmpty) ...[
                      Text(
                        _es ? 'Quitar ingredientes' : 'Remove ingredients',
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                      for (final ingredient in product.ingredients)
                        CheckboxListTile(
                          key: ValueKey(
                            'order-ingredient-${product.id}-${ingredient.id}',
                          ),
                          value: _removed.contains(ingredient.id),
                          dense: true,
                          title: Text(ingredient.name),
                          onChanged: _busy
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
                          labelText: _es
                              ? 'Línea padre (no especial)'
                              : 'Parent line (not special)',
                        ),
                        items: [
                          DropdownMenuItem<int?>(
                            value: null,
                            child: Text(_es ? 'Sin padre' : 'No parent'),
                          ),
                          for (final item in _parents)
                            DropdownMenuItem<int?>(
                              key: ValueKey('order-parent-option-${item.id}'),
                              value: item.id,
                              child: Text('${item.name} · ${item.quantity}'),
                            ),
                        ],
                        onChanged: _busy
                            ? null
                            : (value) => setState(() => _parentId = value),
                      ),
                    ],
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
              ),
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

/// Cambia cantidad y personalización de una línea.
///
/// La cantidad nunca baja de lo entregado; la nota admite 1000 caracteres; los
/// ingredientes solo salen del producto y el padre solo aplica a especiales.
class EditOrderItemDialog extends StatefulWidget {
  const EditOrderItemDialog({
    super.key,
    required this.spanish,
    required this.item,
    required this.onSubmit,
    this.product,
    this.parentOptions = const [],
  });

  final bool spanish;
  final OrderItem item;
  final HallProduct? product;
  final List<OrderItem> parentOptions;
  final Future<void> Function(
    int quantity,
    String? specifications,
    List<int> removedIngredientIds,
    int? parentItemId,
  )
  onSubmit;

  @override
  State<EditOrderItemDialog> createState() => _EditOrderItemDialogState();
}

class _EditOrderItemDialogState extends State<EditOrderItemDialog> {
  late final TextEditingController _quantity = TextEditingController(
    text: '${widget.item.quantity}',
  );
  late final TextEditingController _note = TextEditingController(
    text: widget.item.specifications,
  );
  late final Set<int> _removed = {...widget.item.removedIngredientIds};
  int? _parentId;
  bool _busy = false;
  String? _error;

  bool get _es => widget.spanish;

  List<OrderItem> get _parents => [
    for (final item in widget.parentOptions)
      if (!item.categorySpecial && item.id != widget.item.id) item,
  ];

  @override
  void initState() {
    super.initState();
    final parentId = widget.item.parentOrderItemId;
    _parentId =
        parentId != null &&
            widget.parentOptions.any(
              (item) => item.id == parentId && !item.categorySpecial,
            )
        ? parentId
        : null;
  }

  @override
  void dispose() {
    _quantity.dispose();
    _note.dispose();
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
    final note = _note.text.trim();
    if (note.length > 1000) {
      setState(() {
        _error = _es
            ? 'La nota admite como máximo 1000 caracteres.'
            : 'The note accepts at most 1000 characters.';
      });
      return;
    }
    if (widget.item.categorySpecial && _parentId == null) {
      setState(() {
        _error = _es
            ? 'Un producto especial debe colgar de una línea padre.'
            : 'A special product must hang from a parent line.';
      });
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.onSubmit(
        quantity,
        note.isEmpty ? null : note,
        List.unmodifiable(_removed),
        _parentId,
      );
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
    final product = widget.product;
    return AlertDialog(
      key: const ValueKey('orders-edit-item-dialog'),
      title: Text(
        _es ? 'Editar ${widget.item.name}' : 'Edit ${widget.item.name}',
      ),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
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
              if (product != null) ...[
                if (product.categoryName.isNotEmpty)
                  Text(
                    '${_es ? 'Categoría' : 'Category'}: '
                    '${product.categoryName}',
                    key: const ValueKey('order-item-category'),
                    style: const TextStyle(color: Color(0xFF7A7D82)),
                  ),
                if (product.description != null)
                  Text(
                    product.description!,
                    key: const ValueKey('order-item-description'),
                    style: const TextStyle(color: Color(0xFF7A7D82)),
                  ),
              ],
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
              const SizedBox(height: 8),
              TextField(
                key: ValueKey('order-item-note-${widget.item.id}'),
                controller: _note,
                enabled: !_busy,
                maxLength: 1000,
                decoration: InputDecoration(
                  labelText: _es ? 'Nota de línea' : 'Line note',
                ),
              ),
              if (product != null && product.ingredients.isNotEmpty) ...[
                Text(
                  _es ? 'Quitar ingredientes' : 'Remove ingredients',
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
                for (final ingredient in product.ingredients)
                  CheckboxListTile(
                    key: ValueKey(
                      'order-ingredient-${product.id}-${ingredient.id}',
                    ),
                    value: _removed.contains(ingredient.id),
                    dense: true,
                    title: Text(ingredient.name),
                    onChanged: _busy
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
              if (widget.item.categorySpecial) ...[
                DropdownButtonFormField<int?>(
                  key: ValueKey('order-parent-${widget.item.id}'),
                  initialValue: _parentId,
                  decoration: InputDecoration(
                    labelText: _es
                        ? 'Línea padre (no especial)'
                        : 'Parent line (not special)',
                  ),
                  items: [
                    DropdownMenuItem<int?>(
                      value: null,
                      child: Text(_es ? 'Sin padre' : 'No parent'),
                    ),
                    for (final item in _parents)
                      DropdownMenuItem<int?>(
                        key: ValueKey('order-parent-option-${item.id}'),
                        value: item.id,
                        child: Text('${item.name} · ${item.quantity}'),
                      ),
                  ],
                  onChanged: _busy
                      ? null
                      : (value) => setState(() => _parentId = value),
                ),
              ],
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
        ),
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
