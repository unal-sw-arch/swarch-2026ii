part of 'operation_api.dart';

class HallSummary {
  const HallSummary({
    required this.id,
    required this.name,
    required this.hidden,
  });

  factory HallSummary.fromJson(Map<String, dynamic> json) => HallSummary(
    id: _intField(json, 'id'),
    name: _stringField(json, 'name'),
    hidden: _boolField(json, 'hidden'),
  );

  final int id;
  final String name;
  final bool hidden;
}

class HallLayout {
  const HallLayout({
    required this.layoutVersion,
    required this.permissionsVersion,
    required this.hall,
    required this.tables,
    required this.walls,
    required this.groups,
  });

  factory HallLayout.fromJson(Map<String, dynamic> json) => HallLayout(
    layoutVersion: _positiveVersion(json, 'layoutVersion'),
    permissionsVersion: _positiveVersion(json, 'permissionsVersion'),
    hall: HallSummary.fromJson(_object(json['hall'])),
    tables: List.unmodifiable(
      _listField(
        json,
        'tables',
      ).map((value) => HallTable.fromJson(_object(value))),
    ),
    walls: List.unmodifiable(
      _listField(
        json,
        'walls',
      ).map((value) => HallWall.fromJson(_object(value))),
    ),
    groups: List.unmodifiable(
      _listField(
        json,
        'groups',
      ).map((value) => HallGroup.fromJson(_object(value))),
    ),
  );

  final HallSummary hall;
  final int layoutVersion;
  final int permissionsVersion;
  final List<HallTable> tables;
  final List<HallWall> walls;
  final List<HallGroup> groups;

  /// Replaces one table by id, keeping the rest of the layout untouched.
  HallLayout withTable(HallTable table) => HallLayout(
    layoutVersion: layoutVersion,
    permissionsVersion: permissionsVersion,
    hall: hall,
    tables: List.unmodifiable(
      tables.map((value) => value.id == table.id ? table : value),
    ),
    walls: walls,
    groups: groups,
  );

  /// Replaces one wall by id, keeping the rest of the layout untouched.
  HallLayout withWall(HallWall wall) => HallLayout(
    layoutVersion: layoutVersion,
    permissionsVersion: permissionsVersion,
    hall: hall,
    tables: tables,
    walls: List.unmodifiable(
      walls.map((value) => value.id == wall.id ? wall : value),
    ),
    groups: groups,
  );

  HallLayout atVersion(int version) => HallLayout(
    hall: hall,
    tables: tables,
    walls: walls,
    groups: groups,
    layoutVersion: version,
    permissionsVersion: permissionsVersion,
  );
}

class HallVersions {
  const HallVersions({
    required this.hallId,
    required this.layoutVersion,
    required this.permissionsVersion,
    required this.ordersVersion,
  });

  factory HallVersions.fromJson(Map<String, dynamic> json) => HallVersions(
    hallId: _positiveVersion(json, 'hallId'),
    layoutVersion: _positiveVersion(json, 'layoutVersion'),
    permissionsVersion: _positiveVersion(json, 'permissionsVersion'),
    ordersVersion: _positiveVersion(json, 'ordersVersion'),
  );

  final int hallId;
  final int layoutVersion;
  final int permissionsVersion;
  final int ordersVersion;
}

int _positiveVersion(Map<String, dynamic> json, String key) {
  final value = _intField(json, key);
  if (value <= 0) throw _invalidResponse();
  return value;
}

class HallTable {
  const HallTable({
    required this.id,
    required this.identifier,
    required this.x,
    required this.y,
    required this.width,
    required this.height,
    required this.rotation,
  });

  factory HallTable.fromJson(Map<String, dynamic> json) => HallTable(
    id: _intField(json, 'id'),
    identifier: _stringField(json, 'identifier'),
    x: _doubleField(json, 'x'),
    y: _doubleField(json, 'y'),
    width: _doubleField(json, 'width'),
    height: _doubleField(json, 'height'),
    rotation: _doubleField(json, 'rotation'),
  );

  final int id;
  final String identifier;
  final double x;
  final double y;
  final double width;
  final double height;
  final double rotation;
}

class HallWall {
  const HallWall({
    required this.id,
    required this.x,
    required this.y,
    required this.width,
    required this.height,
    required this.rotation,
  });

  factory HallWall.fromJson(Map<String, dynamic> json) => HallWall(
    id: _intField(json, 'id'),
    x: _doubleField(json, 'x'),
    y: _doubleField(json, 'y'),
    width: _doubleField(json, 'width'),
    height: _doubleField(json, 'height'),
    rotation: _doubleField(json, 'rotation'),
  );

  final int id;
  final double x;
  final double y;
  final double width;
  final double height;
  final double rotation;
}

/// Resultado 200 de un PATCH parcial de geometría de mesa.
class TableGeometryUpdate {
  const TableGeometryUpdate({required this.table, required this.layoutVersion});

  factory TableGeometryUpdate.fromJson(Map<String, dynamic> json) =>
      TableGeometryUpdate(
        table: HallTable.fromJson(_object(json['table'])),
        layoutVersion: _intField(json, 'layoutVersion'),
      );

  final HallTable table;
  final int layoutVersion;
}

/// Resultado 200 de un PATCH parcial de geometría de pared.
class WallGeometryUpdate {
  const WallGeometryUpdate({required this.wall, required this.layoutVersion});

  factory WallGeometryUpdate.fromJson(Map<String, dynamic> json) =>
      WallGeometryUpdate(
        wall: HallWall.fromJson(_object(json['wall'])),
        layoutVersion: _intField(json, 'layoutVersion'),
      );

  final HallWall wall;
  final int layoutVersion;
}

class HallGroup {
  const HallGroup({
    required this.id,
    required this.visibleIdentifier,
    required this.tableIds,
  });

  factory HallGroup.fromJson(Map<String, dynamic> json) => HallGroup(
    id: _intField(json, 'id'),
    visibleIdentifier: _stringField(json, 'visibleIdentifier'),
    tableIds: List.unmodifiable(
      _listField(json, 'tableIds').map((value) {
        if (value is! int) throw _invalidResponse();
        return value;
      }),
    ),
  );

  final int id;
  final String visibleIdentifier;
  final List<int> tableIds;
}

/// Entrada del registro de actividad administrativa.
class ActivityEntry {
  const ActivityEntry({
    required this.id,
    required this.authorId,
    required this.author,
    required this.type,
    required this.modification,
    required this.hallId,
    required this.createdAt,
  });

  factory ActivityEntry.fromJson(Map<String, dynamic> json) {
    final hallIdValue = json['hallId'];
    final hallId = hallIdValue == null
        ? null
        : (hallIdValue is int && hallIdValue > 0
              ? hallIdValue
              : throw _invalidResponse());
    final createdAtValue = json['createdAt'];
    final createdAt = createdAtValue is String && createdAtValue.contains('T')
        ? DateTime.tryParse(createdAtValue)
        : null;
    if (createdAt == null) throw _invalidResponse();
    return ActivityEntry(
      id: _positiveIntField(json, 'id'),
      authorId: _positiveIntField(json, 'authorId'),
      author: _nonEmptyStringField(json, 'author'),
      type: _nonEmptyStringField(json, 'type'),
      modification: _nonEmptyStringField(json, 'modification'),
      hallId: hallId,
      createdAt: createdAt.toUtc(),
    );
  }

  final int id;
  final int authorId;
  final String author;
  final String type;
  final String modification;
  final int? hallId;
  final DateTime createdAt;
}

Map<String, dynamic> _object(Object? value) {
  if (value is! Map<String, dynamic>) throw _invalidResponse();
  return value;
}

List<Object?> _listField(Map<String, dynamic> json, String key) {
  final value = json[key];
  if (value is! List) throw _invalidResponse();
  return value;
}

int _intField(Map<String, dynamic> json, String key) {
  final value = json[key];
  if (value is! int) throw _invalidResponse();
  return value;
}

double _doubleField(Map<String, dynamic> json, String key) {
  final value = json[key];
  if (value is! num) throw _invalidResponse();
  return value.toDouble();
}

String _stringField(Map<String, dynamic> json, String key) {
  final value = json[key];
  if (value is! String) throw _invalidResponse();
  return value;
}

bool _boolField(Map<String, dynamic> json, String key) {
  final value = json[key];
  if (value is! bool) throw _invalidResponse();
  return value;
}

OperationApiException _invalidResponse() =>
    const OperationApiException('INVALID_RESPONSE');
