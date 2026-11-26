import 'package:flutter/material.dart';

import '../../models/client_user.dart';
import '../operation_reads/operation_halls_view.dart';

/// Pantalla principal del cliente operativo tras autenticarse.
///
/// Envoltorio mínimo de `OperationHallsView`: la vista ya contiene el listado
/// de salones asignados y el panel de pedidos del nuevo backend. No usa el
/// listado legacy de `RoomsPage` ni abre su transporte.
class OperationHomePage extends StatefulWidget {
  const OperationHomePage({
    super.key,
    required this.session,
    required this.spanish,
    required this.onLogout,
  });

  final ClientSession session;
  final bool spanish;
  final Future<void> Function() onLogout;

  @override
  State<OperationHomePage> createState() => _OperationHomePageState();
}

class _OperationHomePageState extends State<OperationHomePage> {
  bool _loggingOut = false;

  Future<void> _logout() async {
    if (_loggingOut) return;
    setState(() => _loggingOut = true);
    try {
      await widget.onLogout();
    } finally {
      if (mounted) setState(() => _loggingOut = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        backgroundColor: Colors.white,
        surfaceTintColor: Colors.transparent,
        title: Text(
          widget.spanish ? 'Operación' : 'Operation',
          style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
        ),
        actions: [
          IconButton(
            key: const ValueKey('client-logout'),
            tooltip: widget.spanish ? 'Cerrar sesión' : 'Sign out',
            onPressed: _loggingOut ? null : _logout,
            icon: _loggingOut
                ? const SizedBox.square(
                    dimension: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.logout_rounded),
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: SafeArea(
        child: OperationHallsView(
          key: const ValueKey('operation-home-view'),
          token: widget.session.token,
          spanish: widget.spanish,
        ),
      ),
    );
  }
}
