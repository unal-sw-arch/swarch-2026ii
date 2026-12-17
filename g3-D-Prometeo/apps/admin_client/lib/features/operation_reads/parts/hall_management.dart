import 'package:flutter/material.dart';

import '../../../services/admin_api.dart';
import '../../../services/operation_api/operation_api.dart';

const _ink = Color(0xFF222326);
const _muted = Color(0xFF7A7D82);
const _accent = Color(0xFF71859B);
const _line = Color(0xFFE3E4E4);
const _danger = Color(0xFFB64A4A);

/// Alta de salón con nombre no vacío. El botón sigue disponible tras un error
/// para reintentar el mismo valor.
class HallCreatePanel extends StatelessWidget {
  const HallCreatePanel({
    super.key,
    required this.spanish,
    required this.controller,
    required this.busy,
    required this.error,
    required this.onSubmit,
  });

  final bool spanish;
  final TextEditingController controller;
  final bool busy;
  final String? error;
  final VoidCallback onSubmit;

  @override
  Widget build(BuildContext context) {
    return Container(
      key: const ValueKey('operation-hall-create-panel'),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: _line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            spanish ? 'Nuevo salón' : 'New hall',
            style: const TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w700,
              color: _ink,
            ),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: TextField(
                  key: const ValueKey('operation-hall-create-name'),
                  controller: controller,
                  enabled: !busy,
                  textInputAction: TextInputAction.done,
                  onSubmitted: (_) => onSubmit(),
                  decoration: InputDecoration(
                    labelText: spanish ? 'Nombre del salón' : 'Hall name',
                    isDense: true,
                    border: const OutlineInputBorder(),
                  ),
                ),
              ),
              const SizedBox(width: 12),
              FilledButton.icon(
                key: const ValueKey('operation-hall-create-submit'),
                onPressed: busy ? null : onSubmit,
                icon: const Icon(Icons.add_business_outlined, size: 18),
                label: Text(spanish ? 'Crear salón' : 'Create hall'),
              ),
            ],
          ),
          if (error != null) ...[
            const SizedBox(height: 8),
            Text(
              error!,
              key: const ValueKey('operation-hall-create-error'),
              style: const TextStyle(color: _danger, fontSize: 13),
            ),
          ],
        ],
      ),
    );
  }
}

/// Asignaciones de un salón por nombre de usuario.
///
/// Los ids solo se usan en la petición; la persona que opera el panel elige y
/// ve meseros por su nombre de usuario.
class AssignmentsPanel extends StatelessWidget {
  const AssignmentsPanel({
    super.key,
    required this.hall,
    required this.spanish,
    required this.employees,
    required this.userIds,
    required this.selectedUserId,
    required this.loading,
    required this.busy,
    required this.error,
    required this.writeError,
    required this.onSelected,
    required this.onRetry,
    required this.onAdd,
    required this.onRemove,
  });

  final HallSummary hall;
  final bool spanish;

  /// Directorio de identidad con `id`, `fullName` y `username`.
  final List<EmployeeAccount> employees;
  final List<int> userIds;
  final int? selectedUserId;
  final bool loading;
  final bool busy;
  final String? error;
  final String? writeError;
  final ValueChanged<int?> onSelected;
  final VoidCallback onRetry;
  final VoidCallback onAdd;
  final ValueChanged<int> onRemove;

  EmployeeAccount? _employee(int id) {
    for (final employee in employees) {
      if (employee.id == id) return employee;
    }
    return null;
  }

  String _label(EmployeeAccount employee) {
    final name = employee.fullName.trim();
    return name.isEmpty ? employee.username : '$name (${employee.username})';
  }

  @override
  Widget build(BuildContext context) {
    final assigned = userIds.toSet();
    final available = [
      for (final employee in employees)
        if (!assigned.contains(employee.id)) employee,
    ];
    return Container(
      key: const ValueKey('operation-assignments-panel'),
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: _line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            spanish
                ? 'Asignaciones · ${hall.name}'
                : 'Assignments · ${hall.name}',
            style: const TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.w700,
              color: _ink,
            ),
          ),
          const SizedBox(height: 14),
          if (loading)
            const Center(
              child: Padding(
                padding: EdgeInsets.all(12),
                child: CircularProgressIndicator(
                  key: ValueKey('operation-assignments-loading'),
                ),
              ),
            )
          else if (error != null)
            Row(
              children: [
                const Icon(Icons.cloud_off_outlined, color: _danger),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    error!,
                    key: const ValueKey('operation-assignments-error'),
                    style: const TextStyle(color: _danger),
                  ),
                ),
                const SizedBox(width: 10),
                OutlinedButton.icon(
                  key: const ValueKey('operation-assignments-retry'),
                  onPressed: onRetry,
                  icon: const Icon(Icons.refresh, size: 18),
                  label: Text(spanish ? 'Reintentar' : 'Retry'),
                ),
              ],
            )
          else ...[
            if (userIds.isEmpty)
              Text(
                spanish ? 'Sin meseros asignados.' : 'No employees assigned.',
                style: const TextStyle(color: _muted),
              )
            else
              for (final userId in userIds)
                Padding(
                  key: ValueKey('operation-assignment-$userId'),
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Row(
                    children: [
                      const Icon(
                        Icons.person_outline,
                        size: 18,
                        color: _accent,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          _employee(userId) == null
                              ? (spanish
                                    ? 'Usuario no disponible'
                                    : 'Unavailable user')
                              : _employee(userId)!.username,
                          style: const TextStyle(
                            color: _ink,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      IconButton(
                        key: ValueKey('operation-assignment-remove-$userId'),
                        tooltip: spanish ? 'Quitar asignación' : 'Remove',
                        icon: const Icon(
                          Icons.person_remove_outlined,
                          size: 18,
                        ),
                        onPressed: busy ? null : () => onRemove(userId),
                      ),
                    ],
                  ),
                ),
            const SizedBox(height: 10),
            if (available.isEmpty)
              Text(
                spanish
                    ? 'Todos los usuarios disponibles ya están asignados.'
                    : 'Every available user is already assigned.',
                style: const TextStyle(color: _muted, fontSize: 13),
              )
            else
              Row(
                children: [
                  Expanded(
                    child: DropdownButtonFormField<int>(
                      key: const ValueKey('operation-assignment-select'),
                      initialValue: selectedUserId,
                      isExpanded: true,
                      decoration: InputDecoration(
                        labelText: spanish ? 'Usuario' : 'User',
                        isDense: true,
                        border: const OutlineInputBorder(),
                      ),
                      items: [
                        for (final employee in available)
                          DropdownMenuItem(
                            key: ValueKey(
                              'operation-assignment-option-${employee.username}',
                            ),
                            value: employee.id,
                            child: Text(
                              _label(employee),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                      ],
                      onChanged: busy ? null : onSelected,
                    ),
                  ),
                  const SizedBox(width: 12),
                  FilledButton.icon(
                    key: const ValueKey('operation-assignment-add'),
                    onPressed: busy || selectedUserId == null ? null : onAdd,
                    icon: const Icon(Icons.person_add_alt_1_outlined, size: 18),
                    label: Text(spanish ? 'Añadir' : 'Add'),
                  ),
                ],
              ),
            if (writeError != null) ...[
              const SizedBox(height: 8),
              Text(
                writeError!,
                key: const ValueKey('operation-assignment-error'),
                style: const TextStyle(color: _danger, fontSize: 13),
              ),
            ],
          ],
        ],
      ),
    );
  }
}
