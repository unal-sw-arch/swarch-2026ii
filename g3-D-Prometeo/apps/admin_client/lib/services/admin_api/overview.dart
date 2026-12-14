part of '../admin_api.dart';

Future<AdminOverviewMetrics> getAdminOverview(
  String token, {
  String period = 'day',
  int range = 7,
  IdentityClient? identity,
}) async {
  try {
    final overview = await ReportsApi(
      token: token,
      identity: identity,
    ).overview(period: period, range: range);
    return AdminOverviewMetrics(
      salesToday: overview.salesToday,
      tipToday: overview.tipToday,
      ordersToday: overview.ordersToday,
      averageTicket: overview.averageTicket,
      points: List.unmodifiable(
        overview.points.map(
          (point) => AdminRevenuePoint(
            label: point.label,
            value: point.value.toDouble(),
          ),
        ),
      ),
      topProduct: overview.topProduct == null
          ? null
          : AdminTopProduct(
              name: overview.topProduct!.name,
              value: overview.topProduct!.value,
              quantity: overview.topProduct!.quantity,
            ),
      categories: List.unmodifiable(
        overview.categories.map(
          (category) => AdminCategoryMetric(
            name: category.name,
            value: category.value.toDouble(),
          ),
        ),
      ),
    );
  } on ReportsApiException catch (error) {
    throw AdminRegistrationException(error.code, statusCode: error.statusCode);
  }
}

Future<List<AdminActivity>> getAdminActivities(
  String token, {
  IdentityClient? identity,
}) async {
  try {
    final activities = await OperationApi(
      token: token,
      identity: identity,
    ).activities();
    return List.unmodifiable(
      activities.map(
        (activity) => AdminActivity(
          id: activity.id,
          author: activity.author,
          type: activity.type,
          modification: activity.modification,
          roomId: activity.hallId,
          createdAt: activity.createdAt,
        ),
      ),
    );
  } on OperationApiException catch (error) {
    throw AdminRegistrationException(error.code, statusCode: error.statusCode);
  }
}
