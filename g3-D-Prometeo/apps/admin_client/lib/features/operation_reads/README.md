# Lecturas y gestión de operación

Dos vistas internas: la lista de salones `halls()` y el editor de un salón a
pantalla completa. El editor muestra solo la cabecera del salón y el lienzo
visual editable: no hay listas de mesas, paredes o grupos ni paneles debajo.
La gestión estructural se hace sobre el lienzo y desde su barra flotante (alta
de mesa y pared); la baja, agrupación, copia y pegado viven en el menú
contextual y el toolbar del paquete. La cabecera permite volver a la lista,
ocultar/mostrar el salón y abrir las asignaciones de meseros por nombre de
usuario.

## Puntos de entrada

- `OperationHallsView`: cuerpo de la vista. Recibe el token vigente y usa
  `OperationApi`, que reutiliza la identidad única del cliente administrativo.
  `api`, `realtime` y `loadEmployees` solo se inyectan en pruebas.
  `onFullscreenChanged` avisa al dashboard para colapsar la barra lateral
  mientras el editor está abierto, sin desmontar la vista (el estado del salón
  y del lienzo se conserva). Claves: `operation-hall-<id>`,
  `operation-hall-back`, `operation-hall-visibility-toggle`,
  `operation-assignments-open`, `operation-halls-grid`.
- `parts/hall_canvas_panel.dart`: `HallCanvasPanel` integra el paquete
  `hall_layout_editor` sobre `HallLayout`. Traduce grados del backend a radianes
  del paquete y viceversa, memoiza el `LayoutDocument` para no pisar gestos y
  delega los callbacks. El lienzo va encima de las listas actuales, conserva el
  toolbar del paquete para agrupar, desagrupar, copiar, pegar, borrar, zoom,
  centrar y rotar lienzo, y usa las capabilities de admin (`canEditGeometry` y
  `canManageStructure` completas). En el editor ocupa todo el alto disponible
  (`fullScreen`) y crea mesas y paredes desde su barra inferior
  (`cameraLeading`, iconos con tooltip si el lienzo se estrecha), no desde una
  sidebar. Claves:
  `hall-layout-canvas`, `operation-hall-canvas`, `operation-canvas-error`,
  `layout-table-<id>`, `layout-wall-<id>`, `layout-group`, `layout-ungroup`,
  `layout-copy`, `layout-paste`, `layout-delete`, `layout-resize-<id>`,
  `layout-rotate-<id>` y `operation-canvas-delete-confirm`.
- `parts/geometry_edit_dialog.dart`: `GeometryEditDialog` valida localmente
  (`width`/`height` > 0, rotación en `[0,360)`, números finitos) y envía solo
  los campos modificados. Un error mantiene el diálogo abierto para reintentar.
- `parts/hall_management.dart`: `HallCreatePanel` (nombre no vacío) y
  `AssignmentsPanel` (lista y alta por nombre de usuario mediante un desplegable
  del directorio de identidad, baja y reintento). El id solo viaja en la
  petición. Un 403/404/409/400 del servidor se muestra sin replicar reglas de
  permisos en el cliente.
- `parts/structure_dialogs.dart`: `StructureEntityDialog` da de alta mesas y
  paredes con validación local (identificador de mesa no vacío, números finitos,
  dimensiones > 0 y rotación `[0,360)`); `GroupCreateDialog` valida el
  identificador visible. Un error del servidor mantiene el diálogo abierto.
- `parts/structure_dialogs.dart` cubre además las bajas y agrupaciones que
  abre el lienzo; las bajas piden confirmación
  (`operation-canvas-delete-confirm`). Claves estables:
  `operation-create-table`, `operation-create-wall`, `structure-<entidad>-*`.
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
  altas, bajas, enlaces, `employee.assigned`/`employee.removed` y cambios de
  permisos recargan por HTTPS.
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
  respuesta de la mutación al instante. `parts/order_item_dialogs.dart` contiene
  el alta y la edición de línea; `parts/orders_dialogs.dart`, el pedido externo
  (nombre opcional 1..80), el traslado, el pago (restante, método obligatorio e
  importe; el backend decide sobrepago y cierre) y el cierre con atajo de
  restante (medio obligatorio si queda pendiente). La acción «Historial» abre los pedidos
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

## Lienzo y persistencia

El canvas es la única incorporación de escritura nueva en esta vista y usa
exclusivamente `OperationApi`:

- Geometría: al soltar arrastre, resize o rotación se envía un `PATCH` parcial
  (`x`, `y`, `width`, `height`, `rotation`) con `version` informativa. El
  paquete ya aplicó el cambio de forma optimista; si la llamada falla se revierte
  al documento base del padre y `onError` muestra el mensaje. Tras el éxito y
  tras el fallo se recargan layout y versiones por HTTPS para reconciliar.
- Sin colisiones: mesas y paredes no pueden solaparse. `parts/placement.dart`
  calcula los rectángulos ocupados (con rotación) y el hueco libre más cercano
  sobre la rejilla; el alta usa el centro del contenido o el hueco más próximo.
  Al soltar arrastre, redimensionado o rotación se valida la geometría antes de
  persistir: si solapa, el paquete revierte y el error se muestra.
- Altas: la barra inferior del lienzo no pide coordenadas.
  `operation-create-table` abre `StructureEntityDialog` solo con el
  identificador (80×80 centrada en el contenido actual); `operation-create-wall`
  crea directamente una pared 200×10 centrada. Ambas se recolocan después con
  arrastre.
  Pegar una mesa reutiliza el diálogo de alta con un identificador vacío,
  geometría copiada y posición nueva; el backend exige un identificador único y
  no existe clonado.
- Agrupar pide el identificador visible en `GroupCreateDialog`, crea el grupo y
  enlaza las mesas seleccionadas (las desenlaza antes de su grupo anterior).
  Desagrupar desenlaza sin borrar el grupo. Borrar pide confirmación y puede
  fallar con 409 `RESOURCE_IN_USE` si la mesa tiene pedidos o grupo. No hay
  listas de mesas, paredes ni grupos: estas acciones viven en el menú
  contextual del lienzo y en su toolbar.
- El contexto de mesa/pared conserva la edición precisa con el
  `GeometryEditDialog` existente (grados). La lista inferior sigue siendo la
  fuente para detalle, accesibilidad y pruebas.
- Colores: `waiting`/`eating` se derivan de `_orders` (pedidos abiertos) y una
  mesa sin pedido abierto es libre. Si coinciden varios pedidos, `waiting` tiene
  prioridad. El layout no transporta ocupación: el color se refresca con el
  snapshot de pedidos y su `ordersVersion`.
- Permisos: el cliente administrativo concede geometría y estructura completas;
  el backend sigue siendo la autoridad (`ADMIN_REQUIRED`, `HALL_FORBIDDEN`,
  `*_NOT_FOUND`, 409). No hay reglas de mesero replicadas.
- Límites del backend asumidos: no hay lote ni guardado global, no hay undo
  transaccional, `version` no rechaza escrituras concurrentes, el servidor no
  valida colisiones (lo hace el lienzo) y cada operación compuesta deja N
  peticiones que pueden quedar parcialmente aplicadas y se reparan recargando.

## Personalización de pedidos (P14)

`services/operation_api` amplía el snapshot de productos con `description`,
`categoryName`, `categorySpecial` e `ingredients`, y el de pedidos con
`description` general y, por línea, `specifications`, `parentOrderItemId`,
`removedIngredientIds`, `categoryName` y `categorySpecial`. Los snapshots
antiguos se aceptan con valores por defecto; la jerarquía padre/hijo se valida
sin ciclos y una línea especial exige un padre no especial del mismo pedido.

- `parts/order_card.dart`: tarjeta de pedido con nota general inline
  (`order-note`/`order-note-save`), líneas indentadas, factura agrupada y
  acciones de entrega, deshacer, edición, traslado y cobro.
- `parts/orders_panel.dart`: la nota general se edita en el propio panel
  (`order-note`, guardado con `order-note-save`). Muestra la factura agrupada
  por líneas idénticas (`invoice-group-*`, total en `invoice-total-<orderId>`)
  y las líneas hijas indentadas bajo su padre (`order-parent-<id>`). Añade
  entrega unitaria, deshacer entrega (`order-item-undo-delivery-<id>`) y el
  acceso al editor por lote (`order-add-batch`). El detalle de cada línea
  muestra categoría, nota y ingredientes retirados. Quitar un padre con hijos
  se bloquea localmente y el backend conserva la decisión final
  (`ITEM_HAS_CHILDREN`).
- `parts/order_item_dialogs.dart`: el alta y la edición de línea aceptan nota de hasta 1000
  caracteres (`order-item-note-new`), ingredientes retirables del producto
  (`order-ingredient-<productId>-<ingredientId>`) y padre para productos
  especiales (`order-parent-new`). La edición de línea usa
  `order-item-note-<id>` y `order-parent-<id>`, valida cantidad 1..99 y nunca
  por debajo de lo entregado.
- `parts/order_composer_dialog.dart`: `OrderComposerDialog` mantiene un
  borrador local de varias líneas, permite quitar o **Deshacer**
  (`order-composer-undo`) antes de enviar y usa `addOrderItemsBatch`
  (`items/batch`); `parentIndex` apunta a una línea anterior del mismo lote.
  Claves: `order-composer`, `order-composer-note`,
  `order-composer-add-line`, `order-composer-submit`.
- `parts/order_history_dialog.dart`: historial diario con rango horario
  (`history-from`, `history-to`) y método de pago (`history-method`), límites
  interpretados en hora local y enviados como UTC `[from, to)`; cada pedido
  muestra su factura agrupada (`invoice-group-history-*`). `history-apply`
  recarga y `history-clear` limpia los filtros.
- `parts/invoice_grouping.dart`: `orderedOrderItems` coloca cada padre antes
  de sus hijos e `invoiceGroups` agrupa por producto, especificaciones,
  ingredientes retirados y padre, con cantidad y total agregados.
- `order-add-batch`, `order-composer*`, `order-item-note-<id>`,
  `order-item-undo-delivery-<id>`, `order-parent-<id>`, `order-note`,
  `history-*` e `invoice-group-*` son las claves estables compartidas con el
  cliente operativo.

**Límite:** la edición de la nota general usa `PATCH /orders/{orderId}` con el
campo `description`; el contrato P13 no detalla esa ruta y el backend actual
solo expone `GET` sobre el pedido, por lo que la vista muestra el error del
servidor si la ruta no está disponible. El alta de líneas sí usa las rutas
P13 (`items`, `items/batch`, PATCH de línea y `undo-delivery`).
