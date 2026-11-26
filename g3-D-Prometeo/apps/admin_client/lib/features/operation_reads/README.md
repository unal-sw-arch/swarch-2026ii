# Lecturas y gestión de operación

Vista única de salones y layout operativos. Lista `halls()` y muestra
metadatos, mesas, paredes y grupos de `layout(id)`; añade la edición de geometría
de una mesa o pared seleccionada y la gestión estructural completa (alta y baja
de mesa, pared y grupo, y enlace/desenlace de mesas a grupos), además de la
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
- `parts/structure_dialogs.dart`: `StructureEntityDialog` da de alta mesas y
  paredes con validación local (identificador de mesa no vacío, números finitos,
  dimensiones > 0 y rotación `[0,360)`); `GroupCreateDialog` valida el
  identificador visible. Un error del servidor mantiene el diálogo abierto.
- `parts/structure_management.dart`: `StructureActions` abre las altas y
  `GroupTablesEditor` muestra las mesas enlazadas (con desenlace) y las mesas
  libres (con enlace directo). Las bajas de mesa, pared y grupo piden
  confirmación. Claves estables: `operation-create-table`,
  `operation-create-wall`, `operation-create-group`, `structure-<entidad>-*`,
  `operation-table-delete-<id>`, `operation-wall-delete-<id>`,
  `operation-group-delete-<id>`, `operation-group-<groupId>-add-<tableId>` y
  `operation-group-<groupId>-remove-<tableId>`.
- Tras cualquier alta, baja o cambio de enlace se descarta la respuesta de la
  mutación (no siempre trae versión) y se recarga `layout`/`versions` por HTTPS
  mediante el controlador de recuperación. Los errores `TABLE_EXISTS`,
  `GROUP_EXISTS`, `RESOURCE_IN_USE`, `*_NOT_FOUND`, permisos y 503 se muestran
  sin cerrar la selección.
- Navegación: sección «Operación» del panel lateral, única entrada de
  salones/layout; la vista permite editar geometría y estructura con las rutas
  aprobadas.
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
- `parts/orders_controller.dart`: estado por salón de pedidos y productos
  (`ordersVersion`, pedidos abiertos, pagos, restante, catálogo, error,
  sincronización y vivo). Lee `/orders` y `/products` al abrir, tras
  `subscribed` y cada 30 s, con una sola petición en vuelo y generaciones que
  descartan respuestas viejas. Aplica un evento `order.*` (incluido
  `order.payment_added`) solo si su `ordersVersion` es consecutivo y el pedido
  llega completo; ignora duplicados y antiguos, recarga el snapshot ante un
  hueco y elimina el pedido con `order.closed`. El historial se lee solo bajo
  demanda con `history()`; una generación y un contador de peticiones
  descartan respuestas de otra selección o de una lectura anterior, y
  `clearHistory()`/cambios de salón lo limpian. Un 403/404 limpia selección y
  estado; `PERMISSIONS_UNAVAILABLE` oculta pedidos/productos/historial hasta
  validar suscripción y snapshot; 4401 cancela el sondeo. Las mutaciones
  reflejan la respuesta de inmediato sin tocar la versión; el evento posterior
  converge. `dispose` cancela timers y descarta resultados pendientes.
- `parts/orders_panel.dart`: panel «Pedidos» con mesa/externo, estado, total,
  pagado, restante, líneas y `entregado/pedido`, más la lista de pagos. Incluye
  entrega unitaria, entrega total, traslado a mesa libre, pago parcial o total,
  cobro y cierre, edición de la cantidad de una línea y retirada de la línea.
  La edición valida entero 1..99 y cantidad ≥ unidades entregadas; la retirada
  se bloquea localmente si ya hay unidades entregadas. Ambas reflejan la
  respuesta de la mutación al instante. `parts/orders_dialogs.dart` contiene el
  alta de línea (cantidad 1..99), la edición de cantidad, el pedido externo
  (nombre opcional 1..80), el pago (restante, método obligatorio e importe; el
  backend decide sobrepago y cierre) y el cierre con atajo de restante (medio
  obligatorio si queda pendiente). La acción «Historial» abre los pedidos
  cerrados recientes con total, pagado y pagos; los errores del backend
  (`PAYMENT_EXCEEDS_TOTAL`, `PAYMENT_METHOD_REQUIRED`, `ORDER_CLOSED`, 409...)
  se muestran dentro del diálogo o del panel y no cierran la selección. Cada
  mesa del layout ofrece su botón para crear o abrir el pedido. El admin
  conserva los salones ocultos y opera en ellos; no se replican reglas de
  mesero.

Los salones ocultos se marcan con el indicador «Oculto»; los errores de lista,
layout, creación, visibilidad, estructura y asignaciones son reintentables. Tras
crear u ocultar/mostrar se recargan los salones y el layout seleccionado; tras
una mutación estructural se recargan layout y versiones; tras asignar o quitar
se recarga la lista de asignaciones. `HALL_FORBIDDEN`, `ADMIN_REQUIRED`,
`HALL_NOT_FOUND`, `HALL_EXISTS`, `TABLE_NOT_FOUND`, `WALL_NOT_FOUND`,
`GROUP_NOT_FOUND`, `TABLE_EXISTS`, `GROUP_EXISTS`, `RESOURCE_IN_USE`,
validación, conflictos y 503 tienen mensajes propios. Si el
WSS falla, la vista sigue operando por HTTPS y ofrece reintentar; la
recuperación de eventos perdidos es una recarga HTTPS, sin replay ni outbox.
`PERMISSIONS_UNAVAILABLE` oculta los datos protegidos hasta validar snapshot y
resuscripción; la UI distingue sincronización, estado no vivo, error y reintento.
Los controladores admiten scheduler/reloj y el transporte un conector para
pruebas deterministas sin red ni paquetes adicionales. El E2E real es opt-in y
no forma parte de estas pruebas locales.
