# Pruebas

Pruebas unitarias y de widgets de los flujos operativos. Los nombres deben indicar el comportamiento, no el archivo interno que lo implementa.

`operation_api_test.dart` cubre las lecturas de salones/layout y los PATCH
parciales de geometría (ruta, cuerpo solo con campos enviados, DPoP/`htm`,
parseo estricto de `layoutVersion` y errores 400/401/403/404).
`operation_halls_view_test.dart` cubre la lista y el layout, más el diálogo de
geometría: validación local, envío de diferencias, actualización en sitio,
403/404/401 diferenciados y reintento.

`client_identity_test.dart` prueba el adaptador real y política waiter con HTTP
inyectable, pruebas DPoP, rechazo Bearer/rol admin y logout sin red.
`client_session_restore_test.dart` conserva las tres expectativas originales
(restaurar/rechazar/preservar ante red), pero sustituye callbacks que omitían
la clave por `IdentityClient` con `MockClient` y almacenamiento seguro simulado.
Ahora la indisponibilidad se propaga al splash para reintentar en lugar de
confundirse con sesión inexistente; conserva el registro seguro.
Se añade rechazo explícito del token anterior sin clave.
No se alteran las pruebas operativas de dominios aún pendientes del backend nuevo.
