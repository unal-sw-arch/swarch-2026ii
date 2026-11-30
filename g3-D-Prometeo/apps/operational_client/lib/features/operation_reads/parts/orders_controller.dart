import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../../services/operation_api/operation_api.dart';
import 'realtime_events.dart';
import 'recovery_scheduler.dart';

/// Propietario del snapshot de pedidos y productos de un salón.
///
/// HTTPS es la base: `/orders` y `/products` al abrir, tras `subscribed` y cada
/// 30 s. El WSS solo adelanta un pedido si su `ordersVersion` es consecutiva;
/// un duplicado se ignora y un hueco recarga el snapshot. Las generaciones
/// descartan respuestas de selecciones antiguas y `dispose` cancela los timers.
class OrdersController extends ChangeNotifier {
  OrdersController({
    required this.api,
    this.onSelectionLost,
    RecoveryScheduler? schedule,
  }) : _schedule = schedule ?? scheduleRecovery;

  final OperationApi api;
  final void Function()? onSelectionLost;
  final RecoveryScheduler _schedule;

  int? hallId;
  int ordersVersion = 0;
  Object? error;
  bool syncing = false;
  bool subscribed = false;

  List<OperationOrder> _orders = const [];
  List<HallProduct> _products = const [];
  List<OperationOrder> _history = const [];
  int _historyRequest = 0;
  bool _historyLoading = false;
  Object? _historyError;
  int _generation = 0;
  bool _disposed = false;
  bool _stopped = false;
  bool _permissionBarrier = false;
  bool _dirty = false;
  bool _localMutation = false;
  Timer? _poll;

  bool get live =>
      subscribed &&
      !syncing &&
      error == null &&
      !_permissionBarrier &&
      ordersVersion > 0 &&
      hallId != null;

  /// `PERMISSIONS_UNAVAILABLE` oculta pedidos y productos hasta una
  /// suscripción nueva confirmada.
  bool get visible => !_permissionBarrier;

  List<OperationOrder> get orders => _permissionBarrier ? const [] : _orders;

  List<HallProduct> get products => _permissionBarrier ? const [] : _products;

  List<OperationOrder> get historyOrders =>
      _permissionBarrier ? const [] : _history;

  bool get historyLoading => _permissionBarrier ? false : _historyLoading;

  Object? get historyError => _permissionBarrier ? null : _historyError;

  bool _current(int generation) => !_disposed && generation == _generation;

  void open(int id) {
    if (_disposed || id <= 0) return;
    clear();
    hallId = id;
    _stopped = false;
    _startPoll();
    unawaited(refresh());
  }

  /// Carga el snapshot tras una suscripción nueva o reanudada.
  void subscriptionConfirmed() {
    if (_disposed || hallId == null) return;
    subscribed = true;
    _stopped = false;
    _permissionBarrier = false;
    error = null;
    _startPoll();
    unawaited(refresh());
    _notify();
  }

  void disconnected() {
    if (_disposed) return;
    subscribed = false;
    _notify();
  }

  void permissionsUnavailable() {
    if (_disposed || hallId == null) return;
    _permissionBarrier = true;
    subscribed = false;
    _generation++;
    syncing = false;
    _dirty = false;
    _localMutation = false;
    _poll?.cancel();
    _poll = null;
    _cancelHistory();
    _orders = const [];
    _products = const [];
    ordersVersion = 0;
    error = StateError('PERMISSIONS_UNAVAILABLE');
    _notify();
  }

  /// Autenticación caducada o aplicación en segundo plano: detiene el polling
  /// y vuelve obsoletas las respuestas en vuelo, sin borrar lo ya visible.
  void stop() {
    if (_disposed) return;
    _stopped = true;
    _generation++;
    _cancelHistory();
    syncing = false;
    _dirty = false;
    _poll?.cancel();
    _poll = null;
    subscribed = false;
    _notify();
  }

  void clear() {
    _generation++;
    _cancelHistory();
    _poll?.cancel();
    _poll = null;
    hallId = null;
    ordersVersion = 0;
    _orders = const [];
    _products = const [];
    error = null;
    syncing = false;
    subscribed = false;
    _stopped = false;
    _permissionBarrier = false;
    _dirty = false;
    _localMutation = false;
  }

  Future<void> refresh() async {
    final id = hallId;
    if (_disposed || id == null || _permissionBarrier || _stopped) return;
    if (syncing) {
      _dirty = true;
      return;
    }
    final generation = _generation;
    syncing = true;
    error = null;
    _notify();
    try {
      do {
        _dirty = false;
        final snapshot = await api.orders(id);
        if (!_current(generation)) return;
        if (snapshot.hallId != id) throw StateError('INVALID_RESPONSE');
        final catalog = await api.products(id);
        if (!_current(generation)) return;
        if (catalog.hallId != id) throw StateError('INVALID_RESPONSE');
        // A delayed snapshot never rolls back a newer WSS version. After a
        // local mutation, the same-version baseline may predate it; wait for
        // the next version instead of re-adding or reverting the response.
        if (snapshot.ordersVersion > ordersVersion ||
            (snapshot.ordersVersion == ordersVersion && !_localMutation)) {
          ordersVersion = snapshot.ordersVersion;
          _orders = snapshot.orders;
          _localMutation = false;
        }
        _products = catalog.products;
        error = null;
      } while (_dirty && _current(generation) && !_stopped);
    } on Object catch (failure) {
      if (_current(generation)) _failed(failure);
    } finally {
      if (_current(generation)) {
        syncing = false;
        _notify();
      }
    }
  }

  /// Historial de pedidos cerrados, leído solo cuando la vista lo pide.
  ///
  /// Cada petición invalida la anterior; una respuesta de otra selección o
  /// generación nunca se adopta.
  Future<void> history({
    int limit = 50,
    DateTime? from,
    DateTime? to,
    String? paymentMethod,
  }) async {
    final id = hallId;
    if (_disposed || id == null || _permissionBarrier || _stopped) return;
    final generation = _generation;
    final request = ++_historyRequest;
    _historyLoading = true;
    _historyError = null;
    _notify();
    try {
      final result = await api.orderHistory(
        id,
        limit: limit,
        from: from,
        to: to,
        paymentMethod: paymentMethod,
      );
      if (!_current(generation) || request != _historyRequest || hallId != id) {
        return;
      }
      if (result.hallId != id) throw StateError('INVALID_RESPONSE');
      _history = List.unmodifiable(
        List<OperationOrder>.of(result.orders)..sort(_historyOrder),
      );
    } on Object catch (failure) {
      if (!_current(generation) || request != _historyRequest || hallId != id) {
        return;
      }
      _historyError = failure;
      if (failure is OperationApiException &&
          (failure.statusCode == 403 || failure.statusCode == 404)) {
        revoke();
        return;
      }
      if (failure is OperationApiException &&
          (failure.code == 'INVALID_SESSION' || failure.statusCode == 401)) {
        _failed(failure);
      }
    } finally {
      if (_current(generation) && request == _historyRequest) {
        _historyLoading = false;
        _notify();
      }
    }
  }

  /// Descarta el historial y cualquier lectura en vuelo.
  void clearHistory() {
    if (_disposed) return;
    _cancelHistory();
    _notify();
  }

  int _historyOrder(OperationOrder a, OperationOrder b) {
    final byDate = (b.closedAt ?? DateTime.fromMillisecondsSinceEpoch(0))
        .compareTo(a.closedAt ?? DateTime.fromMillisecondsSinceEpoch(0));
    return byDate != 0 ? byDate : b.id.compareTo(a.id);
  }

  void _cancelHistory() {
    _historyRequest++;
    _history = const [];
    _historyLoading = false;
    _historyError = null;
  }

  void event(OperationRealtimeEvent event) {
    if (_disposed ||
        _permissionBarrier ||
        event.hallId != hallId ||
        event.effect != OperationRealtimeEffect.orders) {
      return;
    }
    final version = event.ordersVersion;
    if (version <= ordersVersion) return;
    if (ordersVersion == 0) {
      unawaited(refresh());
      return;
    }
    if (version != ordersVersion + 1) {
      unawaited(refresh());
      return;
    }
    if (event.kind == 'order.closed') {
      final closedId = event.entityId;
      if (closedId == null) {
        unawaited(refresh());
        return;
      }
      _orders = List.unmodifiable(
        _orders.where((order) => order.id != closedId),
      );
      ordersVersion = version;
      _localMutation = false;
      _notify();
      return;
    }
    final order = _parseOrder(event.fields['order']);
    if (order == null ||
        order.hallId != hallId ||
        (event.entityId != null && order.id != event.entityId) ||
        order.status == OrderStatus.closed) {
      unawaited(refresh());
      return;
    }
    _upsert(order);
    ordersVersion = version;
    _localMutation = false;
    _notify();
  }

  /// Refleja la respuesta HTTPS de una mutación antes de que llegue el evento.
  ///
  /// No adelanta `ordersVersion`: el evento sigue siendo la fuente de
  /// convergencia y un evento perdido se repara con el siguiente snapshot.
  void applyMutation(OperationOrder order) {
    if (_disposed || _permissionBarrier || order.hallId != hallId) return;
    if (order.status == OrderStatus.closed) {
      _orders = List.unmodifiable(
        _orders.where((value) => value.id != order.id),
      );
    } else {
      _upsert(order);
    }
    _localMutation = true;
    _notify();
  }

  void _upsert(OperationOrder order) {
    final next = [..._orders];
    final index = next.indexWhere((value) => value.id == order.id);
    if (index < 0) {
      next.add(order);
    } else {
      next[index] = order;
    }
    _orders = List.unmodifiable(next);
  }

  OperationOrder? _parseOrder(Object? value) {
    if (value is! Map) return null;
    try {
      return OperationOrder.fromJson(Map<String, dynamic>.from(value));
    } on Object {
      return null;
    }
  }

  void _failed(Object failure) {
    if (failure is OperationApiException &&
        (failure.statusCode == 403 || failure.statusCode == 404)) {
      revoke();
      return;
    }
    error = failure;
    if (failure is OperationApiException &&
        (failure.code == 'INVALID_SESSION' || failure.statusCode == 401)) {
      _stopped = true;
      _poll?.cancel();
      _poll = null;
      subscribed = false;
    }
  }

  void revoke() {
    if (_disposed) return;
    clear();
    _notify();
    onSelectionLost?.call();
  }

  void _startPoll() {
    _poll?.cancel();
    _poll = null;
    if (_disposed || hallId == null || _stopped || _permissionBarrier) return;
    _poll = _schedule(const Duration(seconds: 30), () {
      _poll = null;
      unawaited(_pollOnce());
    });
  }

  Future<void> _pollOnce() async {
    await refresh();
    if (!_disposed && hallId != null && !_stopped && !_permissionBarrier) {
      _startPoll();
    }
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    clear();
    _disposed = true;
    super.dispose();
  }
}
