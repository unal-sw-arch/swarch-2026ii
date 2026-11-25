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
    required this.hall,
    required this.tables,
    required this.walls,
    required this.groups,
  });

  factory HallLayout.fromJson(Map<String, dynamic> json) => HallLayout(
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
  final List<HallTable> tables;
  final List<HallWall> walls;
  final List<HallGroup> groups;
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
