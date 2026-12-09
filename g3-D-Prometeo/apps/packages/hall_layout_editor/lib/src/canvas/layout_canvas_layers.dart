part of '../hall_layout_canvas.dart';

extension _LayoutCanvasLayers on _HallLayoutCanvasState {
  Widget _table(LayoutTable table) {
    final selected = _controller.selectedTableIds.contains(table.id);
    final invalid = selected && _controller.invalidPlacement;
    final grouped = _controller.groupForTable(table.id) != null;
    final fill = invalid
        ? _HallLayoutCanvasState._invalidFill
        : _capabilities.showStatusColors
        ? _statusFill(_statusOf(table.id))
        : _HallLayoutCanvasState._neutralFill;
    return Positioned(
      left: table.x + _canvasOffset.dx - _HallLayoutCanvasState._objectMargin,
      top: table.y + _canvasOffset.dy - _HallLayoutCanvasState._objectMargin,
      width: table.width + _HallLayoutCanvasState._objectMargin * 2,
      height: table.height + _HallLayoutCanvasState._objectMargin * 2,
      child: Transform.rotate(
        angle: table.rotation,
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            Positioned(
              left: _HallLayoutCanvasState._objectMargin,
              top: _HallLayoutCanvasState._objectMargin,
              width: table.width,
              height: table.height,
              child: GestureDetector(
                key: ValueKey(LayoutEditorKeys.table(table.id)),
                behavior: HitTestBehavior.opaque,
                dragStartBehavior: DragStartBehavior.down,
                onTapUp: (details) => _tapTable(table),
                onSecondaryTapDown: _capabilities.allowsStructure
                    ? (details) => _showTableMenu(table, details.globalPosition)
                    : null,
                onPanStart: _capabilities.allowsGeometry
                    ? (details) {
                        if (details.kind == PointerDeviceKind.mouse) {
                          _startDrag(
                            _ObjectKind.table,
                            table.id,
                            details.globalPosition,
                          );
                        }
                      }
                    : null,
                onPanUpdate: _onDragUpdate,
                onPanEnd: (_) => _finishDrag(),
                onPanCancel: _cancelDrag,
                onLongPressStart: _capabilities.allowsGeometry
                    ? (details) => _startDrag(
                        _ObjectKind.table,
                        table.id,
                        details.globalPosition,
                      )
                    : null,
                onLongPressMoveUpdate: _onLongPressMoveUpdate,
                onLongPressEnd: (_) => _finishDrag(),
                onLongPressCancel: _cancelDrag,
                child: MouseRegion(
                  cursor: _capabilities.allowsGeometry
                      ? SystemMouseCursors.move
                      : MouseCursor.defer,
                  child: Listener(
                    onPointerDown: (event) =>
                        _rememberPointerDown(event.position),
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 110),
                      decoration: BoxDecoration(
                        color: fill,
                        borderRadius: BorderRadius.circular(4),
                        border: Border.all(
                          color: invalid
                              ? const Color(0xFFE14B43)
                              : selected
                              ? _HallLayoutCanvasState._selectionColor
                              : const Color(0xFFD4D8DC),
                          width: selected ? 2 : 1,
                        ),
                        boxShadow: const [
                          BoxShadow(color: Color(0x10000000), blurRadius: 7),
                        ],
                      ),
                      child: Center(
                        child: Transform.rotate(
                          angle: -table.rotation - _canvasRotation,
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 6),
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  if (grouped) ...[
                                    const Icon(
                                      Icons.link,
                                      size: 14,
                                      color: Color(0xFF6D8DAC),
                                    ),
                                    const SizedBox(width: 4),
                                  ],
                                  if (_capabilities.showIdentifiers)
                                    Text(
                                      table.identifier,
                                      maxLines: 1,
                                      softWrap: false,
                                      style: TextStyle(
                                        fontWeight: FontWeight.w600,
                                        color: selected
                                            ? _HallLayoutCanvasState
                                                  ._selectionColor
                                            : const Color(0xFF6D7075),
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            if (_capabilities.allowsGeometry &&
                selected &&
                _controller.selectedTableIds.length == 1)
              ..._tableHandles(table),
          ],
        ),
      ),
    );
  }

  List<Widget> _tableHandles(LayoutTable table) => [
    Positioned(
      left: _HallLayoutCanvasState._objectMargin + table.width - 14,
      top: _HallLayoutCanvasState._objectMargin + table.height - 14,
      child: LayoutResizeHandle(
        key: ValueKey(LayoutEditorKeys.resize(table.id)),
        onStart: (position) =>
            _startResize(_ObjectKind.table, table.id, position),
        onUpdate: _onResizeUpdate,
        onEnd: _finishResize,
        onCancel: _cancelResize,
        onPointerDown: _rememberPointerDown,
      ),
    ),
    Positioned(
      left: _HallLayoutCanvasState._objectMargin + table.width / 2 - 14,
      top: _HallLayoutCanvasState._objectMargin - 44,
      child: LayoutRotationHandle(
        key: ValueKey(LayoutEditorKeys.rotate(table.id)),
        onStart: (position) =>
            _startRotation(_ObjectKind.table, table.id, position),
        onUpdate: _onRotationUpdate,
        onEnd: _finishRotation,
        onCancel: _cancelRotation,
      ),
    ),
  ];

  Widget _wall(LayoutWall wall) {
    final selected = _controller.selectedWallId == wall.id;
    return Positioned(
      left: wall.x + _canvasOffset.dx - _HallLayoutCanvasState._objectMargin,
      top: wall.y + _canvasOffset.dy - _HallLayoutCanvasState._objectMargin,
      width: wall.width + _HallLayoutCanvasState._objectMargin * 2,
      height: wall.height + _HallLayoutCanvasState._objectMargin * 2,
      child: Transform.rotate(
        angle: wall.rotation,
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            Positioned(
              left: _HallLayoutCanvasState._objectMargin,
              top: _HallLayoutCanvasState._objectMargin,
              width: wall.width,
              height: wall.height,
              child: GestureDetector(
                key: ValueKey(LayoutEditorKeys.wall(wall.id)),
                behavior: HitTestBehavior.opaque,
                dragStartBehavior: DragStartBehavior.down,
                onTapUp: (_) {
                  if (_capabilities.canSelect) _controller.selectWall(wall.id);
                },
                onSecondaryTapDown: _capabilities.allowsStructure
                    ? (details) => _showWallMenu(wall, details.globalPosition)
                    : null,
                onPanStart: _capabilities.allowsGeometry
                    ? (details) {
                        if (details.kind == PointerDeviceKind.mouse) {
                          _startDrag(
                            _ObjectKind.wall,
                            wall.id,
                            details.globalPosition,
                          );
                        }
                      }
                    : null,
                onPanUpdate: _onDragUpdate,
                onPanEnd: (_) => _finishDrag(),
                onPanCancel: _cancelDrag,
                onLongPressStart: _capabilities.allowsGeometry
                    ? (details) => _startDrag(
                        _ObjectKind.wall,
                        wall.id,
                        details.globalPosition,
                      )
                    : null,
                onLongPressMoveUpdate: _onLongPressMoveUpdate,
                onLongPressEnd: (_) => _finishDrag(),
                onLongPressCancel: _cancelDrag,
                child: MouseRegion(
                  cursor: _capabilities.allowsGeometry
                      ? SystemMouseCursors.move
                      : MouseCursor.defer,
                  child: Listener(
                    onPointerDown: (event) =>
                        _rememberPointerDown(event.position),
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: selected
                            ? _HallLayoutCanvasState._selectedWallFill
                            : _HallLayoutCanvasState._wallFill,
                        border: selected
                            ? Border.all(
                                color: _HallLayoutCanvasState._selectionColor,
                                width: 2,
                              )
                            : null,
                      ),
                    ),
                  ),
                ),
              ),
            ),
            if (_capabilities.allowsGeometry && selected) ...[
              Positioned(
                left: _HallLayoutCanvasState._objectMargin + wall.width - 14,
                top: _HallLayoutCanvasState._objectMargin + wall.height - 14,
                child: LayoutResizeHandle(
                  key: ValueKey(LayoutEditorKeys.wallResize(wall.id)),
                  onStart: (position) =>
                      _startResize(_ObjectKind.wall, wall.id, position),
                  onUpdate: _onResizeUpdate,
                  onEnd: _finishResize,
                  onCancel: _cancelResize,
                  onPointerDown: _rememberPointerDown,
                ),
              ),
              Positioned(
                left:
                    _HallLayoutCanvasState._objectMargin + wall.width / 2 - 14,
                top: _HallLayoutCanvasState._objectMargin - 44,
                child: LayoutRotationHandle(
                  key: ValueKey(LayoutEditorKeys.wallRotate(wall.id)),
                  onStart: (position) =>
                      _startRotation(_ObjectKind.wall, wall.id, position),
                  onUpdate: _onRotationUpdate,
                  onEnd: _finishRotation,
                  onCancel: _cancelRotation,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Color _statusFill(LayoutTableStatus status) => switch (status) {
    LayoutTableStatus.available => _HallLayoutCanvasState._neutralFill,
    LayoutTableStatus.waiting => const Color(0xFFFFF1B8),
    LayoutTableStatus.eating => const Color(0xFFDDF1D9),
  };
}
