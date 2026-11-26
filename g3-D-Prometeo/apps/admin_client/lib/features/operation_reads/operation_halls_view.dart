import 'dart:async';

import 'package:flutter/material.dart';
import 'package:hall_layout_editor/hall_layout_editor.dart'
    show LayoutTableStatus;

import '../../services/operation_api/operation_api.dart';
import '../../services/realtime_api/realtime_api.dart';
import 'parts/geometry_edit_dialog.dart';
import 'parts/hall_canvas_panel.dart';
import 'parts/hall_management.dart';
import 'parts/orders_controller.dart';
import 'parts/orders_messages.dart';
import 'parts/orders_panel.dart';
import 'parts/realtime_banner.dart';
import 'parts/realtime_controller.dart';
import 'parts/realtime_events.dart';
import 'parts/recovery_controller.dart';
import 'parts/structure_dialogs.dart';
import 'parts/structure_management.dart';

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
  });

  final String token;
  final bool spanish;

  /// Solo para pruebas; por defecto usa la identidad única del cliente.
  final OperationApi? api;

  /// Solo para pruebas; por defecto el cliente crea su `RealtimeClient`.
  final RealtimeClient? realtime;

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
  String? _ordersTableError;
  final TextEditingController _newHallName = TextEditingController();
  final TextEditingController _employeeId = TextEditingController();
  bool _creatingHall = false;
  String? _createHallError;
  bool _togglingVisibility = false;
  String? _visibilityError;
  int? _assignmentsHallId;
  List<int> _assignments = const [];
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
    _employeeId.dispose();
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
      _employeeId.clear();
      _selectionNotice = null;
      _ordersTableError = null;
    });
    _recovery.select(hall.id);
    _orders.select(hall.id);
    _realtime.select(hall.id);
  }

  void _retryLayout() {
    unawaited(_recovery.recover());
    unawaited(_orders.reload());
    _realtime.resubscribe();
  }

  Future<void> _openTableOrder(HallTable table) async {
    if (_ordersTableError != null) {
      setState(() => _ordersTableError = null);
    }
    try {
      await _orders.createTableOrder(table.id);
    } on Object catch (error) {
      if (!mounted) return;
      setState(() => _ordersTableError = ordersErrorMessage(error, _es));
    }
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
      _ordersTableError = null;
      _selectionNotice = notice;
    });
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
      _employeeId.clear();
    });
    await _loadAssignments();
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
    if (hallId == null || _writingAssignment) return;
    final userId = int.tryParse(_employeeId.text.trim());
    if (userId == null || userId <= 0) {
      setState(() {
        _assignmentWriteError = _es
            ? 'Introduce un id de mesero positivo.'
            : 'Enter a positive employee id.';
      });
      return;
    }
    setState(() {
      _writingAssignment = true;
      _assignmentWriteError = null;
    });
    try {
      await _api.assignEmployee(hallId, userId);
      if (!mounted) return;
      _employeeId.clear();
      setState(() => _writingAssignment = false);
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
    await showDialog<void>(
      context: context,
      builder: (_) => StructureEntityDialog(
        prefix: 'canvas-paste-table',
        title: _es ? 'Pegar mesa' : 'Paste table',
        spanish: _es,
        withIdentifier: true,
        initial: StructureCreateValues(
          x: position.dx - source.width / 2,
          y: position.dy - source.height / 2,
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

  Future<void> _openCreateTable({Offset? position}) async {
    final layout = _layout;
    if (layout == null || _structureBusy) return;
    final hallId = layout.hall.id;
    await showDialog<void>(
      context: context,
      builder: (_) => StructureEntityDialog(
        prefix: 'structure-table',
        title: _es ? 'Nueva mesa' : 'New table',
        spanish: _es,
        withIdentifier: true,
        initial: StructureCreateValues(
          x: position == null ? 0 : position.dx - 40,
          y: position == null ? 0 : position.dy - 40,
          width: 80,
          height: 80,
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

  Future<void> _openCreateWall({Offset? position}) async {
    final layout = _layout;
    if (layout == null || _structureBusy) return;
    final hallId = layout.hall.id;
    await showDialog<void>(
      context: context,
      builder: (_) => StructureEntityDialog(
        prefix: 'structure-wall',
        title: _es ? 'Nueva pared' : 'New wall',
        spanish: _es,
        withIdentifier: false,
        initial: StructureCreateValues(
          x: position == null ? 0 : position.dx - 100,
          y: position == null ? 0 : position.dy - 5,
          width: 200,
          height: 10,
          rotation: 0,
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

  Future<void> _openCreateGroup() async {
    final layout = _layout;
    if (layout == null || _structureBusy) return;
    final hallId = layout.hall.id;
    await showDialog<void>(
      context: context,
      builder: (_) => GroupCreateDialog(
        spanish: _es,
        onSubmit: (visibleIdentifier) async {
          try {
            await _api.createGroup(hallId, visibleIdentifier);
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

  Future<void> _deleteTable(HallTable table) async {
    final layout = _layout;
    if (layout == null || _structureBusy) return;
    final confirmed = await _confirmStructureDelete(
      title: _es ? 'Borrar mesa' : 'Delete table',
      message: _es
          ? 'Se borrará la mesa ${table.identifier} (#${table.id}) del salón.'
          : 'Table ${table.identifier} (#${table.id}) will be deleted from the hall.',
      confirmKey: ValueKey('operation-table-delete-confirm-${table.id}'),
    );
    if (confirmed != true || !mounted) return;
    await _runStructureMutation((hallId) => _api.deleteTable(hallId, table.id));
  }

  Future<void> _deleteWall(HallWall wall) async {
    final layout = _layout;
    if (layout == null || _structureBusy) return;
    final confirmed = await _confirmStructureDelete(
      title: _es ? 'Borrar pared' : 'Delete wall',
      message: _es
          ? 'Se borrará la pared #${wall.id} del salón.'
          : 'Wall #${wall.id} will be deleted from the hall.',
      confirmKey: ValueKey('operation-wall-delete-confirm-${wall.id}'),
    );
    if (confirmed != true || !mounted) return;
    await _runStructureMutation((hallId) => _api.deleteWall(hallId, wall.id));
  }

  Future<void> _deleteGroup(HallGroup group) async {
    final layout = _layout;
    if (layout == null || _structureBusy) return;
    final confirmed = await _confirmStructureDelete(
      title: _es ? 'Borrar grupo' : 'Delete group',
      message: _es
          ? 'Se borrará el grupo ${group.visibleIdentifier} (#${group.id}) y sus enlaces.'
          : 'Group ${group.visibleIdentifier} (#${group.id}) and its links will be deleted.',
      confirmKey: ValueKey('operation-group-delete-confirm-${group.id}'),
    );
    if (confirmed != true || !mounted) return;
    await _runStructureMutation((hallId) => _api.deleteGroup(hallId, group.id));
  }

  Future<void> _addTableToGroup(HallGroup group, int tableId) =>
      _runStructureMutation(
        (hallId) => _api.addTableToGroup(hallId, group.id, tableId),
      );

  Future<void> _removeTableFromGroup(HallGroup group, int tableId) =>
      _runStructureMutation(
        (hallId) => _api.removeTableFromGroup(hallId, group.id, tableId),
      );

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
        if (_selected != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Text(
              _recovery.syncing
                  ? (_es ? 'Sincronizando…' : 'Synchronizing…')
                  : _recovery.live
                  ? (_es ? 'En vivo' : 'Live')
                  : (_es ? 'Sin sincronización en vivo' : 'Not live'),
              key: const ValueKey('operation-sync-state'),
            ),
          ),
        HallCreatePanel(
          spanish: _es,
          controller: _newHallName,
          busy: _creatingHall,
          error: _createHallError,
          onSubmit: _createHall,
        ),
        const SizedBox(height: 20),
        ..._hallsContent(),
        const SizedBox(height: 24),
        _layoutContent(),
        if (_selected != null &&
            !_orders.permissionsBlocked &&
            _realtime.connection !=
                OperationRealtimeConnection.authenticationRequired) ...[
          const SizedBox(height: 20),
          if (_ordersTableError != null) ...[
            Text(
              _ordersTableError!,
              key: const ValueKey('orders-table-error'),
              style: const TextStyle(color: _hiddenInk),
            ),
            const SizedBox(height: 8),
          ],
          OrdersPanel(
            spanish: _es,
            controller: _orders,
            tables: _layout?.tables ?? const [],
          ),
        ],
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

  Widget _layoutContent() {
    if (_selected == null) {
      return Text(
        _es
            ? 'Selecciona un salón para ver su distribución.'
            : 'Select a hall to view its layout.',
        style: const TextStyle(color: _muted),
      );
    }
    if (_loadingLayout) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(24),
          child: CircularProgressIndicator(
            key: ValueKey('operation-layout-loading'),
          ),
        ),
      );
    }
    final error = _layoutError;
    if (error != null) {
      return _ErrorPanel(
        message: error,
        retryKey: const ValueKey('operation-layout-retry'),
        retryLabel: _es ? 'Reintentar' : 'Retry',
        onRetry: _retryLayout,
      );
    }
    final layout = _layout;
    if (layout == null) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _LayoutPanel(
          layout: layout,
          spanish: _es,
          layoutVersion: _layoutVersion,
          onEditTable: _editTable,
          onEditWall: _editWall,
          onOrderTable: _openTableOrder,
          occupiedTableIds: {
            for (final order in _orders.orders)
              if (order.tableId != null) order.tableId!,
          },
          onToggleHidden: () => _confirmToggleHidden(layout.hall),
          onToggleAssignments: () => _toggleAssignments(layout.hall),
          assignmentsOpen: _assignmentsHallId == layout.hall.id,
          busy: _togglingVisibility,
          actionError: _visibilityError,
          structureBusy: _structureBusy,
          structureError: _structureError,
          onCreateTable: () => unawaited(_openCreateTable()),
          onCreateWall: () => unawaited(_openCreateWall()),
          onCreateGroup: _openCreateGroup,
          onDeleteTable: _deleteTable,
          onDeleteWall: _deleteWall,
          onDeleteGroup: _deleteGroup,
          onAddTableToGroup: _addTableToGroup,
          onRemoveTableFromGroup: _removeTableFromGroup,
          canvasError: _canvasError,
          canvasStatusOf: _canvasStatusOf,
          onCanvasTableGeometryChanged: _saveCanvasTable,
          onCanvasWallGeometryChanged: _saveCanvasWall,
          onCanvasDeleteTables: (ids) => unawaited(_deleteCanvasTables(ids)),
          onCanvasDeleteWalls: (ids) => unawaited(_deleteCanvasWalls(ids)),
          onCanvasGroupTables: (ids) => unawaited(_groupCanvasTables(ids)),
          onCanvasUngroupTables: (ids) => unawaited(_ungroupCanvasTables(ids)),
          onCanvasPasteTable: (source, position) =>
              unawaited(_pasteCanvasTable(source, position)),
          onCanvasPasteWall: (source, position) =>
              unawaited(_pasteCanvasWall(source, position)),
          onCanvasEditTable: (table) => unawaited(_editTable(table)),
          onCanvasEditWall: (wall) => unawaited(_editWall(wall)),
          onCanvasError: _onCanvasError,
        ),
        if (_assignmentsHallId == layout.hall.id) ...[
          const SizedBox(height: 16),
          AssignmentsPanel(
            hall: layout.hall,
            spanish: _es,
            userIds: _assignments,
            controller: _employeeId,
            loading: _loadingAssignments,
            busy: _writingAssignment,
            error: _assignmentsError,
            writeError: _assignmentWriteError,
            onRetry: _loadAssignments,
            onAdd: _addEmployee,
            onRemove: _removeEmployee,
          ),
        ],
      ],
    );
  }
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

class _LayoutPanel extends StatelessWidget {
  const _LayoutPanel({
    required this.layout,
    required this.spanish,
    required this.layoutVersion,
    required this.onEditTable,
    required this.onEditWall,
    required this.onOrderTable,
    required this.occupiedTableIds,
    required this.onToggleHidden,
    required this.onToggleAssignments,
    required this.assignmentsOpen,
    required this.busy,
    required this.actionError,
    required this.structureBusy,
    required this.structureError,
    required this.onCreateTable,
    required this.onCreateWall,
    required this.onCreateGroup,
    required this.onDeleteTable,
    required this.onDeleteWall,
    required this.onDeleteGroup,
    required this.onAddTableToGroup,
    required this.onRemoveTableFromGroup,
    required this.canvasError,
    required this.canvasStatusOf,
    required this.onCanvasTableGeometryChanged,
    required this.onCanvasWallGeometryChanged,
    required this.onCanvasDeleteTables,
    required this.onCanvasDeleteWalls,
    required this.onCanvasGroupTables,
    required this.onCanvasUngroupTables,
    required this.onCanvasPasteTable,
    required this.onCanvasPasteWall,
    required this.onCanvasEditTable,
    required this.onCanvasEditWall,
    required this.onCanvasError,
  });

  final HallLayout layout;
  final bool spanish;
  final int? layoutVersion;
  final ValueChanged<HallTable> onEditTable;
  final ValueChanged<HallWall> onEditWall;
  final ValueChanged<HallTable> onOrderTable;
  final Set<int> occupiedTableIds;
  final VoidCallback onToggleHidden;
  final VoidCallback onToggleAssignments;
  final bool assignmentsOpen;
  final bool busy;
  final String? actionError;
  final bool structureBusy;
  final String? structureError;
  final VoidCallback onCreateTable;
  final VoidCallback onCreateWall;
  final VoidCallback onCreateGroup;
  final ValueChanged<HallTable> onDeleteTable;
  final ValueChanged<HallWall> onDeleteWall;
  final ValueChanged<HallGroup> onDeleteGroup;
  final void Function(HallGroup group, int tableId) onAddTableToGroup;
  final void Function(HallGroup group, int tableId) onRemoveTableFromGroup;
  final String? canvasError;
  final LayoutTableStatus Function(int tableId) canvasStatusOf;
  final Future<void> Function(HallTable table) onCanvasTableGeometryChanged;
  final Future<void> Function(HallWall wall) onCanvasWallGeometryChanged;
  final void Function(Set<int> tableIds) onCanvasDeleteTables;
  final void Function(Set<int> wallIds) onCanvasDeleteWalls;
  final void Function(List<int> tableIds) onCanvasGroupTables;
  final void Function(Set<int> tableIds) onCanvasUngroupTables;
  final void Function(HallTable source, Offset position) onCanvasPasteTable;
  final void Function(HallWall source, Offset position) onCanvasPasteWall;
  final void Function(HallTable table) onCanvasEditTable;
  final void Function(HallWall wall) onCanvasEditWall;
  final void Function(Object error) onCanvasError;

  @override
  Widget build(BuildContext context) {
    final hidden = layout.hall.hidden;
    return Container(
      key: const ValueKey('operation-layout'),
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: _line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 12,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                layout.hall.name,
                style: const TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.w700,
                  color: _ink,
                ),
              ),
              if (hidden)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 7,
                    vertical: 3,
                  ),
                  decoration: BoxDecoration(
                    color: _hiddenSurface,
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Text(
                    spanish ? 'Oculto' : 'Hidden',
                    style: const TextStyle(
                      color: _hiddenInk,
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              OutlinedButton.icon(
                key: const ValueKey('operation-hall-visibility-toggle'),
                onPressed: busy ? null : onToggleHidden,
                icon: Icon(
                  hidden
                      ? Icons.visibility_outlined
                      : Icons.visibility_off_outlined,
                  size: 18,
                ),
                label: Text(
                  hidden
                      ? (spanish ? 'Mostrar salón' : 'Show hall')
                      : (spanish ? 'Ocultar salón' : 'Hide hall'),
                ),
              ),
              OutlinedButton.icon(
                key: const ValueKey('operation-assignments-open'),
                onPressed: onToggleAssignments,
                icon: const Icon(Icons.group_outlined, size: 18),
                label: Text(
                  assignmentsOpen
                      ? (spanish ? 'Cerrar asignaciones' : 'Close assignments')
                      : (spanish ? 'Asignaciones' : 'Assignments'),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          StructureActions(
            spanish: spanish,
            busy: structureBusy,
            onCreateTable: onCreateTable,
            onCreateWall: onCreateWall,
            onCreateGroup: onCreateGroup,
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 18,
            runSpacing: 6,
            children: [
              Text(
                'ID: ${layout.hall.id}',
                style: const TextStyle(color: _muted),
              ),
              Text(
                '${spanish ? 'Estado' : 'Status'}: '
                '${hidden ? (spanish ? 'Oculto' : 'Hidden') : 'Visible'}',
                style: const TextStyle(color: _muted),
              ),
              if (layoutVersion != null)
                Text(
                  '${spanish ? 'Versión' : 'Version'}: $layoutVersion',
                  key: const ValueKey('operation-layout-version'),
                  style: const TextStyle(color: _muted),
                ),
            ],
          ),
          if (actionError != null) ...[
            const SizedBox(height: 8),
            Text(
              actionError!,
              key: const ValueKey('operation-hall-visibility-error'),
              style: const TextStyle(color: _hiddenInk, fontSize: 13),
            ),
          ],
          if (structureError != null) ...[
            const SizedBox(height: 8),
            Text(
              structureError!,
              key: const ValueKey('operation-structure-error'),
              style: const TextStyle(color: _hiddenInk, fontSize: 13),
            ),
          ],
          const SizedBox(height: 16),
          HallCanvasPanel(
            layout: layout,
            spanish: spanish,
            statusOf: canvasStatusOf,
            error: canvasError,
            onTableGeometryChanged: onCanvasTableGeometryChanged,
            onWallGeometryChanged: onCanvasWallGeometryChanged,
            onDeleteTables: onCanvasDeleteTables,
            onDeleteWalls: onCanvasDeleteWalls,
            onGroupTables: onCanvasGroupTables,
            onUngroupTables: onCanvasUngroupTables,
            onPasteTable: onCanvasPasteTable,
            onPasteWall: onCanvasPasteWall,
            onEditTable: onCanvasEditTable,
            onEditWall: onCanvasEditWall,
            onError: onCanvasError,
          ),
          const SizedBox(height: 20),
          _EntitySection(
            title: spanish ? 'Mesas' : 'Tables',
            empty: spanish ? 'Sin mesas.' : 'No tables.',
            children: [
              for (final table in layout.tables)
                Row(
                  key: ValueKey('operation-table-${table.id}'),
                  children: [
                    Expanded(
                      child: Text(
                        '${table.identifier} · #${table.id} · '
                        'x ${_number(table.x)}, y ${_number(table.y)} · '
                        '${_number(table.width)}×${_number(table.height)} · '
                        '${_number(table.rotation)}°',
                        style: const TextStyle(color: _ink),
                      ),
                    ),
                    IconButton(
                      key: ValueKey('operation-table-edit-${table.id}'),
                      tooltip: spanish ? 'Editar mesa' : 'Edit table',
                      icon: const Icon(Icons.edit_outlined, size: 18),
                      onPressed: () => onEditTable(table),
                    ),
                    IconButton(
                      key: ValueKey('operation-table-order-${table.id}'),
                      tooltip: occupiedTableIds.contains(table.id)
                          ? (spanish ? 'Abrir pedido' : 'Open order')
                          : (spanish ? 'Crear pedido' : 'Create order'),
                      icon: const Icon(Icons.receipt_long_outlined, size: 18),
                      onPressed: () => onOrderTable(table),
                    ),
                    IconButton(
                      key: ValueKey('operation-table-delete-${table.id}'),
                      tooltip: spanish ? 'Borrar mesa' : 'Delete table',
                      icon: const Icon(
                        Icons.delete_outline,
                        size: 18,
                        color: _hiddenInk,
                      ),
                      onPressed: structureBusy
                          ? null
                          : () => onDeleteTable(table),
                    ),
                  ],
                ),
            ],
          ),
          const SizedBox(height: 18),
          _EntitySection(
            title: spanish ? 'Paredes' : 'Walls',
            empty: spanish ? 'Sin paredes.' : 'No walls.',
            children: [
              for (final wall in layout.walls)
                Row(
                  key: ValueKey('operation-wall-${wall.id}'),
                  children: [
                    Expanded(
                      child: Text(
                        '#${wall.id} · '
                        'x ${_number(wall.x)}, y ${_number(wall.y)} · '
                        '${_number(wall.width)}×${_number(wall.height)} · '
                        '${_number(wall.rotation)}°',
                        style: const TextStyle(color: _ink),
                      ),
                    ),
                    IconButton(
                      key: ValueKey('operation-wall-edit-${wall.id}'),
                      tooltip: spanish ? 'Editar pared' : 'Edit wall',
                      icon: const Icon(Icons.edit_outlined, size: 18),
                      onPressed: () => onEditWall(wall),
                    ),
                    IconButton(
                      key: ValueKey('operation-wall-delete-${wall.id}'),
                      tooltip: spanish ? 'Borrar pared' : 'Delete wall',
                      icon: const Icon(
                        Icons.delete_outline,
                        size: 18,
                        color: _hiddenInk,
                      ),
                      onPressed: structureBusy
                          ? null
                          : () => onDeleteWall(wall),
                    ),
                  ],
                ),
            ],
          ),
          const SizedBox(height: 18),
          _EntitySection(
            title: spanish ? 'Grupos' : 'Groups',
            empty: spanish ? 'Sin grupos.' : 'No groups.',
            children: [
              for (final group in layout.groups)
                GroupTablesEditor(
                  group: group,
                  members: _groupMembers(group),
                  available: _availableGroupTables(group),
                  spanish: spanish,
                  busy: structureBusy,
                  onDelete: () => onDeleteGroup(group),
                  onAddTable: (tableId) => onAddTableToGroup(group, tableId),
                  onRemoveTable: (tableId) =>
                      onRemoveTableFromGroup(group, tableId),
                ),
            ],
          ),
        ],
      ),
    );
  }

  List<HallTable> _groupMembers(HallGroup group) => [
    for (final table in layout.tables)
      if (group.tableIds.contains(table.id)) table,
  ];

  List<HallTable> _availableGroupTables(HallGroup group) {
    final linkedElsewhere = <int>{
      for (final other in layout.groups)
        if (other.id != group.id) ...other.tableIds,
    };
    return [
      for (final table in layout.tables)
        if (!group.tableIds.contains(table.id) &&
            !linkedElsewhere.contains(table.id))
          table,
    ];
  }

  static String _number(double value) =>
      value == value.roundToDouble() ? value.toStringAsFixed(0) : '$value';
}

class _EntitySection extends StatelessWidget {
  const _EntitySection({
    required this.title,
    required this.empty,
    required this.children,
  });

  final String title;
  final String empty;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          '$title (${children.length})',
          style: const TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.w700,
            color: _ink,
          ),
        ),
        const SizedBox(height: 6),
        if (children.isEmpty)
          Text(empty, style: const TextStyle(color: _muted))
        else
          ...children,
      ],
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
