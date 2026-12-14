import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/foundation.dart';

import 'layout_geometry.dart';
import 'layout_models.dart';

/// Fase actual de una interacción directa sobre el lienzo.
enum LayoutInteraction {
  idle,
  objectPressed,
  draggingTable,
  magnetPreview,
  resizingTable,
  rotatingTable,
  movingWall,
  resizingWall,
  rotatingWall,
}

/// Estado y reglas del editor visual.
///
/// Mantiene dos documentos:
/// - `baseDocument`: el último documento aceptado por el padre.
/// - `document`: copia de trabajo con los cambios optimistas del arrastre,
///   redimensionado o rotación en curso.
///
/// El controlador no guarda nada. El widget llama a los callbacks del cliente y
/// solo promueve la copia de trabajo a base cuando el callback termina bien.
class LayoutEditorController extends ChangeNotifier {
  LayoutEditorController({required LayoutDocument document})
    : _base = document,
      _tables = List.of(document.tables),
      _walls = List.of(document.walls),
      _groups = List.of(document.groups);

  LayoutDocument _base;
  List<LayoutTable> _tables;
  List<LayoutWall> _walls;
  List<LayoutGroup> _groups;
  Set<int> _selectedTableIds = <int>{};
  int? _selectedWallId;
  LayoutInteraction _interaction = LayoutInteraction.idle;
  bool _invalidPlacement = false;
  LayoutDocument? _pendingDocument;

  final Map<int, LayoutTable> _tableOrigins = <int, LayoutTable>{};
  LayoutTable? _resizeOrigin;
  LayoutTable? _rotationOrigin;
  LayoutWall? _wallMoveOrigin;
  LayoutWall? _wallResizeOrigin;
  LayoutWall? _wallRotationOrigin;

  /// Último documento confirmado por el padre.
  LayoutDocument get baseDocument => _base;

  /// Documento de trabajo, con cambios optimistas si hay interacción.
  LayoutDocument get document => LayoutDocument(
    hallId: _base.hallId,
    layoutVersion: _base.layoutVersion,
    tables: List.unmodifiable(_tables),
    walls: List.unmodifiable(_walls),
    groups: List.unmodifiable(_groups),
  );

  List<LayoutTable> get tables => List.unmodifiable(_tables);
  List<LayoutWall> get walls => List.unmodifiable(_walls);
  List<LayoutGroup> get groups => List.unmodifiable(_groups);

  Set<int> get selectedTableIds => Set.unmodifiable(_selectedTableIds);
  int? get selectedWallId => _selectedWallId;
  LayoutInteraction get interaction => _interaction;
  bool get invalidPlacement => _invalidPlacement;
  bool get isInteracting => _interaction != LayoutInteraction.idle;
  bool get hasPendingDocument => _pendingDocument != null;

  bool get hasSelection =>
      _selectedTableIds.isNotEmpty || _selectedWallId != null;

  LayoutTable? get selectedTable => _selectedTableIds.length == 1
      ? tableById(_selectedTableIds.single)
      : null;

  LayoutWall? get selectedWall =>
      _selectedWallId == null ? null : wallById(_selectedWallId!);

  bool get canGroupSelected => _selectedTableIds.length >= 2;

  bool get canUngroupSelected =>
      _selectedTableIds.any((id) => groupForTable(id) != null);

  LayoutTable? tableById(int id) {
    for (final table in _tables) {
      if (table.id == id) return table;
    }
    return null;
  }

  LayoutWall? wallById(int id) {
    for (final wall in _walls) {
      if (wall.id == id) return wall;
    }
    return null;
  }

  LayoutGroup? groupForTable(int tableId) {
    for (final group in _groups) {
      if (group.tableIds.contains(tableId)) return group;
    }
    return null;
  }

  Rect get contentBounds {
    Rect? result;
    for (final table in _tables) {
      final bounds = LayoutGeometry.tableBounds(table);
      result = result?.expandToInclude(bounds) ?? bounds;
    }
    for (final wall in _walls) {
      final bounds = LayoutGeometry.wallBounds(wall);
      result = result?.expandToInclude(bounds) ?? bounds;
    }
    return result ?? const Rect.fromLTWH(-200, -150, 400, 300);
  }

  /// Aplica un documento nuevo del padre sin pisar una interacción activa.
  ///
  /// Devuelve `true` si se aplicó de inmediato. Si hay arrastre, resize o
  /// rotación en curso, el documento queda pendiente y
  /// [flushPendingDocument] lo aplica al terminar.
  bool syncDocument(LayoutDocument next) {
    if (isInteracting) {
      _pendingDocument = next;
      return false;
    }
    _applyDocument(next, keepSelection: true);
    return true;
  }

  /// Aplica el documento que llegó durante una interacción.
  bool flushPendingDocument() {
    final pending = _pendingDocument;
    if (pending == null || isInteracting) return false;
    _pendingDocument = null;
    _applyDocument(pending, keepSelection: true);
    return true;
  }

  /// El padre confirmó el estado de trabajo; pasa a ser la base para revertir.
  void markPersisted() {
    if (_pendingDocument != null) return;
    _base = document;
  }

  /// Vuelve al último documento confirmado conservando la selección posible.
  void revertToBase() {
    _tableOrigins.clear();
    _resizeOrigin = null;
    _rotationOrigin = null;
    _wallMoveOrigin = null;
    _wallResizeOrigin = null;
    _wallRotationOrigin = null;
    _interaction = LayoutInteraction.idle;
    _invalidPlacement = false;
    _applyDocument(_base, keepSelection: true);
  }

  void _applyDocument(LayoutDocument next, {required bool keepSelection}) {
    _base = next;
    _tables = List.of(next.tables);
    _walls = List.of(next.walls);
    _groups = List.of(next.groups);
    _interaction = LayoutInteraction.idle;
    _invalidPlacement = false;
    _tableOrigins.clear();
    _resizeOrigin = null;
    _rotationOrigin = null;
    _wallMoveOrigin = null;
    _wallResizeOrigin = null;
    _wallRotationOrigin = null;
    if (keepSelection) {
      final tableIds = _tables.map((table) => table.id).toSet();
      _selectedTableIds = _selectedTableIds.where(tableIds.contains).toSet();
      final wallIds = _walls.map((wall) => wall.id).toSet();
      if (_selectedWallId != null && !wallIds.contains(_selectedWallId)) {
        _selectedWallId = null;
      }
    } else {
      _selectedTableIds = <int>{};
      _selectedWallId = null;
    }
    notifyListeners();
  }

  // ---------------------------------------------------------------------------
  // Selección
  // ---------------------------------------------------------------------------

  void selectTable(int id) {
    if (tableById(id) == null) return;
    _selectedTableIds = <int>{id};
    _selectedWallId = null;
    _invalidPlacement = false;
    notifyListeners();
  }

  void toggleTableSelection(int id) {
    if (tableById(id) == null) return;
    _selectedWallId = null;
    final next = Set<int>.of(_selectedTableIds);
    if (!next.remove(id)) next.add(id);
    _selectedTableIds = next;
    _invalidPlacement = false;
    notifyListeners();
  }

  void selectWall(int id) {
    if (wallById(id) == null) return;
    _selectedWallId = id;
    _selectedTableIds = <int>{};
    _invalidPlacement = false;
    notifyListeners();
  }

  void clearSelection() {
    if (!hasSelection && !_invalidPlacement) return;
    _selectedTableIds = <int>{};
    _selectedWallId = null;
    _invalidPlacement = false;
    notifyListeners();
  }

  // ---------------------------------------------------------------------------
  // Arrastre de mesas
  // ---------------------------------------------------------------------------

  void pressObject() {
    if (_interaction != LayoutInteraction.idle) return;
    _interaction = LayoutInteraction.objectPressed;
    notifyListeners();
  }

  void cancelObjectPress() {
    if (_interaction != LayoutInteraction.objectPressed) return;
    _interaction = LayoutInteraction.idle;
    notifyListeners();
  }

  void beginMove(int tableId) {
    final group = groupForTable(tableId);
    final ids = group == null ? <int>{tableId} : group.tableIds.toSet();
    final origins = <int, LayoutTable>{};
    for (final table in _tables) {
      if (ids.contains(table.id)) origins[table.id] = table;
    }
    if (origins.isEmpty) return;
    _tableOrigins
      ..clear()
      ..addAll(origins);
    _selectedTableIds = origins.keys.toSet();
    _selectedWallId = null;
    _interaction = LayoutInteraction.draggingTable;
    _invalidPlacement = false;
    notifyListeners();
  }

  /// Aplica el desplazamiento acumulado desde el inicio del arrastre.
  void moveBy(Offset delta) {
    if (_tableOrigins.isEmpty) return;
    final movingIds = _tableOrigins.keys.toSet();
    final stationaryTables = _tables.where(
      (table) => !movingIds.contains(table.id),
    );
    final proposed = _tableOrigins.values
        .map(
          (table) =>
              table.copyWith(x: table.x + delta.dx, y: table.y + delta.dy),
        )
        .toList();
    final correction = _snapMoving(
      proposed.map(LayoutGeometry.tableBounds),
      otherTables: stationaryTables,
    );
    final adjusted = delta + correction;
    final moved = _tableOrigins.values
        .map(
          (table) => table.copyWith(
            x: table.x + adjusted.dx,
            y: table.y + adjusted.dy,
          ),
        )
        .toList();
    _replaceTables(moved);
    _invalidPlacement = _collides(moved, movingIds);
    _interaction = correction == Offset.zero
        ? LayoutInteraction.draggingTable
        : LayoutInteraction.magnetPreview;
    notifyListeners();
  }

  /// Mesas cuyo resultado debe persistirse; vacío si no hubo cambio o la
  /// colocación era inválida (en ese caso se revierte).
  List<LayoutTable> endMove() {
    if (_tableOrigins.isEmpty) return const [];
    final changed = <LayoutTable>[];
    if (_invalidPlacement) {
      _replaceTables(_tableOrigins.values.toList());
    } else {
      for (final table in _tables) {
        final origin = _tableOrigins[table.id];
        if (origin != null && origin != table) changed.add(table);
      }
    }
    _tableOrigins.clear();
    _invalidPlacement = false;
    _interaction = LayoutInteraction.idle;
    notifyListeners();
    return changed;
  }

  void cancelMove() {
    if (_tableOrigins.isEmpty) return;
    _replaceTables(_tableOrigins.values.toList());
    _tableOrigins.clear();
    _invalidPlacement = false;
    _interaction = LayoutInteraction.idle;
    notifyListeners();
  }

  void _replaceTables(List<LayoutTable> replacements) {
    final byId = {for (final table in replacements) table.id: table};
    _tables = [for (final table in _tables) byId[table.id] ?? table];
  }

  bool _collides(List<LayoutTable> moving, Set<int> movingIds) {
    final stationary = _tables.where((table) => !movingIds.contains(table.id));
    for (final first in moving) {
      for (final second in stationary) {
        if (LayoutGeometry.tablesCollide(first, second)) return true;
      }
    }
    return false;
  }

  Offset _snapMoving(
    Iterable<Rect> movingBounds, {
    Iterable<LayoutTable> otherTables = const [],
    LayoutWall? otherWall,
  }) {
    Rect? union;
    for (final bounds in movingBounds) {
      union = union?.expandToInclude(bounds) ?? bounds;
    }
    if (union == null) return Offset.zero;
    final others = <Rect>[
      for (final table in otherTables) LayoutGeometry.tableBounds(table),
      for (final wall in _walls)
        if (wall.id != otherWall?.id) LayoutGeometry.wallBounds(wall),
    ];
    return LayoutGeometry.snapCorrection(moving: union, others: others);
  }

  // ---------------------------------------------------------------------------
  // Redimensionado de mesas
  // ---------------------------------------------------------------------------

  void beginResize(int tableId) {
    final table = tableById(tableId);
    if (table == null) return;
    _resizeOrigin = table;
    _selectedTableIds = <int>{tableId};
    _selectedWallId = null;
    _interaction = LayoutInteraction.resizingTable;
    _invalidPlacement = false;
    notifyListeners();
  }

  /// [delta] está expresado en los ejes locales del objeto.
  void resizeBy(Offset delta) {
    final origin = _resizeOrigin;
    if (origin == null) return;
    final width = math.max(
      LayoutGeometry.minimumTableSize,
      origin.width + delta.dx,
    );
    final height = math.max(
      LayoutGeometry.minimumTableSize,
      origin.height + delta.dy,
    );
    final position = LayoutGeometry.resizedTopLeft(
      x: origin.x,
      y: origin.y,
      oldWidth: origin.width,
      oldHeight: origin.height,
      newWidth: width,
      newHeight: height,
      rotation: origin.rotation,
    );
    final resized = origin.copyWith(
      x: position.dx,
      y: position.dy,
      width: width,
      height: height,
    );
    _replaceTables([resized]);
    _invalidPlacement = _collides([resized], {origin.id});
    notifyListeners();
  }

  LayoutTable? endResize() {
    final origin = _resizeOrigin;
    if (origin == null) return null;
    _resizeOrigin = null;
    _interaction = LayoutInteraction.idle;
    if (_invalidPlacement) {
      _replaceTables([origin]);
      _invalidPlacement = false;
      notifyListeners();
      return null;
    }
    final resized = tableById(origin.id);
    notifyListeners();
    return resized == null || resized == origin ? null : resized;
  }

  void cancelResize() {
    final origin = _resizeOrigin;
    if (origin == null) return;
    _replaceTables([origin]);
    _resizeOrigin = null;
    _invalidPlacement = false;
    _interaction = LayoutInteraction.idle;
    notifyListeners();
  }

  // ---------------------------------------------------------------------------
  // Rotación de mesas
  // ---------------------------------------------------------------------------

  void beginTableRotation(int tableId) {
    final table = tableById(tableId);
    if (table == null) return;
    _rotationOrigin = table;
    _selectedTableIds = <int>{tableId};
    _selectedWallId = null;
    _interaction = LayoutInteraction.rotatingTable;
    _invalidPlacement = false;
    notifyListeners();
  }

  /// [pointer] es la posición absoluta del cursor en coordenadas del documento.
  void rotateTableToward(int tableId, Offset pointer) {
    final current = tableById(tableId);
    if (current == null) return;
    final center = Offset(
      current.x + current.width / 2,
      current.y + current.height / 2,
    );
    final angle = LayoutGeometry.angleToward(center, pointer);
    if (angle == null) return;
    final rotated = current.copyWith(rotation: LayoutGeometry.snapAngle(angle));
    if (_collides([rotated], {tableId})) {
      _invalidPlacement = true;
      notifyListeners();
      return;
    }
    _invalidPlacement = false;
    _replaceTables([rotated]);
    notifyListeners();
  }

  LayoutTable? endTableRotation() {
    final origin = _rotationOrigin;
    if (origin == null) return null;
    _rotationOrigin = null;
    _interaction = LayoutInteraction.idle;
    if (_invalidPlacement) {
      _replaceTables([origin]);
      _invalidPlacement = false;
      notifyListeners();
      return null;
    }
    final rotated = tableById(origin.id);
    notifyListeners();
    return rotated == null || rotated == origin ? null : rotated;
  }

  void cancelTableRotation() {
    final origin = _rotationOrigin;
    if (origin == null) return;
    _replaceTables([origin]);
    _rotationOrigin = null;
    _invalidPlacement = false;
    _interaction = LayoutInteraction.idle;
    notifyListeners();
  }

  // ---------------------------------------------------------------------------
  // Paredes
  // ---------------------------------------------------------------------------

  void beginWallMove(int wallId) {
    final wall = wallById(wallId);
    if (wall == null) return;
    _wallMoveOrigin = wall;
    _selectedWallId = wallId;
    _selectedTableIds = <int>{};
    _interaction = LayoutInteraction.movingWall;
    _invalidPlacement = false;
    notifyListeners();
  }

  void moveWallBy(Offset delta) {
    final origin = _wallMoveOrigin;
    if (origin == null) return;
    final proposed = origin.copyWith(
      x: origin.x + delta.dx,
      y: origin.y + delta.dy,
    );
    final correction = _snapMoving(
      [LayoutGeometry.wallBounds(proposed)],
      otherTables: _tables,
      otherWall: origin,
    );
    final adjusted = delta + correction;
    _replaceWalls([
      proposed.copyWith(x: origin.x + adjusted.dx, y: origin.y + adjusted.dy),
    ]);
    _interaction = correction == Offset.zero
        ? LayoutInteraction.movingWall
        : LayoutInteraction.magnetPreview;
    notifyListeners();
  }

  LayoutWall? endWallMove() {
    final origin = _wallMoveOrigin;
    if (origin == null) return null;
    _wallMoveOrigin = null;
    _interaction = LayoutInteraction.idle;
    _invalidPlacement = false;
    final moved = wallById(origin.id);
    notifyListeners();
    return moved == null || moved == origin ? null : moved;
  }

  void cancelWallMove() {
    final origin = _wallMoveOrigin;
    if (origin == null) return;
    _replaceWalls([origin]);
    _wallMoveOrigin = null;
    _invalidPlacement = false;
    _interaction = LayoutInteraction.idle;
    notifyListeners();
  }

  void beginWallResize(int wallId) {
    final wall = wallById(wallId);
    if (wall == null) return;
    _wallResizeOrigin = wall;
    _selectedWallId = wallId;
    _selectedTableIds = <int>{};
    _interaction = LayoutInteraction.resizingWall;
    _invalidPlacement = false;
    notifyListeners();
  }

  void resizeWallBy(Offset delta) {
    final origin = _wallResizeOrigin;
    if (origin == null) return;
    final width = math.max(
      LayoutGeometry.minimumWallSize,
      origin.width + delta.dx,
    );
    final height = math.max(
      LayoutGeometry.minimumWallSize,
      origin.height + delta.dy,
    );
    final position = LayoutGeometry.resizedTopLeft(
      x: origin.x,
      y: origin.y,
      oldWidth: origin.width,
      oldHeight: origin.height,
      newWidth: width,
      newHeight: height,
      rotation: origin.rotation,
    );
    _replaceWalls([
      origin.copyWith(
        x: position.dx,
        y: position.dy,
        width: width,
        height: height,
      ),
    ]);
    notifyListeners();
  }

  LayoutWall? endWallResize() {
    final origin = _wallResizeOrigin;
    if (origin == null) return null;
    _wallResizeOrigin = null;
    _interaction = LayoutInteraction.idle;
    final resized = wallById(origin.id);
    notifyListeners();
    return resized == null || resized == origin ? null : resized;
  }

  void cancelWallResize() {
    final origin = _wallResizeOrigin;
    if (origin == null) return;
    _replaceWalls([origin]);
    _wallResizeOrigin = null;
    _invalidPlacement = false;
    _interaction = LayoutInteraction.idle;
    notifyListeners();
  }

  void beginWallRotation(int wallId) {
    final wall = wallById(wallId);
    if (wall == null) return;
    _wallRotationOrigin = wall;
    _selectedWallId = wallId;
    _selectedTableIds = <int>{};
    _interaction = LayoutInteraction.rotatingWall;
    _invalidPlacement = false;
    notifyListeners();
  }

  void rotateWallToward(int wallId, Offset pointer) {
    final current = wallById(wallId);
    if (current == null) return;
    final center = Offset(
      current.x + current.width / 2,
      current.y + current.height / 2,
    );
    final angle = LayoutGeometry.angleToward(center, pointer);
    if (angle == null) return;
    _replaceWalls([
      current.copyWith(rotation: LayoutGeometry.snapAngle(angle)),
    ]);
    notifyListeners();
  }

  LayoutWall? endWallRotation() {
    final origin = _wallRotationOrigin;
    if (origin == null) return null;
    _wallRotationOrigin = null;
    _interaction = LayoutInteraction.idle;
    final rotated = wallById(origin.id);
    notifyListeners();
    return rotated == null || rotated == origin ? null : rotated;
  }

  void cancelWallRotation() {
    final origin = _wallRotationOrigin;
    if (origin == null) return;
    _replaceWalls([origin]);
    _wallRotationOrigin = null;
    _interaction = LayoutInteraction.idle;
    notifyListeners();
  }

  void _replaceWalls(List<LayoutWall> replacements) {
    final byId = {for (final wall in replacements) wall.id: wall};
    _walls = [for (final wall in _walls) byId[wall.id] ?? wall];
  }
}
