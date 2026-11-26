part of 'reports_api.dart';

/// Resumen agregado de un salón y un día UTC.
class ReportSummary {
  const ReportSummary({
    required this.hallId,
    required this.date,
    required this.orders,
    required this.total,
    this.tip = 0,
    required this.payments,
    required this.topProducts,
  });

  factory ReportSummary.fromJson(Map<String, dynamic> json) => ReportSummary(
    hallId: _positiveIntField(json, 'hallId'),
    date: _stringField(json, 'date'),
    orders: _nonNegativeIntField(json, 'orders'),
    total: _nonNegativeIntField(json, 'total'),
    tip: _optionalNonNegativeIntField(json, 'tip'),
    payments: ReportPayments.fromJson(_object(json['payments'])),
    topProducts: List.unmodifiable(
      _listField(
        json,
        'topProducts',
      ).map((value) => ReportTopProduct.fromJson(_object(value))),
    ),
  );

  final int hallId;
  final String date;
  final int orders;
  final int total;

  /// Suma de propinas del día, separada de [total].
  final int tip;

  final ReportPayments payments;
  final List<ReportTopProduct> topProducts;
}

/// Agregado de pagos del resumen.
class ReportPayments {
  const ReportPayments({
    required this.count,
    required this.total,
    required this.byMethod,
  });

  factory ReportPayments.fromJson(Map<String, dynamic> json) {
    final byMethod = <String, int>{};
    for (final entry in _object(json['byMethod']).entries) {
      final amount = entry.value;
      if (amount is! int || amount < 0) throw _invalidResponse();
      byMethod[entry.key] = amount;
    }
    return ReportPayments(
      count: _nonNegativeIntField(json, 'count'),
      total: _nonNegativeIntField(json, 'total'),
      byMethod: Map.unmodifiable(byMethod),
    );
  }

  final int count;
  final int total;
  final Map<String, int> byMethod;
}

/// Producto agregado del resumen, ordenado por el servidor.
class ReportTopProduct {
  const ReportTopProduct({
    required this.productId,
    required this.name,
    required this.quantity,
    required this.total,
  });

  factory ReportTopProduct.fromJson(Map<String, dynamic> json) {
    final quantity = _intField(json, 'quantity');
    if (quantity < 1) throw _invalidResponse();
    return ReportTopProduct(
      productId: _positiveIntField(json, 'productId'),
      name: _textField(json, 'name'),
      quantity: quantity,
      total: _nonNegativeIntField(json, 'total'),
    );
  }

  final int productId;
  final String name;
  final int quantity;
  final int total;
}

/// Resumen del panel para un periodo y rango de reportes.
///
/// `period` puede ser `minute`, `hour`, `day`, `month` o `year`; `range`
/// conserva el valor solicitado (el servidor lo ignora en `hour`). Los importes
/// y contadores son enteros no negativos.
class ReportOverview {
  const ReportOverview({
    required this.period,
    required this.range,
    required this.salesToday,
    this.tipToday = 0,
    required this.ordersToday,
    required this.averageTicket,
    required this.points,
    required this.topProduct,
    required this.categories,
  });

  factory ReportOverview.fromJson(Map<String, dynamic> json) {
    final topProductValue = json['topProduct'];
    final topProduct = topProductValue == null
        ? null
        : ReportOverviewProduct.fromJson(_object(topProductValue));
    return ReportOverview(
      period: _textField(json, 'period'),
      range: _nonNegativeIntField(json, 'range'),
      salesToday: _nonNegativeIntField(json, 'salesToday'),
      tipToday: _optionalNonNegativeIntField(json, 'tipToday'),
      ordersToday: _nonNegativeIntField(json, 'ordersToday'),
      averageTicket: _nonNegativeIntField(json, 'averageTicket'),
      points: List.unmodifiable(
        _listField(
          json,
          'points',
        ).map((value) => ReportOverviewPoint.fromJson(_object(value))),
      ),
      topProduct: topProduct,
      categories: List.unmodifiable(
        _listField(
          json,
          'categories',
        ).map((value) => ReportOverviewCategory.fromJson(_object(value))),
      ),
    );
  }

  final String period;
  final int range;
  final int salesToday;

  /// Propinas del día local actual, separadas de [salesToday].
  final int tipToday;

  final int ordersToday;
  final int averageTicket;
  final List<ReportOverviewPoint> points;
  final ReportOverviewProduct? topProduct;
  final List<ReportOverviewCategory> categories;
}

/// Punto de la serie de ingresos del resumen.
class ReportOverviewPoint {
  const ReportOverviewPoint({required this.label, required this.value});

  factory ReportOverviewPoint.fromJson(Map<String, dynamic> json) =>
      ReportOverviewPoint(
        label: _textField(json, 'label'),
        value: _nonNegativeIntField(json, 'value'),
      );

  final String label;
  final int value;
}

/// Producto más vendido del periodo, o `null` si no hubo ventas.
class ReportOverviewProduct {
  const ReportOverviewProduct({
    required this.name,
    required this.value,
    required this.quantity,
  });

  factory ReportOverviewProduct.fromJson(Map<String, dynamic> json) =>
      ReportOverviewProduct(
        name: _textField(json, 'name'),
        value: _nonNegativeIntField(json, 'value'),
        quantity: _nonNegativeIntField(json, 'quantity'),
      );

  final String name;
  final int value;
  final int quantity;
}

/// Agregado por categoría del resumen; la lista puede venir vacía.
class ReportOverviewCategory {
  const ReportOverviewCategory({required this.name, required this.value});

  factory ReportOverviewCategory.fromJson(Map<String, dynamic> json) =>
      ReportOverviewCategory(
        name: _textField(json, 'name'),
        value: _nonNegativeIntField(json, 'value'),
      );

  final String name;
  final int value;
}

/// Ventas cerradas recientes de un salón.
class HallSales {
  const HallSales({required this.hallId, required this.sales});

  factory HallSales.fromJson(Map<String, dynamic> json) {
    final hallId = _positiveIntField(json, 'hallId');
    final sales = List<ReportSale>.unmodifiable(
      _listField(
        json,
        'sales',
      ).map((value) => ReportSale.fromJson(_object(value))),
    );
    final orderIds = <int>{};
    for (final sale in sales) {
      if (sale.hallId != hallId || !orderIds.add(sale.orderId)) {
        throw _invalidResponse();
      }
    }
    return HallSales(hallId: hallId, sales: sales);
  }

  final int hallId;
  final List<ReportSale> sales;
}

/// Venta cerrada con el snapshot de pedido resumido para reportes.
class ReportSale {
  const ReportSale({
    required this.orderId,
    required this.hallId,
    required this.tableId,
    required this.external,
    required this.customerName,
    required this.closedAt,
    required this.total,
    this.tip = 0,
    required this.totalPaid,
    required this.payments,
  });

  factory ReportSale.fromJson(Map<String, dynamic> json) {
    final order = _object(json['order']);
    if (_stringField(order, 'status') != 'closed') throw _invalidResponse();
    final external = _boolField(order, 'external');
    final tableIdValue = order['tableId'];
    final tableId = tableIdValue == null
        ? null
        : (tableIdValue is int && tableIdValue > 0
              ? tableIdValue
              : throw _invalidResponse());
    if (external != (tableId == null)) throw _invalidResponse();
    final total = _nonNegativeIntField(json, 'total');
    if (_intField(order, 'total') != total) throw _invalidResponse();
    final totalPaid = _nonNegativeIntField(json, 'totalPaid');
    final payments = List<ReportSalePayment>.unmodifiable(
      _listField(
        json,
        'payments',
      ).map((value) => ReportSalePayment.fromJson(_object(value))),
    );
    // A closed zero-total order may have no payments; any other sale needs
    // payments whose amounts sum to `totalPaid` (checked below).
    if (payments.isEmpty && (total != 0 || totalPaid != 0)) {
      throw _invalidResponse();
    }
    var paid = 0;
    for (final payment in payments) {
      paid += payment.amount;
    }
    if (paid != totalPaid) throw _invalidResponse();
    return ReportSale(
      orderId: _positiveIntField(order, 'id'),
      hallId: _positiveIntField(order, 'hallId'),
      tableId: tableId,
      external: external,
      customerName: _optionalName(order['customerName'], maxLength: 80),
      closedAt: _utcDateField(order, 'closedAt'),
      total: total,
      tip: _optionalNonNegativeIntField(json, 'tip'),
      totalPaid: totalPaid,
      payments: payments,
    );
  }

  final int orderId;
  final int hallId;
  final int? tableId;
  final bool external;
  final String? customerName;
  final DateTime closedAt;
  final int total;

  /// Propina de la venta, separada de [total].
  final int tip;

  final int totalPaid;
  final List<ReportSalePayment> payments;
}

/// Pago de una venta tal como lo repite reportes.
class ReportSalePayment {
  const ReportSalePayment({required this.method, required this.amount});

  factory ReportSalePayment.fromJson(Map<String, dynamic> json) {
    final amount = _intField(json, 'amount');
    if (amount <= 0) throw _invalidResponse();
    return ReportSalePayment(
      method: _textField(json, 'method', maxLength: 40),
      amount: amount,
    );
  }

  final String method;
  final int amount;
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

int _positiveIntField(Map<String, dynamic> json, String key) {
  final value = _intField(json, key);
  if (value <= 0) throw _invalidResponse();
  return value;
}

int _nonNegativeIntField(Map<String, dynamic> json, String key) {
  final value = _intField(json, key);
  if (value < 0) throw _invalidResponse();
  return value;
}

/// Campo opcional que los snapshots y servidores antiguos omiten; ausente es 0.
int _optionalNonNegativeIntField(Map<String, dynamic> json, String key) {
  final value = json[key];
  if (value == null) return 0;
  if (value is! int || value < 0) throw _invalidResponse();
  return value;
}

String _stringField(Map<String, dynamic> json, String key) {
  final value = json[key];
  if (value is! String) throw _invalidResponse();
  return value;
}

String _textField(Map<String, dynamic> json, String key, {int? maxLength}) {
  final value = _stringField(json, key);
  if (value.trim().isEmpty || (maxLength != null && value.length > maxLength)) {
    throw _invalidResponse();
  }
  return value;
}

String? _optionalName(Object? value, {required int maxLength}) {
  if (value == null) return null;
  if (value is! String || value.trim().isEmpty || value.length > maxLength) {
    throw _invalidResponse();
  }
  return value;
}

bool _boolField(Map<String, dynamic> json, String key) {
  final value = json[key];
  if (value is! bool) throw _invalidResponse();
  return value;
}

DateTime _utcDateField(Map<String, dynamic> json, String key) {
  final value = json[key];
  final parsed = value is String && value.contains('T')
      ? DateTime.tryParse(value)
      : null;
  if (parsed == null) throw _invalidResponse();
  return parsed.toUtc();
}

ReportsApiException _invalidResponse() =>
    const ReportsApiException('INVALID_RESPONSE');
