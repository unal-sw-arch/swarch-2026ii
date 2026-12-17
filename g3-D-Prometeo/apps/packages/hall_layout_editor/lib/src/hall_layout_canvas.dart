import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'canvas/layout_editor_toolbar.dart';
import 'canvas/layout_grid_painter.dart';
import 'canvas/layout_handles.dart';
import 'layout_editor_controller.dart';
import 'layout_geometry.dart';
import 'layout_keys.dart';
import 'layout_models.dart';

part 'canvas/layout_canvas_actions.dart';
part 'canvas/layout_canvas_gestures.dart';
part 'canvas/layout_canvas_layers.dart';

/// Lienzo reutilizable del salón.
///
/// No conoce HTTP, DPoP ni modelos del backend. El cliente entrega un
/// [LayoutDocument] y recibe callbacks para persistir, crear o editar. Las
/// operaciones geométricas son optimistas y se revierten si el callback falla.
class HallLayoutCanvas extends StatefulWidget {
  const HallLayoutCanvas({
    super.key,
    required this.document,
    this.capabilities = const LayoutEditorCapabilities(),
    this.statusOf,
    this.onTableGeometryChanged,
    this.onWallGeometryChanged,
    this.onTableTap,
    this.onCreateTable,
    this.onCreateWall,
    this.onDeleteTables,
    this.onDeleteWalls,
    this.onGroupTables,
    this.onUngroupTables,
    this.onPasteTable,
    this.onPasteWall,
    this.onEditTable,
    this.onEditWall,
    this.onError,
    this.controller,
    this.cameraLeading,
  });

  /// Documento confirmado por el cliente. Uno nuevo se sincroniza si no hay
  /// arrastre, resize o rotación activos.
  final LayoutDocument document;

  final LayoutEditorCapabilities capabilities;

  /// Estado operativo por mesa; ausente equivale a [LayoutTableStatus.available].
  final LayoutTableStatus Function(int tableId)? statusOf;

  /// Persistencia inmediata al soltar arrastre o resize de una mesa.
  final Future<void> Function(LayoutTable table)? onTableGeometryChanged;

  /// Persistencia inmediata al soltar arrastre, resize o rotación de una pared.
  final Future<void> Function(LayoutWall wall)? onWallGeometryChanged;

  /// Tocar una mesa cuando el cliente no permite seleccionar (operativo).
  final void Function(LayoutTable table)? onTableTap;

  /// Crear mesa en la posición del lienzo; el cliente decide identificador y
  /// geometría y devuelve el documento actualizado.
  final void Function(Offset position)? onCreateTable;

  /// Crear pared en la posición del lienzo.
  final void Function(Offset position)? onCreateWall;

  final void Function(Set<int> tableIds)? onDeleteTables;
  final void Function(Set<int> wallIds)? onDeleteWalls;
  final void Function(List<int> tableIds)? onGroupTables;
  final void Function(Set<int> tableIds)? onUngroupTables;
  final void Function(LayoutTable table, Offset position)? onPasteTable;
  final void Function(LayoutWall wall, Offset position)? onPasteWall;
  final void Function(LayoutTable table)? onEditTable;
  final void Function(LayoutWall wall)? onEditWall;

  /// Se invoca ante un fallo del callback de persistencia, tras revertir.
  final void Function(Object error)? onError;

  /// Controlador opcional para observación externa. Si se entrega, el widget
  /// no lo destruye.
  final LayoutEditorController? controller;

  /// Acciones del cliente a la izquierda de los controles de cámara, en la
  /// barra inferior (por ejemplo, alta de mesas y paredes en pantalla completa).
  final Widget? cameraLeading;

  @override
  State<HallLayoutCanvas> createState() => _HallLayoutCanvasState();
}

class _HallLayoutCanvasState extends State<HallLayoutCanvas> {
  static const double _objectMargin = 48;
  static const Color _selectionColor = Color(0xFF4C9EF8);
  static const Color _neutralFill = Color(0xFFF7F6F4);
  static const Color _wallFill = Color(0xFF74818D);
  static const Color _selectedWallFill = Color(0xFF5A7898);
  static const Color _invalidFill = Color(0xFFFFE4E2);

  /// Lienzo lógico grande y estable, igual que el editor antiguo:
  /// 30000×30000 con el origen del documento en (12000, 12000). Cubre
  /// coordenadas de -12000 a 18000 sin redimensionar durante un gesto.
  static const Offset _canvasOrigin = Offset(12000, 12000);
  static const Size _canvasSize = Size(30000, 30000);

  late final LayoutEditorController _controller;
  late final TransformationController _camera;
  final GlobalKey _layoutSpaceKey = GlobalKey();
  final GlobalKey _viewportKey = GlobalKey();

  double _canvasRotation = 0;
  bool _hasUserAdjustedCamera = false;
  int? _fittedHallId;
  bool _fittedNonEmptyContent = false;
  bool _fitScheduled = false;
  _CopiedObject? _clipboard;
  _DragSession? _dragSession;
  _ResizeSession? _resizeSession;
  _RotationSession? _rotationSession;
  Offset? _pointerDownPosition;
  int _persistEpoch = 0;

  LayoutEditorCapabilities get _capabilities => widget.capabilities;

  LayoutTableStatus _statusOf(int tableId) =>
      widget.statusOf?.call(tableId) ?? LayoutTableStatus.available;

  Offset get _canvasOffset => _canvasOrigin;

  @override
  void initState() {
    super.initState();
    _controller =
        widget.controller ?? LayoutEditorController(document: widget.document);
    if (widget.controller != null &&
        widget.controller!.baseDocument != widget.document) {
      widget.controller!.syncDocument(widget.document);
    }
    _camera = TransformationController();
    _scheduleFitToContent(force: true);
  }

  @override
  void didUpdateWidget(covariant HallLayoutCanvas oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.document, widget.document)) {
      final hallChanged = oldWidget.document.hallId != widget.document.hallId;
      _controller.syncDocument(widget.document);
      if (hallChanged) {
        _scheduleFitToContent(force: true);
      } else {
        _scheduleFitToContent();
      }
    }
  }

  @override
  void dispose() {
    _camera.dispose();
    if (widget.controller == null) _controller.dispose();
    super.dispose();
  }

  Offset? _documentPosition(Offset globalPosition) {
    final renderObject = _layoutSpaceKey.currentContext?.findRenderObject();
    if (renderObject is! RenderBox || !renderObject.hasSize) return null;
    return renderObject.globalToLocal(globalPosition) - _canvasOrigin;
  }

  void _rememberPointerDown(Offset globalPosition) {
    _pointerDownPosition = _documentPosition(globalPosition);
  }

  Offset _visibleCenter() {
    final viewport = _viewportKey.currentContext?.findRenderObject();
    if (viewport is RenderBox && viewport.hasSize) {
      final global = viewport.localToGlobal(viewport.size.center(Offset.zero));
      return _documentPosition(global) ?? _controller.contentBounds.center;
    }
    return _controller.contentBounds.center;
  }

  @override
  Widget build(BuildContext context) {
    final canManage = _capabilities.allowsStructure;
    return CallbackShortcuts(
      bindings: <ShortcutActivator, VoidCallback>{
        const SingleActivator(LogicalKeyboardKey.keyC, control: true):
            _copySelection,
        const SingleActivator(LogicalKeyboardKey.keyV, control: true):
            _pasteAtVisibleCenter,
        const SingleActivator(LogicalKeyboardKey.delete): _deleteSelection,
        const SingleActivator(LogicalKeyboardKey.backspace): _deleteSelection,
      },
      child: Focus(
        autofocus: true,
        child: AnimatedBuilder(
          animation: _controller,
          builder: (context, _) => ColoredBox(
            color: const Color(0xFFFAF9F6),
            child: LayoutBuilder(
              builder: (context, constraints) {
                final compact = constraints.maxWidth < 720;
                return Stack(
                  children: [
                    Positioned.fill(child: _canvas()),
                    if (canManage)
                      Positioned(
                        right: compact ? 12 : 22,
                        top: compact ? 12 : 24,
                        child: LayoutEditorToolbar(
                          onAddTable: widget.onCreateTable == null
                              ? null
                              : _createTable,
                          onAddWall: widget.onCreateWall == null
                              ? null
                              : _createWall,
                          onGroup:
                              _controller.canGroupSelected &&
                                  widget.onGroupTables != null
                              ? _groupSelection
                              : null,
                          onUngroup:
                              _controller.canUngroupSelected &&
                                  widget.onUngroupTables != null
                              ? _ungroupSelection
                              : null,
                          onDelete: _canDelete ? _deleteSelection : null,
                          onCopy: _canCopy ? _copySelection : null,
                          onPaste: _canPaste ? _pasteAtVisibleCenter : null,
                        ),
                      ),
                    Positioned(
                      left: 0,
                      right: 0,
                      bottom: 14,
                      child: Center(
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (widget.cameraLeading != null) ...[
                              widget.cameraLeading!,
                              const SizedBox(width: 8),
                            ],
                            LayoutCameraControls(
                              onZoomIn: () => _zoom(1.22),
                              onZoomOut: () => _zoom(.82),
                              onRotate: _rotateCanvas,
                              onCenter: _centerCanvas,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }

  Widget _canvas() => ClipRect(
    key: _viewportKey,
    child: Transform.rotate(
      angle: _canvasRotation,
      child: InteractiveViewer(
        key: const ValueKey(LayoutEditorKeys.canvas),
        transformationController: _camera,
        alignment: Alignment.topLeft,
        minScale: .35,
        maxScale: 3.5,
        boundaryMargin: const EdgeInsets.all(10000),
        constrained: false,
        panEnabled: !_controller.isInteracting,
        scaleEnabled: !_controller.isInteracting,
        onInteractionStart: (_) => _hasUserAdjustedCamera = true,
        child: SizedBox(
          key: _layoutSpaceKey,
          width: _canvasSize.width,
          height: _canvasSize.height,
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              Positioned.fill(
                child: GestureDetector(
                  key: const ValueKey(LayoutEditorKeys.background),
                  behavior: HitTestBehavior.opaque,
                  onTap: _capabilities.canSelect
                      ? _controller.clearSelection
                      : null,
                  onSecondaryTapDown: _capabilities.allowsStructure
                      ? _showBackgroundMenu
                      : null,
                  child: const RepaintBoundary(
                    child: CustomPaint(
                      painter: LayoutGridPainter(
                        spacing: LayoutGeometry.gridSize,
                      ),
                    ),
                  ),
                ),
              ),
              for (final wall in _controller.walls) _wall(wall),
              for (final table in _controller.tables) _table(table),
            ],
          ),
        ),
      ),
    ),
  );
}

enum _ObjectKind { table, wall }

enum _MenuAction {
  edit,
  copy,
  paste,
  group,
  ungroup,
  delete,
  createTable,
  createWall,
}

class _DragSession {
  _DragSession({required this.kind, required this.id, required this.position});

  final _ObjectKind kind;
  final int id;
  Offset position;
  Offset delta = Offset.zero;
  bool moved = false;
}

class _ResizeSession {
  _ResizeSession({
    required this.kind,
    required this.id,
    required this.position,
    required this.rotation,
  });

  final _ObjectKind kind;
  final int id;
  final double rotation;
  Offset position;
  Offset delta = Offset.zero;
}

class _RotationSession {
  _RotationSession({required this.kind, required this.id});

  final _ObjectKind kind;
  final int id;
}

class _CopiedObject {
  const _CopiedObject.table(this.table) : wall = null;
  const _CopiedObject.wall(this.wall) : table = null;

  final LayoutTable? table;
  final LayoutWall? wall;
}
