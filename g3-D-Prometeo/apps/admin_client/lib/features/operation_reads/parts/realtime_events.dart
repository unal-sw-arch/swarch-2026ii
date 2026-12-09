import '../../../services/operation_api/operation_api.dart';

/// Efecto que la vista debe aplicar para un evento de operación.
enum OperationRealtimeEffect { none, geometry, reload, clearSelection, orders }

/// Evento de operación ya interpretado desde el envelope de realtime.
///
/// El transporte entrega el mapa sin validar el dominio; aquí se comprueban
/// `kind`, `hallId` y `layoutVersion` y se decide el efecto. La geometría
/// `table.updated`/`wall.updated` se aplica en memoria; el resto se repara con
/// una recarga HTTPS para no duplicar la lógica de altas, bajas y enlaces.
class OperationRealtimeEvent {
  const OperationRealtimeEvent({
    required this.kind,
    required this.hallId,
    required this.layoutVersion,
    required this.permissionsVersion,
    required this.ordersVersion,
    this.entityId,
    this.fields = const {},
  });

  static OperationRealtimeEvent? tryParse(Object? value) {
    if (value is! Map) return null;
    final kind = value['kind'];
    final hallId = value['hallId'];
    final layoutVersion = value['layoutVersion'];
    final permissionsVersion = value['permissionsVersion'];
    final ordersVersion = value['ordersVersion'];
    if (kind is! String ||
        hallId is! int ||
        hallId <= 0 ||
        layoutVersion is! int ||
        layoutVersion <= 0 ||
        permissionsVersion is! int ||
        permissionsVersion <= 0 ||
        ordersVersion is! int ||
        ordersVersion <= 0) {
      return null;
    }
    final entityId = value['entityId'];
    final fields = value['fields'];
    return OperationRealtimeEvent(
      kind: kind,
      hallId: hallId,
      layoutVersion: layoutVersion,
      permissionsVersion: permissionsVersion,
      ordersVersion: ordersVersion,
      entityId: entityId is int && entityId > 0 ? entityId : null,
      fields: fields is Map
          ? Map<String, dynamic>.from(fields)
          : const <String, dynamic>{},
    );
  }

  final String kind;
  final int hallId;
  final int layoutVersion;
  final int permissionsVersion;
  final int ordersVersion;
  final int? entityId;
  final Map<String, dynamic> fields;

  OperationRealtimeEffect get effect => switch (kind) {
    'table.updated' || 'wall.updated' => OperationRealtimeEffect.geometry,
    'table.created' ||
    'wall.created' ||
    'group.created' ||
    'table.deleted' ||
    'wall.deleted' ||
    'group.deleted' ||
    'group.member_added' ||
    'group.member_removed' => OperationRealtimeEffect.reload,
    'hall.hidden' ||
    'hall.shown' ||
    'employee.assigned' ||
    'employee.removed' => OperationRealtimeEffect.reload,
    'order.created' ||
    'order.item_added' ||
    'order.item_updated' ||
    'order.item_removed' ||
    'order.delivered' ||
    'order.transferred' ||
    'order.payment_added' ||
    'order.closed' => OperationRealtimeEffect.orders,
    _ => OperationRealtimeEffect.none,
  };

  /// Aplica campos parciales de geometría; `null` si no puede hacerse sin
  /// adivinar (evento de otro salón, entidad ausente o campo inválido).
  HallLayout? applyGeometry(HallLayout layout) {
    if (layout.hall.id != hallId) return null;
    const geometry = {'x', 'y', 'width', 'height', 'rotation'};
    final supported = kind == 'table.updated'
        ? {...geometry, 'identifier'}
        : geometry;
    if (fields.keys.any((key) => !supported.contains(key))) return null;
    final id = entityId;
    if (id == null) return null;
    if (kind == 'table.updated') {
      final index = layout.tables.indexWhere((table) => table.id == id);
      if (index < 0) return null;
      final table = _mergeTable(layout.tables[index], fields);
      return table == null ? null : layout.withTable(table);
    }
    if (kind == 'wall.updated') {
      final index = layout.walls.indexWhere((wall) => wall.id == id);
      if (index < 0) return null;
      final wall = _mergeWall(layout.walls[index], fields);
      return wall == null ? null : layout.withWall(wall);
    }
    return null;
  }

  HallTable? _mergeTable(HallTable base, Map<String, dynamic> fields) {
    final identifier = _pickString(fields, 'identifier', base.identifier);
    final x = _pickDouble(fields, 'x', base.x);
    final y = _pickDouble(fields, 'y', base.y);
    final width = _pickDouble(fields, 'width', base.width);
    final height = _pickDouble(fields, 'height', base.height);
    final rotation = _pickDouble(fields, 'rotation', base.rotation);
    if (identifier == null ||
        x == null ||
        y == null ||
        width == null ||
        height == null ||
        rotation == null) {
      return null;
    }
    return HallTable(
      id: base.id,
      identifier: identifier,
      x: x,
      y: y,
      width: width,
      height: height,
      rotation: rotation,
    );
  }

  HallWall? _mergeWall(HallWall base, Map<String, dynamic> fields) {
    final x = _pickDouble(fields, 'x', base.x);
    final y = _pickDouble(fields, 'y', base.y);
    final width = _pickDouble(fields, 'width', base.width);
    final height = _pickDouble(fields, 'height', base.height);
    final rotation = _pickDouble(fields, 'rotation', base.rotation);
    if (x == null ||
        y == null ||
        width == null ||
        height == null ||
        rotation == null) {
      return null;
    }
    return HallWall(
      id: base.id,
      x: x,
      y: y,
      width: width,
      height: height,
      rotation: rotation,
    );
  }

  String? _pickString(Map<String, dynamic> fields, String key, String current) {
    if (!fields.containsKey(key)) return current;
    final value = fields[key];
    return value is String ? value : null;
  }

  double? _pickDouble(Map<String, dynamic> fields, String key, double current) {
    if (!fields.containsKey(key)) return current;
    final value = fields[key];
    return value is num && value.isFinite ? value.toDouble() : null;
  }
}
