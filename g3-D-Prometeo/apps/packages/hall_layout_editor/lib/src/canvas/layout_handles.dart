import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

const Color _handleColor = Color(0xFF4C9EF8);

/// Handle cuadrado para redimensionar desde la esquina inferior derecha.
class LayoutResizeHandle extends StatelessWidget {
  const LayoutResizeHandle({
    super.key,
    required this.onStart,
    required this.onUpdate,
    required this.onEnd,
    required this.onCancel,
    this.onPointerDown,
  });

  final ValueChanged<Offset> onStart;
  final ValueChanged<Offset> onUpdate;
  final VoidCallback onEnd;
  final VoidCallback onCancel;
  final ValueChanged<Offset>? onPointerDown;

  @override
  Widget build(BuildContext context) => Listener(
    onPointerDown: onPointerDown == null
        ? null
        : (event) => onPointerDown!(event.position),
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      dragStartBehavior: DragStartBehavior.down,
      onPanStart: (details) => onStart(details.globalPosition),
      onPanUpdate: (details) => onUpdate(details.globalPosition),
      onPanEnd: (_) => onEnd(),
      onPanCancel: onCancel,
      child: const MouseRegion(
        cursor: SystemMouseCursors.resizeDownRight,
        child: SizedBox.square(
          dimension: 28,
          child: Center(
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: Colors.white,
                shape: BoxShape.circle,
                border: Border.fromBorderSide(
                  BorderSide(color: _handleColor, width: 2),
                ),
              ),
              child: SizedBox.square(dimension: 14),
            ),
          ),
        ),
      ),
    ),
  );
}

/// Handle circular unido por una línea al centro de la cara superior.
class LayoutRotationHandle extends StatelessWidget {
  const LayoutRotationHandle({
    super.key,
    required this.onStart,
    required this.onUpdate,
    required this.onEnd,
    required this.onCancel,
  });

  final ValueChanged<Offset> onStart;
  final ValueChanged<Offset> onUpdate;
  final VoidCallback onEnd;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) => GestureDetector(
    behavior: HitTestBehavior.opaque,
    dragStartBehavior: DragStartBehavior.down,
    onPanStart: (details) => onStart(details.globalPosition),
    onPanUpdate: (details) => onUpdate(details.globalPosition),
    onPanEnd: (_) => onEnd(),
    onPanCancel: onCancel,
    child: const MouseRegion(
      cursor: SystemMouseCursors.grab,
      child: SizedBox(
        width: 28,
        height: 46,
        child: Stack(
          alignment: Alignment.topCenter,
          children: [
            Positioned(
              top: 22,
              child: SizedBox(
                width: 2,
                height: 24,
                child: ColoredBox(color: _handleColor),
              ),
            ),
            DecoratedBox(
              decoration: BoxDecoration(
                color: Colors.white,
                shape: BoxShape.circle,
                border: Border.fromBorderSide(
                  BorderSide(color: _handleColor, width: 2),
                ),
              ),
              child: SizedBox.square(
                dimension: 22,
                child: Icon(Icons.rotate_right, size: 14, color: _handleColor),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}
