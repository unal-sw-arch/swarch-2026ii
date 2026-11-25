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
