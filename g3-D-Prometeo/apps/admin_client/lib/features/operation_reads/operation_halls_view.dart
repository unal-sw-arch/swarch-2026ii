import 'dart:async';

import 'package:flutter/material.dart';
import 'package:hall_layout_editor/hall_layout_editor.dart'
    show LayoutTableStatus;

import '../../services/admin_api.dart';
import '../../services/operation_api/operation_api.dart';
import '../../services/realtime_api/realtime_api.dart';
import 'parts/geometry_edit_dialog.dart';
import 'parts/hall_canvas_panel.dart';
import 'parts/hall_management.dart';
import 'parts/orders_controller.dart';
import 'parts/placement.dart';
import 'parts/realtime_banner.dart';
import 'parts/realtime_controller.dart';
import 'parts/realtime_events.dart';
import 'parts/recovery_controller.dart';
import 'parts/structure_dialogs.dart';

const _ink = Color(0xFF222326);
const _muted = Color(0xFF7A7D82);
const _accent = Color(0xFF71859B);
const _line = Color(0xFFE3E4E4);
const _hiddenInk = Color(0xFFB64A4A);
const _hiddenSurface = Color(0xFFFBE8E8);

/// Vista de salones y layouts del servicio de operación.
///
/// Lista los salones recibidos y muestra la distribución del seleccionado
/// (metadatos, mesas, paredes y grupos). Permite crear y ocultar/mostrar
/// salones, asignar meseros por id y editar la geometría de una mesa o pared
/// mediante un diálogo.
class OperationHallsView extends StatefulWidget {
  const OperationHallsView({
    super.key,
    required this.token,
    required this.spanish,
    this.api,
    this.realtime,
    this.onFullscreenChanged,
    this.loadEmployees = getEmployeeDirectory,
  });

  final String token;
  final bool spanish;

  /// Solo para pruebas; por defecto usa la identidad única del cliente.
  final OperationApi? api;

  /// Solo para pruebas; por defecto el cliente crea su `RealtimeClient`.
  final RealtimeClient? realtime;

  /// Avisa al anfitrión cuando el editor de un salón se abre o se cierra,
  /// para ocultar la navegación lateral mientras está en pantalla completa.
  final ValueChanged<bool>? onFullscreenChanged;

  /// Directorio de identidad (id y nombre de usuario) para las asignaciones.
  final Future<List<EmployeeAccount>> Function(String token) loadEmployees;

  @override
  State<OperationHallsView> createState() => _OperationHallsViewState();
}

class _OperationHallsViewState extends State<OperationHallsView> {
  late final OperationApi _api =
      widget.api ?? OperationApi(token: widget.token);
  List<HallSummary> _halls = const [];
  HallSummary? _selected;
  HallLayout? _layout;
  bool _loadingHalls = true;
  bool _loadingLayout = false;
  String? _hallsError;
  String? _layoutError;
  int? _layoutVersion;
  late final OperationRecoveryController _recovery;
  late final OperationRealtimeController _realtime;
  late final OrdersController _orders;
  String? _selectionNotice;
  final TextEditingController _newHallName = TextEditingController();
  bool _creatingHall = false;
  String? _createHallError;
  bool _togglingVisibility = false;
  String? _visibilityError;
  int? _assignmentsHallId;
  List<int> _assignments = const [];
  List<EmployeeAccount> _directory = const [];
  bool _directoryLoaded = false;
  bool _loadingDirectory = false;
  String? _directoryError;
  int? _pendingEmployeeId;
  bool _loadingAssignments = false;
  bool _writingAssignment = false;
  String? _assignmentsError;
  String? _assignmentWriteError;
  bool _structureBusy = false;
  String? _structureError;
  String? _canvasError;

  bool get _es => widget.spanish;

  @override
  void dispose() {
    _newHallName.dispose();
    _recovery.dispose();
    _orders.dispose();
    unawaited(_realtime.dispose());
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    _orders = OrdersController(
      api: _api,
      onState: () {
        if (mounted) setState(() {});
      },
      onSelectionLost: () {
        _clearSelectionFromRealtime(_selectionLostMessage);
        unawaited(_loadHalls());
      },
    );
    _recovery = OperationRecoveryController(
      api: _api,
      onState: _onRecoveryState,
      onSelectionLost: () {
        _clearSelectionFromRealtime(_selectionLostMessage);
        unawaited(_loadHalls());
      },
      onResubscribe: () => _realtime.resubscribe(),
    );
    _realtime = OperationRealtimeController(
      token: widget.token,
      client: widget.realtime,
      onEvent: _onRealtimeEvent,
      onSubscribed: (hallId, layoutVersion, permissionsVersion) {
        _recovery.subscribed(hallId, layoutVersion, permissionsVersion);
        _orders.subscribed(hallId);
      },
      onDisconnected: () {
        _recovery.disconnected();
        _orders.disconnected();
      },
      onAuthenticationRequired: () {
        _recovery.authenticationRequired();
        _orders.authenticationRequired();
      },
      onPermissionsUnavailable: () {
        _recovery.permissionsUnavailable();
        _orders.permissionsUnavailable();
      },
      onSelectionLost: () {
        _clearSelectionFromRealtime(_selectionLostMessage);
        unawaited(_loadHalls());
      },
      onState: () {
        if (mounted) setState(() {});
      },
    );
    _loadHalls();
  }

  Future<void> _loadHalls() async {
    setState(() {
      _loadingHalls = true;
      _hallsError = null;
    });
    try {
      final halls = await _api.halls();
      if (!mounted) return;
      final selected = _selected;
      final kept =
          selected != null && halls.any((hall) => hall.id == selected.id);
      if (!kept) {
        _realtime.clearSelection();
        _recovery.clear();
        _orders.clear();
      }
      setState(() {
        _halls = halls;
        _loadingHalls = false;
        if (!kept) {
          _selected = null;
          _layout = null;
          _layoutError = null;
          _layoutVersion = null;
          _loadingLayout = false;
          _structureBusy = false;
          _structureError = null;
          _canvasError = null;
        }
      });
    } on Object catch (error) {
      if (!mounted) return;
      setState(() {
        _loadingHalls = false;
        _hallsError = _message(
          error,
          _es
              ? 'No se pudieron cargar los salones.'
              : 'Halls could not be loaded.',
        );
      });
    }
  }

  Future<void> _select(HallSummary hall) async {
    if (_realtime.connection ==
        OperationRealtimeConnection.authenticationRequired) {
      return;
    }
    setState(() {
      _selected = hall;
      _layout = null;
      _layoutError = null;
      _layoutVersion = null;
      _loadingLayout = true;
      _assignmentsHallId = null;
      _assignments = const [];
      _loadingAssignments = false;
      _assignmentsError = null;
      _assignmentWriteError = null;
      _structureBusy = false;
      _structureError = null;
      _canvasError = null;
      _selectionNotice = null;
    });
    widget.onFullscreenChanged?.call(true);
    _recovery.select(hall.id);
    _orders.select(hall.id);
    _realtime.select(hall.id);
  }

  /// Vuelve de la pantalla completa del salón a la lista de salones.
  void _leaveHall() {
    setState(() {
      _selected = null;
      _layout = null;
      _layoutError = null;
      _layoutVersion = null;
      _loadingLayout = false;
      _assignmentsHallId = null;
      _assignments = const [];
      _loadingAssignments = false;
      _assignmentsError = null;
      _assignmentWriteError = null;
      _structureBusy = false;
      _structureError = null;
      _canvasError = null;
      _selectionNotice = null;
    });
    widget.onFullscreenChanged?.call(false);
    _recovery.clear();
    _orders.clear();
    _realtime.clearSelection();
  }

  void _retryLayout() {
    unawaited(_recovery.recover());
    unawaited(_orders.reload());
    _realtime.resubscribe();
  }

  void _onRecoveryState() {
    if (!mounted) return;
    setState(() {
      _layout = _recovery.layout;
      _layoutVersion = _layout?.layoutVersion;
      _loadingLayout = _recovery.syncing && _layout == null;
      _layoutError = _recovery.error == null
          ? null
          : _message(
              _recovery.error!,
              _es
                  ? 'No se pudo sincronizar el salón.'
                  : 'Hall synchronization failed.',
            );
    });
  }

  void _onRealtimeEvent(OperationRealtimeEvent event) {
    if (event.effect == OperationRealtimeEffect.orders) {
      _orders.event(event);
    } else {
      _recovery.event(event);
    }
  }

  void _clearSelectionFromRealtime(String notice) {
    if (!mounted) return;
    _recovery.clear();
    _orders.clear();
    setState(() {
      _selected = null;
      _layout = null;
      _layoutError = null;
      _layoutVersion = null;
      _loadingLayout = false;
      _assignmentsHallId = null;
      _assignments = const [];
      _loadingAssignments = false;
      _assignmentsError = null;
      _assignmentWriteError = null;
      _structureBusy = false;
      _structureError = null;
      _canvasError = null;
      _selectionNotice = notice;
    });
    widget.onFullscreenChanged?.call(false);
    _realtime.clearSelection();
  }

  String get _selectionLostMessage => _es
      ? 'El salón ya no está disponible. Se ha cerrado la selección.'
      : 'The hall is no longer available. The selection was cleared.';

  String? get _realtimeNotice {
    final notice = _realtime.notice;
    if (notice == null) return _selectionNotice;
    return switch (notice) {
      OperationRealtimeNotice.transportFailure =>
        _es
            ? 'Sin actualizaciones en vivo; los datos siguen disponibles por HTTPS.'
            : 'No live updates; data remains available over HTTPS.',
      OperationRealtimeNotice.subscriptionUnavailable =>
        _es
            ? 'El tiempo real no está disponible en este salón; los datos siguen por HTTPS.'
            : 'Realtime is unavailable for this hall; data remains over HTTPS.',
      OperationRealtimeNotice.authentication =>
        _es
            ? 'La sesión no es válida. Vuelve a iniciar sesión.'
            : 'The session is invalid. Sign in again.',
    };
  }

  Future<void> _createHall() async {
    if (_creatingHall) return;
    final name = _newHallName.text.trim();
    if (name.isEmpty) {
      setState(() {
        _createHallError = _es
            ? 'Escribe un nombre para el salón.'
            : 'Enter a hall name.';
      });
      return;
    }
    setState(() {
      _creatingHall = true;
      _createHallError = null;
    });
    try {
      await _api.createHall(name);
      if (!mounted) return;
      _newHallName.clear();
      setState(() => _creatingHall = false);
      await _loadHalls();
    } on Object catch (error) {
      if (!mounted) return;
      setState(() {
        _creatingHall = false;
        _createHallError = _managementMessage(
          error,
          _es ? 'No se pudo crear el salón.' : 'The hall could not be created.',
        );
      });
    }
  }

  Future<void> _confirmToggleHidden(HallSummary hall) async {
    final target = !hall.hidden;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        key: const ValueKey('operation-hall-visibility-dialog'),
        title: Text(
          target
              ? (_es ? 'Ocultar salón' : 'Hide hall')
              : (_es ? 'Mostrar salón' : 'Show hall'),
        ),
        content: Text(
          target
              ? (_es
                    ? 'El salón ${hall.name} dejará de estar visible para los meseros.'
                    : '${hall.name} will no longer be visible to waiters.')
              : (_es
                    ? 'El salón ${hall.name} volverá a estar visible para los meseros asignados.'
                    : '${hall.name} will be visible to assigned waiters again.'),
        ),
        actions: [
          TextButton(
            key: const ValueKey('operation-hall-visibility-cancel'),
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(_es ? 'Cancelar' : 'Cancel'),
          ),
          FilledButton(
            key: const ValueKey('operation-hall-visibility-confirm'),
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(
              target ? (_es ? 'Ocultar' : 'Hide') : (_es ? 'Mostrar' : 'Show'),
            ),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    await _setHidden(hall, target);
  }

  Future<void> _setHidden(HallSummary hall, bool hidden) async {
    if (_togglingVisibility) return;
    setState(() {
      _togglingVisibility = true;
      _visibilityError = null;
    });
    try {
      final updated = await _api.setHallHidden(hall.id, hidden);
      if (!mounted) return;
      setState(() => _togglingVisibility = false);
      await _loadHalls();
      if (!mounted) return;
      if (_selected?.id == updated.id) await _select(updated);
    } on Object catch (error) {
      if (!mounted) return;
      setState(() {
        _togglingVisibility = false;
        _visibilityError = _managementMessage(
          error,
          _es
              ? 'No se pudo cambiar la visibilidad.'
              : 'Visibility could not be changed.',
        );
      });
    }
  }

  Future<void> _toggleAssignments(HallSummary hall) async {
    if (_assignmentsHallId == hall.id) {
      setState(() => _assignmentsHallId = null);
      return;
    }
    setState(() {
      _assignmentsHallId = hall.id;
      _assignments = const [];
      _assignmentsError = null;
      _assignmentWriteError = null;
      _pendingEmployeeId = null;
    });
    await Future.wait([_loadDirectory(), _loadAssignments()]);
  }

  /// Directorio de identidad para mostrar y elegir meseros por nombre de
  /// usuario. Se carga una vez por vista.
  Future<void> _loadDirectory() async {
    if (_directoryLoaded || _loadingDirectory) return;
    setState(() {
      _loadingDirectory = true;
      _directoryError = null;
    });
    try {
      final employees = await widget.loadEmployees(widget.token);
      if (!mounted) return;
      setState(() {
        _directory = employees;
        _directoryLoaded = true;
        _loadingDirectory = false;
      });
    } on Object catch (error) {
      if (!mounted) return;
      setState(() {
        _loadingDirectory = false;
        _directoryError = _managementMessage(
          error,
          _es
              ? 'No se pudo cargar el directorio de usuarios.'
              : 'The user directory could not be loaded.',
        );
      });
    }
  }

  Future<void> _loadAssignments() async {
    final hallId = _assignmentsHallId;
    if (hallId == null) return;
    setState(() {
      _loadingAssignments = true;
      _assignmentsError = null;
    });
    try {
      final userIds = await _api.employees(hallId);
      if (!mounted || _assignmentsHallId != hallId) return;
      setState(() {
        _assignments = userIds;
        _loadingAssignments = false;
      });
    } on Object catch (error) {
      if (!mounted || _assignmentsHallId != hallId) return;
      setState(() {
        _loadingAssignments = false;
        _assignmentsError = _managementMessage(
          error,
          _es
              ? 'No se pudieron cargar las asignaciones.'
              : 'Assignments could not be loaded.',
        );
      });
    }
  }

  Future<void> _addEmployee() async {
    final hallId = _assignmentsHallId;
    final userId = _pendingEmployeeId;
    if (hallId == null || userId == null || _writingAssignment) return;
    setState(() {
      _writingAssignment = true;
      _assignmentWriteError = null;
    });
    try {
      await _api.assignEmployee(hallId, userId);
      if (!mounted) return;
      setState(() {
        _writingAssignment = false;
        _pendingEmployeeId = null;
      });
      await _loadAssignments();
    } on Object catch (error) {
      if (!mounted) return;
      setState(() {
        _writingAssignment = false;
        _assignmentWriteError = _managementMessage(
          error,
          _es
              ? 'No se pudo añadir la asignación.'
              : 'The assignment could not be added.',
        );
      });
    }
  }

  Future<void> _removeEmployee(int userId) async {
    final hallId = _assignmentsHallId;
    if (hallId == null || _writingAssignment) return;
    setState(() {
      _writingAssignment = true;
      _assignmentWriteError = null;
    });
    try {
      await _api.removeEmployee(hallId, userId);
      if (!mounted) return;
      setState(() => _writingAssignment = false);
      await _loadAssignments();
    } on Object catch (error) {
      if (!mounted) return;
      setState(() {
        _writingAssignment = false;
        _assignmentWriteError = _managementMessage(
          error,
          _es
              ? 'No se pudo quitar la asignación.'
              : 'The assignment could not be removed.',
        );
      });
    }
  }

  String _managementMessage(Object error, String fallback) {
    if (error is OperationApiException) {
      switch (error.code) {
        case 'ADMIN_REQUIRED':
          return _es
              ? 'Solo un administrador puede gestionar salones.'
              : 'Only an administrator can manage halls.';
        case 'HALL_FORBIDDEN':
          return _es
              ? 'No tienes permiso para este salón.'
              : 'You cannot access this hall.';
        case 'HALL_NOT_FOUND':
          return _es
              ? 'El salón ya no está disponible.'
              : 'The hall is no longer available.';
        case 'HALL_EXISTS':
          return _es
              ? 'Ya existe un salón con ese nombre.'
              : 'A hall with that name already exists.';
        case 'INVALID_SESSION':
          return _es
              ? 'La sesión no es válida. Vuelve a iniciar sesión.'
              : 'The session is invalid. Sign in again.';
        case 'VALIDATION_ERROR':
          return _es
              ? 'Los valores no son válidos para el servidor.'
              : 'The values are not valid for the server.';
        case 'INVALID_JSON':
          return _es
              ? 'El servidor rechazó los datos enviados.'
              : 'The server rejected the submitted data.';
        case 'DATABASE_UNAVAILABLE':
          return _es
              ? 'El servicio no está disponible. Inténtalo de nuevo.'
              : 'The service is unavailable. Try again.';
      }
      if (error.statusCode == 400) {
        return _es
            ? 'Los datos enviados no son válidos.'
            : 'The submitted data is not valid.';
      }
      if (error.statusCode == 403) {
        return _es
            ? 'No tienes permiso para esta acción.'
            : 'You cannot perform this action.';
      }
      if (error.statusCode == 404) {
        return _es
            ? 'El recurso ya no está disponible.'
            : 'The resource is no longer available.';
      }
      if (error.statusCode == 409) {
        return _es
            ? 'El recurso cambió o está en uso. Revisa los datos.'
            : 'The resource changed or is in use. Check the data.';
      }
      if (error.statusCode == 503) {
        return _es
            ? 'El servicio no está disponible. Inténtalo de nuevo.'
            : 'The service is unavailable. Try again.';
      }
    }
    return fallback;
  }

  Future<void> _editTable(HallTable table) async {
    final layout = _layout;
    if (layout == null) return;
    await showDialog<void>(
      context: context,
      builder: (_) => GeometryEditDialog(
        title: _es
            ? 'Editar mesa ${table.identifier}'
            : 'Edit table ${table.identifier}',
        spanish: _es,
        initial: GeometryValues(
          x: table.x,
          y: table.y,
          width: table.width,
          height: table.height,
          rotation: table.rotation,
        ),
        onSubmit: (edit) async {
          try {
            final update = await _api.updateTableGeometry(
              layout.hall.id,
              table.id,
              x: edit.x,
              y: edit.y,
              width: edit.width,
              height: edit.height,
              rotation: edit.rotation,
              version: _layoutVersion,
            );
            if (!mounted || _selected?.id != layout.hall.id) return null;
            _applyTableUpdate(update);
            return null;
          } on Object catch (error) {
            return _writeMessage(error);
          }
        },
      ),
    );
  }

  Future<void> _editWall(HallWall wall) async {
    final layout = _layout;
    if (layout == null) return;
    await showDialog<void>(
      context: context,
      builder: (_) => GeometryEditDialog(
        title: _es ? 'Editar pared #${wall.id}' : 'Edit wall #${wall.id}',
        spanish: _es,
        initial: GeometryValues(
          x: wall.x,
          y: wall.y,
          width: wall.width,
          height: wall.height,
          rotation: wall.rotation,
        ),
        onSubmit: (edit) async {
          try {
            final update = await _api.updateWallGeometry(
              layout.hall.id,
              wall.id,
              x: edit.x,
              y: edit.y,
              width: edit.width,
              height: edit.height,
              rotation: edit.rotation,
              version: _layoutVersion,
            );
            if (!mounted || _selected?.id != layout.hall.id) return null;
            _applyWallUpdate(update);
            return null;
          } on Object catch (error) {
            return _writeMessage(error);
          }
        },
      ),
    );
  }

  void _applyTableUpdate(TableGeometryUpdate update) {
    final layout = _layout;
    if (layout == null) return;
    final table = update.table;
    _recovery.event(
      OperationRealtimeEvent(
        kind: 'table.updated',
        hallId: layout.hall.id,
        layoutVersion: update.layoutVersion,
        permissionsVersion: layout.permissionsVersion,
        ordersVersion: _orders.ordersVersion ?? 1,
        entityId: table.id,
        fields: {
          'identifier': table.identifier,
          'x': table.x,
          'y': table.y,
          'width': table.width,
          'height': table.height,
          'rotation': table.rotation,
        },
      ),
    );
  }

  void _applyWallUpdate(WallGeometryUpdate update) {
    final layout = _layout;
    if (layout == null) return;
    final wall = update.wall;
    _recovery.event(
      OperationRealtimeEvent(
        kind: 'wall.updated',
        hallId: layout.hall.id,
        layoutVersion: update.layoutVersion,
        permissionsVersion: layout.permissionsVersion,
        ordersVersion: _orders.ordersVersion ?? 1,
        entityId: wall.id,
        fields: {
          'x': wall.x,
          'y': wall.y,
          'width': wall.width,
          'height': wall.height,
          'rotation': wall.rotation,
        },
      ),
    );
  }

  void _clearCanvasError() {
    if (_canvasError == null) return;
    setState(() => _canvasError = null);
  }

  void _onCanvasError(Object error) {
    if (!mounted) return;
    setState(() {
      _canvasError = _writeMessage(
        error,
        fallback: _es
            ? 'No se pudo guardar el cambio del lienzo.'
            : 'The canvas change could not be saved.',
      );
    });
    final hallId = _selected?.id;
    if (hallId != null) unawaited(_reconcileCanvas(hallId));
  }

  Future<void> _reconcileCanvas(int hallId) async {
    await _recovery.recover();
    if (!mounted || _selected?.id != hallId) return;
    await _recovery.checkVersions();
  }

  Future<void> _saveCanvasTable(HallTable table) async {
    final layout = _layout;
    if (layout == null) return;
    _ensureNoCollision(
      Placement.bounds(
        x: table.x,
        y: table.y,
        width: table.width,
        height: table.height,
        degrees: table.rotation,
      ),
      exceptTableId: table.id,
      label: _es ? 'mesa' : 'table',
    );
    final hallId = layout.hall.id;
    _clearCanvasError();
    final update = await _api.updateTableGeometry(
      hallId,
      table.id,
      x: table.x,
      y: table.y,
      width: table.width,
      height: table.height,
      rotation: table.rotation,
      version: _layoutVersion,
    );
    if (!mounted || _selected?.id != hallId) return;
    _applyTableUpdate(update);
    unawaited(_reconcileCanvas(hallId));
  }

  Future<void> _saveCanvasWall(HallWall wall) async {
    final layout = _layout;
    if (layout == null) return;
    _ensureNoCollision(
      Placement.bounds(
        x: wall.x,
        y: wall.y,
        width: wall.width,
        height: wall.height,
        degrees: wall.rotation,
      ),
      exceptWallId: wall.id,
      label: _es ? 'pared' : 'wall',
    );
    final hallId = layout.hall.id;
    _clearCanvasError();
    final update = await _api.updateWallGeometry(
      hallId,
      wall.id,
      x: wall.x,
      y: wall.y,
      width: wall.width,
      height: wall.height,
      rotation: wall.rotation,
      version: _layoutVersion,
    );
    if (!mounted || _selected?.id != hallId) return;
    _applyWallUpdate(update);
    unawaited(_reconcileCanvas(hallId));
  }

  LayoutTableStatus _canvasStatusOf(int tableId) {
    var waiting = false;
    var eating = false;
    for (final order in _orders.orders) {
      if (order.tableId != tableId || order.isClosed) continue;
      if (order.isWaiting) {
        waiting = true;
      } else {
        eating = true;
      }
    }
    if (waiting) return LayoutTableStatus.waiting;
    if (eating) return LayoutTableStatus.eating;
    return LayoutTableStatus.available;
  }

  Future<void> _deleteCanvasTables(Set<int> tableIds) async {
    final layout = _layout;
    if (layout == null || _structureBusy || tableIds.isEmpty) return;
    final confirmed = await _confirmStructureDelete(
      title: _es ? 'Borrar mesas' : 'Delete tables',
      message: _es
          ? 'Se borrarán ${tableIds.length} mesas del salón. Las mesas con pedidos o grupos no se pueden borrar.'
          : '${tableIds.length} tables will be deleted from the hall. Tables with orders or groups cannot be deleted.',
      confirmKey: const ValueKey('operation-canvas-delete-confirm'),
    );
    if (confirmed != true || !mounted) return;
    await _runStructureMutation((hallId) async {
      for (final tableId in tableIds) {
        await _api.deleteTable(hallId, tableId);
      }
    });
  }

  Future<void> _deleteCanvasWalls(Set<int> wallIds) async {
    final layout = _layout;
    if (layout == null || _structureBusy || wallIds.isEmpty) return;
    final confirmed = await _confirmStructureDelete(
      title: _es ? 'Borrar paredes' : 'Delete walls',
      message: _es
          ? 'Se borrarán ${wallIds.length} paredes del salón.'
          : '${wallIds.length} walls will be deleted from the hall.',
      confirmKey: const ValueKey('operation-canvas-delete-walls-confirm'),
    );
    if (confirmed != true || !mounted) return;
    await _runStructureMutation((hallId) async {
      for (final wallId in wallIds) {
        await _api.deleteWall(hallId, wallId);
      }
    });
  }

  Future<void> _groupCanvasTables(List<int> tableIds) async {
    final layout = _layout;
    if (layout == null || _structureBusy || tableIds.length < 2) return;
    final hallId = layout.hall.id;
    await showDialog<void>(
      context: context,
      builder: (_) => GroupCreateDialog(
        spanish: _es,
        onSubmit: (visibleIdentifier) async {
          final currentLayout = _layout;
          if (currentLayout == null || currentLayout.hall.id != hallId) {
            return null;
          }
          try {
            final group = await _api.createGroup(hallId, visibleIdentifier);
            for (final tableId in tableIds) {
              final current = _groupForTable(currentLayout, tableId);
              if (current != null) {
                await _api.removeTableFromGroup(hallId, current.id, tableId);
              }
              await _api.addTableToGroup(hallId, group.id, tableId);
            }
            if (!mounted || _selected?.id != hallId) return null;
            await _reloadAfterStructure(hallId);
            return null;
          } on Object catch (error) {
            if (!mounted) return null;
            setState(() => _structureError = _structureWriteMessage(error));
            if (_selected?.id == hallId) await _reloadAfterStructure(hallId);
            return null;
          }
        },
      ),
    );
  }

  Future<void> _ungroupCanvasTables(Set<int> tableIds) async {
    final layout = _layout;
    if (layout == null || _structureBusy || tableIds.isEmpty) return;
    final memberships = <({int groupId, int tableId})>[
      for (final group in layout.groups)
        for (final tableId in group.tableIds)
          if (tableIds.contains(tableId)) (groupId: group.id, tableId: tableId),
    ];
    if (memberships.isEmpty) return;
    await _runStructureMutation((hallId) async {
      for (final membership in memberships) {
        await _api.removeTableFromGroup(
          hallId,
          membership.groupId,
          membership.tableId,
        );
      }
    });
  }

  Future<void> _pasteCanvasTable(HallTable source, Offset position) async {
    final layout = _layout;
    if (layout == null || _structureBusy) return;
    final hallId = layout.hall.id;
    final spot = _nearestFreePosition(
      Offset(position.dx - source.width / 2, position.dy - source.height / 2),
      width: source.width,
      height: source.height,
    );
    await showDialog<void>(
      context: context,
      builder: (_) => StructureEntityDialog(
        prefix: 'canvas-paste-table',
        title: _es ? 'Pegar mesa' : 'Paste table',
        spanish: _es,
        withIdentifier: true,
        initial: StructureCreateValues(
          x: spot.dx,
          y: spot.dy,
          width: source.width,
          height: source.height,
          rotation: source.rotation,
        ),
        onSubmit: (values) async {
          try {
            await _api.createTable(
              hallId,
              identifier: values.identifier,
              x: values.x,
              y: values.y,
              width: values.width,
              height: values.height,
              rotation: values.rotation,
            );
            if (!mounted || _selected?.id != hallId) return null;
            await _reloadAfterStructure(hallId);
            return null;
          } on Object catch (error) {
            return _structureWriteMessage(error);
          }
        },
      ),
    );
  }

  Future<void> _pasteCanvasWall(HallWall source, Offset position) async {
    final layout = _layout;
    if (layout == null || _structureBusy) return;
    final hallId = layout.hall.id;
    await showDialog<void>(
      context: context,
      builder: (_) => StructureEntityDialog(
        prefix: 'canvas-paste-wall',
        title: _es ? 'Pegar pared' : 'Paste wall',
        spanish: _es,
        withIdentifier: false,
        initial: StructureCreateValues(
          x: position.dx - source.width / 2,
          y: position.dy - source.height / 2,
          width: source.width,
          height: source.height,
          rotation: source.rotation,
        ),
        onSubmit: (values) async {
          try {
            await _api.createWall(
              hallId,
              x: values.x,
              y: values.y,
              width: values.width,
              height: values.height,
              rotation: values.rotation,
            );
            if (!mounted || _selected?.id != hallId) return null;
            await _reloadAfterStructure(hallId);
            return null;
          } on Object catch (error) {
            return _structureWriteMessage(error);
          }
        },
      ),
    );
  }

  HallGroup? _groupForTable(HallLayout layout, int tableId) {
    for (final group in layout.groups) {
      if (group.tableIds.contains(tableId)) return group;
    }
    return null;
  }

  String _writeMessage(Object error, {String? fallback}) {
    if (error is _CollisionError) return error.message;
    if (error is OperationApiException) {
      switch (error.code) {
        case 'HALL_FORBIDDEN':
          return _es
              ? 'No tienes permiso para editar este salón.'
              : 'You cannot edit this hall.';
        case 'ADMIN_REQUIRED':
          return _es
              ? 'Solo un administrador puede editar el salón.'
              : 'Only an administrator can edit the hall.';
        case 'HALL_NOT_FOUND':
          return _es
              ? 'El salón ya no está disponible.'
              : 'The hall is no longer available.';
        case 'TABLE_NOT_FOUND':
          return _es
              ? 'La mesa ya no existe en este salón.'
              : 'The table no longer exists in this hall.';
        case 'WALL_NOT_FOUND':
          return _es ? 'La pared ya no existe.' : 'The wall no longer exists.';
        case 'GROUP_NOT_FOUND':
          return _es
              ? 'El grupo ya no existe en este salón.'
              : 'The group no longer exists in this hall.';
        case 'TABLE_EXISTS':
          return _es
              ? 'Ya existe una mesa con ese identificador.'
              : 'A table with that identifier already exists.';
        case 'GROUP_EXISTS':
          return _es
              ? 'Ya existe un grupo con ese identificador.'
              : 'A group with that identifier already exists.';
        case 'INVALID_SESSION':
          return _es
              ? 'La sesión no es válida. Vuelve a iniciar sesión.'
              : 'The session is invalid. Sign in again.';
        case 'VALIDATION_ERROR':
          return _es
              ? 'Los valores no son válidos para el servidor.'
              : 'The values are not valid for the server.';
        case 'INVALID_JSON':
          return _es
              ? 'El servidor rechazó los datos enviados.'
              : 'The server rejected the submitted data.';
        case 'RESOURCE_IN_USE':
          return _es
              ? 'La mesa está en uso o pertenece a un grupo.'
              : 'The table is in use or belongs to a group.';
        case 'DATABASE_UNAVAILABLE':
          return _es
              ? 'El servicio no está disponible. Inténtalo de nuevo.'
              : 'The service is unavailable. Try again.';
      }
      if (error.statusCode == 409) {
        return _es
            ? 'El recurso cambió o está en uso. Revisa los datos.'
            : 'The resource changed or is in use. Check the data.';
      }
      if (error.statusCode == 503) {
        return _es
            ? 'El servicio no está disponible. Inténtalo de nuevo.'
            : 'The service is unavailable. Try again.';
      }
    }
    return fallback ??
        (_es
            ? 'No se pudo guardar la geometría.'
            : 'The geometry could not be saved.');
  }

  /// Comprueba que un elemento no se solape con ninguno existente.
  void _ensureNoCollision(
    Rect candidate, {
    int? exceptTableId,
    int? exceptWallId,
    required String label,
  }) {
    final layout = _layout;
    if (layout == null) return;
    final occupied = Placement.occupied(
      layout,
      exceptTableId: exceptTableId,
      exceptWallId: exceptWallId,
    );
    if (!Placement.collides(candidate, occupied)) return;
    throw _CollisionError(
      _es
          ? 'La $label se solapa con otro elemento; se ha devuelto a su posición.'
          : 'The $label overlaps another element; it was moved back.',
    );
  }

  /// Posición libre más cercana a [preferred] para un elemento del tamaño
  /// indicado. Si el centro está ocupado, busca en anillos sobre la rejilla
  /// hasta encontrar un hueco sin colisiones.
  Offset _nearestFreePosition(
    Offset preferred, {
    required double width,
    required double height,
  }) {
    final layout = _layout;
    return Placement.nearestFree(
      preferred: preferred,
      width: width,
      height: height,
      occupied: layout == null ? const [] : Placement.occupied(layout),
    );
  }

  /// Centro del contenido actual del salón en coordenadas lógicas.
  ///
  /// El lienzo usa 30000×30000 con origen en (12000, 12000); al abrir un salón
  /// la cámara encuadra su contenido, así que colocar aquí lo nuevo lo deja
  /// visible sin pedir coordenadas. Sin contenido se usa el origen.
  Offset _contentCenter() {
    final layout = _layout;
    if (layout == null) return const Offset(12000, 12000);
    double? left, top, right, bottom;
    for (final table in layout.tables) {
      left = left == null ? table.x : (table.x < left ? table.x : left);
      top = top == null ? table.y : (table.y < top ? table.y : top);
      final tableRight = table.x + table.width;
      final tableBottom = table.y + table.height;
      right = right == null
          ? tableRight
          : (tableRight > right ? tableRight : right);
      bottom = bottom == null
          ? tableBottom
          : (tableBottom > bottom ? tableBottom : bottom);
    }
    for (final wall in layout.walls) {
      left = left == null ? wall.x : (wall.x < left ? wall.x : left);
      top = top == null ? wall.y : (wall.y < top ? wall.y : top);
      final wallRight = wall.x + wall.width;
      final wallBottom = wall.y + wall.height;
      right = right == null ? wallRight : (wallRight > right ? wallRight : right);
      bottom = bottom == null
          ? wallBottom
          : (wallBottom > bottom ? wallBottom : bottom);
    }
    if (left == null || top == null || right == null || bottom == null) {
      return const Offset(12000, 12000);
    }
    return Offset((left + right) / 2, (top + bottom) / 2);
  }

  Future<void> _openCreateTable() async {
    final layout = _layout;
    if (layout == null || _structureBusy) return;
    final hallId = layout.hall.id;
    const width = 80.0;
    const height = 80.0;
    final center = _contentCenter();
    final spot = _nearestFreePosition(
      Offset(center.dx - width / 2, center.dy - height / 2),
      width: width,
      height: height,
    );
    await showDialog<void>(
      context: context,
      builder: (_) => StructureEntityDialog(
        prefix: 'structure-table',
        title: _es ? 'Nueva mesa' : 'New table',
        spanish: _es,
        withIdentifier: true,
        showGeometry: false,
        initial: StructureCreateValues(
          x: spot.dx,
          y: spot.dy,
          width: width,
          height: height,
          rotation: 0,
        ),
        onSubmit: (values) async {
          try {
            await _api.createTable(
              hallId,
              identifier: values.identifier,
              x: values.x,
              y: values.y,
              width: values.width,
              height: values.height,
              rotation: values.rotation,
            );
            if (!mounted || _selected?.id != hallId) return null;
            await _reloadAfterStructure(hallId);
            return null;
          } on Object catch (error) {
            return _structureWriteMessage(error);
          }
        },
      ),
    );
  }

  /// Alta directa de pared centrada: no tiene identificador ni coordenadas que
  /// pedir; el tamaño y la posición se ajustan arrastrando después.
  Future<void> _openCreateWall() async {
    final layout = _layout;
    if (layout == null || _structureBusy) return;
    final hallId = layout.hall.id;
    const width = 200.0;
    const height = 10.0;
    final center = _contentCenter();
    final spot = _nearestFreePosition(
      Offset(center.dx - width / 2, center.dy - height / 2),
      width: width,
      height: height,
    );
    try {
      await _api.createWall(
        hallId,
        x: spot.dx,
        y: spot.dy,
        width: width,
        height: height,
        rotation: 0,
      );
      if (!mounted || _selected?.id != hallId) return;
      await _reloadAfterStructure(hallId);
    } on Object catch (error) {
      if (!mounted) return;
      setState(() => _structureError = _structureWriteMessage(error));
    }
  }
  Future<void> _runStructureMutation(
    Future<void> Function(int hallId) action,
  ) async {
    final hallId = _selected?.id;
    if (hallId == null || _structureBusy) return;
    setState(() {
      _structureBusy = true;
      _structureError = null;
    });
    try {
      await action(hallId);
      if (!mounted) return;
      setState(() => _structureBusy = false);
      if (_selected?.id != hallId) return;
      await _reloadAfterStructure(hallId);
    } on Object catch (error) {
      if (!mounted) return;
      setState(() {
        _structureBusy = false;
        _structureError = _structureWriteMessage(error);
      });
    }
  }

  Future<void> _reloadAfterStructure(int hallId) async {
    await _recovery.recover();
    if (!mounted || _selected?.id != hallId) return;
    await _recovery.checkVersions();
  }

  Future<bool?> _confirmStructureDelete({
    required String title,
    required String message,
    required Key confirmKey,
  }) {
    return showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        key: const ValueKey('structure-delete-dialog'),
        title: Text(title),
        content: Text(message),
        actions: [
          TextButton(
            key: const ValueKey('structure-delete-cancel'),
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(_es ? 'Cancelar' : 'Cancel'),
          ),
          FilledButton(
            key: confirmKey,
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(_es ? 'Borrar' : 'Delete'),
          ),
        ],
      ),
    );
  }

  String _structureWriteMessage(Object error) => _writeMessage(
    error,
    fallback: _es
        ? 'No se pudo guardar la estructura del salón.'
        : 'The hall structure could not be saved.',
  );

  String _message(Object error, String fallback) {
    if (error is OperationApiException) {
      switch (error.code) {
        case 'HALL_FORBIDDEN':
          return _es
              ? 'No tienes acceso a este salón.'
              : 'You cannot access this hall.';
        case 'HALL_NOT_FOUND':
          return _es
              ? 'El salón ya no está disponible.'
              : 'The hall is no longer available.';
        case 'INVALID_SESSION':
          return _es
              ? 'La sesión no es válida. Vuelve a iniciar sesión.'
              : 'The session is invalid. Sign in again.';
      }
    }
    return fallback;
  }

  @override
  Widget build(BuildContext context) {
    if (_selected != null) return _editorContent();
    return ListView(
      padding: const EdgeInsets.fromLTRB(28, 28, 28, 32),
      children: [
        _header(),
        const SizedBox(height: 20),
        if (_realtimeNotice != null) ...[
          OperationRealtimeBanner(
            message: _realtimeNotice!,
            retryLabel: _es ? 'Reintentar' : 'Retry',
            onRetry: _realtime.canRetry ? _realtime.retry : null,
          ),
          const SizedBox(height: 12),
        ],
        HallCreatePanel(
          spanish: _es,
          controller: _newHallName,
          busy: _creatingHall,
          error: _createHallError,
          onSubmit: _createHall,
        ),
        const SizedBox(height: 20),
        ..._hallsContent(),
      ],
    );
  }

  /// Editor del salón seleccionado a pantalla completa: barra superior
  /// compacta y lienzo ocupando todo el espacio disponible.
  Widget _editorContent() {
    final layout = _layout;
    final hall = _selected!;
    if (_layoutError != null) {
      return Padding(
        padding: const EdgeInsets.all(24),
        child: _ErrorPanel(
          message: _layoutError!,
          retryKey: const ValueKey('operation-layout-retry'),
          retryLabel: _es ? 'Reintentar' : 'Retry',
          onRetry: _retryLayout,
        ),
      );
    }
    if (_loadingLayout || layout == null) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(24),
          child: CircularProgressIndicator(
            key: ValueKey('operation-layout-loading'),
          ),
        ),
      );
    }
    final hidden = hall.hidden;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_realtimeNotice != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
            child: OperationRealtimeBanner(
              message: _realtimeNotice!,
              retryLabel: _es ? 'Reintentar' : 'Retry',
              onRetry: _realtime.canRetry ? _realtime.retry : null,
            ),
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
          child: Row(
            children: [
              IconButton(
                key: const ValueKey('operation-hall-back'),
                tooltip: _es ? 'Volver a los salones' : 'Back to halls',
                icon: const Icon(Icons.arrow_back_outlined),
                onPressed: _leaveHall,
              ),
              const SizedBox(width: 4),
              Expanded(
                child: Wrap(
                  spacing: 10,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      hall.name,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w700,
                        color: _ink,
                      ),
                    ),
                    if (hidden)
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 3,
                        ),
                        decoration: BoxDecoration(
                          color: _hiddenSurface,
                          borderRadius: BorderRadius.circular(20),
                        ),
                        child: Text(
                          _es ? 'Oculto' : 'Hidden',
                          style: const TextStyle(
                            color: _hiddenInk,
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    Text(
                      _recovery.syncing
                          ? (_es ? 'Sincronizando…' : 'Synchronizing…')
                          : _recovery.live
                          ? (_es ? 'En vivo' : 'Live')
                          : (_es
                                ? 'Sin sincronización en vivo'
                                : 'Not live'),
                      key: const ValueKey('operation-sync-state'),
                      style: const TextStyle(color: _muted, fontSize: 12),
                    ),
                  ],
                ),
              ),
              OutlinedButton.icon(
                key: const ValueKey('operation-hall-visibility-toggle'),
                onPressed: _togglingVisibility ? null : () => unawaited(_confirmToggleHidden(hall)),
                icon: Icon(
                  hidden
                      ? Icons.visibility_outlined
                      : Icons.visibility_off_outlined,
                  size: 18,
                ),
                label: Text(
                  hidden
                      ? (_es ? 'Mostrar salón' : 'Show hall')
                      : (_es ? 'Ocultar salón' : 'Hide hall'),
                ),
              ),
              const SizedBox(width: 8),
              OutlinedButton.icon(
                key: const ValueKey('operation-assignments-open'),
                onPressed: () => _toggleAssignments(hall),
                icon: const Icon(Icons.group_outlined, size: 18),
                label: Text(
                  _assignmentsHallId == hall.id
                      ? (_es ? 'Cerrar asignaciones' : 'Close assignments')
                      : (_es ? 'Asignaciones' : 'Assignments'),
                ),
              ),
            ],
          ),
        ),
        if (_visibilityError != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
            child: Text(
              _visibilityError!,
              key: const ValueKey('operation-hall-visibility-error'),
              style: const TextStyle(color: _hiddenInk, fontSize: 13),
            ),
          ),
        if (_structureError != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
            child: Text(
              _structureError!,
              key: const ValueKey('operation-structure-error'),
              style: const TextStyle(color: _hiddenInk, fontSize: 13),
            ),
          ),
        Expanded(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      // Con el panel de asignaciones abierto el lienzo se
                      // estrecha: los accesos pasan a iconos con tooltip.
                      final compact = constraints.maxWidth < 760;
                      final createTable = compact
                          ? IconButton(
                              key: const ValueKey('operation-create-table'),
                              tooltip: _es ? 'Nueva mesa' : 'New table',
                              onPressed: _structureBusy
                                  ? null
                                  : () => unawaited(_openCreateTable()),
                              icon: const Icon(
                                Icons.table_restaurant_outlined,
                              ),
                            )
                          : OutlinedButton.icon(
                              key: const ValueKey('operation-create-table'),
                              onPressed: _structureBusy
                                  ? null
                                  : () => unawaited(_openCreateTable()),
                              icon: const Icon(
                                Icons.table_restaurant_outlined,
                                size: 18,
                              ),
                              label: Text(_es ? 'Nueva mesa' : 'New table'),
                            );
                      final createWall = compact
                          ? IconButton(
                              key: const ValueKey('operation-create-wall'),
                              tooltip: _es ? 'Nueva pared' : 'New wall',
                              onPressed: _structureBusy
                                  ? null
                                  : () => unawaited(_openCreateWall()),
                              icon: const Icon(Icons.linear_scale_outlined),
                            )
                          : OutlinedButton.icon(
                              key: const ValueKey('operation-create-wall'),
                              onPressed: _structureBusy
                                  ? null
                                  : () => unawaited(_openCreateWall()),
                              icon: const Icon(
                                Icons.linear_scale_outlined,
                                size: 18,
                              ),
                              label: Text(_es ? 'Nueva pared' : 'New wall'),
                            );
                      return HallCanvasPanel(
                        layout: layout,
                        spanish: _es,
                        statusOf: _canvasStatusOf,
                        error: _canvasError,
                        onTableGeometryChanged: _saveCanvasTable,
                        onWallGeometryChanged: _saveCanvasWall,
                        onDeleteTables: (ids) =>
                            unawaited(_deleteCanvasTables(ids)),
                        onDeleteWalls: (ids) =>
                            unawaited(_deleteCanvasWalls(ids)),
                        onGroupTables: (ids) =>
                            unawaited(_groupCanvasTables(ids)),
                        onUngroupTables: (ids) =>
                            unawaited(_ungroupCanvasTables(ids)),
                        onPasteTable: (source, position) =>
                            unawaited(_pasteCanvasTable(source, position)),
                        onPasteWall: (source, position) =>
                            unawaited(_pasteCanvasWall(source, position)),
                        onEditTable: (table) => unawaited(_editTable(table)),
                        onEditWall: (wall) => unawaited(_editWall(wall)),
                        onError: _onCanvasError,
                        fullScreen: true,
                        cameraLeading: [
                          createTable,
                          const SizedBox(width: 8),
                          createWall,
                        ],
                      );
                    },
                  ),
                ),
              ),
              if (_assignmentsHallId == layout.hall.id) ...[
                const SizedBox(width: 12),
                SizedBox(
                  width: 340,
                  child: AssignmentsPanel(
                    hall: hall,
                    spanish: _es,
                    employees: _directory,
                    userIds: _assignments,
                    selectedUserId: _pendingEmployeeId,
                    loading: _loadingAssignments || _loadingDirectory,
                    busy: _writingAssignment,
                    error: _assignmentsError ?? _directoryError,
                    writeError: _assignmentWriteError,
                    onSelected: (value) =>
                        setState(() => _pendingEmployeeId = value),
                    onRetry: () => unawaited(_loadAssignments()),
                    onAdd: _addEmployee,
                    onRemove: _removeEmployee,
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }

  Widget _header() => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(
        _es ? 'Operación' : 'Operation',
        style: const TextStyle(
          fontSize: 28,
          fontWeight: FontWeight.w700,
          color: _ink,
        ),
      ),
      const SizedBox(height: 5),
      Text(
        _es
            ? 'Salones y distribución; edita la geometría de mesas y paredes.'
            : 'Halls and layout; edit table and wall geometry.',
        style: const TextStyle(color: _muted),
      ),
    ],
  );

  List<Widget> _hallsContent() {
    if (_loadingHalls) {
      return const [
        Center(
          child: Padding(
            padding: EdgeInsets.all(24),
            child: CircularProgressIndicator(
              key: ValueKey('operation-halls-loading'),
            ),
          ),
        ),
      ];
    }
    final error = _hallsError;
    if (error != null) {
      return [
        _ErrorPanel(
          message: error,
          retryKey: const ValueKey('operation-halls-retry'),
          retryLabel: _es ? 'Reintentar' : 'Retry',
          onRetry: _loadHalls,
        ),
      ];
    }
    if (_halls.isEmpty) {
      return [
        _Notice(
          icon: Icons.domain_disabled_outlined,
          message: _es ? 'No hay salones disponibles.' : 'No halls available.',
        ),
      ];
    }
    return [
      LayoutBuilder(
        builder: (context, constraints) {
          // 3 columnas en escritorio, 2 en pantallas estrechas (móvil).
          final columns = constraints.maxWidth >= 960 ? 3 : 2;
          const spacing = 14.0;
          const cardHeight = 150.0;
          final columnWidth =
              (constraints.maxWidth - spacing * (columns - 1)) / columns;
          return GridView.count(
            key: const ValueKey('operation-halls-grid'),
            crossAxisCount: columns,
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            mainAxisSpacing: spacing,
            crossAxisSpacing: spacing,
            childAspectRatio: columnWidth / cardHeight,
            children: [
              for (final hall in _halls)
                _HallTile(
                  hall: hall,
                  spanish: _es,
                  selected: _selected?.id == hall.id,
                  onTap: () => _select(hall),
                ),
            ],
          );
        },
      ),
    ];
  }

}

/// Colisión detectada en el cliente antes de persistir un movimiento.
class _CollisionError implements Exception {
  const _CollisionError(this.message);

  final String message;
}

class _HallTile extends StatelessWidget {
  const _HallTile({
    required this.hall,
    required this.spanish,
    required this.selected,
    required this.onTap,
  });

  final HallSummary hall;
  final bool spanish;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        key: ValueKey('operation-hall-${hall.id}'),
        onTap: onTap,
        borderRadius: BorderRadius.circular(18),
        child: Ink(
          decoration: BoxDecoration(
            color: selected ? const Color(0xFFEEF4FA) : Colors.white,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(
              color: selected ? const Color(0xFF3D6B99) : _line,
              width: selected ? 2 : 1,
            ),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.04),
                blurRadius: 8,
                offset: const Offset(0, 2),
              ),
            ],
          ),
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Stack(
              children: [
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Container(
                      width: 52,
                      height: 52,
                      decoration: BoxDecoration(
                        color: const Color(0xFFEEF2F7),
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: const Icon(
                        Icons.meeting_room_outlined,
                        size: 28,
                        color: _accent,
                      ),
                    ),
                    const SizedBox(height: 14),
                    Text(
                      hall.name,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: _ink,
                        fontSize: 17,
                        fontWeight: FontWeight.w700,
                        height: 1.2,
                      ),
                    ),
                  ],
                ),
                if (selected)
                  const Positioned(
                    top: 0,
                    right: 0,
                    child: Icon(
                      Icons.check_circle,
                      size: 22,
                      color: Color(0xFF3D6B99),
                    ),
                  ),
                if (hall.hidden)
                  Positioned(
                    top: 0,
                    right: selected ? 30 : 0,
                    child: Container(
                      key: ValueKey('operation-hall-hidden-${hall.id}'),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 5,
                      ),
                      decoration: BoxDecoration(
                        color: _hiddenSurface,
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: Text(
                        spanish ? 'Oculto' : 'Hidden',
                        style: const TextStyle(
                          color: _hiddenInk,
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Notice extends StatelessWidget {
  const _Notice({required this.icon, required this.message});

  final IconData icon;
  final String message;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(24),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: _line),
      ),
      child: Row(
        children: [
          Icon(icon, color: _accent),
          const SizedBox(width: 12),
          Expanded(
            child: Text(message, style: const TextStyle(color: _muted)),
          ),
        ],
      ),
    );
  }
}

class _ErrorPanel extends StatelessWidget {
  const _ErrorPanel({
    required this.message,
    required this.retryKey,
    required this.retryLabel,
    required this.onRetry,
  });

  final String message;
  final Key retryKey;
  final String retryLabel;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: _line),
      ),
      child: Row(
        children: [
          const Icon(Icons.cloud_off_outlined, color: _hiddenInk),
          const SizedBox(width: 12),
          Expanded(
            child: Text(message, style: const TextStyle(color: _hiddenInk)),
          ),
          const SizedBox(width: 12),
          OutlinedButton.icon(
            key: retryKey,
            onPressed: onRetry,
            icon: const Icon(Icons.refresh, size: 18),
            label: Text(retryLabel),
          ),
        ],
      ),
    );
  }
}
