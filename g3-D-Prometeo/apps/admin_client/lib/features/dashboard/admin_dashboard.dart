import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../auth/login_page.dart';
import 'employees/employees_page.dart';
import 'history/order_history_page.dart';
import 'menus/menus_page.dart';
import 'ingredients/ingredients_page.dart';
import 'reports/reports_page.dart';
import '../operation_reads/operation_halls_view.dart';
import '../../services/admin_api.dart';
import '../../services/admin_realtime.dart';
import '../../utils/money.dart';

part 'parts/navigation.dart';
part 'parts/overview.dart';
part 'parts/revenue_chart.dart';
part 'parts/summary_cards.dart';
part 'parts/recent_activity.dart';
part 'parts/panel.dart';

const _ink = Color(0xFF222326);
const _muted = Color(0xFF7A7D82);
const _accent = Color(0xFF8798AC);
const _surface = Colors.white;

const _emptyOverview = AdminOverviewMetrics(
  salesToday: 0,
  tipToday: 0,
  ordersToday: 0,
  averageTicket: 0,
  points: [],
  topProduct: null,
  categories: [],
);

Future<AdminOverviewMetrics> _loadOverview(
  String token, {
  String period = 'day',
  int range = 7,
}) => token.isEmpty
    ? Future.value(_emptyOverview)
    : getAdminOverview(token, period: period, range: range);

enum _AdminSection {
  overview,
  menus,
  ingredients,
  operationReads,
  employees,
  history,
  reports,
}

typedef LoadAdminActivities =
    Future<List<AdminActivity>> Function(String token);

class AdminDashboard extends StatefulWidget {
  const AdminDashboard({
    super.key,
    required this.strings,
    required this.onLogout,
    this.adminName = 'Admin User',
    this.sessionToken = '',
    this.loadActivities = getAdminActivities,
    this.loadEmployees = getEmployees,
    this.loadEmployeeHalls = getEmployeeRooms,
    this.realtime,
  });

  final AppStrings strings;
  final VoidCallback onLogout;
  final String adminName;
  final String sessionToken;
  final LoadAdminActivities loadActivities;
  final LoadEmployees loadEmployees;
  final LoadEmployeeHalls loadEmployeeHalls;

  /// Solo para pruebas; por defecto el dashboard crea su servicio realtime.
  final AdminRealtimeService? realtime;

  @override
  State<AdminDashboard> createState() => _AdminDashboardState();
}

class _AdminDashboardState extends State<AdminDashboard> {
  _AdminSection _section = _AdminSection.overview;
  bool _hallEditorFullscreen = false;
  late final AdminRealtimeService _realtime;
  StreamSubscription<AdminRealtimeMessage>? _realtimeSubscription;
  int _sectionRevision = 0;
  int _dashboardRevision = 0;
  int _activityPatchRevision = 0;
  final _activities = ValueNotifier<List<AdminActivity>>([]);
  Future<void>? _activityReload;

  bool get _es => widget.strings.isSpanish;

  /// Cambia de sección y reinicia la pantalla completa del editor de salones,
  /// que se destruye junto con su sección al salir de ella.
  void _selectSection(_AdminSection section) {
    if (section == _section) return;
    setState(() {
      _section = section;
      _hallEditorFullscreen = false;
    });
  }

  @override
  void initState() {
    super.initState();
    _realtime = widget.realtime ?? AdminRealtimeService(widget.sessionToken);
    _realtimeSubscription = _realtime.messages.listen((message) {
      if (!mounted) return;
      if (message.type == 'activity.created') {
        final raw = message.payload['activity'];
        if (raw is Map) {
          _activityPatchRevision++;
          _mergeActivities([
            AdminActivity.fromJson(Map<String, dynamic>.from(raw)),
          ]);
        }
      } else if (message.changesActivity) {
        unawaited(_reloadActivities());
      }
      if (message.changesDashboard) {
        setState(() => _dashboardRevision++);
      }
      // La vista de operación abre su propio WSS y controla su estado en vivo;
      // el dashboard no la remonta con cada evento ni duplica su suscripción.
      if (_section == _AdminSection.overview ||
          _section == _AdminSection.operationReads) {
        return;
      }
      final catalogSection =
          _section == _AdminSection.menus ||
          _section == _AdminSection.ingredients;
      if (catalogSection && !message.changesCatalog) return;
      if (message.changesCatalog || message.type.startsWith('employee.')) {
        setState(() => _sectionRevision++);
      }
    });
    if (widget.sessionToken.isNotEmpty) unawaited(_reloadActivities());
    unawaited(_realtime.start());
  }

  Future<void> _reloadActivities() {
    final pending = _activityReload;
    if (pending != null) return pending;
    late final Future<void> request;
    request = _fetchActivities().whenComplete(() {
      if (identical(_activityReload, request)) _activityReload = null;
    });
    _activityReload = request;
    return request;
  }

  Future<void> _fetchActivities() async {
    final patchRevision = _activityPatchRevision;
    try {
      final loaded = await widget.loadActivities(widget.sessionToken);
      if (!mounted) return;
      if (patchRevision == _activityPatchRevision) {
        _replaceActivities(loaded);
      } else {
        _mergeActivities(loaded);
      }
    } on Object {
      // A later activity patch or a versioned reconnect can repair the list.
    }
  }

  void _replaceActivities(Iterable<AdminActivity> incoming) {
    final activities = incoming.toList()
      ..sort((left, right) => right.id.compareTo(left.id));
    _activities.value = activities.take(100).toList(growable: false);
  }

  void _mergeActivities(Iterable<AdminActivity> incoming) {
    final byId = <int, AdminActivity>{
      for (final activity in _activities.value) activity.id: activity,
      for (final activity in incoming) activity.id: activity,
    };
    final merged = byId.values.toList()
      ..sort((left, right) => right.id.compareTo(left.id));
    _activities.value = merged.take(100).toList(growable: false);
  }

  @override
  void dispose() {
    _realtimeSubscription?.cancel();
    unawaited(_realtime.dispose());
    _activities.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final desktop = constraints.maxWidth >= 840;
        // El editor del salón ocupa la ventana completa: se colapsa la barra
        // lateral sin sacar la vista de su posición en el árbol, para no
        // perder su estado (salón y lienzo) al alternar.
        final editor = _hallEditorFullscreen;
        if (desktop) {
          return Scaffold(
            body: Row(
              children: [
                SizedBox(
                  width: editor ? 0 : 244,
                  child: Visibility(
                    visible: !editor,
                    maintainState: true,
                    child: _NavigationPanel(
                      adminName: widget.adminName,
                      spanish: _es,
                      onLogout: widget.onLogout,
                      selected: _section,
                      onSelected: _selectSection,
                    ),
                  ),
                ),
                Visibility(
                  visible: !editor,
                  child: const VerticalDivider(
                    width: 1,
                    color: Color(0xFFE3E4E4),
                  ),
                ),
                Expanded(child: _content()),
              ],
            ),
          );
        }

        return Scaffold(
          appBar: editor
              ? null
              : AppBar(
                  backgroundColor: _surface,
                  surfaceTintColor: Colors.transparent,
                  titleSpacing: 4,
                  title: _AdminIdentity(name: widget.adminName, compact: true),
                ),
          drawer: editor
              ? null
              : Drawer(
                  child: SafeArea(
                    child: _NavigationPanel(
                      adminName: widget.adminName,
                      spanish: _es,
                      onLogout: widget.onLogout,
                      hideIdentity: true,
                      selected: _section,
                      closeOnSelect: true,
                      onSelected: _selectSection,
                    ),
                  ),
                ),
          body: _content(),
        );
      },
    );
  }

  Widget _content() => KeyedSubtree(
    key: ValueKey('${_section.name}-$_sectionRevision'),
    child: switch (_section) {
      _AdminSection.overview => _DashboardContent(
        spanish: _es,
        token: widget.sessionToken,
        dashboardRevision: _dashboardRevision,
        activities: _activities,
      ),
      _AdminSection.employees => EmployeesPage(
        spanish: _es,
        token: widget.sessionToken,
        loadEmployees: widget.loadEmployees,
        loadHalls: widget.loadEmployeeHalls,
      ),
      _AdminSection.operationReads => OperationHallsView(
        spanish: _es,
        token: widget.sessionToken,
        onFullscreenChanged: (fullscreen) =>
            setState(() => _hallEditorFullscreen = fullscreen),
      ),
      _AdminSection.menus => MenusPage(
        spanish: _es,
        token: widget.sessionToken,
      ),
      _AdminSection.ingredients => IngredientsPage(
        spanish: _es,
        token: widget.sessionToken,
      ),
      _AdminSection.history => OrderHistoryPage(
        spanish: _es,
        token: widget.sessionToken,
      ),
      _AdminSection.reports => ReportsPage(
        spanish: _es,
        token: widget.sessionToken,
      ),
    },
  );
}
