import 'package:flutter/material.dart';

const _dialogInk = Color(0xFF222326);
const _dialogMuted = Color(0xFF7A7D82);
const _dialogLine = Color(0xFFE3E4E4);
const _dialogError = Color(0xFFB64A4A);
const _dialogErrorSurface = Color(0xFFFBE8E8);

/// Valores geométricos actuales de una mesa o pared.
class GeometryValues {
  const GeometryValues({
    required this.x,
    required this.y,
    required this.width,
    required this.height,
    required this.rotation,
  });

  final double x;
  final double y;
  final double width;
  final double height;
  final double rotation;
}

/// Campos que el usuario modificó; los nulos no se envían.
class GeometryEdit {
  const GeometryEdit({this.x, this.y, this.width, this.height, this.rotation});

  final double? x;
  final double? y;
  final double? width;
  final double? height;
  final double? rotation;

  bool get isEmpty =>
      x == null &&
      y == null &&
      width == null &&
      height == null &&
      rotation == null;
}

class _InvalidInput implements Exception {
  const _InvalidInput(this.message);

  final String message;
}

/// Diálogo de edición de geometría con validación local y reintento.
///
/// `onSubmit` debe devolver `null` tras actualizar el estado y aplicar la
/// respuesta; cualquier otro texto se muestra como error y mantiene el diálogo
/// abierto para reintentar.
class GeometryEditDialog extends StatefulWidget {
  const GeometryEditDialog({
    super.key,
    required this.title,
    required this.spanish,
    required this.initial,
    required this.onSubmit,
  });

  final String title;
  final bool spanish;
  final GeometryValues initial;
  final Future<String?> Function(GeometryEdit edit) onSubmit;

  @override
  State<GeometryEditDialog> createState() => _GeometryEditDialogState();
}

class _GeometryEditDialogState extends State<GeometryEditDialog> {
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
      throw _InvalidInput(
        widget.spanish
            ? 'Introduce un número válido en $label.'
            : 'Enter a valid number in $label.',
      );
    }
    return value;
  }

  GeometryEdit _validate() {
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
    final initial = widget.initial;
    final edit = GeometryEdit(
      x: x == initial.x ? null : x,
      y: y == initial.y ? null : y,
      width: width == initial.width ? null : width,
      height: height == initial.height ? null : height,
      rotation: rotation == initial.rotation ? null : rotation,
    );
    if (edit.isEmpty) {
      throw _InvalidInput(
        widget.spanish
            ? 'No hay cambios que guardar.'
            : 'There are no changes to save.',
      );
    }
    return edit;
  }

  Future<void> _submit() async {
    if (_submitting) return;
    final GeometryEdit edit;
    try {
      edit = _validate();
    } on _InvalidInput catch (error) {
      setState(() => _error = error.message);
      return;
    }
    setState(() {
      _submitting = true;
      _error = null;
    });
    final error = await widget.onSubmit(edit);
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
    return AlertDialog(
      key: const ValueKey('geometry-dialog'),
      title: Text(widget.title),
      content: SizedBox(
        width: 360,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              _field('x', 'x', _x),
              _field('y', 'y', _y),
              _field('width', widget.spanish ? 'Ancho' : 'Width', _width),
              _field('height', widget.spanish ? 'Alto' : 'Height', _height),
              _field(
                'rotation',
                widget.spanish ? 'Rotación (°)' : 'Rotation (°)',
                _rotation,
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
                    key: const ValueKey('geometry-error'),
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
          key: const ValueKey('geometry-cancel'),
          onPressed: _submitting ? null : () => Navigator.of(context).pop(),
          child: Text(widget.spanish ? 'Cancelar' : 'Cancel'),
        ),
        if (_error != null)
          TextButton(
            key: const ValueKey('geometry-retry'),
            onPressed: _submitting ? null : _submit,
            child: Text(widget.spanish ? 'Reintentar' : 'Retry'),
          ),
        FilledButton(
          key: const ValueKey('geometry-submit'),
          onPressed: _submitting ? null : _submit,
          child: Text(widget.spanish ? 'Guardar' : 'Save'),
        ),
      ],
    );
  }

  Widget _field(String key, String label, TextEditingController controller) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: TextField(
        key: ValueKey('geometry-$key'),
        controller: controller,
        keyboardType: const TextInputType.numberWithOptions(
          decimal: true,
          signed: true,
        ),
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
