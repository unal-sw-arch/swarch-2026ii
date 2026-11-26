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
- `parts/realtime_controller.dart`: conecta `RealtimeClient` al elegir salón,
  cambia la suscripción con la selección y la cierra al salir. No reconecta
  solo; `retry()` reintenta tras un fallo y un cierre `4401` pide volver a
  iniciar sesión sin cerrar la app.
- `parts/realtime_events.dart`: interpreta el envelope de operación. Aplica
  `table.updated`/`wall.updated` en memoria con la `layoutVersion` del evento;
  altas, bajas y enlaces de grupos recargan el layout por HTTPS. `hall.hidden` y
  `employee.removed` limpian la selección.
- `parts/realtime_banner.dart`: aviso discreto (sin toast) con reintento manual.

Los salones ocultos se marcan con el indicador «Oculto»; los errores de lista,
layout, creación, visibilidad y asignaciones son reintentables. Tras crear u
ocultar/mostrar se recargan los salones y el layout seleccionado; tras asignar
o quitar se recarga la lista de asignaciones. `HALL_FORBIDDEN`,
`ADMIN_REQUIRED`, `HALL_NOT_FOUND`, `HALL_EXISTS`, `TABLE_NOT_FOUND`,
`WALL_NOT_FOUND`, validación, conflictos y 503 tienen mensajes propios. Si el
WSS falla, la vista sigue operando por HTTPS y ofrece reintentar; la
recuperación de eventos perdidos es una recarga HTTPS.
Pendiente: historial.
