import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../../services/operation_api/operation_api.dart';
import 'realtime_events.dart';
import 'recovery_scheduler.dart';

/// HTTPS owns the baseline. WSS is an ephemeral hint, never a replay log.
/// Each selection has its own generation, buffer, and single-flight recovery.
class HallRecovery extends ChangeNotifier {
  HallRecovery({
    required this.api,
    this.userId,
    this.onSelectionLost,
    this.onResubscribe,
    RecoveryScheduler? schedule,
  }) : _schedule = schedule ?? scheduleRecovery;

  final OperationApi api;
  final int? userId;
  final void Function()? onSelectionLost;
  final void Function()? onResubscribe;
  final RecoveryScheduler _schedule;
  int? hallId;
  HallLayout? _snapshot;
  HallLayout? get layout => _permissionBarrier ? null : _snapshot;
  Object? error;
  bool syncing = false;
  bool subscribed = false;
  bool get live =>
      subscribed &&
      !syncing &&
      error == null &&
      layout != null &&
      !_connectionBarrier &&
      !_needsSnapshot;
  int _generation = 0;
  bool _disposed = false;
  bool _versionsBusy = false;
  bool _versionFailure = false;
  bool _dirty = false;
  bool _permissionBarrier = false;
  bool _connectionBarrier = false;
  bool _snapshotValidated = false;
  bool _versionsValidated = false;
  int _checkedPermissions = 0;
  int _requiredLayout = 0;
  int _requiredPermissions = 0;
  int _subscribedPermissions = 0;
  Timer? _poll;
  List<OperationRealtimeEvent> _buffer = [];

  bool _current(int generation) => !_disposed && generation == _generation;

  void open(int id) {
    if (_disposed || id <= 0) return;
    clear();
    hallId = id;
    unawaited(_recover());
    unawaited(checkVersions());
    _startPoll();
  }

  void clear() {
    _generation++;
    _poll?.cancel();
    _poll = null;
    hallId = null;
    _snapshot = null;
    error = null;
    syncing = false;
    subscribed = false;
    _versionsBusy = false;
    _versionFailure = false;
    _dirty = false;
    _permissionBarrier = false;
    _connectionBarrier = false;
    _snapshotValidated = false;
    _versionsValidated = false;
    _checkedPermissions = 0;
    _requiredLayout = 0;
    _requiredPermissions = 0;
    _subscribedPermissions = 0;
    _buffer = [];
  }

  void _startPoll() {
    _poll?.cancel();
    _poll = _schedule(const Duration(seconds: 30), () {
      if (_disposed || hallId == null) return;
      unawaited(checkVersions());
      _startPoll();
    });
  }

  void disconnected() {
    subscribed = false;
    _connectionBarrier = true;
    _notify();
  }

  /// Authentication/visibility stop: retain the last public UI state, but
  /// cancel timers and make every in-flight HTTPS result obsolete.
  void stop() {
    _generation++;
    _poll?.cancel();
    _poll = null;
    syncing = false;
    subscribed = false;
    _versionsBusy = false;
  }

  void acknowledged(int id, int layoutVersion, int permissionsVersion) {
    if (id != hallId || _disposed) return;
    subscribed = true;
    _subscribedPermissions = permissionsVersion;
    _expect(layoutVersion, permissionsVersion);
    _releaseBarrier();
    if (_connectionBarrier || _needsSnapshot) unawaited(_recover());
    unawaited(checkVersions());
    _notify();
  }

  void permissionsUnavailable() {
    if (_disposed || hallId == null) return;
    subscribed = false;
    _permissionBarrier = true;
    _snapshotValidated = false;
    _versionsValidated = false;
    // Invalidate protected results that were already in flight.
    _generation++;
    syncing = false;
    _versionsBusy = false;
    _buffer = [];
    _snapshot = null;
    error = StateError('PERMISSIONS_UNAVAILABLE');
    _notify();
    unawaited(checkVersions());
    unawaited(_recover());
    onResubscribe?.call();
  }

  void _expect(int layoutVersion, int permissionsVersion) {
    if (layoutVersion > _requiredLayout) _requiredLayout = layoutVersion;
    if (permissionsVersion > _requiredPermissions) {
      _requiredPermissions = permissionsVersion;
    }
  }

  Future<void> checkVersions() async {
    final id = hallId;
    if (_disposed || id == null || _versionsBusy) return;
    final generation = _generation;
    _versionsBusy = true;
    try {
      final versions = await api.versions(id);
      if (!_current(generation)) return;
      if (versions.hallId != id) throw StateError('INVALID_RESPONSE');
      if (_versionFailure) {
        error = null;
        _versionFailure = false;
      }
      _versionsValidated = true;
      _checkedPermissions = versions.permissionsVersion;
      _expect(versions.layoutVersion, versions.permissionsVersion);
      if (_needsSnapshot) unawaited(_recover());
      _releaseBarrier();
    } on Object catch (failure) {
      if (_current(generation)) _failed(failure, versions: true);
    } finally {
      if (_current(generation)) {
        _versionsBusy = false;
        _notify();
      }
    }
  }

  bool get _needsSnapshot {
    final value = _snapshot;
    return value == null ||
        value.layoutVersion < _requiredLayout ||
        value.permissionsVersion < _requiredPermissions ||
        _buffer.any((event) => event.layoutVersion > value.layoutVersion);
  }

  void event(OperationRealtimeEvent event) => _accept(event);

  /// A successful HTTPS command can advance a consecutive layout version
  /// even while WSS is offline. It cannot bypass the permissions barrier.
  void mutation(OperationRealtimeEvent event) =>
      _accept(event, fromHttps: true);

  void _accept(OperationRealtimeEvent event, {bool fromHttps = false}) {
    if (_disposed || event.hallId != hallId) return;
    // Permissions are a separate sequence: never discard a revocation just
    // because its layout version was already applied.
    if (event.kind == 'hall.hidden' ||
        (event.kind == 'employee.removed' &&
            userId != null &&
            event.entityId == userId)) {
      if (event.permissionsVersion >= (_snapshot?.permissionsVersion ?? 0)) {
        revoke();
      }
      return;
    }
    _expect(event.layoutVersion, event.permissionsVersion);
    if (_permissionBarrier ||
        (_connectionBarrier && !fromHttps) ||
        syncing ||
        _snapshot == null) {
      _enqueue(event);
      return;
    }
    _enqueue(event);
    _drain();
    if (_needsSnapshot) unawaited(_recover());
    _notify();
  }

  void _enqueue(OperationRealtimeEvent event) {
    // A bounded temporary buffer, not an outbox or replay queue.
    if (_buffer.length >= 256) {
      _buffer.clear();
      _dirty = true;
    }
    _buffer.add(event);
  }

  void _drain() {
    if (_permissionBarrier) return;
    _buffer.sort((a, b) => a.layoutVersion.compareTo(b.layoutVersion));
    while (_buffer.isNotEmpty && _snapshot != null) {
      final event = _buffer.first;
      final value = _snapshot!;
      if (event.permissionsVersion > value.permissionsVersion) return;
      if (event.layoutVersion <= value.layoutVersion) {
        _buffer.removeAt(0);
        continue;
      }
      if (event.layoutVersion != value.layoutVersion + 1 ||
          event.effect != OperationRealtimeEffect.geometry) {
        return;
      }
      final updated = event.applyGeometry(value);
      if (updated == null) return;
      _snapshot = updated.withVersions(
        event.layoutVersion,
        value.permissionsVersion,
      );
      _buffer.removeAt(0);
    }
  }

  void retry() {
    if (_disposed || hallId == null) return;
    unawaited(checkVersions());
    unawaited(_recover());
    if (_permissionBarrier) onResubscribe?.call();
  }

  Future<void> _recover() async {
    final id = hallId;
    if (_disposed || id == null) return;
    if (syncing) {
      _dirty = true;
      return;
    }
    final generation = _generation;
    syncing = true;
    error = null;
    _versionFailure = false;
    _notify();
    try {
      // At most two snapshots per recovery burst. Persistent gaps remain
      // visible and are retried by the next poll/retry, never an endless loop.
      for (var attempt = 0; attempt < 2; attempt++) {
        _dirty = false;
        final next = await api.layout(id);
        if (!_current(generation)) return;
        if (next.hall.id != id) throw StateError('INVALID_RESPONSE');
        final previous = _snapshot;
        if (previous == null ||
            (next.layoutVersion >= previous.layoutVersion &&
                next.permissionsVersion >= previous.permissionsVersion)) {
          _snapshot = next;
          _expect(next.layoutVersion, next.permissionsVersion);
          _snapshotValidated = true;
          _connectionBarrier = false;
        }
        _releaseBarrier();
        _drain();
        if (_permissionBarrier && !subscribed) break;
        if (!_needsSnapshot && !_connectionBarrier) break;
        _dirty = true;
      }
      if (_dirty && (_needsSnapshot || _connectionBarrier)) {
        error = StateError('SNAPSHOT_BEHIND');
      }
    } on Object catch (failure) {
      if (_current(generation)) _failed(failure);
    } finally {
      if (_current(generation)) {
        syncing = false;
        _notify();
      }
    }
  }

  void _releaseBarrier() {
    final value = _snapshot;
    if (!_permissionBarrier || value == null) return;
    if (_snapshotValidated &&
        _versionsValidated &&
        _checkedPermissions >= _requiredPermissions &&
        subscribed &&
        value.permissionsVersion >= _requiredPermissions &&
        _subscribedPermissions >= _requiredPermissions) {
      _permissionBarrier = false;
      error = null;
      _drain();
    }
  }

  void _failed(Object failure, {bool versions = false}) {
    if (failure is OperationApiException &&
        (failure.statusCode == 403 || failure.statusCode == 404)) {
      revoke();
      return;
    }
    error = failure;
    _versionFailure = versions;
  }

  void revoke() {
    clear();
    _notify();
    onSelectionLost?.call();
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
