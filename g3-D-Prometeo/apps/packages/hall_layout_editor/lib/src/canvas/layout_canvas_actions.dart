part of '../hall_layout_canvas.dart';

// Los helpers de cámara y menús viven en una extensión del State.
// ignore_for_file: invalid_use_of_protected_member

extension _LayoutCanvasActions on _HallLayoutCanvasState {
  // ---------------------------------------------------------------------------

  bool get _canCopy =>
      _controller.selectedTable != null || _controller.selectedWall != null;

  bool get _canPaste =>
      _clipboard != null &&
      (_clipboard!.table != null
          ? widget.onPasteTable != null
          : widget.onPasteWall != null);

  bool get _canDelete =>
      _controller.hasSelection &&
      (widget.onDeleteTables != null || widget.onDeleteWalls != null);

  void _tapTable(LayoutTable table) {
    if (_capabilities.canSelect) {
      _controller.toggleTableSelection(table.id);
    } else {
      widget.onTableTap?.call(table);
    }
  }

  void _createTable() => widget.onCreateTable?.call(_visibleCenter());

  void _createWall() => widget.onCreateWall?.call(_visibleCenter());

  void _copySelection() {
    if (!_capabilities.allowsStructure) return;
    final table = _controller.selectedTable;
    final wall = _controller.selectedWall;
    if (table != null) {
      _clipboard = _CopiedObject.table(table);
    } else if (wall != null) {
      _clipboard = _CopiedObject.wall(wall);
    } else {
      return;
    }
    setState(() {});
  }

  void _pasteAtVisibleCenter() => _pasteAt(_visibleCenter());

  void _pasteAt(Offset position) {
    final copied = _clipboard;
    if (copied == null || !_capabilities.allowsStructure) return;
    if (copied.table != null) {
      widget.onPasteTable?.call(copied.table!, position);
    } else if (copied.wall != null) {
      widget.onPasteWall?.call(copied.wall!, position);
    }
  }

  void _groupSelection() {
    if (!_capabilities.allowsStructure || !_controller.canGroupSelected) {
      return;
    }
    widget.onGroupTables?.call(_controller.selectedTableIds.toList());
  }

  void _ungroupSelection() {
    if (!_capabilities.allowsStructure) return;
    final ids = _controller.selectedTableIds;
    if (ids.isEmpty) return;
    widget.onUngroupTables?.call(Set<int>.of(ids));
  }

  void _deleteSelection() {
    if (!_capabilities.allowsStructure) return;
    final tableIds = _controller.selectedTableIds;
    final wallId = _controller.selectedWallId;
    if (tableIds.isEmpty && wallId == null) return;
    _controller.clearSelection();
    if (tableIds.isNotEmpty) widget.onDeleteTables?.call(tableIds);
    if (wallId != null) widget.onDeleteWalls?.call({wallId});
  }

  void _zoom(double factor) {
    if (!factor.isFinite || factor <= 0) return;
    _hasUserAdjustedCamera = true;
    final viewport = _viewportKey.currentContext?.findRenderObject();
    final size = viewport is RenderBox && viewport.hasSize
        ? viewport.size
        : const Size(400, 300);
    final center = size.center(Offset.zero);
    final next = Matrix4.identity()
      ..translateByDouble(center.dx, center.dy, 0, 1)
      ..scaleByDouble(factor, factor, factor, 1)
      ..translateByDouble(-center.dx, -center.dy, 0, 1)
      ..multiply(_camera.value);
    _camera.value = next;
  }

  void _rotateCanvas() {
    _hasUserAdjustedCamera = true;
    setState(() => _canvasRotation -= math.pi / 2);
  }

  void _centerCanvas() {
    _hasUserAdjustedCamera = true;
    _fitCameraToContent(maxScale: 1.35);
  }

  /// Programa un encuadre en el contenido.
  ///
  /// Solo ocurre en la carga inicial, cuando llega el primer contenido, o al
  /// cambiar de salón. Un pan/zoom del usuario lo cancela y nunca se ejecuta
  /// durante un arrastre, resize o rotación.
  void _scheduleFitToContent({bool force = false}) {
    if (force) {
      _fittedHallId = null;
      _fittedNonEmptyContent = false;
      _hasUserAdjustedCamera = false;
    }
    if (_fitScheduled) return;
    final hallId = _controller.document.hallId;
    if (!force &&
        (_hasUserAdjustedCamera ||
            (_fittedHallId == hallId && _fittedNonEmptyContent))) {
      return;
    }
    _fitScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _fitScheduled = false;
      if (!mounted || _hasUserAdjustedCamera) return;
      if (_controller.isInteracting) return;
      if (!_fitCameraToContent()) return;
      _fittedHallId = _controller.document.hallId;
      _fittedNonEmptyContent =
          _controller.document.tables.isNotEmpty ||
          _controller.document.walls.isNotEmpty;
    });
  }

  /// Encuadra todo el contenido. Por defecto no amplía por encima de 1:1 para
  /// que el encuadre inicial no altere los deltas de arrastre.
  bool _fitCameraToContent({double maxScale = 1}) {
    final viewport = _viewportKey.currentContext?.findRenderObject();
    if (viewport is! RenderBox || !viewport.hasSize) return false;
    final bounds = _controller.contentBounds.shift(
      _HallLayoutCanvasState._canvasOrigin,
    );
    final availableWidth = math.max(1.0, viewport.size.width - 80);
    final availableHeight = math.max(1.0, viewport.size.height - 80);
    final scale = math
        .min(
          availableWidth / math.max(1, bounds.width),
          availableHeight / math.max(1, bounds.height),
        )
        .clamp(.35, maxScale)
        .toDouble();
    if (_canvasRotation != 0) setState(() => _canvasRotation = 0);
    _camera.value = Matrix4.identity()
      ..translateByDouble(
        viewport.size.width / 2 - bounds.center.dx * scale,
        viewport.size.height / 2 - bounds.center.dy * scale,
        0,
        1,
      )
      ..scaleByDouble(scale, scale, scale, 1);
    return true;
  }

  // ---------------------------------------------------------------------------
  // Menú contextual
  // ---------------------------------------------------------------------------

  Future<void> _showTableMenu(LayoutTable table, Offset globalPosition) async {
    _controller.selectTable(table.id);
    final action = await _showMenu(globalPosition, [
      if (widget.onEditTable != null)
        _menuItem(_MenuAction.edit, Icons.edit_outlined, 'Editar mesa'),
      _menuItem(_MenuAction.copy, Icons.copy_outlined, 'Copiar'),
      if (_controller.canGroupSelected)
        _menuItem(_MenuAction.group, Icons.link, 'Agrupar'),
      if (_controller.canUngroupSelected)
        _menuItem(_MenuAction.ungroup, Icons.link_off, 'Desagrupar'),
      _menuItem(_MenuAction.delete, Icons.delete_outline, 'Eliminar'),
    ]);
    if (!mounted || action == null) return;
    switch (action) {
      case _MenuAction.edit:
        widget.onEditTable?.call(table);
      case _MenuAction.copy:
        _copySelection();
      case _MenuAction.group:
        _groupSelection();
      case _MenuAction.ungroup:
        _ungroupSelection();
      case _MenuAction.delete:
        _deleteSelection();
      case _MenuAction.createTable:
      case _MenuAction.createWall:
      case _MenuAction.paste:
        break;
    }
  }

  Future<void> _showWallMenu(LayoutWall wall, Offset globalPosition) async {
    _controller.selectWall(wall.id);
    final action = await _showMenu(globalPosition, [
      if (widget.onEditWall != null)
        _menuItem(_MenuAction.edit, Icons.edit_outlined, 'Editar pared'),
      _menuItem(_MenuAction.copy, Icons.copy_outlined, 'Copiar'),
      _menuItem(_MenuAction.delete, Icons.delete_outline, 'Eliminar'),
    ]);
    if (!mounted || action == null) return;
    switch (action) {
      case _MenuAction.edit:
        widget.onEditWall?.call(wall);
      case _MenuAction.copy:
        _copySelection();
      case _MenuAction.delete:
        _deleteSelection();
      case _MenuAction.createTable:
      case _MenuAction.createWall:
      case _MenuAction.group:
      case _MenuAction.ungroup:
      case _MenuAction.paste:
        break;
    }
  }

  Future<void> _showBackgroundMenu(TapDownDetails details) async {
    final position =
        _documentPosition(details.globalPosition) ?? _visibleCenter();
    final action = await _showMenu(details.globalPosition, [
      if (widget.onCreateTable != null)
        _menuItem(
          _MenuAction.createTable,
          Icons.table_restaurant_outlined,
          'Crear mesa aquí',
        ),
      if (widget.onCreateWall != null)
        _menuItem(
          _MenuAction.createWall,
          Icons.architecture_outlined,
          'Agregar pared aquí',
        ),
      if (_canPaste)
        _menuItem(
          _MenuAction.paste,
          Icons.content_paste_outlined,
          'Pegar aquí',
        ),
    ]);
    if (!mounted || action == null) return;
    switch (action) {
      case _MenuAction.createTable:
        widget.onCreateTable?.call(position);
      case _MenuAction.createWall:
        widget.onCreateWall?.call(position);
      case _MenuAction.paste:
        _pasteAt(position);
      case _MenuAction.edit:
      case _MenuAction.copy:
      case _MenuAction.group:
      case _MenuAction.ungroup:
      case _MenuAction.delete:
        break;
    }
  }

  PopupMenuItem<_MenuAction> _menuItem(
    _MenuAction action,
    IconData icon,
    String label,
  ) => PopupMenuItem<_MenuAction>(
    value: action,
    child: Row(
      children: [Icon(icon, size: 18), const SizedBox(width: 10), Text(label)],
    ),
  );

  Future<_MenuAction?> _showMenu(
    Offset globalPosition,
    List<PopupMenuEntry<_MenuAction>> items,
  ) {
    if (items.isEmpty) return Future<_MenuAction?>.value();
    final overlay = Overlay.of(context).context.findRenderObject();
    if (overlay is! RenderBox) return Future<_MenuAction?>.value();
    final local = overlay.globalToLocal(globalPosition);
    return showMenu<_MenuAction>(
      context: context,
      position: RelativeRect.fromLTRB(
        local.dx,
        local.dy,
        overlay.size.width - local.dx,
        overlay.size.height - local.dy,
      ),
      items: items,
    );
  }
}
