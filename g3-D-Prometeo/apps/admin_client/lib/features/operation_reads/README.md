# Lecturas y gestión de operación

Vista de los salones y su layout según el servicio de operación. Lista
`halls()` y muestra metadatos, mesas, paredes y grupos de `layout(id)`; añade la
edición de geometría de una mesa o pared seleccionada mediante un diálogo y la
gestión administrativa del salón: crear, ocultar/mostrar y asignar meseros por
id.

## Puntos de entrada

- `OperationHallsView`: cuerpo de la vista. Recibe el token vigente y usa
  `OperationApi`, que reutiliza la identidad única del cliente administrativo.
  `api` solo se inyecta en pruebas.
- `parts/geometry_edit_dialog.dart`: `GeometryEditDialog` valida localmente
  (`width`/`height` > 0, rotación en `[0,360)`, números finitos) y envía solo
  los campos modificados. Un error mantiene el diálogo abierto para reintentar.
- `parts/hall_management.dart`: `HallCreatePanel` (nombre no vacío) y
  `AssignmentsPanel` (ids ascendentes, alta por id positivo, baja y
  reintento). Un 403/404/409/400 del servidor se muestra sin replicar reglas de
  permisos en el cliente.
- Navegación: sección «Operación» del panel lateral; la vista permite editar
  geometría con los `PATCH` parciales aprobados.

Los salones ocultos se marcan con el indicador «Oculto»; los errores de lista,
layout, creación, visibilidad y asignaciones son reintentables. Tras crear u
ocultar/mostrar se recargan los salones y el layout seleccionado; tras asignar
o quitar se recarga la lista de asignaciones. `HALL_FORBIDDEN`,
`ADMIN_REQUIRED`, `HALL_NOT_FOUND`, `HALL_EXISTS`, `TABLE_NOT_FOUND`,
`WALL_NOT_FOUND`, validación, conflictos y 503 tienen mensajes propios.
Pendiente: eventos, WSS e historial.
