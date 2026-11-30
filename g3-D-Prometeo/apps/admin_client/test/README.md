# Pruebas

Pruebas unitarias y de widgets del dashboard, catálogo, salones, historial y autenticación administrativa.

`admin_identity_test.dart` verifica el cliente real con `MockClient` y almacén
seguro simulado: cabeceras DPoP, política de rol admin, restauración, fallo de red
sin pérdida de credenciales y logout offline. `cloud_api_test.dart` comprueba el
origen HTTPS local por defecto.
La migración sustituye las dos pruebas de registro inicial por ausencia del
enlace/pantalla: el contrato aprobado elimina ese comportamiento.
Las pruebas restantes del dashboard se conservan; no acreditan integración de
sus dominios con el backend nuevo.
`operation_api_test.dart` cubre además los PATCH parciales de geometría (cuerpo
exacto, ruta, DPoP, `layoutVersion` y errores 400/401/403/404/409/503) sin red
real, y las rutas estructurales: alta de mesa/pared/grupo (201 y modelo
estricto), bajas y enlaces de grupo (204), validación local de identificadores,
geometría e ids, y conservación de códigos `TABLE_EXISTS`, `GROUP_EXISTS`,
`RESOURCE_IN_USE` y `*_NOT_FOUND`. `operation_halls_view_test.dart` cubre el
diálogo de geometría y la gestión estructural: alta de mesa, pared y grupo,
validación local, borrado con confirmación, enlace/desenlace de mesas, recarga
HTTPS del layout tras cada mutación y error de conflicto sin perder la vista.

`operation_recovery_test.dart` usa snapshots/versions falsos y reloj controlado
(`support/recovery_clock.dart`) para carreras, generaciones, huecos,
duplicados, respuestas antiguas, permisos independientes, recuperación acotada,
polling a 30 s, reconexión y cancelación. `operation_halls_realtime_test.dart`
verifica su integración visual, 403/404, suspensión de permisos, reparación tras
reconexión, backoff exacto y DPoP nuevo por handshake. `realtime_api_test.dart`
también descarta sockets que llegan después de `dispose`. `admin_realtime_test.dart`
prueba con socket, reloj y `OperationApi` falsos el arranque del dashboard
realtime: salones visibles, conexión DPoP, una suscripción por salón, mapeo de
eventos y `changes*`, `refreshHalls()` con altas y ocultos, reconexión
1/2/4/8/16/30 s con prueba DPoP nueva, `4401`, fallo de autenticación y
`dispose`. `admin_dashboard_realtime_test.dart` comprueba que el dashboard
recarga actividades con pedidos y no con eventos estructurales, y que libera el
servicio al desmontarse.
`orders_api_test.dart` cubre además pagos (`payments`, `totalPaid`, `remaining`),
`payOrder`, `orderHistory` con `limit` y los errores `PAYMENT_EXCEEDS_TOTAL`;
`orders_controller_test.dart` cubre pagos parciales, cierre al cubrir,
`order.payment_added` e historial bajo demanda con generación; `orders_view_test`
cubre el diálogo de pago, la lista de pagos/restante y la acción «Historial».
Los fixtures `orderJson` incluyen los campos nuevos para no aceptar pedidos sin
`payments`/`totalPaid`/`remaining`.
`reports_api_test.dart` cubre el transporte `/api/v1/reports/summary`,
`/sales` y `/overview` con DPoP, validación local de `period`/`range`, errores
y respuestas 200 mal formadas (incluido `topProduct` nulo). También verifica
`tip`/`tipToday` y que los snapshots antiguos sin esos campos se lean como 0.
`reports_page_test.dart` cubre la pantalla de reportes: salón y día UTC,
resumen, propina del día y por venta separadas del total, ventas, estados
vacío/error, descarte de respuestas antiguas, la tarjeta de propina del
dashboard, navegación del dashboard y renderizado sin overflow en viewports
estrechos.
`operation_api_test.dart` cubre además `activities`, `historySummary` y
`history(status)` (ruta, query exacta, parseo estricto y validación local).
`admin_api_transport_test.dart` comprueba que `getAdminOverview`,
`getAdminActivities`, `getOrderHistorySummary`, `getOrderHistoryEntries` y
`getOperationRooms` usan los transportes nuevos y adaptan los modelos de la UI,
incluido `tipToday` (con valor 0 si el snapshot antiguo lo omite).
También cubre empleados: `getEmployees` combina identidad y asignaciones,
`createEmployee` crea y asigna, `updateEmployee` aplica solo la diferencia,
`deleteEmployee` desactiva y limpia, y los errores `USERNAME_EXISTS`,
`SELF_DEACTIVATION`, `LAST_ADMIN` y `EMPLOYEE_ASSIGNMENT_FAILED`.
`operation_api_test.dart` cubre `employeeAssignments` (ruta, parseo estricto y
errores) además de `employees`, `assignEmployee` y `removeEmployee`.
`employees_page_test.dart` verifica la pantalla de empleados: chips
Activo/Inactivo, bloqueo de edición de inactivos, roles solo `waiter`/`admin`,
textos de baja lógica y ausencia de borrado físico.
`widget_test.dart` incluye el historial de solo lectura: carga, filtros por
estado y ausencia de botones o diálogos de borrado, y comprueba que «Operación»
es la única entrada de salones/layout en la navegación.

Se eliminó `room_layout_controller_test.dart` junto con el editor legacy: cubría
un controlador de lienzo con estado propio, portapapeles, grupos y guardado
completo del layout. Su comportamiento ya no existe; la gestión estructural
equivalente queda cubierta por `operation_halls_view_test.dart` (alta, baja,
enlaces y recarga) y `operation_api_test.dart` (rutas y validación). También se
retiraron de `widget_test.dart` las pruebas del editor y del listado legacy de
salones; la navegación y los flujos restantes siguen cubiertos.

Ejecutar `flutter analyze --no-pub` y `flutter test --no-pub` en esta carpeta.
El E2E con servicios reales es opt-in (`REALTIME_E2E=true`); la suite normal lo
omite y no acredita integración real.

`orders_api_test.dart` cubre además la personalización P14: productos con
descripción/categoría/ingredientes y defaults retrocompatibles, pedidos con nota
general y jerarquía padre/hijo validada, alta de línea con nota/ingredientes/
padre, alta por lote con `parentIndex`, PATCH con `null` explícito, deshacer
entrega y filtros de historial `from`/`to`/`paymentMethod` enviados en UTC.
`orders_view_test.dart` cubre la nota general en el panel, la factura agrupada,
la indentación de hijos, el editor por lote con **Deshacer**, deshacer entrega
y el historial diario con filtros y factura agrupada. Las claves estables
nuevas (`order-note`, `order-add-batch`, `order-composer*`,
`order-item-note-<id>`, `order-item-undo-delivery-<id>`, `order-parent-<id>`,
`history-*`, `invoice-group-*`) coinciden con el cliente operativo.
`invoice_grouping_test.dart` fija el orden padre→hijos (conservando huérfanos)
y la agrupación de factura por producto, especificaciones, ingredientes
retirados y padre, con cantidad y total agregados.
