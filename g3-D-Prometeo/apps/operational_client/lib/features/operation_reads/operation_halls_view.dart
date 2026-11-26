import 'dart:async';

import 'package:flutter/material.dart';

import '../../services/operation_api/operation_api.dart';
import '../../services/realtime_api/realtime_api.dart';
import 'parts/account_mutation.dart';
import 'parts/accounts_dialog.dart';
import 'parts/geometry_edit_dialog.dart';
import 'parts/hall_recovery.dart';
import 'parts/order_composer_dialog.dart';
import 'parts/order_history_dialog.dart';
import 'parts/order_line_draft.dart';
import 'parts/orders_controller.dart';
import 'parts/orders_dialogs.dart';
import 'parts/orders_panel.dart';
import 'parts/payment_dialog.dart';
import 'parts/realtime_banner.dart';
import 'parts/realtime_controller.dart';
import 'parts/realtime_events.dart';
import 'parts/token_metadata.dart';

const _ink = Color(0xFF222326);
const _muted = Color(0xFF7A7D82);
const _accent = Color(0xFF71859B);
const _line = Color(0xFFE3E4E4);
const _hiddenInk = Color(0xFFB64A4A);
const _hiddenSurface = Color(0xFFFBE8E8);

/// Vista de salones y layouts del servicio de operación.
///
/// Para el mesero, lista los salones que el backend ya filtró (asignados y
/// visibles) y muestra la distribución del seleccionado (metadatos, mesas,
/// paredes y grupos). Permite editar la geometría de una mesa o pared mediante
/// un diálogo; el backend decide si el mesero puede escribir y la UI solo
/// traduce el error.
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

class _OperationHallsViewState extends State<OperationHallsView>
    with WidgetsBindingObserver {
  late final OperationApi _api =
      widget.api ?? OperationApi(token: widget.token);
  List<HallSummary> _halls = const [];
  HallSummary? _selected;
  HallLayout? get _layout => _recovery.layout;
  bool _loadingHalls = true;
  bool get _loadingLayout => _recovery.syncing && _layout == null;
  String? _hallsError;
  int _hallsRequest = 0;
  String? get _layoutError => _recovery.error == null
      ? null
      : _message(
          _recovery.error!,
          _es
              ? 'No se pudo sincronizar el salón. Reintenta.'
              : 'Could not synchronize the hall. Retry.',
        );
  int? get _layoutVersion => _layout?.layoutVersion;
  late final HallRecovery _recovery;
  late final OrdersController _orders;
  late final OperationRealtimeController _realtime;
  String? _selectionNotice;
  BuildContext? _geometryContext;

  bool get _es => widget.spanish;

  String? get _ordersError =>
      _orders.error == null ? null : ordersErrorText(_orders.error!, _es);

  Map<int, String> get _tableIdentifiers => {
    for (final table in _layout?.tables ?? const <HallTable>[])
      table.id: table.identifier,
  };

  Set<int> get _occupiedTables => {
    for (final order in _orders.orders)
      if (order.tableId != null) order.tableId!,
  };

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    unawaited(_realtime.dispose());
    _orders.dispose();
    _recovery.dispose();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _recovery =
        HallRecovery(
          api: _api,
          userId: OperationTokenMetadata.parse(widget.token).userId,
          onSelectionLost: () =>
              _clearSelectionFromRealtime(_selectionLostMessage),
          onResubscribe: () => _realtime.resubscribe(),
        )..addListener(() {
          if (_recovery.layout == null) _closeGeometry();
          if (mounted) setState(() {});
        });
    _orders =
        OrdersController(
          api: _api,
          onSelectionLost: () {
            _clearSelectionFromRealtime(_selectionLostMessage);
          },
        )..addListener(() {
          if (mounted) setState(() {});
        });
    _realtime = OperationRealtimeController(
      token: widget.token,
      client: widget.realtime,
      onEvent: _onRealtimeEvent,
      onSubscribed: (_, _) => _orders.subscriptionConfirmed(),
      onAcknowledged: _recovery.acknowledged,
      onPermissionsUnavailable: () {
        _recovery.permissionsUnavailable();
        _orders.permissionsUnavailable();
      },
      onSelectionLost: _recovery.revoke,
      onState: () {
        if (_realtime.connection != OperationRealtimeConnection.live) {
          _recovery.disconnected();
          _orders.disconnected();
        }
        if (_realtime.connection ==
            OperationRealtimeConnection.authenticationRequired) {
          _closeGeometry();
          _recovery.stop();
          _orders.stop();
        }
        if (mounted) setState(() {});
      },
    );
    _loadHalls();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) {
      _realtime.clearSelection();
      _recovery.stop();
      _orders.stop();
      return;
    }
    final hall = _selected;
    if (hall != null &&
        _realtime.connection !=
            OperationRealtimeConnection.authenticationRequired) {
      _recovery.open(hall.id);
      _orders.open(hall.id);
      _realtime.select(hall.id);
    }
  }

  Future<void> _loadHalls() async {
    final request = ++_hallsRequest;
    setState(() {
      _loadingHalls = true;
      _hallsError = null;
    });
    try {
      final halls = await _api.halls();
      if (!mounted || request != _hallsRequest) return;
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
        }
      });
    } on Object catch (error) {
      if (!mounted || request != _hallsRequest) return;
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
      _selectionNotice = null;
    });
    _recovery.open(hall.id);
    _orders.open(hall.id);
    _realtime.select(hall.id);
  }

  void _onRealtimeEvent(OperationRealtimeEvent event) {
    if (event.effect == OperationRealtimeEffect.orders) {
      _orders.event(event);
      return;
    }
    _recovery.event(event);
  }

  void _retryLayout() {
    if (_realtime.connection ==
        OperationRealtimeConnection.authenticationRequired) {
      return;
    }
    _recovery.retry();
    unawaited(_orders.refresh());
    _realtime.retry();
  }

  void _clearSelectionFromRealtime(String notice) {
    if (!mounted) return;
    _recovery.clear();
    _orders.clear();
    setState(() {
      _selected = null;
      _selectionNotice = notice;
    });
    _realtime.clearSelection();
    unawaited(_loadHalls());
  }

  String get _selectionLostMessage => _es
      ? 'El salón ya no está disponible. Se ha cerrado la selección.'
      : 'The hall is no longer available. The selection was cleared.';

  String? get _realtimeNotice {
    final selection = _selectionNotice;
    if (selection != null && _selected == null) return selection;
    final notice = _realtime.notice;
    if (notice == null) {
      if (_selected != null && !_recovery.live) {
        return _layoutError ??
            (_es ? 'Sincronizando salón…' : 'Synchronizing hall…');
      }
      return _selectionNotice;
    }
    return switch (notice) {
      OperationRealtimeNotice.transportFailure =>
        _es
            ? 'Sin actualizaciones en vivo; los datos siguen disponibles por HTTPS.'
            : 'No live updates; data remains available over HTTPS.',
      OperationRealtimeNotice.subscriptionUnavailable =>
        _layout == null
            ? (_es
                  ? 'No se pueden confirmar los permisos. Sincronizando salón…'
                  : 'Permissions cannot be confirmed. Synchronizing hall…')
            : (_es
                  ? 'El tiempo real no está disponible en este salón; los datos siguen por HTTPS.'
                  : 'Realtime is unavailable for this hall; data remains over HTTPS.'),
      OperationRealtimeNotice.authentication =>
        _es
            ? 'La sesión no es válida. Vuelve a iniciar sesión.'
            : 'The session is invalid. Sign in again.',
    };
  }

  Future<void> _editTable(HallTable table) async {
    final layout = _layout;
    if (layout == null) return;
    await _showGeometry(
      GeometryEditDialog(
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
    await _showGeometry(
      GeometryEditDialog(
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

  Future<void> _showGeometry(Widget dialog) async {
    try {
      await showDialog<void>(
        context: context,
        builder: (dialogContext) {
          _geometryContext = dialogContext;
          return dialog;
        },
      );
    } finally {
      _geometryContext = null;
    }
  }

  void _closeGeometry() {
    final dialogContext = _geometryContext;
    _geometryContext = null;
    if (dialogContext != null && dialogContext.mounted) {
      Navigator.of(dialogContext).pop();
    }
  }

  void _applyTableUpdate(TableGeometryUpdate update) {
    final layout = _layout;
    if (layout == null) return;
    _recovery.mutation(
      OperationRealtimeEvent(
        kind: 'table.updated',
        hallId: layout.hall.id,
        layoutVersion: update.layoutVersion,
        permissionsVersion: layout.permissionsVersion,
        entityId: update.table.id,
        fields: {
          'x': update.table.x,
          'y': update.table.y,
          'width': update.table.width,
          'height': update.table.height,
          'rotation': update.table.rotation,
        },
      ),
    );
  }

  void _applyWallUpdate(WallGeometryUpdate update) {
    final layout = _layout;
    if (layout == null) return;
    _recovery.mutation(
      OperationRealtimeEvent(
        kind: 'wall.updated',
        hallId: layout.hall.id,
        layoutVersion: update.layoutVersion,
        permissionsVersion: layout.permissionsVersion,
        entityId: update.wall.id,
        fields: {
          'x': update.wall.x,
          'y': update.wall.y,
          'width': update.wall.width,
          'height': update.wall.height,
          'rotation': update.wall.rotation,
        },
      ),
    );
  }

  Future<void> _openTableOrder(HallTable table) async {
    final hall = _selected;
    if (hall == null) return;
    try {
      final order = await _api.createTableOrder(hall.id, table.id);
      if (!mounted || _selected?.id != hall.id) return;
      _orders.applyMutation(order);
      await _showProducts(order);
    } on Object catch (error) {
      _notifyOrderError(error);
    }
  }

  Future<void> _createExternalOrder() async {
    final hall = _selected;
    if (hall == null) return;
    OperationOrder? created;
    await showDialog<void>(
      context: context,
      builder: (_) => ExternalOrderDialog(
        spanish: _es,
        onSubmit: (name) async {
          try {
            final order = await _api.createExternalOrder(hall.id, name);
            if (!mounted || _selected?.id != hall.id) return null;
            created = order;
            _orders.applyMutation(order);
            return null;
          } on Object catch (error) {
            return _orderError(error);
          }
        },
      ),
    );
    final order = created;
    if (order != null && mounted) await _showProducts(order);
  }

  Future<void> _showProducts(OperationOrder order) async {
    await showDialog<void>(
      context: context,
      builder: (_) => ProductPickerDialog(
        spanish: _es,
        products: _orders.products,
        parentOptions: order.items,
        onSubmit: (draft) => _addOrderItem(order, draft),
      ),
    );
  }

  Future<String?> _addOrderItem(
    OperationOrder order,
    ProductLineDraft draft,
  ) async {
    try {
      final updated = await _api.addOrderItem(
        order.id,
        draft.productId,
        draft.quantity,
        specifications: draft.specifications,
        removedIngredientIds: draft.removedIngredientIds,
        parentItemId: draft.parentItemId,
      );
      if (!mounted) return null;
      _orders.applyMutation(updated);
      return null;
    } on Object catch (error) {
      return _orderError(error);
    }
  }

  Future<void> _openComposer(OperationOrder order) async {
    await showDialog<void>(
      context: context,
      builder: (_) => OrderComposerDialog(
        spanish: _es,
        products: _orders.products,
        initialDescription: order.description,
        onSubmit: (description, clearDescription, items) async {
          try {
            final updated = await _api.addOrderItemsBatch(
              order.id,
              items,
              description: description,
              clearDescription: clearDescription,
            );
            if (!mounted) return null;
            _orders.applyMutation(updated);
            return null;
          } on Object catch (error) {
            return _orderError(error);
          }
        },
      ),
    );
  }

  Future<String?> _editNote(OperationOrder order, String? note) async {
    try {
      final updated = await _api.updateOrderDescription(order.id, note);
      if (!mounted) return null;
      _orders.applyMutation(updated);
      return null;
    } on Object catch (error) {
      return _orderError(error);
    }
  }

  Future<void> _editQuantity(OperationOrder order, OrderItem item) async {
    HallProduct? product;
    for (final candidate in _orders.products) {
      if (candidate.id == item.productId) {
        product = candidate;
        break;
      }
    }
    await showDialog<void>(
      context: context,
      builder: (_) => EditQuantityDialog(
        spanish: _es,
        itemId: item.id,
        initialQuantity: item.quantity,
        deliveredQuantity: item.deliveredQuantity,
        product: product,
        parentOptions: order.items,
        initialSpecifications: item.specifications,
        initialRemovedIngredientIds: item.removedIngredientIds,
        initialParentItemId: item.parentOrderItemId,
        onSubmit: (quantity, specifications, removed, parentItemId) async {
          try {
            final updated = await _api.updateOrderItem(
              order.id,
              item.id,
              quantity: quantity,
              specifications: specifications,
              clearSpecifications: specifications == null,
              removedIngredientIds: removed,
              parentItemId: parentItemId,
              clearParent:
                  parentItemId == null &&
                  (item.parentOrderItemId != null || item.categorySpecial),
            );
            if (!mounted) return null;
            _orders.applyMutation(updated);
            return null;
          } on Object catch (error) {
            return _orderError(error);
          }
        },
      ),
    );
  }

  Future<void> _removeItem(OperationOrder order, OrderItem item) async {
    await showDialog<void>(
      context: context,
      builder: (_) => RemoveOrderItemDialog(
        spanish: _es,
        itemName: item.name,
        onSubmit: () async {
          try {
            final updated = await _api.removeOrderItem(order.id, item.id);
            if (!mounted) return null;
            _orders.applyMutation(updated);
            return null;
          } on Object catch (error) {
            return _orderError(error);
          }
        },
      ),
    );
  }

  Future<void> _deliverItem(OperationOrder order, OrderItem item) async {
    try {
      final updated = await _api.deliverOrderItem(order.id, item.id, 1);
      if (!mounted) return;
      _orders.applyMutation(updated);
    } on Object catch (error) {
      _notifyOrderError(error);
    }
  }

  Future<void> _undoDelivery(OperationOrder order, OrderItem item) async {
    try {
      final updated = await _api.undoDelivery(order.id, item.id);
      if (!mounted) return;
      _orders.applyMutation(updated);
      await _orders.refresh();
    } on Object catch (error) {
      _notifyOrderError(error);
    }
  }

  Future<void> _deliverAll(OperationOrder order) async {
    try {
      final updated = await _api.deliverAll(order.id);
      if (!mounted) return;
      _orders.applyMutation(updated);
    } on Object catch (error) {
      _notifyOrderError(error);
    }
  }

  Future<void> _transfer(OperationOrder order) async {
    final layout = _layout;
    if (layout == null) return;
    final occupied = _occupiedTables;
    final free = [
      for (final table in layout.tables)
        if (!occupied.contains(table.id)) table.id,
    ];
    await showDialog<void>(
      context: context,
      builder: (_) => TransferOrderDialog(
        spanish: _es,
        tables: free,
        tableIdentifiers: _tableIdentifiers,
        onSubmit: (tableId) async {
          try {
            final updated = await _api.transferOrder(order.id, tableId);
            if (!mounted) return null;
            _orders.applyMutation(updated);
            return null;
          } on Object catch (error) {
            return _orderError(error);
          }
        },
      ),
    );
  }

  Future<void> _pay(OperationOrder order) async {
    await showDialog<void>(
      context: context,
      builder: (_) => PayOrderDialog(
        spanish: _es,
        total: order.total,
        totalPaid: order.totalPaid,
        remaining: order.remaining,
        onSubmit: (method, amount, tip, tendered) async {
          try {
            final updated = await _api.payOrder(
              order.id,
              method,
              amount,
              tip: tip,
              tendered: tendered,
            );
            if (!mounted) return null;
            _orders.applyMutation(updated);
            return null;
          } on Object catch (error) {
            return _orderError(error);
          }
        },
      ),
    );
  }

  Future<void> _manageAccounts(OperationOrder order) async {
    await showDialog<void>(
      context: context,
      builder: (_) => AccountsDialog(
        spanish: _es,
        order: order,
        onCreateProducts: (items) => _createProductsAccount(order.id, items),
        onCreateAmount: (amount) => _createAmountAccount(order.id, amount),
        onDelete: (account) => _deleteAccount(order.id, account),
        onPay: (account, method, tip, tendered) =>
            _payAccount(order.id, account, method, tip, tendered),
      ),
    );
  }

  Future<AccountMutation> _createProductsAccount(
    int orderId,
    List<OrderAccountItem> items,
  ) async {
    try {
      final updated = await _api.createOrderAccount(
        orderId,
        kind: OrderAccountKind.products,
        items: items,
      );
      if (!mounted) return _unavailableAccountMutation();
      _orders.applyMutation(updated);
      return accountSuccess(updated);
    } on Object catch (error) {
      return accountFailure(_orderError(error));
    }
  }

  Future<AccountMutation> _createAmountAccount(int orderId, int amount) async {
    try {
      final updated = await _api.createOrderAccount(
        orderId,
        kind: OrderAccountKind.amount,
        amount: amount,
      );
      if (!mounted) return _unavailableAccountMutation();
      _orders.applyMutation(updated);
      return accountSuccess(updated);
    } on Object catch (error) {
      return accountFailure(_orderError(error));
    }
  }

  Future<AccountMutation> _deleteAccount(
    int orderId,
    OrderAccount account,
  ) async {
    try {
      final updated = await _api.deleteOrderAccount(orderId, account.id);
      if (!mounted) return _unavailableAccountMutation();
      _orders.applyMutation(updated);
      return accountSuccess(updated);
    } on Object catch (error) {
      return accountFailure(_orderError(error));
    }
  }

  Future<AccountMutation> _payAccount(
    int orderId,
    OrderAccount account,
    String method,
    int tip,
    int? tendered,
  ) async {
    try {
      final updated = await _api.payOrderAccount(
        orderId,
        account.id,
        method,
        tip: tip,
        tendered: tendered,
      );
      if (!mounted) return _unavailableAccountMutation();
      _orders.applyMutation(updated);
      return accountSuccess(updated);
    } on Object catch (error) {
      return accountFailure(_orderError(error));
    }
  }

  AccountMutation _unavailableAccountMutation() => accountFailure(
    _es
        ? 'La vista ya no está disponible.'
        : 'The view is no longer available.',
  );

  Future<void> _openHistory() async {
    if (_selected == null) return;
    await showDialog<void>(
      context: context,
      builder: (_) => OrderHistoryDialog(
        spanish: _es,
        controller: _orders,
        tableIdentifiers: _tableIdentifiers,
      ),
    );
  }

  String _orderError(Object error) {
    if (error is OperationApiException &&
        (error.statusCode == 403 || error.statusCode == 404)) {
      _clearSelectionFromRealtime(_selectionLostMessage);
    }
    return ordersErrorText(error, _es);
  }

  void _notifyOrderError(Object error) {
    final message = _orderError(error);
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(
      context,
    )?.showSnackBar(SnackBar(content: Text(message)));
  }

  String _writeMessage(Object error) {
    if (error is OperationApiException) {
      if (error.code == 'HALL_FORBIDDEN' || error.code == 'HALL_NOT_FOUND') {
        _recovery.revoke();
      }
      switch (error.code) {
        case 'HALL_FORBIDDEN':
          return _es
              ? 'No tienes permiso para editar este salón.'
              : 'You cannot edit this hall.';
        case 'ADMIN_REQUIRED':
          return _es
              ? 'Solo un administrador puede editar la geometría.'
              : 'Only an administrator can edit geometry.';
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
      if (error.statusCode == 403) {
        return _es
            ? 'No tienes permiso para editar este salón.'
            : 'You cannot edit this hall.';
      }
      if (error.statusCode == 503) {
        return _es
            ? 'El servicio no está disponible. Inténtalo de nuevo.'
            : 'The service is unavailable. Try again.';
      }
    }
    return _es
        ? 'No se pudo guardar la geometría.'
        : 'The geometry could not be saved.';
  }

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
            onRetry:
                _selected != null &&
                    _realtime.connection !=
                        OperationRealtimeConnection.authenticationRequired
                ? _retryLayout
                : null,
          ),
          const SizedBox(height: 12),
        ],
        ..._hallsContent(),
        const SizedBox(height: 24),
        _layoutContent(),
        if (_selected != null && _orders.visible) ...[
          const SizedBox(height: 24),
          _ordersSection(),
        ],
      ],
    );
  }

  Widget _ordersSection() => OrdersPanel(
    orders: _orders.orders,
    ordersVersion: _orders.ordersVersion,
    syncing: _orders.syncing,
    error: _ordersError,
    spanish: _es,
    tableIdentifiers: _tableIdentifiers,
    onRetry: () => unawaited(_orders.refresh()),
    onExternal: _createExternalOrder,
    onHistory: () => unawaited(_openHistory()),
    onAddProduct: (order) => unawaited(_showProducts(order)),
    onAddBatch: (order) => unawaited(_openComposer(order)),
    onEditNote: _editNote,
    onEditQuantity: (order, item) => unawaited(_editQuantity(order, item)),
    onRemoveItem: (order, item) => unawaited(_removeItem(order, item)),
    onDeliverItem: (order, item) => unawaited(_deliverItem(order, item)),
    onUndoDelivery: (order, item) => unawaited(_undoDelivery(order, item)),
    onDeliverAll: (order) => unawaited(_deliverAll(order)),
    onTransfer: (order) => unawaited(_transfer(order)),
    onAccounts: (order) => unawaited(_manageAccounts(order)),
    onPay: (order) => unawaited(_pay(order)),
  );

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
      Wrap(
        spacing: 10,
        runSpacing: 10,
        children: [
          for (final hall in _halls)
            _HallTile(
              hall: hall,
              spanish: _es,
              selected: _selected?.id == hall.id,
              onTap: () => _select(hall),
            ),
        ],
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
    return _LayoutPanel(
      layout: layout,
      spanish: _es,
      layoutVersion: _layoutVersion,
      occupiedTables: _occupiedTables,
      onEditTable: _editTable,
      onEditWall: _editWall,
      onTableOrder: (table) => unawaited(_openTableOrder(table)),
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
    return SizedBox(
      width: 250,
      child: Material(
        color: selected ? const Color(0xFFF0F3F6) : Colors.white,
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          key: ValueKey('operation-hall-${hall.id}'),
          onTap: onTap,
          borderRadius: BorderRadius.circular(12),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            child: Row(
              children: [
                const Icon(
                  Icons.meeting_room_outlined,
                  size: 20,
                  color: _accent,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    hall.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: _ink,
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                if (hall.hidden) ...[
                  const SizedBox(width: 8),
                  Container(
                    key: ValueKey('operation-hall-hidden-${hall.id}'),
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
                ],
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
    required this.occupiedTables,
    required this.onEditTable,
    required this.onEditWall,
    required this.onTableOrder,
  });

  final HallLayout layout;
  final bool spanish;
  final int? layoutVersion;
  final Set<int> occupiedTables;
  final ValueChanged<HallTable> onEditTable;
  final ValueChanged<HallWall> onEditWall;
  final ValueChanged<HallTable> onTableOrder;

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
            ],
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
                    TextButton(
                      key: ValueKey('operation-table-order-${table.id}'),
                      onPressed: () => onTableOrder(table),
                      child: Text(
                        occupiedTables.contains(table.id)
                            ? (spanish ? 'Abrir pedido' : 'Open order')
                            : (spanish ? 'Pedido' : 'Order'),
                      ),
                    ),
                    IconButton(
                      key: ValueKey('operation-table-edit-${table.id}'),
                      tooltip: spanish ? 'Editar mesa' : 'Edit table',
                      icon: const Icon(Icons.edit_outlined, size: 18),
                      onPressed: () => onEditTable(table),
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
                Text(
                  '${group.visibleIdentifier} · #${group.id} · '
                  '${group.tableIds.isEmpty ? (spanish ? 'sin mesas' : 'no tables') : '${spanish ? 'mesas' : 'tables'} ${group.tableIds.join(', ')}'}',
                  style: const TextStyle(color: _ink),
                ),
            ],
          ),
        ],
      ),
    );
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
