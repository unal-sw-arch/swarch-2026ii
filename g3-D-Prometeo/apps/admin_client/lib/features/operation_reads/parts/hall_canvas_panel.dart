import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:hall_layout_editor/hall_layout_editor.dart';

import '../../../services/operation_api/operation_api.dart';

const _canvasLine = Color(0xFFE3E4E4);
const _canvasErrorInk = Color(0xFFB64A4A);
const _canvasErrorSurface = Color(0xFFFBE8E8);

/// Lienzo visual del salón integrado con los modelos y el transporte nuevos.
///
/// Traduce `HallLayout` (grados, nombres del cliente) al contrato de
/// `hall_layout_editor` (radianes) y devuelve los gestos al padre como modelos
/// del `OperationApi`. El paquete conserva el estado optimista y revierte si un
/// callback falla; aquí solo se convierte y se delega.
class HallCanvasPanel extends StatefulWidget {
  const HallCanvasPanel({
    super.key,
    required this.layout,
    required this.spanish,
    required this.statusOf,
    required this.onTableGeometryChanged,
    required this.onWallGeometryChanged,
    required this.onDeleteTables,
    required this.onDeleteWalls,
    required this.onGroupTables,
    required this.onUngroupTables,
    required this.onPasteTable,
    required this.onPasteWall,
    required this.onEditTable,
    required this.onEditWall,
    required this.onError,
    this.error,
    this.capabilities = const LayoutEditorCapabilities(),
    this.cameraLeading = const [],
    this.fullScreen = false,
  });

  final HallLayout layout;
  final bool spanish;
  final LayoutEditorCapabilities capabilities;
  final LayoutTableStatus Function(int tableId) statusOf;
  final Future<void> Function(HallTable table) onTableGeometryChanged;
  final Future<void> Function(HallWall wall) onWallGeometryChanged;
  final void Function(Set<int> tableIds) onDeleteTables;
  final void Function(Set<int> wallIds) onDeleteWalls;
  final void Function(List<int> tableIds) onGroupTables;
  final void Function(Set<int> tableIds) onUngroupTables;
  final void Function(HallTable source, Offset position) onPasteTable;
  final void Function(HallWall source, Offset position) onPasteWall;
  final void Function(HallTable table) onEditTable;
  final void Function(HallWall wall) onEditWall;
  final void Function(Object error) onError;
  final String? error;

  /// Botones extra a la izquierda de la barra inferior del lienzo (alta de
  /// mesas y paredes en pantalla completa).
  final List<Widget> cameraLeading;

  /// Ocupa el espacio disponible sin altura fija ni texto inferior.
  final bool fullScreen;

  @override
  State<HallCanvasPanel> createState() => _HallCanvasPanelState();
}

class _HallCanvasPanelState extends State<HallCanvasPanel> {
  LayoutDocument? _document;
  HallLayout? _source;

  @override
  void didUpdateWidget(covariant HallCanvasPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.layout, widget.layout)) {
      _document = _toDocument(widget.layout);
      _source = widget.layout;
    }
  }

  LayoutDocument get _currentDocument {
    if (_document == null || !identical(_source, widget.layout)) {
      _document = _toDocument(widget.layout);
      _source = widget.layout;
    }
    return _document!;
  }

  Future<void> _saveTable(LayoutTable table) =>
      widget.onTableGeometryChanged(_toTable(table));

  Future<void> _saveWall(LayoutWall wall) =>
      widget.onWallGeometryChanged(_toWall(wall));

  @override
  Widget build(BuildContext context) {
    final error = widget.error;
    final canvas = ClipRRect(
      borderRadius: BorderRadius.circular(14),
      child: Container(
        key: const ValueKey('operation-hall-canvas'),
        decoration: BoxDecoration(
          border: Border.all(color: _canvasLine),
          borderRadius: BorderRadius.circular(14),
        ),
        child: HallLayoutCanvas(
          document: _currentDocument,
          capabilities: widget.capabilities,
          statusOf: widget.statusOf,
          cameraLeading: widget.cameraLeading.isEmpty
              ? null
              : Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (final action in widget.cameraLeading) ...[
                      action,
                      const SizedBox(width: 8),
                    ],
                  ],
                ),
          onTableGeometryChanged: _saveTable,
          onWallGeometryChanged: _saveWall,
          onDeleteTables: widget.onDeleteTables,
          onDeleteWalls: widget.onDeleteWalls,
          onGroupTables: widget.onGroupTables,
          onUngroupTables: widget.onUngroupTables,
          onPasteTable: (table, position) =>
              widget.onPasteTable(_toTable(table), position),
          onPasteWall: (wall, position) =>
              widget.onPasteWall(_toWall(wall), position),
          onEditTable: (table) => widget.onEditTable(_toTable(table)),
          onEditWall: (wall) => widget.onEditWall(_toWall(wall)),
          onError: widget.onError,
        ),
      ),
    );
    if (widget.fullScreen) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (error != null) ...[
            Container(
              key: const ValueKey('operation-canvas-error'),
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: _canvasErrorSurface,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Text(
                error,
                style: const TextStyle(color: _canvasErrorInk, fontSize: 13),
              ),
            ),
            const SizedBox(height: 8),
          ],
          Expanded(child: canvas),
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (error != null) ...[
          Container(
            key: const ValueKey('operation-canvas-error'),
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: _canvasErrorSurface,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Text(
              error,
              style: const TextStyle(color: _canvasErrorInk, fontSize: 13),
            ),
          ),
          const SizedBox(height: 8),
        ],
        SizedBox(height: 520, child: canvas),
      ],
    );
  }
}

LayoutDocument _toDocument(HallLayout layout) => LayoutDocument(
  hallId: layout.hall.id,
  layoutVersion: layout.layoutVersion,
  tables: [for (final table in layout.tables) _toLayoutTable(table)],
  walls: [for (final wall in layout.walls) _toLayoutWall(wall)],
  groups: [
    for (final group in layout.groups)
      LayoutGroup(
        id: group.id,
        identifier: group.visibleIdentifier,
        tableIds: group.tableIds,
      ),
  ],
);

LayoutTable _toLayoutTable(HallTable table) => LayoutTable(
  id: table.id,
  identifier: table.identifier,
  x: table.x,
  y: table.y,
  width: table.width,
  height: table.height,
  rotation: _toRadians(table.rotation),
);

LayoutWall _toLayoutWall(HallWall wall) => LayoutWall(
  id: wall.id,
  x: wall.x,
  y: wall.y,
  width: wall.width,
  height: wall.height,
  rotation: _toRadians(wall.rotation),
);

HallTable _toTable(LayoutTable table) => HallTable(
  id: table.id,
  identifier: table.identifier,
  x: table.x,
  y: table.y,
  width: table.width,
  height: table.height,
  rotation: _toDegrees(table.rotation),
);

HallWall _toWall(LayoutWall wall) => HallWall(
  id: wall.id,
  x: wall.x,
  y: wall.y,
  width: wall.width,
  height: wall.height,
  rotation: _toDegrees(wall.rotation),
);

double _toRadians(double degrees) => degrees * math.pi / 180;

/// Normaliza a `[0,360)` y elimina el ruido de las rotaciones de 90°.
double _toDegrees(double radians) {
  final normalized = (radians * 180 / math.pi) % 360;
  final positive = normalized < 0 ? normalized + 360 : normalized;
  final rounded = (positive / 90).round() * 90;
  return (positive - rounded).abs() < 1e-6
      ? (rounded == 360 ? 0 : rounded.toDouble())
      : positive;
}
