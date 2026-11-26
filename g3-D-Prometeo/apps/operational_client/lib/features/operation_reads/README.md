# Lecturas de operación y edición de geometría

Vista de los salones y su layout según el servicio de operación. Lista
`halls()` y muestra metadatos, mesas, paredes y grupos de `layout(id)`; añade la
edición de geometría de una mesa o pared seleccionada mediante un diálogo. No
filtra salones por asignación ni ocultación en la UI, y tampoco habilita o
deshabilita la edición con reglas locales: el backend decide si el mesero puede
escribir y la vista solo traduce su error.

## Puntos de entrada

- `OperationHallsView`: cuerpo de la vista. Recibe el token de la sesión del
  mesero y usa `OperationApi`, que reutiliza la identidad única del cliente
  operativo. `api` solo se inyecta en pruebas.
- `parts/geometry_edit_dialog.dart`: `GeometryEditDialog` valida localmente
  (números finitos, `width`/`height` > 0, rotación en `[0,360)`) y envía solo
  los campos modificados. Un error mantiene el diálogo abierto para reintentar.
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
`operation_halls_realtime_test.dart` (conector/reloj/scheduler inyectados) y
`operation_halls_view_test.dart` (transportes falsos). No equivalen a E2E real.
Pendiente: otras escrituras de salón e historial.
