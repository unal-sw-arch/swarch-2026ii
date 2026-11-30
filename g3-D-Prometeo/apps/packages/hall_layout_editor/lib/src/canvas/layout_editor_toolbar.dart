import 'package:flutter/material.dart';

import '../layout_keys.dart';

/// Botonera de estructura. Solo se muestra si la capability lo permite.
class LayoutEditorToolbar extends StatelessWidget {
  const LayoutEditorToolbar({
    super.key,
    required this.onAddTable,
    required this.onAddWall,
    required this.onGroup,
    required this.onUngroup,
    required this.onDelete,
    required this.onCopy,
    required this.onPaste,
  });

  final VoidCallback? onAddTable;
  final VoidCallback? onAddWall;
  final VoidCallback? onGroup;
  final VoidCallback? onUngroup;
  final VoidCallback? onDelete;
  final VoidCallback? onCopy;
  final VoidCallback? onPaste;

  @override
  Widget build(BuildContext context) => Material(
    color: Colors.white,
    elevation: 5,
    borderRadius: BorderRadius.circular(18),
    child: Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (onAddTable != null)
            _button(
              LayoutEditorKeys.addTable,
              Icons.table_restaurant_outlined,
              'Crear mesa',
              onAddTable,
            ),
          if (onAddWall != null)
            _button(
              LayoutEditorKeys.addWall,
              Icons.architecture_outlined,
              'Agregar pared',
              onAddWall,
            ),
          if (onAddTable != null || onAddWall != null) const _ToolbarDivider(),
          _button(LayoutEditorKeys.group, Icons.link, 'Agrupar mesas', onGroup),
          _button(
            LayoutEditorKeys.ungroup,
            Icons.link_off,
            'Desagrupar',
            onUngroup,
          ),
          _button(LayoutEditorKeys.copy, Icons.copy_outlined, 'Copiar', onCopy),
          _button(
            LayoutEditorKeys.paste,
            Icons.content_paste_outlined,
            'Pegar',
            onPaste,
          ),
          _button(
            LayoutEditorKeys.delete,
            Icons.delete_outline,
            'Eliminar selección',
            onDelete,
            color: const Color(0xFFD73333),
          ),
        ],
      ),
    ),
  );

  Widget _button(
    String keyValue,
    IconData icon,
    String tooltip,
    VoidCallback? onPressed, {
    Color? color,
  }) => IconButton(
    key: ValueKey(keyValue),
    onPressed: onPressed,
    tooltip: tooltip,
    color: color,
    disabledColor: const Color(0xFFCDCFD0),
    icon: Icon(icon),
  );
}

class _ToolbarDivider extends StatelessWidget {
  const _ToolbarDivider();

  @override
  Widget build(BuildContext context) => const SizedBox(
    width: 26,
    child: Divider(height: 9, thickness: 1, color: Color(0xFFE7E5E1)),
  );
}

/// Controles de cámara siempre disponibles.
class LayoutCameraControls extends StatelessWidget {
  const LayoutCameraControls({
    super.key,
    required this.onZoomIn,
    required this.onZoomOut,
    required this.onRotate,
    required this.onCenter,
  });

  final VoidCallback onZoomIn;
  final VoidCallback onZoomOut;
  final VoidCallback onRotate;
  final VoidCallback onCenter;

  @override
  Widget build(BuildContext context) => Material(
    color: Colors.white,
    elevation: 3,
    borderRadius: BorderRadius.circular(22),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        IconButton(
          key: const ValueKey(LayoutEditorKeys.zoomOut),
          onPressed: onZoomOut,
          tooltip: 'Alejar',
          icon: const Icon(Icons.remove),
        ),
        IconButton(
          key: const ValueKey(LayoutEditorKeys.zoomIn),
          onPressed: onZoomIn,
          tooltip: 'Acercar',
          icon: const Icon(Icons.add),
        ),
        IconButton(
          key: const ValueKey(LayoutEditorKeys.rotateCanvas),
          onPressed: onRotate,
          tooltip: 'Rotar lienzo',
          icon: const Icon(Icons.rotate_left),
        ),
        IconButton(
          key: const ValueKey(LayoutEditorKeys.center),
          onPressed: onCenter,
          tooltip: 'Centrar salón',
          icon: const Icon(Icons.center_focus_strong),
        ),
      ],
    ),
  );
}
