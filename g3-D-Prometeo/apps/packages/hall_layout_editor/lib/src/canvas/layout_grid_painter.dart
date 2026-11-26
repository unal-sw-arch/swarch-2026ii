import 'package:flutter/material.dart';

/// Rejilla tenue que hace visible el snap del editor.
class LayoutGridPainter extends CustomPainter {
  const LayoutGridPainter({
    required this.spacing,
    this.color = const Color(0xFFE8E6E1),
  });

  final double spacing;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = 1;
    for (var x = 0.0; x <= size.width; x += spacing) {
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), paint);
    }
    for (var y = 0.0; y <= size.height; y += spacing) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), paint);
    }
  }

  @override
  bool shouldRepaint(covariant LayoutGridPainter oldDelegate) =>
      oldDelegate.spacing != spacing || oldDelegate.color != color;
}
