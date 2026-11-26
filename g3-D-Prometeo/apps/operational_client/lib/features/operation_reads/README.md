# Lecturas de operación y edición de geometría

Vista de los salones, su layout y sus pedidos abiertos según el servicio de
operación. Lista `halls()` y muestra metadatos, mesas, paredes y grupos de
`layout(id)`; añade la edición de geometría de una mesa o pared y el recorrido
v1 de pedidos (mesa/externo, líneas, entrega, traslado y cierre). No filtra
salones por asignación ni ocultación en la UI, y tampoco habilita o deshabilita
la edición con reglas locales: el backend decide si el mesero puede escribir y
la vista solo traduce su error.

## Puntos de entrada

- `OperationHallsView`: cuerpo de la vista. Recibe el token de la sesión del
  mesero y usa `OperationApi`, que reutiliza la identidad única del cliente
  operativo. `api` solo se inyecta en pruebas.
- `parts/geometry_edit_dialog.dart`: `GeometryEditDialog` valida localmente
  (números finitos, `width`/`height` > 0, rotación en `[0,360)`) y envía solo
  los campos modificados. Un error mantiene el diálogo abierto para reintentar.
- `parts/orders_controller.dart`: snapshot propio de `/orders` y `/products` con
  `ordersVersion`, pedidos abiertos, productos, error, `syncing` y `live`.
  Carga al abrir y tras `subscribed`, hace polling cada 30 s con single-flight
  y generaciones para descartar respuestas viejas. Un `order.*` se aplica solo
  si es consecutivo y el pedido está completo; un duplicado se ignora, un hueco
  recarga el snapshot y `order.closed` elimina el pedido. `order.payment_added`
  aplica el pedido con sus pagos parciales; si un pago cubre el total, el
  `order.closed` consecutivo lo retira. Un 403/404 limpia selección/estado y
  notifica; `PERMISSIONS_UNAVAILABLE` oculta pedidos, productos e historial
  hasta una suscripción nueva confirmada; `4401`/401 detienen el polling.
  `history()` carga bajo demanda los pedidos cerrados con contador de petición,
  orden por `closedAt`/`id` descendente y descarte de respuestas de selecciones
  anteriores; `clearHistory` la descarta. `dispose` cancela timers y descarta
  resultados pendientes.
- `parts/orders_panel.dart`: panel «Pedidos», pedido externo con nombre
  opcional, historial bajo demanda, alta de producto con cantidad 1..99, cambio
  de cantidad de una línea (1..99 y nunca menor que lo entregado), borrado de
  línea, entrega de una unidad o de todas, traslado a mesa libre y cobro con
  importe libre hasta el restante. Cada pedido muestra pagado, restante y la
  lista de pagos. Los diálogos validan localmente y muestran el error del backend
  (`ITEM_ALREADY_DELIVERED`, `INVALID_DELIVERY`, `PAYMENT_EXCEEDS_TOTAL`,
  `PAYMENT_METHOD_REQUIRED`, `ORDER_CLOSED`, ...). Cada mesa del layout tiene un
  botón para crear o abrir su pedido.
- `parts/orders_dialogs.dart`: diálogos de pedido externo, producto, cambio de
  cantidad, borrado de línea y traslado. El borrado confirma la acción y deja que
  el backend rechace una línea ya entregada para mostrar su error.
- `parts/payment_dialog.dart`: cobro con total, pagado y restante visibles;
  método obligatorio de 1..40 caracteres e importe entero positivo que no supere
  el restante. Cada envío registra un pago y el pedido se cierra al cubrirlo.
- `parts/order_history_dialog.dart`: lista los pedidos cerrados recientes con su
  total, pagado y pagos; muestra el error del backend y permite reintentar.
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
  altas, bajas y enlaces de grupos recargan el layout por HTTPS. `hall.hidden` y
  la desasignación del propio usuario limpian la selección. Las versiones de
  permisos se procesan aparte: pueden cambiar sin cambiar `layoutVersion`.
- `parts/realtime_banner.dart`: aviso discreto (sin toast) con reintento manual.

Los salones ocultos se marcan con el indicador «Oculto»; los errores de lista y
de layout son reintentables. Tras un 200, la mesa o pared y la `layoutVersion`
mostrada se actualizan sin recargar el layout completo. `403 HALL_FORBIDDEN`,
`404` de salón/mesa/pared y `401 INVALID_SESSION` tienen mensajes distintos. Si
el WSS falla, la vista sigue operando por HTTPS y ofrece reintentar; la
recuperación de eventos perdidos es una recarga HTTPS.
`PERMISSIONS_UNAVAILABLE` oculta datos protegidos, también el editor abierto,
hasta validar `/versions`, snapshot y resuscripción. Un 403/404 de lectura de
salón limpia selección/datos y refresca la lista; no se conservan layouts tras
revocación. No hay OUTBOX ni replay de eventos.

Pruebas sin red: `operation_recovery_test.dart` (scheduler manual),
`orders_controller_test.dart` (scheduler manual y respuestas diferidas),
`operation_halls_realtime_test.dart` (conector/reloj/scheduler inyectados) y
`operation_halls_view_test.dart` (transportes falsos). No equivalen a E2E real.
Pendiente: otras escrituras de salón; el contrato no fija el JSON de
`/products`, así que se acepta `{"hallId","products"}` o solo `{"products"}`.
