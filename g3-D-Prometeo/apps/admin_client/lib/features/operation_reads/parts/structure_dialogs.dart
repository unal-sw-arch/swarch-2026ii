import 'package:flutter/material.dart';

const _dialogInk = Color(0xFF222326);
const _dialogMuted = Color(0xFF7A7D82);
const _dialogLine = Color(0xFFE3E4E4);
const _dialogError = Color(0xFFB64A4A);
const _dialogErrorSurface = Color(0xFFFBE8E8);

/// Valores de alta de una mesa o pared antes de enviarlos al servidor.
class StructureCreateValues {
  const StructureCreateValues({
    this.identifier = '',
    required this.x,
    required this.y,
    required this.width,
    required this.height,
    required this.rotation,
  });

  final String identifier;
  final double x;
  final double y;
  final double width;
  final double height;
  final double rotation;
}

class _InvalidInput implements Exception {
  const _InvalidInput(this.message);

  final String message;
}

/// Diálogo de alta de mesa o pared con validación local y reintento.
///
/// `onSubmit` devuelve `null` cuando el alta se completó; cualquier otro texto
/// se muestra como error y mantiene el diálogo abierto.
class StructureEntityDialog extends StatefulWidget {
  const StructureEntityDialog({
    super.key,
    required this.prefix,
    required this.title,
    required this.spanish,
    required this.withIdentifier,
    required this.initial,
    required this.onSubmit,
    this.showGeometry = true,
  });

  final String prefix;
  final String title;
  final bool spanish;
  final bool withIdentifier;
  final StructureCreateValues initial;
  final Future<String?> Function(StructureCreateValues values) onSubmit;

  /// Cuando es `false` solo se pide el identificador: la posición y el tamaño
  /// llegan ya calculados (alta centrada) y se ajustan después arrastrando.
  final bool showGeometry;

  @override
  State<StructureEntityDialog> createState() => _StructureEntityDialogState();
}

class _StructureEntityDialogState extends State<StructureEntityDialog> {
  late final _identifier = TextEditingController(
    text: widget.initial.identifier,
  );
  late final _x = _controller(widget.initial.x);
  late final _y = _controller(widget.initial.y);
  late final _width = _controller(widget.initial.width);
  late final _height = _controller(widget.initial.height);
  late final _rotation = _controller(widget.initial.rotation);
  bool _submitting = false;
  String? _error;

  static TextEditingController _controller(double value) =>
      TextEditingController(text: _format(value));

  static String _format(double value) =>
      value == value.roundToDouble() ? value.toStringAsFixed(0) : '$value';

  @override
  void dispose() {
    _identifier.dispose();
    _x.dispose();
    _y.dispose();
    _width.dispose();
    _height.dispose();
    _rotation.dispose();
    super.dispose();
  }

  double _number(TextEditingController controller, String label) {
    final value = double.tryParse(controller.text.trim());
    if (value == null || !value.isFinite) {
      throw _InvalidInput('Introduce un número válido en $label.');
    }
    return value;
  }

  StructureCreateValues _validate() {
    final identifier = _identifier.text.trim();
    if (widget.withIdentifier &&
        (identifier.isEmpty || identifier.contains('\u0000'))) {
      throw _InvalidInput(
        widget.spanish
            ? 'Escribe un identificador para la mesa.'
            : 'Enter a table identifier.',
      );
    }
    if (!widget.showGeometry) {
      return StructureCreateValues(
        identifier: identifier,
        x: widget.initial.x,
        y: widget.initial.y,
        width: widget.initial.width,
        height: widget.initial.height,
        rotation: widget.initial.rotation,
      );
    }
    final x = _number(_x, 'x');
    final y = _number(_y, 'y');
    final width = _number(_width, widget.spanish ? 'ancho' : 'width');
    final height = _number(_height, widget.spanish ? 'alto' : 'height');
    final rotation = _number(
      _rotation,
      widget.spanish ? 'rotación' : 'rotation',
    );
    if (width <= 0) {
      throw _InvalidInput(
        widget.spanish
            ? 'El ancho debe ser mayor que 0.'
            : 'The width must be greater than 0.',
      );
    }
    if (height <= 0) {
      throw _InvalidInput(
        widget.spanish
            ? 'El alto debe ser mayor que 0.'
            : 'The height must be greater than 0.',
      );
    }
    if (rotation < 0 || rotation >= 360) {
      throw _InvalidInput(
        widget.spanish
            ? 'La rotación debe estar entre 0 y 360 grados.'
            : 'The rotation must be between 0 and 360 degrees.',
      );
    }
    return StructureCreateValues(
      identifier: identifier,
      x: x,
      y: y,
      width: width,
      height: height,
      rotation: rotation,
    );
  }

  Future<void> _submit() async {
    if (_submitting) return;
    final StructureCreateValues values;
    try {
      values = _validate();
    } on _InvalidInput catch (error) {
      setState(() => _error = error.message);
      return;
    }
    setState(() {
      _submitting = true;
      _error = null;
    });
    final error = await widget.onSubmit(values);
    if (!mounted) return;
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
    return AlertDialog(
      key: ValueKey('${widget.prefix}-dialog'),
      title: Text(widget.title),
      content: SizedBox(
        width: 360,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (widget.withIdentifier)
                _field(
                  '${widget.prefix}-identifier',
                  widget.spanish ? 'Identificador' : 'Identifier',
                  _identifier,
                ),
              if (widget.showGeometry) ...[
                _field('${widget.prefix}-x', 'x', _x),
                _field('${widget.prefix}-y', 'y', _y),
                _field(
                  '${widget.prefix}-width',
                  widget.spanish ? 'Ancho' : 'Width',
                  _width,
                ),
                _field(
                  '${widget.prefix}-height',
                  widget.spanish ? 'Alto' : 'Height',
                  _height,
                ),
                _field(
                  '${widget.prefix}-rotation',
                  widget.spanish ? 'Rotación (°)' : 'Rotation (°)',
                  _rotation,
                ),
              ],
              if (_error != null) ...[
                const SizedBox(height: 12),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: _dialogErrorSurface,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text(
                    _error!,
                    key: ValueKey('${widget.prefix}-error'),
                    style: const TextStyle(color: _dialogError),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          key: ValueKey('${widget.prefix}-cancel'),
          onPressed: _submitting ? null : () => Navigator.of(context).pop(),
          child: Text(widget.spanish ? 'Cancelar' : 'Cancel'),
        ),
        FilledButton(
          key: ValueKey('${widget.prefix}-submit'),
          onPressed: _submitting ? null : _submit,
          child: Text(widget.spanish ? 'Crear' : 'Create'),
        ),
      ],
    );
  }

  Widget _field(String key, String label, TextEditingController controller) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: TextField(
        key: ValueKey(key),
        controller: controller,
        keyboardType: TextInputType.text,
        decoration: InputDecoration(
          labelText: label,
          isDense: true,
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 12,
            vertical: 10,
          ),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(8),
            borderSide: const BorderSide(color: _dialogLine),
          ),
          labelStyle: const TextStyle(color: _dialogMuted),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(8),
            borderSide: const BorderSide(color: _dialogInk),
          ),
        ),
      ),
    );
  }
}

/// Diálogo de alta de grupo con identificador visible no vacío.
class GroupCreateDialog extends StatefulWidget {
  const GroupCreateDialog({
    super.key,
    required this.spanish,
    required this.onSubmit,
  });

  final bool spanish;
  final Future<String?> Function(String visibleIdentifier) onSubmit;

  @override
  State<GroupCreateDialog> createState() => _GroupCreateDialogState();
}

class _GroupCreateDialogState extends State<GroupCreateDialog> {
  final _identifier = TextEditingController();
  bool _submitting = false;
  String? _error;

  @override
  void dispose() {
    _identifier.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_submitting) return;
    final identifier = _identifier.text.trim();
    if (identifier.isEmpty || identifier.contains('\u0000')) {
      setState(() {
        _error = widget.spanish
            ? 'Escribe un identificador para el grupo.'
            : 'Enter a group identifier.';
      });
      return;
    }
    setState(() {
      _submitting = true;
      _error = null;
    });
    final error = await widget.onSubmit(identifier);
    if (!mounted) return;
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
    return AlertDialog(
      key: const ValueKey('structure-group-dialog'),
      title: Text(widget.spanish ? 'Nuevo grupo' : 'New group'),
      content: SizedBox(
        width: 360,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              key: const ValueKey('structure-group-identifier'),
              controller: _identifier,
              autofocus: true,
              decoration: InputDecoration(
                labelText: widget.spanish
                    ? 'Identificador visible'
                    : 'Visible identifier',
                isDense: true,
                border: const OutlineInputBorder(),
              ),
            ),
            if (_error != null) ...[
              const SizedBox(height: 12),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: _dialogErrorSurface,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  _error!,
                  key: const ValueKey('structure-group-error'),
                  style: const TextStyle(color: _dialogError),
                ),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          key: const ValueKey('structure-group-cancel'),
          onPressed: _submitting ? null : () => Navigator.of(context).pop(),
          child: Text(widget.spanish ? 'Cancelar' : 'Cancel'),
        ),
        FilledButton(
          key: const ValueKey('structure-group-submit'),
          onPressed: _submitting ? null : _submit,
          child: Text(widget.spanish ? 'Crear' : 'Create'),
        ),
      ],
    );
  }
}
