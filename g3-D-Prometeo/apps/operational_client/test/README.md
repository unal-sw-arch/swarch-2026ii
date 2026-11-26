# Pruebas

Pruebas unitarias y de widgets de los flujos operativos. Los nombres deben indicar el comportamiento, no el archivo interno que lo implementa.

`operation_api_test.dart` cubre las lecturas de salones/layout, los PATCH
parciales de geometría y el contrato de pedidos/productos: snapshot y
`ordersVersion`, total coherente, parseo estricto, rutas y cuerpos de cada
comando, `201` al crear, cantidades 1..99 y errores HTTP conservados.
`operation_halls_view_test.dart` cubre la lista y el layout, el diálogo de
geometría y el panel de pedidos: crear mesa/externo, añadir producto, cambiar
cantidad con validación y error del backend, quitar línea, entregar unidad o
todo, trasladar, cobrar/cerrar y limpieza de selección por 403. Incluye el
canvas visual integrado: colores por pedido, toque para abrir pedido, modo
edición con arrastre/resize y persistencia, ausencia de estructura y reversión
con mensaje ante error. También cubre la barra Pedido/Mover/Cobrar, el cobro y
las acciones flotantes de Historial, Filtrar y Pedido sin mesa.
`layout_canvas_mapping_test.dart` aísla la conversión de geometría y el mapa de
estados.
`orders_controller_test.dart` usa completers y `support/manual_scheduler.dart`
para snapshot, evento consecutivo, duplicado, hueco, cierre, polling 30 s,
403/404, 401, permisos y descarte tras `dispose`.

`client_identity_test.dart` prueba el adaptador real y política waiter con HTTP
inyectable, pruebas DPoP, rechazo Bearer/rol admin y logout sin red.
`client_session_restore_test.dart` conserva las tres expectativas originales
(restaurar/rechazar/preservar ante red), pero sustituye callbacks que omitían
la clave por `IdentityClient` con `MockClient` y almacenamiento seguro simulado.
Ahora la indisponibilidad se propaga al splash para reintentar en lugar de
confundirse con sesión inexistente; conserva el registro seguro.
Se añade rechazo explícito del token anterior sin clave.
La suite legacy de `features/rooms` se retiró con esa UI; la operación vigente
se cubre en `operation_api_test`, `operation_halls_view_test`,
`orders_controller_test` y las pruebas de recuperación y tiempo real.

`operation_recovery_test.dart` verifica snapshots y versiones HTTPS con
completers y `support/manual_scheduler.dart`: carreras, duplicados, huecos,
cambio de salón, 30 s sin acumular peticiones, permisos y cancelación.
`operation_halls_realtime_test.dart` añade conector y reloj inyectados para
backoff 1/2/4/8/16/30 s, proof nuevo, resuscripción, expiración y 4401; sus widgets
comprueban la barrera de permisos y la retirada visible por 403/404.
Las pruebas de recuperación no abren red ni acreditan E2E real.
