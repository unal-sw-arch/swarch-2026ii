import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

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

/// Asignaciones de un salón: ids ascendentes, alta por id positivo y baja.
class AssignmentsPanel extends StatelessWidget {
  const AssignmentsPanel({
    super.key,
    required this.hall,
    required this.spanish,
    required this.userIds,
    required this.controller,
    required this.loading,
    required this.busy,
    required this.error,
    required this.writeError,
    required this.onRetry,
    required this.onAdd,
    required this.onRemove,
  });

  final HallSummary hall;
  final bool spanish;
  final List<int> userIds;
  final TextEditingController controller;
  final bool loading;
  final bool busy;
  final String? error;
  final String? writeError;
  final VoidCallback onRetry;
  final VoidCallback onAdd;
  final ValueChanged<int> onRemove;

  @override
  Widget build(BuildContext context) {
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
          const SizedBox(height: 4),
          Text(
            spanish
                ? 'Solo se muestran ids; la identidad vive en otro servicio.'
                : 'Only ids are shown; identity lives in another service.',
            style: const TextStyle(color: _muted, fontSize: 12),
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
                Row(
                  key: ValueKey('operation-assignment-$userId'),
                  children: [
                    const Icon(Icons.person_outline, size: 18, color: _accent),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        '${spanish ? 'Mesero' : 'Employee'} #$userId',
                        style: const TextStyle(color: _ink),
                      ),
                    ),
                    IconButton(
                      key: ValueKey('operation-assignment-remove-$userId'),
                      tooltip: spanish ? 'Quitar asignación' : 'Remove',
                      icon: const Icon(Icons.person_remove_outlined, size: 18),
                      onPressed: busy ? null : () => onRemove(userId),
                    ),
                  ],
                ),
            const SizedBox(height: 10),
            Row(
              children: [
                SizedBox(
                  width: 180,
                  child: TextField(
                    key: const ValueKey('operation-assignment-input'),
                    controller: controller,
                    enabled: !busy,
                    keyboardType: TextInputType.number,
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                    textInputAction: TextInputAction.done,
                    onSubmitted: (_) => onAdd(),
                    decoration: InputDecoration(
                      labelText: spanish ? 'Id de mesero' : 'Employee id',
                      isDense: true,
                      border: const OutlineInputBorder(),
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                FilledButton.icon(
                  key: const ValueKey('operation-assignment-add'),
                  onPressed: busy ? null : onAdd,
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
