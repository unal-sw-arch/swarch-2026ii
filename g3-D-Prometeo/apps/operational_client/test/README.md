# Pruebas

Pruebas unitarias y de widgets de los flujos operativos. Los nombres deben indicar el comportamiento, no el archivo interno que lo implementa.

`client_identity_test.dart` prueba el adaptador real y política waiter con HTTP
inyectable, pruebas DPoP, rechazo Bearer/rol admin y logout sin red.
`client_session_restore_test.dart` conserva las tres expectativas originales
(restaurar/rechazar/preservar ante red), pero sustituye callbacks que omitían
la clave por `IdentityClient` con `MockClient` y almacenamiento seguro simulado.
Ahora la indisponibilidad se propaga al splash para reintentar en lugar de
confundirse con sesión inexistente; conserva el registro seguro.
Se añade rechazo explícito del token anterior sin clave.
No se alteran las pruebas operativas de dominios aún pendientes del backend nuevo.
