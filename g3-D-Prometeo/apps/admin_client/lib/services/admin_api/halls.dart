part of '../admin_api.dart';

Future<RoomLayoutModel> getRoomLayout({
  required String token,
  required int roomId,
}) async {
  final endpoint = getCloudApiBaseUri().resolve('/api/v1/halls/$roomId/layout');
  final response = await http
      .get(endpoint, headers: {'authorization': 'Bearer $token'})
      .timeout(const Duration(seconds: 8));
  final body = jsonDecode(response.body);
  if (response.statusCode != 200 || body is! Map<String, dynamic>) {
    throw AdminRegistrationException(
      'LAYOUT_LOAD_FAILED',
      statusCode: response.statusCode,
    );
  }
  return RoomLayoutModel.fromJson(body);
}

Future<List<RoomSummary>> getRooms(String token) async {
  final endpoint = getCloudApiBaseUri().resolve('/api/v1/halls');
  final response = await http
      .get(endpoint, headers: {'authorization': 'Bearer $token'})
      .timeout(const Duration(seconds: 8));
  final body = jsonDecode(response.body);
  if (response.statusCode != 200 ||
      body is! Map<String, dynamic> ||
      body['halls'] is! List) {
    throw AdminRegistrationException(
      'ROOMS_LOAD_FAILED',
      statusCode: response.statusCode,
    );
  }
  return (body['halls'] as List)
      .map((room) => RoomSummary.fromJson(room as Map<String, dynamic>))
      .toList();
}

Future<RoomSummary> createRoom({
  required String token,
  required String name,
}) async {
  final endpoint = getCloudApiBaseUri().resolve('/api/v1/admin/halls');
  final response = await http
      .post(
        endpoint,
        headers: _headers(token, mutation: true, json: true),
        body: jsonEncode({'name': name}),
      )
      .timeout(const Duration(seconds: 8));
  final body = jsonDecode(response.body);
  if (response.statusCode != 201 ||
      body is! Map<String, dynamic> ||
      body['room'] is! Map<String, dynamic>) {
    final code = body is Map<String, dynamic> && body['error'] is String
        ? body['error'] as String
        : 'ROOM_CREATE_FAILED';
    throw AdminRegistrationException(code, statusCode: response.statusCode);
  }
  return RoomSummary.fromJson(body['room'] as Map<String, dynamic>);
}

/// Salones del historial: solo id y nombre; las estadísticas no se usan.
///
/// Mantiene `getRooms` intacto para salones y empleados, que dependen de sus
/// estadísticas y de su ruta anterior.
Future<List<RoomSummary>> getHistoryRooms(
  String token, {
  IdentityClient? identity,
}) async {
  try {
    final halls = await OperationApi(token: token, identity: identity).halls();
    return List.unmodifiable(
      halls.map(
        (hall) => RoomSummary(
          id: hall.id,
          name: hall.name,
          tableCount: 0,
          orderCount: 0,
          totalSales: 0,
          averageSale: 0,
        ),
      ),
    );
  } on OperationApiException catch (error) {
    throw AdminRegistrationException(error.code, statusCode: error.statusCode);
  }
}

Future<AdminOrderHistorySummary> getOrderHistorySummary({
  required String token,
  required int roomId,
  IdentityClient? identity,
}) async {
  try {
    final summary = await OperationApi(
      token: token,
      identity: identity,
    ).historySummary(roomId);
    return AdminOrderHistorySummary(
      waiting: summary.waiting,
      eating: summary.eating,
      closed: summary.closed,
    );
  } on OperationApiException catch (error) {
    throw AdminRegistrationException(error.code, statusCode: error.statusCode);
  }
}

Future<List<AdminOrderHistoryEntry>> getOrderHistoryEntries({
  required String token,
  required int roomId,
  int limit = 50,
  IdentityClient? identity,
}) async {
  try {
    final history = await OperationApi(
      token: token,
      identity: identity,
    ).history(roomId, limit: limit, status: 'all');
    return List.unmodifiable(history.orders.map(_adminOrderHistoryEntry));
  } on OperationApiException catch (error) {
    throw AdminRegistrationException(error.code, statusCode: error.statusCode);
  }
}

AdminOrderHistoryEntry _adminOrderHistoryEntry(OperationOrder order) {
  final label = order.external
      ? (order.customerName ?? 'Pedido externo')
      : 'Mesa ${order.tableId ?? order.id}';
  return AdminOrderHistoryEntry(
    id: order.id,
    label: label,
    status: order.status.name,
    totalValue: order.total,
    paymentMethod: order.payments.isEmpty ? null : order.payments.last.method,
    updatedAt: order.closedAt ?? order.openedAt,
  );
}

Future<RoomLayoutModel> saveRoomLayout({
  required String token,
  required int roomId,
  required RoomLayoutModel layout,
}) async {
  final endpoint = getCloudApiBaseUri().resolve(
    '/api/v1/admin/halls/$roomId/layout',
  );
  final response = await http
      .put(
        endpoint,
        headers: _headers(token, mutation: true, json: true),
        body: jsonEncode(layout.toJson()),
      )
      .timeout(const Duration(seconds: 12));
  final body = jsonDecode(response.body);
  if (response.statusCode != 200 || body is! Map<String, dynamic>) {
    final code = body is Map<String, dynamic> && body['error'] is String
        ? body['error'] as String
        : 'LAYOUT_SAVE_FAILED';
    throw AdminRegistrationException(code, statusCode: response.statusCode);
  }
  return RoomLayoutModel.fromJson(body);
}
