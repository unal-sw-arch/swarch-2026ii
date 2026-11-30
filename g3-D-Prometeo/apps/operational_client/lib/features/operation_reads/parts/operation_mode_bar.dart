import 'package:flutter/material.dart';

const _ink = Color(0xFF222326);
const _line = Color(0xFFE3E4E4);
const _accentSurface = Color(0xFFDCE8F5);

/// Modo activo de la barra inferior del operativo.
enum OperationToolMode { order, move, bill }

/// Barra fija inferior con los tres modos operativos del salón.
///
/// «Pedido» es el modo por defecto: tocar una mesa abre o crea su pedido.
/// «Mover mesas» habilita la geometría del lienzo (arrastre, resize y
/// rotación) y hace que el toque seleccione. «Cobrar» busca el pedido abierto
/// de la mesa y abre su cobro. La estructura (crear, borrar, agrupar, enlazar)
/// no se ofrece al mesero.
class OperationModeBar extends StatelessWidget {
  const OperationModeBar({
    super.key,
    required this.mode,
    required this.spanish,
    required this.onModeChanged,
  });

  final OperationToolMode mode;
  final bool spanish;
  final ValueChanged<OperationToolMode> onModeChanged;

  @override
  Widget build(BuildContext context) {
    return Material(
      key: const ValueKey('operation-bottom-bar'),
      color: Colors.white,
      elevation: 8,
      child: SafeArea(
        top: false,
        child: Container(
          decoration: const BoxDecoration(
            border: Border(top: BorderSide(color: _line)),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Row(
            children: [
              _modeButton(
                key: const ValueKey('operation-bottom-order'),
                value: OperationToolMode.order,
                icon: Icons.restaurant_menu,
                label: spanish ? 'Pedido' : 'Order',
              ),
              const SizedBox(width: 8),
              _modeButton(
                key: const ValueKey('operation-bottom-move'),
                buttonKey: const ValueKey('operation-layout-edit-mode'),
                value: OperationToolMode.move,
                icon: Icons.open_with,
                label: spanish ? 'Mover mesas' : 'Move tables',
              ),
              const SizedBox(width: 8),
              _modeButton(
                key: const ValueKey('operation-bottom-bill'),
                value: OperationToolMode.bill,
                icon: Icons.receipt_long_outlined,
                label: spanish ? 'Cobrar' : 'Bill',
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _modeButton({
    required Key key,
    Key? buttonKey,
    required OperationToolMode value,
    required IconData icon,
    required String label,
  }) {
    final selected = mode == value;
    final button = TextButton.icon(
      key: buttonKey,
      onPressed: () => onModeChanged(value),
      style: TextButton.styleFrom(
        backgroundColor: selected ? _accentSurface : Colors.transparent,
        foregroundColor: _ink,
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      ),
      icon: Icon(icon, size: 20),
      label: Text(
        label,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontSize: 13,
          fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
        ),
      ),
    );
    return Expanded(
      child: Semantics(
        selected: selected,
        child: KeyedSubtree(key: key, child: button),
      ),
    );
  }
}
