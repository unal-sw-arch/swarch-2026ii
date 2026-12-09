import 'package:flutter/material.dart';

import '../../../services/admin_api.dart';
import '../../../utils/money.dart';
import '../halls/room_layout_models.dart';

typedef LoadHistoryRooms = Future<List<RoomSummary>> Function(String token);
typedef LoadHistorySummary =
    Future<AdminOrderHistorySummary> Function({
      required String token,
      required int roomId,
    });
typedef LoadHistoryEntries =
    Future<List<AdminOrderHistoryEntry>> Function({
      required String token,
      required int roomId,
    });

/// Consulta de pedidos por salón. Es de solo lectura: no elimina pedidos.
class OrderHistoryPage extends StatefulWidget {
  const OrderHistoryPage({
    super.key,
    required this.spanish,
    required this.token,
    this.loadRooms = getOperationRooms,
    this.loadSummary = getOrderHistorySummary,
    this.loadEntries = getOrderHistoryEntries,
  });

  final bool spanish;
  final String token;
  final LoadHistoryRooms loadRooms;
  final LoadHistorySummary loadSummary;
  final LoadHistoryEntries loadEntries;

  @override
  State<OrderHistoryPage> createState() => _OrderHistoryPageState();
}

class _OrderHistoryPageState extends State<OrderHistoryPage> {
  List<RoomSummary> _rooms = const [];
  RoomSummary? _room;
  AdminOrderHistorySummary? _summary;
  List<AdminOrderHistoryEntry> _entries = const [];
  final Set<String> _selected = {};
  bool _loadingRooms = true;
  bool _loadingSummary = false;
  String? _error;

  bool get _es => widget.spanish;

  @override
  void initState() {
    super.initState();
    _loadRooms();
  }

  Future<void> _loadRooms() async {
    setState(() {
      _loadingRooms = true;
      _error = null;
    });
    try {
      final rooms = await widget.loadRooms(widget.token);
      if (!mounted) return;
      setState(() {
        _rooms = rooms;
        _room = rooms.isEmpty ? null : rooms.first;
        _loadingRooms = false;
      });
      if (_room != null) await _loadSummary();
    } on Object {
      if (!mounted) return;
      setState(() {
        _loadingRooms = false;
        _error = _es
            ? 'No se pudieron cargar los salones.'
            : 'Rooms could not be loaded.';
      });
    }
  }

  Future<void> _loadSummary() async {
    final room = _room;
    if (room == null) return;
    setState(() {
      _loadingSummary = true;
      _error = null;
    });
    try {
      final values = await Future.wait<Object>([
        widget.loadSummary(token: widget.token, roomId: room.id),
        widget.loadEntries(token: widget.token, roomId: room.id),
      ]);
      final summary = values[0] as AdminOrderHistorySummary;
      final entries = values[1] as List<AdminOrderHistoryEntry>;
      if (!mounted || _room?.id != room.id) return;
      setState(() {
        _summary = summary;
        _entries = entries;
        _selected.removeWhere((status) => summary.countFor(status) == 0);
        _loadingSummary = false;
      });
    } on Object {
      if (!mounted || _room?.id != room.id) return;
      setState(() {
        _summary = null;
        _entries = const [];
        _loadingSummary = false;
        _error = _es
            ? 'No se pudo cargar el historial del salón.'
            : 'The room history could not be loaded.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loadingRooms) return const Center(child: CircularProgressIndicator());
    return SingleChildScrollView(
      padding: const EdgeInsets.all(28),
      child: Align(
        alignment: Alignment.topLeft,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 820),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                _es ? 'Historial' : 'History',
                style: const TextStyle(
                  fontSize: 28,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                _es
                    ? 'Pedidos recientes del salón, con su estado y sus importes.'
                    : 'Recent room orders, with their status and amounts.',
                style: const TextStyle(color: Color(0xFF6F747A), fontSize: 15),
              ),
              const SizedBox(height: 14),
              _readOnlyNotice(),
              const SizedBox(height: 28),
              if (_rooms.isEmpty)
                _message(
                  _es ? 'No hay salones disponibles.' : 'There are no rooms.',
                )
              else ...[
                DropdownButtonFormField<int>(
                  key: const ValueKey('history-room-selector'),
                  initialValue: _room?.id,
                  decoration: InputDecoration(
                    labelText: _es ? 'Salón' : 'Room',
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  items: [
                    for (final room in _rooms)
                      DropdownMenuItem(value: room.id, child: Text(room.name)),
                  ],
                  onChanged: (id) {
                    setState(() {
                      _room = _rooms.firstWhere((room) => room.id == id);
                      _summary = null;
                      _entries = const [];
                      _selected.clear();
                    });
                    _loadSummary();
                  },
                ),
                const SizedBox(height: 22),
                if (_loadingSummary)
                  const Padding(
                    padding: EdgeInsets.all(44),
                    child: Center(child: CircularProgressIndicator()),
                  )
                else if (_summary != null) ...[
                  _statusTile(
                    status: 'waiting',
                    title: _es ? 'Pendientes' : 'Pending',
                    subtitle: _es
                        ? 'Órdenes con productos por entregar.'
                        : 'Orders with items awaiting delivery.',
                    icon: Icons.schedule_rounded,
                    color: const Color(0xFFD39B24),
                  ),
                  const SizedBox(height: 12),
                  _statusTile(
                    status: 'eating',
                    title: _es ? 'Entregadas' : 'Delivered',
                    subtitle: _es
                        ? 'Órdenes entregadas que todavía no se han facturado.'
                        : 'Delivered orders that have not been billed.',
                    icon: Icons.restaurant_rounded,
                    color: const Color(0xFF4E8B61),
                  ),
                  const SizedBox(height: 12),
                  _statusTile(
                    status: 'closed',
                    title: _es ? 'Facturadas' : 'Billed',
                    subtitle: _es
                        ? 'Ventas cerradas que alimentan las métricas.'
                        : 'Closed sales included in dashboard metrics.',
                    icon: Icons.receipt_long_rounded,
                    color: const Color(0xFF71859B),
                  ),
                  const SizedBox(height: 30),
                  Text(
                    _es ? 'Pedidos recientes' : 'Recent orders',
                    style: const TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(height: 5),
                  Text(
                    _es
                        ? 'Se muestran los 50 pedidos más recientes. La selección de arriba filtra esta lista.'
                        : 'The 50 most recent orders are shown. The selection above filters this list.',
                    style: const TextStyle(color: Color(0xFF73777C)),
                  ),
                  const SizedBox(height: 14),
                  if (_visibleEntries.isEmpty)
                    _message(
                      _es
                          ? 'No hay pedidos para mostrar.'
                          : 'There are no orders to display.',
                    )
                  else
                    for (final entry in _visibleEntries) ...[
                      _entryTile(entry),
                      const SizedBox(height: 9),
                    ],
                ],
              ],
              if (_error != null) ...[
                const SizedBox(height: 18),
                _message(_error!, error: true),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _readOnlyNotice() => Container(
    key: const ValueKey('history-readonly'),
    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
    decoration: BoxDecoration(
      color: const Color(0xFFF1F4F6),
      borderRadius: BorderRadius.circular(12),
    ),
    child: Row(
      children: [
        const Icon(
          Icons.lock_outline_rounded,
          size: 18,
          color: Color(0xFF5D6872),
        ),
        const SizedBox(width: 9),
        Expanded(
          child: Text(
            _es
                ? 'Solo consulta: aquí no se elimina ningún pedido.'
                : 'Read-only: no order is deleted here.',
            style: const TextStyle(color: Color(0xFF5D6872)),
          ),
        ),
      ],
    ),
  );

  List<AdminOrderHistoryEntry> get _visibleEntries => _selected.isEmpty
      ? _entries
      : _entries.where((entry) => _selected.contains(entry.status)).toList();

  Widget _entryTile(AdminOrderHistoryEntry entry) {
    final color = switch (entry.status) {
      'waiting' => const Color(0xFFD39B24),
      'eating' => const Color(0xFF4E8B61),
      _ => const Color(0xFF71859B),
    };
    final status = switch (entry.status) {
      'waiting' => _es ? 'Pendiente' : 'Pending',
      'eating' => _es ? 'Entregada' : 'Delivered',
      _ => _es ? 'Facturada' : 'Billed',
    };
    final local = entry.updatedAt.toLocal();
    final timestamp =
        '${local.day.toString().padLeft(2, '0')}/'
        '${local.month.toString().padLeft(2, '0')}/${local.year} · '
        '${local.hour.toString().padLeft(2, '0')}:'
        '${local.minute.toString().padLeft(2, '0')}';
    return Container(
      key: ValueKey('history-order-${entry.id}'),
      padding: const EdgeInsets.fromLTRB(16, 13, 16, 13),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(13),
        border: Border.all(color: const Color(0xFFE0E3E6)),
      ),
      child: Row(
        children: [
          Container(
            width: 9,
            height: 42,
            decoration: BoxDecoration(
              color: color,
              borderRadius: BorderRadius.circular(8),
            ),
          ),
          const SizedBox(width: 13),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  entry.label,
                  style: const TextStyle(fontWeight: FontWeight.w800),
                ),
                const SizedBox(height: 3),
                Text(
                  '$status · $timestamp',
                  style: const TextStyle(
                    color: Color(0xFF73777C),
                    fontSize: 12,
                  ),
                ),
              ],
            ),
          ),
          if (entry.totalValue > 0)
            Text(
              formatPesos(entry.totalValue),
              style: const TextStyle(fontWeight: FontWeight.w800),
            ),
        ],
      ),
    );
  }

  Widget _statusTile({
    required String status,
    required String title,
    required String subtitle,
    required IconData icon,
    required Color color,
  }) {
    final count = _summary!.countFor(status);
    final enabled = count > 0;
    final selected = _selected.contains(status);
    return Material(
      color: selected ? color.withValues(alpha: 0.09) : Colors.white,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(
          color: selected ? color : const Color(0xFFE0E3E6),
          width: selected ? 1.5 : 1,
        ),
      ),
      child: CheckboxListTile(
        key: ValueKey('history-status-$status'),
        value: selected,
        enabled: enabled,
        activeColor: color,
        secondary: CircleAvatar(
          backgroundColor: color.withValues(alpha: 0.13),
          foregroundColor: color,
          child: Icon(icon, size: 20),
        ),
        title: Text(title, style: const TextStyle(fontWeight: FontWeight.w700)),
        subtitle: Text(subtitle),
        controlAffinity: ListTileControlAffinity.trailing,
        onChanged: enabled
            ? (value) => setState(() {
                value == true
                    ? _selected.add(status)
                    : _selected.remove(status);
              })
            : null,
      ),
    );
  }

  Widget _message(String value, {bool error = false}) => Container(
    padding: const EdgeInsets.all(16),
    decoration: BoxDecoration(
      color: error ? const Color(0xFFFFEEEE) : const Color(0xFFF1F4F6),
      borderRadius: BorderRadius.circular(12),
    ),
    child: Text(
      value,
      style: TextStyle(
        color: error ? Colors.red.shade800 : const Color(0xFF5D6872),
      ),
    ),
  );
}
