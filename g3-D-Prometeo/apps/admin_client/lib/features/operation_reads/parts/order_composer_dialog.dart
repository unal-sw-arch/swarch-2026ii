import 'package:flutter/material.dart';

import '../../../services/operation_api/operation_api.dart';
import '../../../utils/money.dart';
import 'orders_messages.dart';

const _ink = Color(0xFF222326);
const _muted = Color(0xFF7A7D82);
const _danger = Color(0xFFB64A4A);

/// Borrador mutable de una línea del editor por lote.
class _ComposerLine {
  _ComposerLine({
    required this.id,
    required this.product,
    required this.quantity,
    this.specifications,
    Set<int>? removedIngredientIds,
    this.parentDraftId,
  }) : removedIngredientIds = removedIngredientIds ?? {};

  final int id;
  final HallProduct product;
  final int quantity;
  final String? specifications;
  final Set<int> removedIngredientIds;
  final int? parentDraftId;

  int get total => product.value * quantity;

  _ComposerLine copy() => _ComposerLine(
    id: id,
    product: product,
    quantity: quantity,
    specifications: specifications,
    removedIngredientIds: {...removedIngredientIds},
    parentDraftId: parentDraftId,
  );
}

/// Editor por lote con borrador local y botón Deshacer.
///
/// Envía una única alta atómica a `items/batch`; la nota general del pedido se
/// actualiza junto al lote cuando se informa.
class OrderComposerDialog extends StatefulWidget {
  const OrderComposerDialog({
    super.key,
    required this.spanish,
    required this.products,
    required this.onSubmit,
    this.initialDescription,
  });

  final bool spanish;
  final List<HallProduct> products;
  final String? initialDescription;
  final Future<void> Function(
    String? description,
    List<OrderItemBatchEntry> items,
  )
  onSubmit;

  @override
  State<OrderComposerDialog> createState() => _OrderComposerDialogState();
}

class _OrderComposerDialogState extends State<OrderComposerDialog> {
  late final TextEditingController _description = TextEditingController(
    text: widget.initialDescription,
  );
  final _quantity = TextEditingController(text: '1');
  final _lineNote = TextEditingController();
  final Set<int> _removed = {};
  final List<_ComposerLine> _draft = [];
  final List<List<_ComposerLine>> _undo = [];
  int? _productId;
  int? _parentDraftId;
  int _nextId = 1;
  bool _busy = false;
  String? _error;

  bool get _es => widget.spanish;

  HallProduct? get _product {
    for (final product in widget.products) {
      if (product.id == _productId) return product;
    }
    return null;
  }

  List<_ComposerLine> get _parentDraft => [
    for (final line in _draft)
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
    _lineNote.dispose();
    super.dispose();
  }

  void _remember() {
    _undo.add([for (final line in _draft) line.copy()]);
  }

  void _undoLast() {
    if (_undo.isEmpty) return;
    setState(() {
      _draft
        ..clear()
        ..addAll(_undo.removeLast());
      if (!_parentDraft.any((line) => line.id == _parentDraftId)) {
        _parentDraftId = null;
      }
    });
  }

  void _selectProduct(int? value) {
    setState(() {
      _productId = value;
      _removed.clear();
      _parentDraftId = null;
      _error = null;
    });
  }

  void _addLine() {
    final product = _product;
    final quantity = int.tryParse(_quantity.text.trim());
    if (product == null) {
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
    final note = _lineNote.text.trim();
    if (note.length > 1000) {
      setState(() {
        _error = _es
            ? 'La nota admite como máximo 1000 caracteres.'
            : 'The note accepts at most 1000 characters.';
      });
      return;
    }
    if (product.categorySpecial && _parentDraftId == null) {
      setState(() {
        _error = _es
            ? 'Un producto especial debe colgar de una línea del lote.'
            : 'A special product must hang from a batch line.';
      });
      return;
    }
    _remember();
    setState(() {
      _draft.add(
        _ComposerLine(
          id: _nextId++,
          product: product,
          quantity: quantity,
          specifications: note.isEmpty ? null : note,
          removedIngredientIds: {..._removed},
          parentDraftId: _parentDraftId,
        ),
      );
      _removed.clear();
      _parentDraftId = null;
      _lineNote.clear();
      _quantity.text = '1';
      _error = null;
    });
  }

  void _removeLine(int id) {
    _remember();
    setState(() {
      _draft.removeWhere((line) => line.id == id || line.parentDraftId == id);
      if (!_parentDraft.any((line) => line.id == _parentDraftId)) {
        _parentDraftId = null;
      }
    });
  }

  List<_ComposerLine> _orderedDraft() {
    final ids = {for (final line in _draft) line.id};
    final roots = [
      for (final line in _draft)
        if (line.parentDraftId == null || !ids.contains(line.parentDraftId))
          line,
    ];
    final ordered = <_ComposerLine>[];
    final added = <int>{};
    for (final root in roots) {
      if (added.contains(root.id)) continue;
      ordered.add(root);
      added.add(root.id);
      for (final child in _draft) {
        if (child.parentDraftId == root.id) {
          ordered.add(child);
          added.add(child.id);
        }
      }
    }
    ordered.addAll(_draft.where((line) => !added.contains(line.id)));
    return ordered;
  }

  Future<void> _submit() async {
    if (_draft.isEmpty) {
      setState(() {
        _error = _es
            ? 'Añade al menos una línea al borrador.'
            : 'Add at least one line to the draft.';
      });
      return;
    }
    final ordered = _orderedDraft();
    final indexById = {
      for (var index = 0; index < ordered.length; index++)
        ordered[index].id: index,
    };
    final items = <OrderItemBatchEntry>[
      for (final line in ordered)
        OrderItemBatchEntry(
          productId: line.product.id,
          quantity: line.quantity,
          specifications: line.specifications,
          removedIngredientIds: List.unmodifiable(line.removedIngredientIds),
          parentIndex: line.parentDraftId == null
              ? null
              : indexById[line.parentDraftId],
        ),
    ];
    final description = _description.text.trim();
    if (description.length > 1000) {
      setState(() {
        _error = _es
            ? 'La nota general admite como máximo 1000 caracteres.'
            : 'The general note accepts at most 1000 characters.';
      });
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.onSubmit(description, items);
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

  Widget _draftRow(_ComposerLine line, int index) => Container(
    key: ValueKey('order-composer-line-$index'),
    margin: const EdgeInsets.only(left: 0, bottom: 6),
    padding: EdgeInsets.only(left: line.parentDraftId == null ? 0 : 18),
    child: Row(
      children: [
        Expanded(
          child: Text(
            '${line.parentDraftId == null ? '' : '↳ '}'
            '${line.quantity} × ${line.product.name} · '
            '${formatPesos(line.total)}'
            '${line.specifications == null ? '' : ' · ${line.specifications}'}',
            style: const TextStyle(color: _ink),
          ),
        ),
        IconButton(
          key: ValueKey('order-composer-remove-$index'),
          tooltip: _es ? 'Quitar' : 'Remove',
          visualDensity: VisualDensity.compact,
          icon: const Icon(Icons.delete_outline, size: 18),
          onPressed: _busy ? null : () => _removeLine(line.id),
        ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final product = _product;
    return AlertDialog(
      key: const ValueKey('order-composer'),
      title: Text(_es ? 'Editor por lote' : 'Batch editor'),
      content: SizedBox(
        width: 520,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                key: const ValueKey('order-composer-note'),
                controller: _description,
                enabled: !_busy,
                maxLength: 1000,
                decoration: InputDecoration(
                  labelText: _es
                      ? 'Nota general del pedido'
                      : 'General order note',
                ),
              ),
              const SizedBox(height: 8),
              DropdownButtonFormField<int>(
                key: const ValueKey('order-composer-product'),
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
                onChanged: _busy ? null : _selectProduct,
              ),
              if (product != null) ...[
                if (product.categoryName.isNotEmpty)
                  Text(
                    '${_es ? 'Categoría' : 'Category'}: '
                    '${product.categoryName}',
                    key: const ValueKey('order-composer-category'),
                    style: const TextStyle(color: _muted),
                  ),
                if (product.description != null)
                  Text(
                    product.description!,
                    key: const ValueKey('order-composer-description'),
                    style: const TextStyle(color: _muted),
                  ),
              ],
              const SizedBox(height: 8),
              Row(
                children: [
                  SizedBox(
                    width: 110,
                    child: TextField(
                      key: const ValueKey('order-composer-quantity'),
                      controller: _quantity,
                      enabled: !_busy,
                      keyboardType: TextInputType.number,
                      decoration: InputDecoration(
                        labelText: _es ? 'Cantidad' : 'Quantity',
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextField(
                      key: const ValueKey('order-composer-line-note'),
                      controller: _lineNote,
                      enabled: !_busy,
                      maxLength: 1000,
                      decoration: InputDecoration(
                        labelText: _es ? 'Nota de línea' : 'Line note',
                      ),
                    ),
                  ),
                ],
              ),
              if (product != null && product.ingredients.isNotEmpty) ...[
                Text(
                  _es ? 'Quitar ingredientes' : 'Remove ingredients',
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
                for (final ingredient in product.ingredients)
                  CheckboxListTile(
                    key: ValueKey(
                      'order-composer-ingredient-${product.id}-'
                      '${ingredient.id}',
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
              if (product != null && product.categorySpecial)
                DropdownButtonFormField<int?>(
                  key: const ValueKey('order-composer-parent'),
                  initialValue: _parentDraftId,
                  decoration: InputDecoration(
                    labelText: _es
                        ? 'Línea padre del lote'
                        : 'Batch parent line',
                  ),
                  items: [
                    DropdownMenuItem<int?>(
                      value: null,
                      child: Text(_es ? 'Sin padre' : 'No parent'),
                    ),
                    for (final line in _parentDraft)
                      DropdownMenuItem<int?>(
                        key: ValueKey('order-composer-parent-${line.id}'),
                        value: line.id,
                        child: Text('${line.product.name} · ${line.quantity}'),
                      ),
                  ],
                  onChanged: _busy
                      ? null
                      : (value) => setState(() => _parentDraftId = value),
                ),
              const SizedBox(height: 8),
              Align(
                alignment: Alignment.centerLeft,
                child: OutlinedButton.icon(
                  key: const ValueKey('order-composer-add-line'),
                  onPressed: _busy ? null : _addLine,
                  icon: const Icon(Icons.add, size: 18),
                  label: Text(_es ? 'Añadir al borrador' : 'Add to draft'),
                ),
              ),
              const Divider(height: 24),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      _es ? 'Borrador' : 'Draft',
                      style: const TextStyle(
                        color: _ink,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  TextButton.icon(
                    key: const ValueKey('order-composer-undo'),
                    onPressed: _busy || _undo.isEmpty ? null : _undoLast,
                    icon: const Icon(Icons.undo, size: 18),
                    label: Text(_es ? 'Deshacer' : 'Undo'),
                  ),
                ],
              ),
              if (_draft.isEmpty)
                Text(
                  _es ? 'Sin líneas en el borrador.' : 'No draft lines.',
                  key: const ValueKey('order-composer-empty'),
                  style: const TextStyle(color: _muted),
                )
              else
                for (var index = 0; index < _orderedDraft().length; index++)
                  _draftRow(_orderedDraft()[index], index),
              if (_error != null)
                Text(
                  _error!,
                  key: const ValueKey('order-composer-error'),
                  style: const TextStyle(color: _danger),
                ),
              const SizedBox(height: 4),
              Text(
                '${_es ? 'Total del borrador' : 'Draft total'}: '
                '${formatPesos(_draft.fold(0, (sum, line) => sum + line.total))}',
                key: const ValueKey('order-composer-total'),
                style: const TextStyle(
                  color: _ink,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          key: const ValueKey('order-composer-cancel'),
          onPressed: _busy ? null : () => Navigator.of(context).pop(false),
          child: Text(_es ? 'Cancelar' : 'Cancel'),
        ),
        FilledButton(
          key: const ValueKey('order-composer-submit'),
          onPressed: _busy ? null : _submit,
          child: Text(_es ? 'Enviar lote' : 'Send batch'),
        ),
      ],
    );
  }
}
