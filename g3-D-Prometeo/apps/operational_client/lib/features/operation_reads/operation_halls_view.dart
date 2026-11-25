import 'package:flutter/material.dart';

import '../../services/operation_api/operation_api.dart';

const _ink = Color(0xFF222326);
const _muted = Color(0xFF7A7D82);
const _accent = Color(0xFF71859B);
const _line = Color(0xFFE3E4E4);
const _hiddenInk = Color(0xFFB64A4A);
const _hiddenSurface = Color(0xFFFBE8E8);

/// Vista de solo lectura de salones y layouts del servicio de operación.
///
/// Para el mesero, lista los salones que el backend ya filtró (asignados y
/// visibles) y muestra la distribución del seleccionado (metadatos, mesas,
/// paredes y grupos). No duplica reglas de visibilidad ni permite escrituras.
class OperationHallsView extends StatefulWidget {
  const OperationHallsView({
    super.key,
    required this.token,
    required this.spanish,
    this.api,
  });

  final String token;
  final bool spanish;

  /// Solo para pruebas; por defecto usa la identidad única del cliente.
  final OperationApi? api;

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
  int _layoutRequest = 0;

  bool get _es => widget.spanish;

  @override
  void initState() {
    super.initState();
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
      setState(() {
        _halls = halls;
        _loadingHalls = false;
        if (!kept) {
          _selected = null;
          _layout = null;
          _layoutError = null;
          _loadingLayout = false;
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
    final request = ++_layoutRequest;
    setState(() {
      _selected = hall;
      _layout = null;
      _layoutError = null;
      _loadingLayout = true;
    });
    try {
      final layout = await _api.layout(hall.id);
      if (!mounted || request != _layoutRequest) return;
      setState(() {
        _layout = layout;
        _loadingLayout = false;
      });
    } on Object catch (error) {
      if (!mounted || request != _layoutRequest) return;
      setState(() {
        _loadingLayout = false;
        _layoutError = _message(
          error,
          _es
              ? 'No se pudo cargar el layout.'
              : 'The layout could not be loaded.',
        );
      });
    }
  }

  void _retryLayout() {
    final hall = _selected;
    if (hall != null) _select(hall);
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
        ..._hallsContent(),
        const SizedBox(height: 24),
        _layoutContent(),
      ],
    );
  }

  Widget _header() => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(
        _es ? 'Operación (solo lectura)' : 'Operation (read-only)',
        style: const TextStyle(
          fontSize: 28,
          fontWeight: FontWeight.w700,
          color: _ink,
        ),
      ),
      const SizedBox(height: 5),
      Text(
        _es
            ? 'Salones y distribución recibidos del servicio de operación.'
            : 'Halls and layout received from the operation service.',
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
    return _LayoutPanel(layout: layout, spanish: _es);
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
  const _LayoutPanel({required this.layout, required this.spanish});

  final HallLayout layout;
  final bool spanish;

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
            ],
          ),
          const SizedBox(height: 20),
          _EntitySection(
            title: spanish ? 'Mesas' : 'Tables',
            empty: spanish ? 'Sin mesas.' : 'No tables.',
            children: [
              for (final table in layout.tables)
                Text(
                  '${table.identifier} · #${table.id} · '
                  'x ${_number(table.x)}, y ${_number(table.y)} · '
                  '${_number(table.width)}×${_number(table.height)} · '
                  '${_number(table.rotation)}°',
                  style: const TextStyle(color: _ink),
                ),
            ],
          ),
          const SizedBox(height: 18),
          _EntitySection(
            title: spanish ? 'Paredes' : 'Walls',
            empty: spanish ? 'Sin paredes.' : 'No walls.',
            children: [
              for (final wall in layout.walls)
                Text(
                  '#${wall.id} · '
                  'x ${_number(wall.x)}, y ${_number(wall.y)} · '
                  '${_number(wall.width)}×${_number(wall.height)} · '
                  '${_number(wall.rotation)}°',
                  style: const TextStyle(color: _ink),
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
