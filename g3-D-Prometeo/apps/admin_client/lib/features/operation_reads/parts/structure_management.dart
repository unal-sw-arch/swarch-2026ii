import 'package:flutter/material.dart';

import '../../../services/operation_api/operation_api.dart';

const _ink = Color(0xFF222326);
const _muted = Color(0xFF7A7D82);
const _accent = Color(0xFF71859B);
const _line = Color(0xFFE3E4E4);
const _danger = Color(0xFFB64A4A);

/// Acciones de alta estructural del salón seleccionado.
class StructureActions extends StatelessWidget {
  const StructureActions({
    super.key,
    required this.spanish,
    required this.busy,
    required this.onCreateTable,
    required this.onCreateWall,
    required this.onCreateGroup,
  });

  final bool spanish;
  final bool busy;
  final VoidCallback onCreateTable;
  final VoidCallback onCreateWall;
  final VoidCallback onCreateGroup;

  @override
  Widget build(BuildContext context) {
    return Wrap(
      key: const ValueKey('operation-structure-actions'),
      spacing: 8,
      runSpacing: 8,
      children: [
        OutlinedButton.icon(
          key: const ValueKey('operation-create-table'),
          onPressed: busy ? null : onCreateTable,
          icon: const Icon(Icons.table_restaurant_outlined, size: 18),
          label: Text(spanish ? 'Nueva mesa' : 'New table'),
        ),
        OutlinedButton.icon(
          key: const ValueKey('operation-create-wall'),
          onPressed: busy ? null : onCreateWall,
          icon: const Icon(Icons.linear_scale_outlined, size: 18),
          label: Text(spanish ? 'Nueva pared' : 'New wall'),
        ),
        OutlinedButton.icon(
          key: const ValueKey('operation-create-group'),
          onPressed: busy ? null : onCreateGroup,
          icon: const Icon(Icons.join_full_outlined, size: 18),
          label: Text(spanish ? 'Nuevo grupo' : 'New group'),
        ),
      ],
    );
  }
}

/// Grupo con sus mesas enlazadas y las mesas libres que se pueden enlazar.
class GroupTablesEditor extends StatelessWidget {
  const GroupTablesEditor({
    super.key,
    required this.group,
    required this.members,
    required this.available,
    required this.spanish,
    required this.busy,
    required this.onDelete,
    required this.onAddTable,
    required this.onRemoveTable,
  });

  final HallGroup group;
  final List<HallTable> members;
  final List<HallTable> available;
  final bool spanish;
  final bool busy;
  final VoidCallback onDelete;
  final ValueChanged<int> onAddTable;
  final ValueChanged<int> onRemoveTable;

  @override
  Widget build(BuildContext context) {
    return Container(
      key: ValueKey('operation-group-${group.id}'),
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFFFAFBFB),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: _line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.join_full_outlined, size: 18, color: _accent),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '${group.visibleIdentifier} · #${group.id}',
                  style: const TextStyle(
                    color: _ink,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              IconButton(
                key: ValueKey('operation-group-delete-${group.id}'),
                tooltip: spanish ? 'Borrar grupo' : 'Delete group',
                icon: const Icon(
                  Icons.delete_outline,
                  size: 18,
                  color: _danger,
                ),
                onPressed: busy ? null : onDelete,
              ),
            ],
          ),
          if (members.isEmpty)
            Text(
              spanish ? 'Sin mesas enlazadas.' : 'No linked tables.',
              style: const TextStyle(color: _muted, fontSize: 12),
            )
          else
            for (final table in members)
              Row(
                key: ValueKey('operation-group-${group.id}-member-${table.id}'),
                children: [
                  const Icon(
                    Icons.table_restaurant_outlined,
                    size: 16,
                    color: _accent,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      '${table.identifier} · #${table.id}',
                      style: const TextStyle(color: _ink),
                    ),
                  ),
                  IconButton(
                    key: ValueKey(
                      'operation-group-${group.id}-remove-${table.id}',
                    ),
                    tooltip: spanish ? 'Desenlazar mesa' : 'Unlink table',
                    icon: const Icon(Icons.link_off, size: 18),
                    onPressed: busy ? null : () => onRemoveTable(table.id),
                  ),
                ],
              ),
          if (available.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(
              spanish ? 'Añadir mesa al grupo:' : 'Add table to group:',
              style: const TextStyle(color: _muted, fontSize: 12),
            ),
            const SizedBox(height: 4),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final table in available)
                  ActionChip(
                    key: ValueKey(
                      'operation-group-${group.id}-add-${table.id}',
                    ),
                    avatar: const Icon(Icons.add, size: 16),
                    label: Text('${table.identifier} · #${table.id}'),
                    onPressed: busy ? null : () => onAddTable(table.id),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}
