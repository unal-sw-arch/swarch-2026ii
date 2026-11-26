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
    this.ordersVersion = 1,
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
    if (fields is Map && fields.keys.any((key) => key is! String)) return null;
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
    'order.created' ||
    'order.item_added' ||
    'order.item_updated' ||
    'order.item_removed' ||
    'order.delivered' ||
    'order.delivery_undone' ||
    'order.updated' ||
    'order.transferred' ||
    'order.payment_added' ||
    'order.accounts_changed' ||
    'order.account_paid' ||
    'order.closed' => OperationRealtimeEffect.orders,
    'table.created' ||
    'wall.created' ||
    'group.created' ||
    'table.deleted' ||
    'wall.deleted' ||
    'group.deleted' ||
    'group.member_added' ||
    'group.member_removed' => OperationRealtimeEffect.reload,
    'hall.hidden' ||
    'employee.removed' => OperationRealtimeEffect.clearSelection,
    _ => OperationRealtimeEffect.none,
  };

  /// Aplica campos parciales de geometría; `null` si no puede hacerse sin
  /// adivinar (evento de otro salón, entidad ausente o campo inválido).
  HallLayout? applyGeometry(HallLayout layout) {
    if (layout.hall.id != hallId) return null;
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
    if (fields.keys.any(
      (key) => !const {
        'identifier',
        'x',
        'y',
        'width',
        'height',
        'rotation',
      }.contains(key),
    )) {
      return null;
    }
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
        rotation == null ||
        width <= 0 ||
        height <= 0 ||
        rotation < 0 ||
        rotation >= 360) {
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
    if (fields.keys.any(
      (key) => !const {'x', 'y', 'width', 'height', 'rotation'}.contains(key),
    )) {
      return null;
    }
    final x = _pickDouble(fields, 'x', base.x);
    final y = _pickDouble(fields, 'y', base.y);
    final width = _pickDouble(fields, 'width', base.width);
    final height = _pickDouble(fields, 'height', base.height);
    final rotation = _pickDouble(fields, 'rotation', base.rotation);
    if (x == null ||
        y == null ||
        width == null ||
        height == null ||
        rotation == null ||
        width <= 0 ||
        height <= 0 ||
        rotation < 0 ||
        rotation >= 360) {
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
