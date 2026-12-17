import 'package:flutter/material.dart';

import '../../../services/operation_api/operation_api.dart';

const _composerInk = Color(0xFF222326);
const _composerMuted = Color(0xFF7A7D82);
const _composerError = Color(0xFFB64A4A);

/// Una línea del borrador local del editor por lote.
///
/// `parent` es una referencia a otra línea del mismo borrador, no un índice:
/// así deshacer o quitar líneas no deja índices obsoletos.
class _DraftLine {
  const _DraftLine({
    required this.product,
    required this.quantity,
    required this.specifications,
    required this.removedIngredientIds,
    required this.parent,
  });

  final HallProduct product;
  final int quantity;
  final String? specifications;
  final List<int> removedIngredientIds;
  final _DraftLine? parent;

  int get total => product.value * quantity;
}

/// Editor por lote con borrador local y deshacer antes de enviar.
class OrderComposerDialog extends StatefulWidget {
  const OrderComposerDialog({
    super.key,
    required this.spanish,
    required this.products,
    required this.initialDescription,
    required this.onSubmit,
  });

  final bool spanish;
  final List<HallProduct> products;
  final String? initialDescription;
  final Future<String?> Function(
    String? description,
    bool clearDescription,
    List<OrderItemBatchEntry> items,
  )
  onSubmit;

  @override
  State<OrderComposerDialog> createState() => _OrderComposerDialogState();
}

class _OrderComposerDialogState extends State<OrderComposerDialog> {
  late final _description = TextEditingController(
    text: widget.initialDescription,
  );
  final _quantity = TextEditingController(text: '1');
  final _note = TextEditingController();
  final List<_DraftLine> _lines = [];
  final List<List<_DraftLine>> _history = [];
  final Set<int> _removed = {};
  int? _productId;
  _DraftLine? _parent;
  bool _submitting = false;
  String? _error;

  HallProduct? get _selectedProduct {
    for (final product in widget.products) {
      if (product.id == _productId) return product;
    }
    return null;
  }

  List<_DraftLine> get _parentLines => [
    for (final line in _lines)
      if (!line.product.categorySpecial) line,
  ];

  @override
  void initState() {
    super.initState();
    _productId = widget.products.isEmpty ? null : widget.products.first.id;
  }

  @override
  void dispose() {
    _description.dispose();
    _quantity.dispose();
    _note.dispose();
    super.dispose();
  }

  void _selectProduct(int? value) {
    setState(() {
      _productId = value;
      _removed.clear();
      _parent = null;
      _error = null;
    });
  }

  void _snapshot() {
    _history.add(List.unmodifiable(_lines));
    if (_history.length > 50) _history.removeAt(0);
  }

  void _addLine() {
    if (_submitting) return;
    final product = _selectedProduct;
    final quantity = int.tryParse(_quantity.text.trim());
    if (product == null) {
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
    if (product.categorySpecial && _parent == null) {
      setState(
        () => _error = widget.spanish
            ? 'Añade antes una línea padre no especial.'
            : 'Add a non-special parent line first.',
      );
      return;
    }
    setState(() {
      _snapshot();
      _lines.add(
        _DraftLine(
          product: product,
          quantity: quantity,
          specifications: note.isEmpty ? null : note,
          removedIngredientIds: List.unmodifiable(_removed),
          parent: _parent,
        ),
      );
      _note.clear();
      _removed.clear();
      _parent = null;
      _quantity.text = '1';
      _error = null;
    });
  }

  void _removeLine(_DraftLine line) {
    if (_submitting) return;
    setState(() {
      _snapshot();
      _lines.remove(line);
      for (var index = 0; index < _lines.length; index++) {
        final current = _lines[index];
        if (current.parent == line || !_lines.contains(current.parent)) {
          _lines[index] = _DraftLine(
            product: current.product,
            quantity: current.quantity,
            specifications: current.specifications,
            removedIngredientIds: current.removedIngredientIds,
            parent: current.parent == line ? null : current.parent,
          );
        }
      }
      _error = null;
    });
  }

  void _undo() {
    if (_submitting || _history.isEmpty) return;
    setState(() {
      _lines
        ..clear()
        ..addAll(_history.removeLast());
      _error = null;
    });
  }

  Future<void> _submit() async {
    if (_submitting) return;
    if (_lines.isEmpty) {
      setState(
        () => _error = widget.spanish
            ? 'Añade al menos una línea al borrador.'
            : 'Add at least one line to the draft.',
      );
      return;
    }
    final description = _description.text.trim();
    if (description.length > 1000) {
      setState(
        () => _error = widget.spanish
            ? 'La nota general admite como máximo 1000 caracteres.'
            : 'The general note accepts at most 1000 characters.',
      );
      return;
    }
    final entries = <OrderItemBatchEntry>[];
    for (var index = 0; index < _lines.length; index++) {
      final line = _lines[index];
      final parent = line.parent;
      final parentIndex = parent == null ? null : _lines.indexOf(parent);
      if (parent != null && (parentIndex == null || parentIndex < 0)) {
        setState(
          () => _error = widget.spanish
              ? 'La línea padre ya no existe en el borrador.'
              : 'The parent line is no longer in the draft.',
        );
        return;
      }
      entries.add(
        OrderItemBatchEntry(
          productId: line.product.id,
          quantity: line.quantity,
          specifications: line.specifications,
          removedIngredientIds: line.removedIngredientIds,
          parentIndex: parentIndex,
        ),
      );
    }
    setState(() {
      _submitting = true;
      _error = null;
    });
    final clearDescription =
        description.isEmpty && widget.initialDescription != null;
    final error = await widget.onSubmit(
      description.isEmpty ? null : description,
      clearDescription,
      entries,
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
    final product = _selectedProduct;
    return AlertDialog(
      key: const ValueKey('order-composer'),
      title: Text(widget.spanish ? 'Pedido por lote' : 'Batch order'),
      content: SizedBox(
        width: 520,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextField(
                key: const ValueKey('order-composer-note'),
                controller: _description,
                maxLength: 1000,
                decoration: InputDecoration(
                  labelText: widget.spanish ? 'Nota general' : 'General note',
                ),
              ),
              if (widget.products.isEmpty)
                Text(
                  widget.spanish
                      ? 'No hay productos disponibles en este salón.'
                      : 'No products are available in this hall.',
                )
              else ...[
                DropdownButtonFormField<int>(
                  key: const ValueKey('order-composer-product'),
                  initialValue: _productId,
                  decoration: InputDecoration(
                    labelText: widget.spanish ? 'Producto' : 'Product',
                  ),
                  items: [
                    for (final product in widget.products)
                      DropdownMenuItem<int>(
                        value: product.id,
                        child: Text('${product.name} · ${product.value}'),
                      ),
                  ],
                  onChanged: _submitting ? null : _selectProduct,
                ),
                if (product != null) ...[
                  if (product.categoryName.isNotEmpty)
                    Text(
                      '${widget.spanish ? 'Categoría' : 'Category'}: '
                      '${product.categoryName}'
                      '${product.categorySpecial ? (widget.spanish ? ' · especial' : ' · special') : ''}',
                      style: const TextStyle(color: _composerMuted),
                    ),
                  if (product.description != null)
                    Text(
                      product.description!,
                      style: const TextStyle(color: _composerInk),
                    ),
                ],
                const SizedBox(height: 6),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        key: const ValueKey('order-composer-quantity'),
                        controller: _quantity,
                        keyboardType: TextInputType.number,
                        decoration: InputDecoration(
                          labelText: widget.spanish ? 'Cantidad' : 'Quantity',
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      flex: 2,
                      child: TextField(
                        key: const ValueKey('order-composer-line-note'),
                        controller: _note,
                        maxLength: 1000,
                        decoration: InputDecoration(
                          labelText: widget.spanish
                              ? 'Nota de línea'
                              : 'Line note',
                        ),
                      ),
                    ),
                  ],
                ),
                if (product != null && product.ingredients.isNotEmpty)
                  Wrap(
                    spacing: 8,
                    children: [
                      for (final ingredient in product.ingredients)
                        FilterChip(
                          key: ValueKey(
                            'order-composer-ingredient-${product.id}-${ingredient.id}',
                          ),
                          label: Text(ingredient.name),
                          selected: _removed.contains(ingredient.id),
                          onSelected: _submitting
                              ? null
                              : (selected) => setState(() {
                                  if (selected) {
                                    _removed.add(ingredient.id);
                                  } else {
                                    _removed.remove(ingredient.id);
                                  }
                                }),
                        ),
                    ],
                  ),
                if (product != null && product.categorySpecial)
                  DropdownButtonFormField<_DraftLine>(
                    key: const ValueKey('order-composer-parent'),
                    initialValue: _parent,
                    decoration: InputDecoration(
                      labelText: widget.spanish
                          ? 'Línea padre del borrador'
                          : 'Draft parent line',
                    ),
                    items: [
                      DropdownMenuItem<_DraftLine>(
                        value: null,
                        child: Text(widget.spanish ? 'Sin padre' : 'No parent'),
                      ),
                      for (final line in _parentLines)
                        DropdownMenuItem<_DraftLine>(
                          value: line,
                          child: Text(
                            '${line.product.name} · ${line.quantity}',
                          ),
                        ),
                    ],
                    onChanged: _submitting
                        ? null
                        : (value) => setState(() => _parent = value),
                  ),
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  key: const ValueKey('order-composer-add-line'),
                  onPressed: _submitting ? null : _addLine,
                  icon: const Icon(Icons.add, size: 18),
                  label: Text(
                    widget.spanish ? 'Añadir al borrador' : 'Add to draft',
                  ),
                ),
              ],
              const Divider(height: 20),
              Text(
                widget.spanish ? 'Borrador' : 'Draft',
                style: const TextStyle(
                  color: _composerInk,
                  fontWeight: FontWeight.w700,
                ),
              ),
              if (_lines.isEmpty)
                Text(
                  widget.spanish
                      ? 'Todavía no hay líneas.'
                      : 'There are no lines yet.',
                  key: const ValueKey('order-composer-empty'),
                  style: const TextStyle(color: _composerMuted),
                )
              else
                for (var index = 0; index < _lines.length; index++)
                  _draftRow(index, _lines[index]),
              if (_error != null)
                Text(
                  _error!,
                  key: const ValueKey('order-composer-error'),
                  style: const TextStyle(color: _composerError),
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          key: const ValueKey('order-composer-undo'),
          onPressed: _submitting || _history.isEmpty ? null : _undo,
          child: Text(widget.spanish ? 'Deshacer' : 'Undo'),
        ),
        TextButton(
          key: const ValueKey('order-composer-cancel'),
          onPressed: _submitting ? null : () => Navigator.of(context).pop(),
          child: Text(widget.spanish ? 'Cancelar' : 'Cancel'),
        ),
        FilledButton(
          key: const ValueKey('order-composer-submit'),
          onPressed: _submitting ? null : _submit,
          child: Text(widget.spanish ? 'Enviar' : 'Submit'),
        ),
      ],
    );
  }

  Widget _draftRow(int index, _DraftLine line) {
    final parent = line.parent;
    return Padding(
      key: ValueKey('order-composer-line-$index'),
      padding: EdgeInsets.only(left: parent == null ? 0 : 20, bottom: 4),
      child: Row(
        children: [
          Expanded(
            child: Text(
              '${parent == null ? '' : '↳ '}'
              '${line.product.name} · ${line.quantity} × '
              '${line.product.value} · ${line.total}'
              '${line.specifications == null ? '' : ' · ${line.specifications}'}',
              style: const TextStyle(color: _composerInk),
            ),
          ),
          IconButton(
            key: ValueKey('order-composer-remove-$index'),
            tooltip: widget.spanish ? 'Quitar del borrador' : 'Remove draft',
            icon: const Icon(Icons.close, size: 18),
            onPressed: _submitting ? null : () => _removeLine(line),
          ),
        ],
      ),
    );
  }
}
