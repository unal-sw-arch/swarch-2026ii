import 'dart:async';

import '../../../services/operation_api/operation_api.dart';
import 'realtime_events.dart';

typedef RecoveryScheduler = Timer Function(Duration delay, void Function() run);

/// Single writer for a selected hall. WSS is only a hint; HTTPS owns versions.
class OperationRecoveryController {
  OperationRecoveryController({
    required this.api,
    required this.onState,
    required this.onSelectionLost,
    required this.onResubscribe,
    RecoveryScheduler? schedule,
  }) : _schedule = schedule ?? Timer.new;

  final OperationApi api;
  final void Function() onState;
  final void Function() onSelectionLost;
  final void Function() onResubscribe;
  final RecoveryScheduler _schedule;
  int? _hall;
  int _generation = 0;
  HallLayout? _snapshot;
  final _buffer = <OperationRealtimeEvent>[];
  Timer? _poll;
  bool _disposed = false;
  bool _recovering = false;
  bool _checking = false;
  bool _dirty = false;
  bool _permissionsBlocked = false;
  bool _subscriptionValidated = false;
  bool _resumePending = false;
  int _requiredLayout = 0;
  int _requiredPermissions = 0;
  bool syncing = false;
  Object? error;

  HallLayout? get layout => _permissionsBlocked ? null : _snapshot;
  bool get live =>
      _subscriptionValidated &&
      !_permissionsBlocked &&
      !syncing &&
      error == null;

  void select(int hallId) {
    clear();
    _hall = hallId;
    syncing = true;
    _notify();
    unawaited(recover());
    unawaited(checkVersions(repair: false));
    _schedulePoll();
  }

  void clear() {
    _generation++;
    _hall = null;
    _poll?.cancel();
    _snapshot = null;
    _buffer.clear();
    _recovering = false;
    _checking = false;
    _dirty = false;
    _permissionsBlocked = false;
    _subscriptionValidated = false;
    _resumePending = false;
    _requiredLayout = 0;
    _requiredPermissions = 0;
    syncing = false;
    error = null;
  }

  void disconnected() {
    _subscriptionValidated = false;
    _resumePending = true;
    _notify();
  }

  void authenticationRequired() {
    _generation++;
    _hall = null;
    _poll?.cancel();
    _buffer.clear();
    _recovering = false;
    _checking = false;
    syncing = false;
    _subscriptionValidated = false;
    _notify();
  }

  void subscribed(int hallId, int layoutVersion, int permissionsVersion) {
    if (_hall != hallId || _disposed) return;
    _subscriptionValidated = true;
    _require(layoutVersion, permissionsVersion);
    if (_resumePending) {
      _resumePending = false;
      unawaited(recover());
    } else if (_covered) {
      _permissionsBlocked = false;
      _notify();
    } else {
      unawaited(recover());
    }
    unawaited(checkVersions());
  }

  void permissionsUnavailable() {
    if (_hall == null || _disposed) return;
    _permissionsBlocked = true;
    _subscriptionValidated = false;
    syncing = true;
    _notify();
    onResubscribe();
    unawaited(checkVersions());
    unawaited(recover());
  }

  void event(OperationRealtimeEvent event) {
    if (_disposed || event.hallId != _hall) return;
    // Permissions move independently, including events with unchanged layout.
    _require(event.layoutVersion, event.permissionsVersion);
    if (_resumePending) {
      _enqueue(event);
      return;
    }
    if (_recovering || _permissionsBlocked || _snapshot == null) {
      _enqueue(event);
      if (!_recovering) unawaited(recover());
      return;
    }
    if (!_apply(event)) {
      _enqueue(event);
      unawaited(recover());
    }
    _notify();
  }

  void _enqueue(OperationRealtimeEvent event) {
    if (_buffer.length >= 256) {
      _buffer.clear();
      _dirty = true;
    }
    _buffer.add(event);
  }

  void _require(int layout, int permissions) {
    if (layout > _requiredLayout) _requiredLayout = layout;
    if (permissions > _requiredPermissions) _requiredPermissions = permissions;
  }

  bool get _covered =>
      _snapshot != null &&
      _snapshot!.layoutVersion >= _requiredLayout &&
      _snapshot!.permissionsVersion >= _requiredPermissions;

  bool _apply(OperationRealtimeEvent event) {
    final current = _snapshot!;
    if (event.permissionsVersion > current.permissionsVersion) return false;
    if (event.layoutVersion <= current.layoutVersion) return true;
    if (event.layoutVersion != current.layoutVersion + 1) return false;
    final updated = event.applyGeometry(current);
    if (updated == null) return false;
    _snapshot = updated.atVersion(event.layoutVersion);
    return true;
  }

  Future<void> recover() async {
    final hall = _hall;
    if (_disposed || hall == null) return;
    if (_recovering) {
      _dirty = true;
      return;
    }
    final generation = _generation;
    _recovering = true;
    syncing = true;
    error = null;
    _notify();
    try {
      // At most two snapshots per trigger. A non-convergent server is visible,
      // not an unbounded silent request loop.
      for (var attempt = 0; attempt < 2; attempt++) {
        _dirty = false;
        final snapshot = await api.layout(hall);
        if (!_current(generation)) return;
        if (snapshot.hall.id != hall) {
          throw const OperationApiException('INVALID_RESPONSE');
        }
        final previous = _snapshot;
        if (previous == null ||
            (snapshot.layoutVersion >= previous.layoutVersion &&
                snapshot.permissionsVersion >= previous.permissionsVersion)) {
          _snapshot = snapshot;
        }
        _buffer.sort((a, b) => a.layoutVersion.compareTo(b.layoutVersion));
        _buffer.removeWhere(_apply);
        if (_covered && _buffer.isEmpty && !_dirty) {
          if (_subscriptionValidated) _permissionsBlocked = false;
          return;
        }
      }
      throw const OperationApiException('SNAPSHOT_NOT_CONVERGED');
    } on Object catch (failure) {
      if (!_current(generation)) return;
      _handleFailure(failure);
    } finally {
      if (_current(generation)) {
        _recovering = false;
        syncing = false;
        _notify();
      }
    }
  }

  Future<void> checkVersions({bool repair = true}) async {
    final hall = _hall;
    if (_disposed || hall == null || _checking) return;
    final generation = _generation;
    _checking = true;
    try {
      final versions = await api.versions(hall);
      if (!_current(generation)) return;
      _require(versions.layoutVersion, versions.permissionsVersion);
      if (_permissionsBlocked && !_subscriptionValidated) onResubscribe();
      if (!_covered && !_recovering && (repair || error == null)) {
        await recover();
      }
    } on Object catch (failure) {
      if (_current(generation)) _handleFailure(failure);
    } finally {
      if (_current(generation)) {
        _checking = false;
        _notify();
      }
    }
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
    if (_disposed || _hall == null) return;
    final generation = _generation;
    _poll = _schedule(const Duration(seconds: 30), () {
      unawaited(
        checkVersions().whenComplete(() {
          if (_current(generation)) _schedulePoll();
        }),
      );
    });
  }

  bool _current(int generation) => !_disposed && generation == _generation;
  void _notify() {
    if (!_disposed) onState();
  }

  void dispose() {
    clear();
    _disposed = true;
  }
}
