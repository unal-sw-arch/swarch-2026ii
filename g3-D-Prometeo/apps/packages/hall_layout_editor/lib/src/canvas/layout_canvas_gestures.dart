part of '../hall_layout_canvas.dart';

extension _LayoutCanvasGestures on _HallLayoutCanvasState {
  // ---------------------------------------------------------------------------
  // Arrastre
  // ---------------------------------------------------------------------------

  void _startDrag(_ObjectKind kind, int id, Offset globalPosition) {
    if (!_capabilities.allowsGeometry || _dragSession != null) return;
    final position = _pointerDownPosition ?? _documentPosition(globalPosition);
    if (position == null) return;
    _pointerDownPosition = null;
    if (kind == _ObjectKind.table) {
      _controller.beginMove(id);
    } else {
      _controller.beginWallMove(id);
    }
    _dragSession = _DragSession(kind: kind, id: id, position: position);
  }

  void _onDragUpdate(DragUpdateDetails details) {
    if (_dragSession == null) return;
    _dragUpdateAt(details.globalPosition);
  }

  void _onLongPressMoveUpdate(LongPressMoveUpdateDetails details) {
    if (_dragSession == null) return;
    _dragUpdateAt(details.globalPosition);
  }

  void _dragUpdateAt(Offset globalPosition) {
    final session = _dragSession;
    if (session == null) return;
    final position = _documentPosition(globalPosition);
    if (position == null) return;
    final step = position - session.position;
    session.position = position;
    session.delta += step;
    if (!session.moved && session.delta.distanceSquared < 1) return;
    session.moved = true;
    if (session.kind == _ObjectKind.table) {
      _controller.moveBy(session.delta);
    } else {
      _controller.moveWallBy(session.delta);
    }
  }

  Future<void> _finishDrag() async {
    final session = _dragSession;
    if (session == null) return;
    _dragSession = null;
    if (session.kind == _ObjectKind.table) {
      final changed = _controller.endMove();
      _controller.flushPendingDocument();
      await _persistTables(changed);
    } else {
      final wall = _controller.endWallMove();
      _controller.flushPendingDocument();
      await _persistWall(wall);
    }
  }

  void _cancelDrag() {
    final session = _dragSession;
    if (session == null) return;
    _dragSession = null;
    if (session.kind == _ObjectKind.table) {
      _controller.cancelMove();
    } else {
      _controller.cancelWallMove();
    }
  }

  // ---------------------------------------------------------------------------
  // Redimensionado
  // ---------------------------------------------------------------------------

  void _startResize(_ObjectKind kind, int id, Offset globalPosition) {
    if (!_capabilities.allowsGeometry || _resizeSession != null) return;
    final position = _pointerDownPosition ?? _documentPosition(globalPosition);
    if (position == null) return;
    _pointerDownPosition = null;
    if (kind == _ObjectKind.table) {
      _controller.beginResize(id);
    } else {
      _controller.beginWallResize(id);
    }
    _resizeSession = _ResizeSession(
      kind: kind,
      id: id,
      position: position,
      rotation: kind == _ObjectKind.table
          ? _controller.tableById(id)?.rotation ?? 0
          : _controller.wallById(id)?.rotation ?? 0,
    );
  }

  void _onResizeUpdate(Offset globalPosition) {
    final session = _resizeSession;
    if (session == null) return;
    final position = _documentPosition(globalPosition);
    if (position == null) return;
    final step = position - session.position;
    session.position = position;
    final cosine = math.cos(session.rotation);
    final sine = math.sin(session.rotation);
    session.delta += Offset(
      step.dx * cosine + step.dy * sine,
      -step.dx * sine + step.dy * cosine,
    );
    if (session.kind == _ObjectKind.table) {
      _controller.resizeBy(session.delta);
    } else {
      _controller.resizeWallBy(session.delta);
    }
  }

  Future<void> _finishResize() async {
    final session = _resizeSession;
    if (session == null) return;
    _resizeSession = null;
    if (session.kind == _ObjectKind.table) {
      final table = _controller.endResize();
      _controller.flushPendingDocument();
      if (table != null) await _persistTables([table]);
    } else {
      final wall = _controller.endWallResize();
      _controller.flushPendingDocument();
      await _persistWall(wall);
    }
  }

  void _cancelResize() {
    final session = _resizeSession;
    if (session == null) return;
    _resizeSession = null;
    if (session.kind == _ObjectKind.table) {
      _controller.cancelResize();
    } else {
      _controller.cancelWallResize();
    }
  }

  // ---------------------------------------------------------------------------
  // Rotación
  // ---------------------------------------------------------------------------

  void _startRotation(_ObjectKind kind, int id, Offset globalPosition) {
    if (!_capabilities.allowsGeometry || _rotationSession != null) return;
    _rotationSession = _RotationSession(kind: kind, id: id);
    if (kind == _ObjectKind.table) {
      _controller.beginTableRotation(id);
    } else {
      _controller.beginWallRotation(id);
    }
  }

  void _onRotationUpdate(Offset globalPosition) {
    final session = _rotationSession;
    if (session == null) return;
    final position = _documentPosition(globalPosition);
    if (position == null) return;
    if (session.kind == _ObjectKind.table) {
      _controller.rotateTableToward(session.id, position);
    } else {
      _controller.rotateWallToward(session.id, position);
    }
  }

  Future<void> _finishRotation() async {
    final session = _rotationSession;
    if (session == null) return;
    _rotationSession = null;
    if (session.kind == _ObjectKind.table) {
      final table = _controller.endTableRotation();
      _controller.flushPendingDocument();
      if (table != null) await _persistTables([table]);
    } else {
      final wall = _controller.endWallRotation();
      _controller.flushPendingDocument();
      await _persistWall(wall);
    }
  }

  void _cancelRotation() {
    final session = _rotationSession;
    if (session == null) return;
    _rotationSession = null;
    if (session.kind == _ObjectKind.table) {
      _controller.cancelTableRotation();
    } else {
      _controller.cancelWallRotation();
    }
  }

  // ---------------------------------------------------------------------------
  // Persistencia optimista
  // ---------------------------------------------------------------------------

  Future<void> _persistTables(List<LayoutTable> tables) async {
    final callback = widget.onTableGeometryChanged;
    if (callback == null || tables.isEmpty) return;
    final epoch = ++_persistEpoch;
    try {
      for (final table in tables) {
        await callback(table);
      }
      if (!mounted || epoch != _persistEpoch) return;
      _controller.markPersisted();
    } on Object catch (error) {
      _handlePersistError(error, epoch);
    }
  }

  Future<void> _persistWall(LayoutWall? wall) async {
    final callback = widget.onWallGeometryChanged;
    if (callback == null || wall == null) return;
    final epoch = ++_persistEpoch;
    try {
      await callback(wall);
      if (!mounted || epoch != _persistEpoch) return;
      _controller.markPersisted();
    } on Object catch (error) {
      _handlePersistError(error, epoch);
    }
  }

  void _handlePersistError(Object error, int epoch) {
    if (!mounted) return;
    widget.onError?.call(error);
    if (epoch != _persistEpoch) return;
    _controller.revertToBase();
  }

  // ---------------------------------------------------------------------------
  // Acciones de estructura y cámara
}
