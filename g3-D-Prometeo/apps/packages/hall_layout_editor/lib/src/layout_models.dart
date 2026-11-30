import 'package:flutter/foundation.dart';

/// Estado operativo de una mesa dentro del lienzo.
///
/// El paquete no conoce pedidos ni backend: el cliente lo calcula y lo entrega
/// mediante `HallLayoutCanvas.statusOf`.
enum LayoutTableStatus { available, waiting, eating }

/// Mesa colocada en el salón. Coordenadas en unidades lógicas del lienzo; el
/// origen es libre y `rotation` se expresa en radianes.
@immutable
class LayoutTable {
  const LayoutTable({
    required this.id,
    required this.identifier,
    required this.x,
    required this.y,
    required this.width,
    required this.height,
    this.rotation = 0,
  });

  final int id;
  final String identifier;
  final double x;
  final double y;
  final double width;
  final double height;
  final double rotation;

  LayoutTable copyWith({
    int? id,
    String? identifier,
    double? x,
    double? y,
    double? width,
    double? height,
    double? rotation,
  }) => LayoutTable(
    id: id ?? this.id,
    identifier: identifier ?? this.identifier,
    x: x ?? this.x,
    y: y ?? this.y,
    width: width ?? this.width,
    height: height ?? this.height,
    rotation: rotation ?? this.rotation,
  );

  @override
  bool operator ==(Object other) =>
      other is LayoutTable &&
      other.id == id &&
      other.identifier == identifier &&
      other.x == x &&
      other.y == y &&
      other.width == width &&
      other.height == height &&
      other.rotation == rotation;

  @override
  int get hashCode =>
      Object.hash(id, identifier, x, y, width, height, rotation);

  @override
  String toString() =>
      'LayoutTable(id: $id, identifier: $identifier, x: $x, y: $y, '
      'width: $width, height: $height, rotation: $rotation)';
}

/// Pared decorativa del salón. No colisiona con las mesas: el editor antiguo
/// tampoco lo impedía y las paredes son referencia visual.
@immutable
class LayoutWall {
  const LayoutWall({
    required this.id,
    required this.x,
    required this.y,
    required this.width,
    required this.height,
    this.rotation = 0,
  });

  final int id;
  final double x;
  final double y;
  final double width;
  final double height;
  final double rotation;

  LayoutWall copyWith({
    int? id,
    double? x,
    double? y,
    double? width,
    double? height,
    double? rotation,
  }) => LayoutWall(
    id: id ?? this.id,
    x: x ?? this.x,
    y: y ?? this.y,
    width: width ?? this.width,
    height: height ?? this.height,
    rotation: rotation ?? this.rotation,
  );

  @override
  bool operator ==(Object other) =>
      other is LayoutWall &&
      other.id == id &&
      other.x == x &&
      other.y == y &&
      other.width == width &&
      other.height == height &&
      other.rotation == rotation;

  @override
  int get hashCode => Object.hash(id, x, y, width, height, rotation);

  @override
  String toString() =>
      'LayoutWall(id: $id, x: $x, y: $y, width: $width, '
      'height: $height, rotation: $rotation)';
}

/// Grupo lógico de mesas que se mueven juntas. El cliente conserva el
/// identificador visible y decide cuándo crearlo o eliminarlo.
@immutable
class LayoutGroup {
  const LayoutGroup({
    required this.id,
    required this.identifier,
    required this.tableIds,
  });

  final int id;
  final String identifier;
  final List<int> tableIds;

  LayoutGroup copyWith({int? id, String? identifier, List<int>? tableIds}) =>
      LayoutGroup(
        id: id ?? this.id,
        identifier: identifier ?? this.identifier,
        tableIds: tableIds ?? this.tableIds,
      );

  @override
  bool operator ==(Object other) =>
      other is LayoutGroup &&
      other.id == id &&
      other.identifier == identifier &&
      listEquals(other.tableIds, tableIds);

  @override
  int get hashCode => Object.hash(id, identifier, Object.hashAll(tableIds));

  @override
  String toString() =>
      'LayoutGroup(id: $id, identifier: $identifier, '
      'tableIds: $tableIds)';
}

/// Documento completo del salón. El cliente lo recibe del transporte nuevo y
/// lo entrega al lienzo; el paquete nunca lo construye desde HTTP.
@immutable
class LayoutDocument {
  const LayoutDocument({
    required this.hallId,
    required this.layoutVersion,
    required this.tables,
    required this.walls,
    required this.groups,
  });

  /// Documento vacío útil para pruebas y para el primer frame.
  factory LayoutDocument.empty({int hallId = 0, int layoutVersion = 0}) =>
      LayoutDocument(
        hallId: hallId,
        layoutVersion: layoutVersion,
        tables: const [],
        walls: const [],
        groups: const [],
      );

  final int hallId;
  final int layoutVersion;
  final List<LayoutTable> tables;
  final List<LayoutWall> walls;
  final List<LayoutGroup> groups;

  LayoutDocument copyWith({
    int? hallId,
    int? layoutVersion,
    List<LayoutTable>? tables,
    List<LayoutWall>? walls,
    List<LayoutGroup>? groups,
  }) => LayoutDocument(
    hallId: hallId ?? this.hallId,
    layoutVersion: layoutVersion ?? this.layoutVersion,
    tables: tables ?? this.tables,
    walls: walls ?? this.walls,
    groups: groups ?? this.groups,
  );

  @override
  bool operator ==(Object other) =>
      other is LayoutDocument &&
      other.hallId == hallId &&
      other.layoutVersion == layoutVersion &&
      listEquals(other.tables, tables) &&
      listEquals(other.walls, walls) &&
      listEquals(other.groups, groups);

  @override
  int get hashCode => Object.hash(
    hallId,
    layoutVersion,
    Object.hashAll(tables),
    Object.hashAll(walls),
    Object.hashAll(groups),
  );

  @override
  String toString() =>
      'LayoutDocument(hallId: $hallId, layoutVersion: $layoutVersion, '
      'tables: ${tables.length}, walls: ${walls.length}, '
      'groups: ${groups.length})';
}

/// Permisos que el cliente concede al editor. `readOnly` desactiva todo sin
/// importar los demás indicadores.
@immutable
class LayoutEditorCapabilities {
  const LayoutEditorCapabilities({
    this.canEditGeometry = true,
    this.canManageStructure = true,
    this.showStatusColors = true,
    this.showIdentifiers = true,
    this.readOnly = false,
  });

  /// Vista de solo lectura: sin arrastre, sin estructura y sin selección.
  ///
  /// Es la configuración recomendada para el operativo: conserva colores de
  /// estado y permite pan/zoom; al tocar una mesa el cliente recibe
  /// `onTableTap` para abrir el pedido.
  static const LayoutEditorCapabilities readOnlyView = LayoutEditorCapabilities(
    canEditGeometry: false,
    canManageStructure: false,
    readOnly: true,
  );

  /// Arrastrar, redimensionar y rotar.
  final bool canEditGeometry;

  /// Crear, borrar, agrupar, desagrupar, copiar y pegar.
  final bool canManageStructure;

  /// Colores por estado operativo; si es falso se usa un color neutro.
  final bool showStatusColors;

  /// Identificador visible sobre cada mesa.
  final bool showIdentifiers;

  /// Anula toda interacción de edición y selección.
  final bool readOnly;

  bool get canSelect => !readOnly && (canEditGeometry || canManageStructure);

  bool get allowsGeometry => !readOnly && canEditGeometry;

  bool get allowsStructure => !readOnly && canManageStructure;

  @override
  bool operator ==(Object other) =>
      other is LayoutEditorCapabilities &&
      other.canEditGeometry == canEditGeometry &&
      other.canManageStructure == canManageStructure &&
      other.showStatusColors == showStatusColors &&
      other.showIdentifiers == showIdentifiers &&
      other.readOnly == readOnly;

  @override
  int get hashCode => Object.hash(
    canEditGeometry,
    canManageStructure,
    showStatusColors,
    showIdentifiers,
    readOnly,
  );
}
