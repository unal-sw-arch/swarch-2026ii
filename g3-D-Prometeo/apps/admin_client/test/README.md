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
real. `operation_halls_view_test.dart` cubre el diálogo de geometría: apertura,
validación local, envío de solo campos cambiados, actualización inmediata del
layout y reintento tras error visible.

`operation_recovery_test.dart` usa snapshots/versions falsos y reloj controlado
(`support/recovery_clock.dart`) para carreras, generaciones, huecos,
duplicados, respuestas antiguas, permisos independientes, recuperación acotada,
polling a 30 s, reconexión y cancelación. `operation_halls_realtime_test.dart`
verifica su integración visual, 403/404, suspensión de permisos, reparación tras
reconexión, backoff exacto y DPoP nuevo por handshake. `realtime_api_test.dart`
también descarta sockets que llegan después de `dispose`.
`orders_api_test.dart` cubre además pagos (`payments`, `totalPaid`, `remaining`),
`payOrder`, `orderHistory` con `limit` y los errores `PAYMENT_EXCEEDS_TOTAL`;
`orders_controller_test.dart` cubre pagos parciales, cierre al cubrir,
`order.payment_added` e historial bajo demanda con generación; `orders_view_test`
cubre el diálogo de pago, la lista de pagos/restante y la acción «Historial».
Los fixtures `orderJson` incluyen los campos nuevos para no aceptar pedidos sin
`payments`/`totalPaid`/`remaining`.
`reports_api_test.dart` cubre el transporte `/api/v1/reports/summary`,
`/sales` y `/overview` con DPoP, validación local de `period`/`range`, errores
y respuestas 200 mal formadas (incluido `topProduct` nulo).
`reports_page_test.dart` cubre la pantalla de reportes: salón y día UTC,
resumen, ventas, estados vacío/error, descarte de respuestas antiguas,
navegación del dashboard y renderizado sin overflow en viewports estrechos.
`operation_api_test.dart` cubre además `activities`, `historySummary` y
`history(status)` (ruta, query exacta, parseo estricto y validación local).
`admin_api_transport_test.dart` comprueba que `getAdminOverview`,
`getAdminActivities`, `getOrderHistorySummary`, `getOrderHistoryEntries` y
`getHistoryRooms` usan los transportes nuevos y adaptan los modelos de la UI.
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
estado y ausencia de botones o diálogos de borrado.

Ejecutar `flutter analyze --no-pub` y `flutter test --no-pub` en esta carpeta.
El E2E con servicios reales es opt-in (`REALTIME_E2E=true`); la suite normal lo
omite y no acredita integración real.
