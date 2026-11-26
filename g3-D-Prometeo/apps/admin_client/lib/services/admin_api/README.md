# Módulos de Admin API

La fachada `admin_api.dart` comparte una biblioteca con módulos separados para
modelos, autenticación, overview, catálogo, salones y empleados.

## Transporte de catálogo

`catalog.dart` conserva funciones, modelos, JSON y errores existentes. GET usa
`/api/v1/catalog`; sus mutaciones usan `/api/v1/catalog/admin/...`, incluida la
asignación de menús de salón. Todas pasan por
`adminIdentity.authenticatedRequest`: instalación persistida, DPoP (no Bearer),
TLS verificado y sin redirecciones. Prueba: `flutter test test/catalog_transport_test.dart`.

## Lecturas migradas a los transportes nuevos

- `getAdminOverview(token, {period = 'day', range = 7})` delega en
  `ReportsApi.overview` y adapta `ReportOverview` al `AdminOverviewMetrics` que
  consume dashboard, incluidos `points`, `topProduct` y `categories`.
- `getAdminActivities(token)` delega en `OperationApi.activities` y adapta cada
  `ActivityEntry` a `AdminActivity` (`roomId` es el `hallId`, fecha en UTC).
- `getOrderHistorySummary({token, roomId})` usa
  `OperationApi.historySummary` y mantiene `AdminOrderHistorySummary`.
- `getOrderHistoryEntries({token, roomId, limit = 50})` usa
  `OperationApi.history(roomId, status: 'all')` y adapta los snapshots a
  `AdminOrderHistoryEntry`: etiqueta de mesa externa o `Mesa <tableId>`, estado,
  total, último medio de pago y `closedAt` (u `openedAt` si sigue abierto).
- `getHistoryRooms(token)` usa `OperationApi.halls()` y adapta los salones a
  `RoomSummary` con estadísticas en cero; la pantalla de historial solo usa id
  y nombre. `getRooms` sigue intacto para salones y empleados.
- Las funciones aceptan un `IdentityClient` opcional solo para pruebas; por
  defecto usan `adminIdentity` (DPoP). Los errores tipados de reportes y
  operación se convierten en `AdminRegistrationException` conservando código y
  estado HTTP.

## Solo consulta

El historial es de solo lectura: se eliminaron `deleteRoomOrder` y
`deleteRoomOrders`, y ninguna pantalla ni función del cliente llama a los
endpoints de borrado de pedidos. La consulta usa únicamente GET.

## Límites de la pantalla actual (sin rediseño)

- `getRooms` aún llama `/api/v1/halls` con transporte anterior y esa ruta no existe
  en el gateway objetivo. El incremento aprobado de carga parcial separa su
  error/reintento del catálogo: ahora solo deshabilita asignaciones a salones,
  sin borrar las existentes ni inventar una lista vacía. Ver README de menús.
- No se encontró llamada a un endpoint `/bootstrap` en los clientes actuales.
  El arranque `runInitialChecks` no hace un chequeo de salud previo: el login real
  valida el servidor y la sesión al entrar. Dashboard ya usa overview y
  actividades nuevos; el canal de tiempo real del dashboard sigue siendo el
  anterior y no se añaden eventos aquí. Una prueba de widget con respuestas 404
  de overview/actividad/salones comprueba navegación desde dashboard a catálogo.
  La sesión válida sigue siendo requisito de entrada; no se alteran otras
  features.
- Los diálogos de producto/menú necesitan salones y las asignaciones de catálogo;
  migrar solo transporte no elimina esa dependencia. Las pruebas inyectadas de
  pantalla no equivalen a un recorrido UI integrado con los servicios nuevos.
