import 'package:flutter/material.dart';
import 'package:hall_layout_editor/hall_layout_editor.dart';

import '../../../services/operation_api/operation_api.dart';
import 'layout_canvas_mapping.dart';
import 'operation_mode_bar.dart';

const _ink = Color(0xFF222326);
const _muted = Color(0xFF7A7D82);
const _line = Color(0xFFE3E4E4);
const _waitingFill = Color(0xFFFFF1B8);
const _eatingFill = Color(0xFFDDF1D9);
const _freeFill = Color(0xFFF7F6F4);

/// Lienzo visual en vivo del salón para el cliente operativo.
///
/// Conserva la cámara y la selección entre reconstrucciones; el padre solo
/// entrega el layout confirmado, los pedidos abiertos y el modo de la barra.
/// En «Pedido» y «Cobrar» el lienzo es de solo lectura y cada toque lo recibe
/// el padre; en «Mover mesas» habilita arrastre, resize y rotación de
/// geometría. El mesero nunca recibe estructura (`canManageStructure =
/// false`): crear, borrar, agrupar, copiar y pegar quedan fuera de esta vista.
class LayoutCanvasSection extends StatefulWidget {
  const LayoutCanvasSection({
    super.key,
    required this.layout,
    required this.orders,
    required this.mode,
    required this.spanish,
    required this.onTableTap,
    required this.onTableGeometryChanged,
    required this.onWallGeometryChanged,
    required this.onHistory,
    required this.onHistoryFilter,
    required this.onExternalOrder,
    required this.externalOrders,
  });

  final HallLayout layout;
  final List<OperationOrder> orders;
  final OperationToolMode mode;
  final bool spanish;
  final ValueChanged<HallTable> onTableTap;
  final Future<void> Function(LayoutTable table) onTableGeometryChanged;
  final Future<void> Function(LayoutWall wall) onWallGeometryChanged;
  final VoidCallback onHistory;
  final VoidCallback onHistoryFilter;
  final VoidCallback onExternalOrder;
  final int externalOrders;

  @override
  State<LayoutCanvasSection> createState() => _LayoutCanvasSectionState();
}

class _LayoutCanvasSectionState extends State<LayoutCanvasSection> {
  static const double _canvasHeight = 460;

  late LayoutDocument _document = layoutDocumentFromHall(widget.layout);
  late final LayoutEditorController _controller = LayoutEditorController(
    document: _document,
  );

  @override
  void didUpdateWidget(covariant LayoutCanvasSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (identical(oldWidget.layout, widget.layout) &&
        oldWidget.layout.hall.id == widget.layout.hall.id) {
      return;
    }
    _document = layoutDocumentFromHall(widget.layout);
    _controller.syncDocument(_document);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _tableTap(LayoutTable table) {
    for (final hallTable in widget.layout.tables) {
      if (hallTable.id == table.id) {
        widget.onTableTap(hallTable);
        return;
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final statuses = layoutTableStatuses(widget.orders);
    final spanish = widget.spanish;
    final editing = widget.mode == OperationToolMode.move;
    final hint = switch (widget.mode) {
      OperationToolMode.order => (
        key: 'operation-layout-tap-hint',
        text: spanish
            ? 'Toca una mesa para abrir o crear su pedido.'
            : 'Tap a table to open or create its order.',
      ),
      OperationToolMode.move => (
        key: 'operation-layout-autosave-hint',
        text: spanish
            ? 'Arrastra, redimensiona o rota. Los cambios de geometría se guardan al soltar.'
            : 'Drag, resize or rotate. Geometry changes are saved when you release.',
      ),
      OperationToolMode.bill => (
        key: 'operation-layout-bill-hint',
        text: spanish
            ? 'Toca una mesa para cobrar su pedido abierto.'
            : 'Tap a table to bill its open order.',
      ),
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 12,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(
              spanish ? 'Distribución visual' : 'Visual layout',
              style: const TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w700,
                color: _ink,
              ),
            ),
            _StatusLegend(spanish: spanish),
          ],
        ),
        const SizedBox(height: 8),
        Text(
          hint.text,
          key: ValueKey(hint.key),
          style: const TextStyle(color: _muted, fontSize: 13),
        ),
        const SizedBox(height: 12),
        SizedBox(
          height: _canvasHeight,
          child: Stack(
            children: [
              Positioned.fill(
                child: Container(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: _line),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: HallLayoutCanvas(
                    document: _document,
                    controller: _controller,
                    capabilities: editing
                        ? const LayoutEditorCapabilities(
                            canManageStructure: false,
                          )
                        : LayoutEditorCapabilities.readOnlyView,
                    statusOf: (id) =>
                        statuses[id] ?? LayoutTableStatus.available,
                    onTableTap: _tableTap,
                    onTableGeometryChanged: widget.onTableGeometryChanged,
                    onWallGeometryChanged: widget.onWallGeometryChanged,
                  ),
                ),
              ),
              Positioned(
                left: 12,
                top: 12,
                child: _CanvasActions(
                  spanish: spanish,
                  externalOrders: widget.externalOrders,
                  onHistory: widget.onHistory,
                  onHistoryFilter: widget.onHistoryFilter,
                  onExternalOrder: widget.onExternalOrder,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _CanvasActions extends StatelessWidget {
  const _CanvasActions({
    required this.spanish,
    required this.externalOrders,
    required this.onHistory,
    required this.onHistoryFilter,
    required this.onExternalOrder,
  });

  final bool spanish;
  final int externalOrders;
  final VoidCallback onHistory;
  final VoidCallback onHistoryFilter;
  final VoidCallback onExternalOrder;

  @override
  Widget build(BuildContext context) {
    return Material(
      key: const ValueKey('operation-canvas-actions'),
      color: Colors.white,
      elevation: 4,
      borderRadius: BorderRadius.circular(14),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 1),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            IconButton(
              key: const ValueKey('canvas-history'),
              tooltip: spanish ? 'Historial' : 'History',
              onPressed: onHistory,
              icon: const Icon(Icons.history),
            ),
            IconButton(
              key: const ValueKey('canvas-history-filter'),
              tooltip: spanish ? 'Filtrar historial' : 'Filter history',
              onPressed: onHistoryFilter,
              icon: const Icon(Icons.filter_alt_outlined),
            ),
            Badge.count(
              key: const ValueKey('canvas-external-order-badge'),
              count: externalOrders,
              isLabelVisible: externalOrders > 0,
              child: IconButton(
                key: const ValueKey('canvas-external-order'),
                tooltip: spanish ? 'Pedido sin mesa' : 'Order without table',
                onPressed: onExternalOrder,
                icon: const Icon(Icons.takeout_dining_outlined),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _StatusLegend extends StatelessWidget {
  const _StatusLegend({required this.spanish});

  final bool spanish;

  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: 12,
      runSpacing: 4,
      children: [
        _LegendDot(
          key: const ValueKey('operation-layout-legend-waiting'),
          color: _waitingFill,
          label: spanish ? 'Esperando' : 'Waiting',
        ),
        _LegendDot(
          key: const ValueKey('operation-layout-legend-eating'),
          color: _eatingFill,
          label: spanish ? 'Comiendo' : 'Eating',
        ),
        _LegendDot(
          key: const ValueKey('operation-layout-legend-free'),
          color: _freeFill,
          label: spanish ? 'Libre' : 'Free',
        ),
      ],
    );
  }
}

class _LegendDot extends StatelessWidget {
  const _LegendDot({super.key, required this.color, required this.label});

  final Color color;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 12,
          height: 12,
          decoration: BoxDecoration(
            color: color,
            borderRadius: BorderRadius.circular(3),
            border: Border.all(color: _line),
          ),
        ),
        const SizedBox(width: 5),
        Text(label, style: const TextStyle(color: _muted, fontSize: 12)),
      ],
    );
  }
}
