part of '../admin_api.dart';

/// Salones para menús, empleados e historial: solo id y nombre.
///
/// Usa `OperationApi.halls()` y rellena las estadísticas con cero; esas
/// pantallas no las consumen.
Future<List<RoomSummary>> getOperationRooms(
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
