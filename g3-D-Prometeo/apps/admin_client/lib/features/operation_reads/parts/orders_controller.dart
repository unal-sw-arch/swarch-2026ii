import 'dart:async';

import '../../../services/operation_api/operation_api.dart';
import 'recovery_controller.dart';
import 'realtime_events.dart';

/// Estado de pedidos y productos del salón seleccionado.
///
/// HTTPS es la fuente de verdad: el snapshot versionado se lee al abrir, tras
/// `subscribed` y cada 30 s. Los eventos de pedido se aplican solo si son
/// consecutivos; un hueco fuerza un nuevo snapshot. Las respuestas de las
/// mutaciones se reflejan de inmediato y el evento posterior confirma.
class OrdersController {
  OrdersController({
    required this.api,
    required this.onState,
    required this.onSelectionLost,
    RecoveryScheduler? schedule,
  }) : _schedule = schedule ?? Timer.new;

  final OperationApi api;
  final void Function() onState;
  final void Function() onSelectionLost;
  final RecoveryScheduler _schedule;

  int? _hall;
  int _generation = 0;
  int? _ordersVersion;
  List<OperationOrder> _orders = const [];
  List<HallProduct> _products = const [];
  List<OperationOrder> _history = const [];
  int _historyRequest = 0;
  Timer? _poll;
  bool _disposed = false;
  bool _loading = false;
  bool _pendingReload = false;
  bool _historyLoading = false;
  bool _subscriptionValidated = false;
  bool _permissionsBlocked = false;
  bool _stopped = false;
  bool syncing = false;
  Object? error;
  Object? _historyError;

  int? get hallId => _hall;
  int? get ordersVersion => _permissionsBlocked ? null : _ordersVersion;
  List<OperationOrder> get orders => _permissionsBlocked ? const [] : _orders;
  List<HallProduct> get products => _permissionsBlocked ? const [] : _products;
  List<OperationOrder> get historyOrders =>
      _permissionsBlocked ? const [] : _history;
  bool get historyLoading => _permissionsBlocked ? false : _historyLoading;
  Object? get historyError => _permissionsBlocked ? null : _historyError;
  bool get permissionsBlocked => _permissionsBlocked;
  bool get live =>
      _subscriptionValidated &&
      !_permissionsBlocked &&
      !_stopped &&
      !syncing &&
      error == null &&
      _ordersVersion != null;

  void select(int hallId) {
    if (_disposed || hallId <= 0) return;
    clear();
    _hall = hallId;
    syncing = true;
    _notify();
    unawaited(reload());
    _schedulePoll();
  }

  void clear() {
    _generation++;
    _cancelHistory();
    _poll?.cancel();
    _hall = null;
    _ordersVersion = null;
    _orders = const [];
    _products = const [];
    _loading = false;
    _pendingReload = false;
    _subscriptionValidated = false;
    _permissionsBlocked = false;
    _stopped = false;
    syncing = false;
    error = null;
    _notify();
  }

  void disconnected() {
    if (_disposed) return;
    _subscriptionValidated = false;
    _notify();
  }

  /// Confirma la suscripción del salón y recarga snapshot y productos.
  void subscribed(int hallId) {
    if (_disposed || hallId != _hall) return;
    _subscriptionValidated = true;
    unawaited(reload());
  }

  /// Oculta pedidos y productos hasta que una suscripción válida los repare.
  void permissionsUnavailable() {
    if (_disposed || _hall == null) return;
    _permissionsBlocked = true;
    _subscriptionValidated = false;
    _cancelHistory();
    syncing = true;
    _notify();
  }

  /// 4401: deja de sondear y descarta el estado operativo.
  void authenticationRequired() {
    if (_disposed) return;
    _generation++;
    _cancelHistory();
    _stopped = true;
    _poll?.cancel();
    _hall = null;
    _ordersVersion = null;
    _orders = const [];
    _products = const [];
    _loading = false;
    _pendingReload = false;
    _subscriptionValidated = false;
    _permissionsBlocked = false;
    syncing = false;
    error = null;
    _notify();
  }

  void event(OperationRealtimeEvent event) {
    if (_disposed ||
        _stopped ||
        _permissionsBlocked ||
        event.effect != OperationRealtimeEffect.orders ||
        event.hallId != _hall) {
      return;
    }
    final current = _ordersVersion;
    if (current == null) {
      _requestReload();
      return;
    }
    if (event.ordersVersion <= current) return;
    if (event.ordersVersion != current + 1) {
      _requestReload();
      return;
    }
    if (!_applyEvent(event)) {
      _requestReload();
      return;
    }
    _ordersVersion = event.ordersVersion;
    _notify();
  }

  /// Snapshot HTTPS de pedidos y productos, con una sola petición en vuelo.
  Future<void> reload() async {
    final hall = _hall;
    if (_disposed ||
        hall == null ||
        _stopped ||
        (_permissionsBlocked && !_subscriptionValidated)) {
      return;
    }
    if (_loading) {
      _pendingReload = true;
      return;
    }
    final generation = _generation;
    _loading = true;
    syncing = true;
    error = null;
    _notify();
    try {
      do {
        _pendingReload = false;
        await _loadOnce(hall, generation);
        if (!_current(generation)) return;
      } while (_pendingReload);
    } on Object catch (failure) {
      if (_current(generation)) _handleFailure(failure);
    } finally {
      if (_current(generation)) {
        _loading = false;
        _pendingReload = false;
        syncing = false;
        _notify();
      }
    }
  }

  /// Historial de pedidos cerrados, leído solo cuando la vista lo pide.
  ///
  /// Una nueva petición o un cambio de salón invalida la respuesta anterior;
  /// el resultado nunca se adopta si la generación ya no es la vigente.
  Future<void> history({
    int limit = 50,
    DateTime? from,
    DateTime? to,
    String? paymentMethod,
  }) async {
    final hall = _hall;
    if (_disposed ||
        hall == null ||
        _stopped ||
        (_permissionsBlocked && !_subscriptionValidated)) {
      return;
    }
    final generation = _generation;
    final request = ++_historyRequest;
    _historyLoading = true;
    _historyError = null;
    _notify();
    try {
      final result = await api.orderHistory(
        hall,
        limit: limit,
        from: from,
        to: to,
        paymentMethod: paymentMethod,
      );
      if (!_current(generation) ||
          request != _historyRequest ||
          _hall != hall) {
        return;
      }
      if (result.hallId != hall) {
        throw const OperationApiException('INVALID_RESPONSE');
      }
      final sorted = [...result.orders]..sort(_historyOrder);
      _history = List<OperationOrder>.unmodifiable(sorted);
      _historyLoading = false;
      _notify();
    } on Object catch (failure) {
      if (!_current(generation) ||
          request != _historyRequest ||
          _hall != hall) {
        return;
      }
      _historyLoading = false;
      _historyError = failure;
      _notify();
    }
  }

  /// Descarta el historial y cualquier lectura en vuelo.
  void clearHistory() {
    if (_disposed) return;
    _cancelHistory();
    _notify();
  }

  int _historyOrder(OperationOrder a, OperationOrder b) {
    final byDate = (b.closedAt ?? b.openedAt).compareTo(
      a.closedAt ?? a.openedAt,
    );
    return byDate != 0 ? byDate : b.id.compareTo(a.id);
  }

  void _cancelHistory() {
    _historyRequest++;
    _history = const [];
    _historyLoading = false;
    _historyError = null;
  }

  Future<void> _loadOnce(int hall, int generation) async {
    final results = await Future.wait<Object>([
      api.orders(hall),
      api.products(hall),
    ]);
    if (!_current(generation)) return;
    final ordersSnapshot = results[0] as OrderSnapshot;
    final productsSnapshot = results[1] as HallProductSnapshot;
    if (ordersSnapshot.hallId != hall || productsSnapshot.hallId != hall) {
      throw const OperationApiException('INVALID_RESPONSE');
    }
    final current = _ordersVersion;
    if (current == null || ordersSnapshot.ordersVersion >= current) {
      _ordersVersion = ordersSnapshot.ordersVersion;
      _orders = List.unmodifiable(
        [...ordersSnapshot.orders.where((order) => !order.isClosed)]
          ..sort((a, b) => a.id.compareTo(b.id)),
      );
    }
    _products = productsSnapshot.products;
    _permissionsBlocked = false;
  }

  bool _applyEvent(OperationRealtimeEvent event) {
    if (event.kind == 'order.closed') {
      final id = event.entityId ?? _orderFromEvent(event)?.id;
      if (id == null) return false;
      _orders = List.unmodifiable(_orders.where((order) => order.id != id));
      return true;
    }
    final order = _orderFromEvent(event);
    if (order == null || order.isClosed) return false;
    _orders = List.unmodifiable(
      [..._orders.where((current) => current.id != order.id), order]
        ..sort((a, b) => a.id.compareTo(b.id)),
    );
    return true;
  }

  OperationOrder? _orderFromEvent(OperationRealtimeEvent event) {
    final raw = event.fields['order'];
    if (raw is! Map) return null;
    try {
      final order = OperationOrder.fromJson(Map<String, dynamic>.from(raw));
      if (order.hallId != _hall) return null;
      if (event.entityId != null && event.entityId != order.id) return null;
      return order;
    } on OperationApiException {
      return null;
    }
  }

  Future<OperationOrder> createTableOrder(int tableId) =>
      _mutate(api.createTableOrder(_requireHall(), tableId));

  Future<OperationOrder> createExternalOrder([String? name]) =>
      _mutate(api.createExternalOrder(_requireHall(), name));

  Future<OperationOrder> addItem(
    int orderId,
    int productId,
    int quantity, {
    String? specifications,
    List<int> removedIngredientIds = const [],
    int? parentItemId,
  }) => _mutate(
    api.addOrderItem(
      orderId,
      productId,
      quantity,
      specifications: specifications,
      removedIngredientIds: removedIngredientIds,
      parentItemId: parentItemId,
    ),
  );

  Future<OperationOrder> addItemsBatch(
    int orderId,
    List<OrderItemBatchEntry> items, {
    String? description,
  }) =>
      _mutate(api.addOrderItemsBatch(orderId, items, description: description));

  Future<OperationOrder> updateItem(
    int orderId,
    int itemId, {
    int? quantity,
    String? specifications,
    bool clearSpecifications = false,
    List<int>? removedIngredientIds,
    int? parentItemId,
    bool clearParent = false,
  }) => _mutate(
    api.updateOrderItem(
      orderId,
      itemId,
      quantity: quantity,
      specifications: specifications,
      clearSpecifications: clearSpecifications,
      removedIngredientIds: removedIngredientIds,
      parentItemId: parentItemId,
      clearParent: clearParent,
    ),
  );

  Future<OperationOrder> updateItemQuantity(
    int orderId,
    int itemId,
    int quantity,
  ) => _mutate(api.updateOrderItemQuantity(orderId, itemId, quantity));

  Future<OperationOrder> updateDescription(int orderId, String? description) =>
      _mutate(api.updateOrderDescription(orderId, description));

  Future<OperationOrder> undoDelivery(int orderId, int itemId) =>
      _mutate(api.undoDelivery(orderId, itemId));

  Future<OperationOrder> removeItem(int orderId, int itemId) =>
      _mutate(api.removeOrderItem(orderId, itemId));

  Future<OperationOrder> deliverItem(int orderId, int itemId, int quantity) =>
      _mutate(api.deliverOrderItem(orderId, itemId, quantity));

  Future<OperationOrder> deliverAll(int orderId) =>
      _mutate(api.deliverAll(orderId));

  Future<OperationOrder> transfer(int orderId, int tableId) =>
      _mutate(api.transferOrder(orderId, tableId));

  Future<OperationOrder> close(int orderId, {String? paymentMethod}) =>
      _mutate(api.closeOrder(orderId, paymentMethod: paymentMethod));

  Future<OperationOrder> payOrder(int orderId, String method, int amount) =>
      _mutate(api.payOrder(orderId, method, amount));

  int _requireHall() {
    final hall = _hall;
    if (hall == null) throw StateError('no hall selected');
    return hall;
  }

  Future<OperationOrder> _mutate(Future<OperationOrder> write) async {
    final order = await write;
    if (_disposed || order.hallId != _hall) return order;
    if (order.isClosed) {
      _orders = List.unmodifiable(
        _orders.where((current) => current.id != order.id),
      );
    } else {
      _orders = List.unmodifiable(
        [..._orders.where((current) => current.id != order.id), order]
          ..sort((a, b) => a.id.compareTo(b.id)),
      );
    }
    _notify();
    return order;
  }

  void _requestReload() {
    if (_loading) {
      _pendingReload = true;
      return;
    }
    unawaited(reload());
  }

  void _handleFailure(Object failure) {
    if (failure is OperationApiException &&
        (failure.statusCode == 403 || failure.statusCode == 404)) {
      clear();
      onSelectionLost();
      return;
    }
    error = failure;
  }

  void _schedulePoll() {
    _poll?.cancel();
    if (_disposed || _hall == null || _stopped) return;
    final generation = _generation;
    _poll = _schedule(const Duration(seconds: 30), () {
      unawaited(
        reload().whenComplete(() {
          if (_current(generation) && !_stopped) _schedulePoll();
        }),
      );
    });
  }

  bool _current(int generation) => !_disposed && generation == _generation;

  void _notify() {
    if (!_disposed) onState();
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _generation++;
    _cancelHistory();
    _poll?.cancel();
    _hall = null;
    _orders = const [];
    _products = const [];
    _ordersVersion = null;
  }
}
