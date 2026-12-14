import 'package:flutter/material.dart';

import '../../../services/operation_api/operation_api.dart';
import '../../../services/reports_api/reports_api.dart';
import '../../../utils/money.dart';

part 'parts/summary_panel.dart';
part 'parts/sales_panel.dart';

typedef LoadReportHalls = Future<List<HallSummary>> Function(String token);
typedef LoadReportSummary =
    Future<ReportSummary> Function({
      required String token,
      required int hallId,
      required String date,
    });
typedef LoadReportSales =
    Future<HallSales> Function({
      required String token,
      required int hallId,
      int limit,
    });
typedef PickReportDate =
    Future<DateTime?> Function(BuildContext context, DateTime initial);

Future<List<HallSummary>> _loadHalls(String token) =>
    OperationApi(token: token).halls();

Future<ReportSummary> _loadSummary({
  required String token,
  required int hallId,
  required String date,
}) => ReportsApi(token: token).summary(hallId: hallId, date: date);

Future<HallSales> _loadSales({
  required String token,
  required int hallId,
  int limit = 50,
}) => ReportsApi(token: token).sales(hallId: hallId, limit: limit);

Future<DateTime?> _pickDate(BuildContext context, DateTime initial) =>
    showDatePicker(
      context: context,
      initialDate: DateTime(initial.year, initial.month, initial.day),
      firstDate: DateTime(2020),
      lastDate: DateTime(2100),
    );

/// Resumen del día UTC y ventas cerradas recientes por salón.
class ReportsPage extends StatefulWidget {
  const ReportsPage({
    super.key,
    required this.spanish,
    required this.token,
    this.loadHalls = _loadHalls,
    this.loadSummary = _loadSummary,
    this.loadSales = _loadSales,
    this.pickDate = _pickDate,
    this.today,
  });

  final bool spanish;
  final String token;
  final LoadReportHalls loadHalls;
  final LoadReportSummary loadSummary;
  final LoadReportSales loadSales;
  final PickReportDate pickDate;
  final DateTime? today;

  @override
  State<ReportsPage> createState() => _ReportsPageState();
}

class _ReportsPageState extends State<ReportsPage> {
  List<HallSummary> _halls = const [];
  HallSummary? _hall;
  late DateTime _date;
  ReportSummary? _summary;
  HallSales? _sales;
  bool _loadingHalls = true;
  bool _loadingData = false;
  String? _hallsError;
  String? _dataError;
  int _version = 0;

  bool get _es => widget.spanish;

  @override
  void initState() {
    super.initState();
    _date = _dayOf(widget.today ?? DateTime.now().toUtc());
    _loadHalls();
  }

  DateTime _dayOf(DateTime value) =>
      DateTime.utc(value.year, value.month, value.day);

  String _dateText(DateTime value) =>
      '${value.year.toString().padLeft(4, '0')}-'
      '${value.month.toString().padLeft(2, '0')}-'
      '${value.day.toString().padLeft(2, '0')}';

  Future<void> _loadHalls() async {
    final version = ++_version;
    setState(() {
      _loadingHalls = true;
      _loadingData = false;
      _hallsError = null;
      _dataError = null;
      _summary = null;
      _sales = null;
    });
    try {
      final halls = await widget.loadHalls(widget.token);
      if (!mounted || version != _version) return;
      setState(() {
        _halls = halls;
        _hall = halls.isEmpty ? null : halls.first;
        _loadingHalls = false;
      });
      if (halls.isNotEmpty) await _loadData();
    } on Object {
      if (!mounted || version != _version) return;
      setState(() {
        _halls = const [];
        _hall = null;
        _loadingHalls = false;
        _hallsError = _es
            ? 'No se pudieron cargar los salones.'
            : 'Halls could not be loaded.';
      });
    }
  }

  Future<void> _loadData() async {
    final hall = _hall;
    if (hall == null) return;
    final date = _dateText(_date);
    final version = ++_version;
    setState(() {
      _loadingData = true;
      _dataError = null;
      _summary = null;
      _sales = null;
    });
    try {
      final values = await Future.wait<Object>([
        widget.loadSummary(token: widget.token, hallId: hall.id, date: date),
        widget.loadSales(token: widget.token, hallId: hall.id, limit: 50),
      ]);
      if (!mounted || version != _version) return;
      setState(() {
        _summary = values[0] as ReportSummary;
        _sales = values[1] as HallSales;
        _loadingData = false;
      });
    } on Object {
      if (!mounted || version != _version) return;
      setState(() {
        _summary = null;
        _sales = null;
        _loadingData = false;
        _dataError = _es
            ? 'No se pudieron cargar los reportes del salón.'
            : 'The hall reports could not be loaded.';
      });
    }
  }

  Future<void> _refresh() => _halls.isEmpty ? _loadHalls() : _loadData();

  void _selectHall(int? hallId) {
    if (hallId == null || hallId == _hall?.id) return;
    final hall = _halls.firstWhere((value) => value.id == hallId);
    setState(() {
      _hall = hall;
      _summary = null;
      _sales = null;
      _dataError = null;
    });
    _loadData();
  }

  Future<void> _chooseDate() async {
    final picked = await widget.pickDate(context, _date);
    if (!mounted || picked == null) return;
    final day = _dayOf(picked);
    if (day == _date) return;
    setState(() {
      _date = day;
      _summary = null;
      _sales = null;
      _dataError = null;
    });
    await _loadData();
  }

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(28),
      child: Align(
        alignment: Alignment.topLeft,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1080),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                _es ? 'Reportes' : 'Reports',
                style: const TextStyle(
                  fontSize: 28,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                _es
                    ? 'Resumen del día UTC y ventas cerradas recientes. Solo se muestran ventas cerradas.'
                    : 'UTC day summary and recent closed sales. Only closed sales are shown.',
                style: const TextStyle(color: Color(0xFF6F747A), fontSize: 15),
              ),
              const SizedBox(height: 24),
              if (_loadingHalls)
                const Padding(
                  padding: EdgeInsets.all(44),
                  child: Center(child: CircularProgressIndicator()),
                )
              else if (_hallsError != null)
                _errorPanel(_hallsError!, _loadHalls)
              else if (_halls.isEmpty)
                _message(
                  _es
                      ? 'No hay salones disponibles. Crea uno para consultar sus reportes.'
                      : 'No halls are available. Create one to view its reports.',
                  key: const ValueKey('reports-halls-empty'),
                )
              else ...[
                _controls(),
                const SizedBox(height: 22),
                if (_loadingData)
                  const Padding(
                    padding: EdgeInsets.all(44),
                    child: Center(child: CircularProgressIndicator()),
                  )
                else if (_dataError != null)
                  _errorPanel(_dataError!, _loadData)
                else if (_summary != null && _sales != null) ...[
                  _SummaryPanel(spanish: _es, summary: _summary!),
                  const SizedBox(height: 22),
                  _SalesPanel(spanish: _es, sales: _sales!),
                ],
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _controls() => Wrap(
    spacing: 12,
    runSpacing: 12,
    crossAxisAlignment: WrapCrossAlignment.center,
    children: [
      SizedBox(
        width: 260,
        child: DropdownButtonFormField<int>(
          key: const ValueKey('reports-hall-selector'),
          initialValue: _hall?.id,
          isExpanded: true,
          decoration: InputDecoration(
            labelText: _es ? 'Salón' : 'Hall',
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
          ),
          items: [
            for (final hall in _halls)
              DropdownMenuItem(
                value: hall.id,
                child: Text(
                  hall.hidden
                      ? '${hall.name} (${_es ? 'oculto' : 'hidden'})'
                      : hall.name,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
          ],
          onChanged: _selectHall,
        ),
      ),
      OutlinedButton.icon(
        key: const ValueKey('reports-date-button'),
        onPressed: _chooseDate,
        icon: const Icon(Icons.calendar_today_rounded, size: 18),
        label: Text(_dateText(_date)),
      ),
      IconButton(
        key: const ValueKey('reports-refresh'),
        tooltip: _es ? 'Actualizar' : 'Refresh',
        onPressed: _loadingData ? null : _refresh,
        icon: const Icon(Icons.refresh_rounded),
      ),
    ],
  );

  Widget _errorPanel(String message, VoidCallback retry) => Container(
    padding: const EdgeInsets.all(16),
    decoration: BoxDecoration(
      color: const Color(0xFFFFEEEE),
      borderRadius: BorderRadius.circular(12),
    ),
    child: Row(
      children: [
        Expanded(
          child: Text(
            message,
            key: const ValueKey('reports-error'),
            style: TextStyle(color: Colors.red.shade800),
          ),
        ),
        const SizedBox(width: 12),
        TextButton(
          key: const ValueKey('reports-retry'),
          onPressed: retry,
          child: Text(_es ? 'Reintentar' : 'Retry'),
        ),
      ],
    ),
  );

  Widget _message(String value, {Key? key}) => Container(
    key: key,
    padding: const EdgeInsets.all(16),
    decoration: BoxDecoration(
      color: const Color(0xFFF1F4F6),
      borderRadius: BorderRadius.circular(12),
    ),
    child: Text(value, style: const TextStyle(color: Color(0xFF5D6872))),
  );
}
