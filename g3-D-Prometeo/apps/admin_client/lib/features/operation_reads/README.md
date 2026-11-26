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
  cambia la suscripción con la selección y la cierra al salir. Reconecta con
  backoff 1, 2, 4, 8, 16, 30 s; cada handshake firma un DPoP nuevo con la
  misma identidad. Solo `subscribed` confirma la suscripción. `4401` o la
  expiración JWT cancelan los reintentos y piden iniciar sesión, sin refresh.
- `parts/recovery_controller.dart`: propietario único del snapshot y sus
  versiones positivas, recibidas juntas por HTTPS. Comprueba `versions(id)`
  al abrir, tras `subscribed` y cada 30 s mientras la vista está montada.
  Generaciones descartan respuestas de otra selección; un buffer temporal
  conserva eventos concurrentes con el snapshot. Ignora duplicados y aplica
  solo deltas consecutivos soportados. Huecos, cambios estructurales o de
  permisos requieren snapshot; nunca se adopta una versión desde `subscribed`.
  Coalesce solicitudes y limita cada recuperación a dos snapshots; si no
  converge muestra error y reintento. Los timers y resultados pendientes se
  cancelan o invalidan al salir, cambiar salón o requerir autenticación.
- `parts/realtime_events.dart`: interpreta el envelope de operación. Aplica
  `table.updated`/`wall.updated` en memoria con la `layoutVersion` del evento;
  altas, bajas, enlaces y cambios de permisos recargan por HTTPS.
  `permissionsVersion` se evalúa aunque `layoutVersion` sea igual. No aplica
  reglas de mesero al admin: `hall.hidden`/`employee.removed` no cierran por
  sí mismos el salón. Un 403/404 de lectura limpia selección y refresca lista.
- `parts/realtime_banner.dart`: aviso discreto (sin toast) con reintento manual.

Los salones ocultos se marcan con el indicador «Oculto»; los errores de lista,
layout, creación, visibilidad y asignaciones son reintentables. Tras crear u
ocultar/mostrar se recargan los salones y el layout seleccionado; tras asignar
o quitar se recarga la lista de asignaciones. `HALL_FORBIDDEN`,
`ADMIN_REQUIRED`, `HALL_NOT_FOUND`, `HALL_EXISTS`, `TABLE_NOT_FOUND`,
`WALL_NOT_FOUND`, validación, conflictos y 503 tienen mensajes propios. Si el
WSS falla, la vista sigue operando por HTTPS y ofrece reintentar; la
recuperación de eventos perdidos es una recarga HTTPS, sin replay ni outbox.
`PERMISSIONS_UNAVAILABLE` oculta los datos protegidos hasta validar snapshot y
resuscripción; la UI distingue sincronización, estado no vivo, error y reintento.
Los controladores admiten scheduler/reloj y el transporte un conector para
pruebas deterministas sin red ni paquetes adicionales. El E2E real es opt-in y
no forma parte de estas pruebas locales.
Pendiente: historial.
