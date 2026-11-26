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
  consume dashboard, incluidos `salesToday`, `tipToday` (separado de ventas),
  `points`, `topProduct` y `categories`.
- `getAdminActivities(token)` delega en `OperationApi.activities` y adapta cada
  `ActivityEntry` a `AdminActivity` (`roomId` es el `hallId`, fecha en UTC).
- `getOrderHistorySummary({token, roomId})` usa
  `OperationApi.historySummary` y mantiene `AdminOrderHistorySummary`.
- `getOrderHistoryEntries({token, roomId, limit = 50})` usa
  `OperationApi.history(roomId, status: 'all')` y adapta los snapshots a
  `AdminOrderHistoryEntry`: etiqueta de mesa externa o `Mesa <tableId>`, estado,
  total, último medio de pago y `closedAt` (u `openedAt` si sigue abierto).
- `getOperationRooms(token)` usa `OperationApi.halls()` y adapta los salones a
  `RoomSummary` con estadísticas en cero; lo comparten menús e historial, que
  solo usan id y nombre. Empleados usa el mismo adaptador mediante
  `getEmployeeRooms`. Las funciones heredadas `getRooms`, `getRoomLayout`,
  `createRoom` y `saveRoomLayout` se eliminaron: llamaban a rutas
  `/api/v1/halls`, `/api/v1/admin/halls` y `/api/v1/admin/halls/{id}/layout`
  que no existen en el gateway nuevo.
- Las funciones aceptan un `IdentityClient` opcional solo para pruebas; por
  defecto usan `adminIdentity` (DPoP). Los errores tipados de reportes y
  operación se convierten en `AdminRegistrationException` conservando código y
  estado HTTP.

## Empleados

- `getEmployees(token)` lanza en paralelo `GET /api/v1/identity/admin/employees`
  y `OperationApi.employeeAssignments()` (`GET /api/v1/operation/employees`) y
  combina `roomIds` por `userId`. `EmployeeAccount` conserva `active` (por
  defecto `true`) y `roomIds`.
- `getEmployeeRooms(token)` usa `OperationApi.halls()` y adapta cada salón a
  `RoomSummary` con estadísticas en cero; el diálogo de empleado ya no usa
  `/api/v1/halls`.
- `createEmployee` crea la cuenta en identidad y después asigna cada salón con
  `OperationApi.assignEmployee`. Si una asignación falla lanza
  `EMPLOYEE_ASSIGNMENT_FAILED` con código HTTP y detalle; la cuenta creada no se
  borra ni se desactiva (estado parcial documentado).
- `updateEmployee` hace PATCH de `role` y, si llega contenido, `password`; nunca
  envía `username`. Después lee las asignaciones actuales y aplica solo la
  diferencia con `assignEmployee`/`removeEmployee`.
- `deleteEmployee` ejecuta el DELETE de identidad (baja lógica) y luego quita
  las asignaciones actuales del empleado. Si la limpieza falla informa
  `EMPLOYEE_ASSIGNMENT_FAILED`; la cuenta ya no puede iniciar sesión.
- Todo el transporte usa `adminIdentity.authenticatedRequest` con DPoP (nunca
  Bearer); `identity` solo se inyecta en pruebas. Los códigos de identidad
  (`USERNAME_EXISTS`, `SELF_DEACTIVATION`, `LAST_ADMIN`, `EMPLOYEE_NOT_FOUND`)
  se conservan en `AdminRegistrationException`.

## Solo consulta

El historial es de solo lectura: se eliminaron `deleteRoomOrder` y
`deleteRoomOrders`, y ninguna pantalla ni función del cliente llama a los
endpoints de borrado de pedidos. La consulta usa únicamente GET.

## Límites de la pantalla actual (sin rediseño)

- Las pantallas de menús, historial y empleados cargan salones con
  `OperationApi.halls()`; el error de esa lectura deshabilita solo las
  asignaciones, sin borrar las existentes ni inventar una lista vacía. Ver
  README de menús.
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
