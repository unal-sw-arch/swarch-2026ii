# Lecturas de operación y edición de geometría

Vista de los salones, su layout y sus pedidos abiertos según el servicio de
operación. Lista `halls()` y muestra metadatos del salón seleccionado con un
lienzo visual en vivo, una barra inferior de modos y el recorrido v1 de pedidos
(mesa/externo, líneas, entrega, traslado y cierre). Las antiguas listas
textuales de mesas, paredes y grupos se retiraron: el lienzo y su barra son la
interacción principal. No filtra salones por asignación ni ocultación en la UI,
y tampoco habilita o deshabilita la edición con reglas locales: el backend
decide si el mesero puede escribir y la vista solo traduce su error.

## Puntos de entrada

- `OperationHallsView`: cuerpo de la vista. Recibe el token de la sesión del
  mesero y usa `OperationApi`, que reutiliza la identidad única del cliente
  operativo. `api` solo se inyecta en pruebas.
- `parts/layout_canvas_section.dart`: lienzo `HallLayoutCanvas` del paquete
  compartido, sin listas textuales debajo. En modo «Pedido» y «Cobrar» usa
  `LayoutEditorCapabilities.readOnlyView`: pan, zoom, centrar, rotar, colores y
  `onTableTap` para abrir o cobrar. En «Mover mesas» activa selección, handles,
  snap y colisiones con `canManageStructure = false`; crear, borrar, agrupar,
  copiar y pegar no se ofrecen al mesero. El hint indica el modo y que la
  geometría se guarda al soltar. Superpone arriba a la izquierda tres acciones
  Material (`canvas-history`, `canvas-history-filter` y `canvas-external-order`)
  para historial, historial con filtros enfocados y pedido sin mesa; la última
  muestra badge con los pedidos externos abiertos.
- `parts/operation_mode_bar.dart`: barra fija inferior con `Pedido` (por
  defecto), `Mover mesas` y `Cobrar` (`operation-bottom-order`,
  `operation-bottom-move`/`operation-layout-edit-mode` y
  `operation-bottom-bill`). Solo aparece con salón y layout cargados; cambiar de
  salón, perder selección o un 401 vuelve a `Pedido`. Cobrar busca el pedido
  abierto de la mesa y abre `PayOrderDialog`; si no existe, avisa.
- `parts/layout_canvas_mapping.dart`: traduce `HallLayout`/`HallTable`/
  `HallWall`/`HallGroup` al documento del paquete y de vuelta. El contrato usa
  `rotation` en grados `[0, 360)` y el paquete radianes; `x`, `y`, `width` y
  `height` comparten semántica. También construye el estado por mesa desde los
  pedidos abiertos (`waiting`, `eating`, libre) sin leer historial ni cerrados.
- `parts/orders_controller.dart`: snapshot propio de `/orders` y `/products` con
  `ordersVersion`, pedidos abiertos, productos, error, `syncing` y `live`.
  Carga al abrir y tras `subscribed`, hace polling cada 30 s con single-flight
  y generaciones para descartar respuestas viejas. Un `order.*` se aplica solo
  si es consecutivo y el pedido está completo; un duplicado se ignora, un hueco
  recarga el snapshot y `order.closed` elimina el pedido. `order.payment_added`,
  `order.accounts_changed` y `order.account_paid` aplican el pedido completo con
  sus cuentas, propinas y pagos parciales; si un cobro cubre el total, el
  `order.closed` consecutivo lo retira. Un 403/404 limpia selección/estado y
  notifica; `PERMISSIONS_UNAVAILABLE` oculta pedidos, productos e historial
  hasta una suscripción nueva confirmada; `4401`/401 detienen el polling.
  `history()` carga bajo demanda los pedidos cerrados con contador de petición,
  orden por `closedAt`/`id` descendente y descarte de respuestas de selecciones
  anteriores; `clearHistory` la descarta. `dispose` cancela timers y descarta
  resultados pendientes.
- `parts/orders_panel.dart`: panel «Pedidos», pedido externo con nombre
  opcional, historial bajo demanda, nota general editable (`order-note`),
  alta de producto con cantidad 1..99, nota de línea, ingredientes retirables
  del producto y padre para productos especiales, editor por lote
  (`order-add-batch`), cambio de cantidad y personalización de una línea (1..99
  y nunca menor que lo entregado), borrado de línea, entrega de una unidad o de
  todas, deshacer entrega por línea (`order-item-undo-delivery-<id>`), traslado
  a mesa libre, gestión de cuentas y cobro directo con importe libre hasta el
  restante. Las líneas hijas se muestran indentadas bajo su padre
  (`order-parent-<id>`) y la factura agrupada (`invoice-group-*`) suma líneas
  idénticas por producto, nota, ingredientes retirados y padre. Cada pedido
  muestra pagado, restante, `accountsTotal`, `unassigned`, `totalTip`, las
  cuentas con su subtotal/estado/propina y los pagos con propina y cambio. Si el
  pedido tiene cuentas, se deshabilitan el cobro directo y las mutaciones de
  líneas que el backend bloquea (`ACCOUNTS_EXIST`); la entrega y el traslado
  siguen disponibles. Los diálogos validan localmente y muestran el error del
  backend (`ITEM_ALREADY_DELIVERED`, `ITEM_NOT_DELIVERED`,
  `ITEM_HAS_CHILDREN`, `INVALID_DELIVERY`, `PAYMENT_EXCEEDS_TOTAL`,
  `PAYMENT_METHOD_REQUIRED`, `ORDER_CLOSED`, `ACCOUNT_NOT_FOUND`,
  `ACCOUNT_PAID`, `ACCOUNTS_OPEN`, `ACCOUNTS_INCOMPLETE`,
  `ORDER_HAS_PAYMENTS`, ...). Cada mesa del lienzo abre o crea su pedido con un
  toque en modo `Pedido`, o abre su cobro en modo `Cobrar`.
- `parts/order_line_draft.dart`: borrador de línea (`ProductLineDraft`) y
  `DraftProductLine` con producto, cantidad, nota, ingredientes retirados y
  padre, compartido por el alta individual y el editor por lote.
- `parts/order_composer_dialog.dart`: `OrderComposerDialog` mantiene un borrador
  local de varias líneas, permite quitar o **Deshacer** (`order-composer-undo`)
  antes de enviar y usa `addOrderItemsBatch`/`items/batch`; el índice de padre
  apunta a una línea anterior del mismo lote.
- `parts/invoice_grouping.dart`: `orderedOrderItems` coloca cada padre antes de
  sus hijos y `invoiceGroups` agrupa por producto, especificaciones,
  ingredientes retirados y padre, con cantidad y total agregados.
- `parts/orders_dialogs.dart`: diálogos de pedido externo, producto, cambio de
  cantidad, borrado de línea y traslado. El borrado confirma la acción y deja que
  el backend rechace una línea ya entregada para mostrar su error.
- `parts/payment_dialog.dart`: cobro directo con total, pagado y restante
  visibles; método obligatorio de 1..40 caracteres e importe entero positivo que
  no supere el restante. Permite propina sin propina/porcentaje libre/importe
  manual. En `cash` el efectivo entregado puede superar el importe más la
  propina y el cambio se muestra antes de enviar; `card` y `transfer` son
  exactos. Cada envío registra un pago y el pedido se cierra al cubrirlo.
- `parts/payment_tip.dart`: `TipSelection` y `TipFields` compartidos por ambos
  cobros; el porcentaje se redondea a entero sobre la base y la propina nunca
  forma parte del total de productos.
- `parts/accounts_dialog.dart`: lista las cuentas de un pedido con subtotal,
  estado y propina; crea cuentas por selección de líneas con cantidad entera
  (sin superar lo disponible) o por importe exacto dentro de `unassigned`;
  elimina cuentas abiertas con confirmación y abre el cobro de cada cuenta.
- `parts/account_create_dialogs.dart`: diálogos de alta de cuenta por líneas con
  cantidad entera y por importe exacto; validan disponibilidad y `unassigned`
  antes de enviar.
- `parts/account_payment_dialog.dart`: cobra el subtotal completo de una cuenta
  con método, propina y, en `cash`, efectivo entregado con cambio visible. La
  tarjeta y la transferencia no admiten sobrepago.
- `parts/account_mutation.dart`: resultado tipado (`order` o `error`) de las
  mutaciones de cuenta para que los diálogos conserven el pedido actualizado.
- `parts/order_history_dialog.dart`: lista los pedidos cerrados recientes con su
  total, pagado, factura agrupada y pagos; filtra por rango horario
  (`history-from`, `history-to`) y método de pago (`history-method`),
  convirtiendo los límites locales a UTC antes de enviarlos; muestra el total
  agrupado del historial, el error del backend y permite reintentar.
  `focusFilters` enfoca «Desde» y lo usa el botón `canvas-history-filter`.
- Navegación: botón «Salones (solo lectura)» en la barra de la pantalla de
  salones asignados; el texto del botón no cambia en este incremento.
- `parts/realtime_controller.dart`: conecta `RealtimeClient` al elegir salón,
  cambia la suscripción con la selección y la cierra al salir. Reconecta con
  backoff 1/2/4/8/16/30 s, proof DPoP nuevo e identidad única; espera `subscribed`
  antes de marcar la conexión en vivo. `4401` o expiración local del JWT detienen
  los reintentos y piden iniciar sesión, sin refresh.
- `parts/hall_recovery.dart`: propietario del snapshot y sus dos versiones.
  Comprueba `versions(id)` al abrir, tras `subscribed` y cada 30 s mientras la
  vista esté activa. Generaciones descartan respuestas de selecciones antiguas;
  buffer temporal de hasta 256 eventos conserva las carreras durante HTTPS.
  Versiones viejas/duplicadas se ignoran, geometría consecutiva se aplica y
  huecos/estructura requieren snapshot. Una recuperación en vuelo más dirty
  flag coalesce solicitudes, con máximo dos snapshots por ráfaga; un hueco
  persistente muestra error/reintento y espera otro poll, sin bucle ilimitado.
- `parts/recovery_scheduler.dart`: timers one-shot cancelables e inyectables.
  Salir, desmontar, pausar la aplicación o perder autenticación cancela timers
  y vuelve obsoletas las respuestas pendientes. Al volver a primer plano se
  sincroniza de nuevo el salón seleccionado.
- `parts/realtime_events.dart`: interpreta el envelope de operación. Aplica
  `table.updated`/`wall.updated` en memoria con la `layoutVersion` del evento;
  altas, bajas y enlaces de grupos recargan el layout por HTTPS. Los eventos
  `order.*` del contrato, incluidos `order.delivery_undone` y `order.updated`,
  se enrutan al controlador de pedidos, que aplica el pedido completo y
  refresca el color de mesa del lienzo. `hall.hidden` y la desasignación del
  propio usuario limpian la selección. Las versiones de permisos se procesan
  aparte: pueden cambiar sin cambiar `layoutVersion`.
- `parts/realtime_banner.dart`: aviso discreto (sin toast) con reintento manual.

Los salones ocultos se marcan con el indicador «Oculto»; los errores de lista y
de layout son reintentables. Tras un 200, la mesa o pared y la `layoutVersion`
mostrada se actualizan sin recargar el layout completo. `403 HALL_FORBIDDEN`,
`404` de salón/mesa/pared y `401 INVALID_SESSION` tienen mensajes distintos. Si
el WSS falla, la vista sigue operando por HTTPS y ofrece reintentar; la
recuperación de eventos perdidos es una recarga HTTPS.

En el lienzo, arrastrar, redimensionar o rotar aplica el cambio de forma
optimista y, al soltar, envía un único `updateTableGeometry`/
`updateWallGeometry` con la geometría completa y la `layoutVersion` conocida.
Si el `PATCH` falla, el paquete revierte al documento base, la vista muestra el
error por `SnackBar` y se relanzan `/versions` y `/layout` para reconciliar.
Cada gesto es una petición: el backend no tiene guardado atómico ni por lotes y
el operativo no habilita estructura, undo ni copia/pega. La rotación se
convierte entre grados del contrato y radianes del lienzo.

`PERMISSIONS_UNAVAILABLE` oculta datos protegidos, también el lienzo y la barra
de modos, hasta validar `/versions`, snapshot y resuscripción; al volver, el
modo es `Pedido`. Un 403/404 de lectura de salón limpia selección/datos y
refresca la lista; no se conservan layouts tras revocación. No hay OUTBOX ni
replay de eventos.

Pruebas sin red: `operation_recovery_test.dart` (scheduler manual),
`orders_controller_test.dart` (scheduler manual y respuestas diferidas),
`operation_halls_realtime_test.dart` (conector/reloj/scheduler inyectados),
`operation_halls_view_test.dart` (transportes falsos y canvas integrado) y
`layout_canvas_mapping_test.dart` (conversión y estados). No equivalen a E2E
real. Límite del paquete: un identificador dentro de una mesa agrupada de menos
de ~32 unidades de ancho puede desbordar su `Row`; el operativo no modifica el
paquete y el fixture usa mesas de tamaño realista.
Pendiente: otras escrituras de salón; el contrato no fija el JSON de
`/products`, así que se acepta `{"hallId","products"}` o solo `{"products"}`.
