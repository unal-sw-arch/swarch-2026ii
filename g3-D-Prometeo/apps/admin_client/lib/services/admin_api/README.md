# Módulos de Admin API

La fachada `admin_api.dart` comparte una biblioteca con módulos separados para modelos, autenticación, overview, catálogo, salones y empleados.

## Transporte de catálogo

`catalog.dart` conserva funciones, modelos, JSON y errores existentes. GET usa
`/api/v1/catalog`; sus mutaciones usan `/api/v1/catalog/admin/...`, incluida la
asignación de menús de salón. Todas pasan por
`adminIdentity.authenticatedRequest`: instalación persistida, DPoP (no Bearer),
TLS verificado y sin redirecciones. Los demás módulos no están migrados.
Prueba: `flutter test test/catalog_transport_test.dart`.

## Límites de la pantalla actual (sin rediseño)

- `getRooms` aún llama `/api/v1/halls` con transporte anterior y esa ruta no existe
  en el gateway objetivo. El incremento aprobado de carga parcial separa su
  error/reintento del catálogo: ahora solo deshabilita asignaciones a salones,
  sin borrar las existentes ni inventar una lista vacía. Ver README de menús.
- No se encontró llamada a un endpoint `/bootstrap` en los clientes actuales.
  El arranque `runInitialChecks` comprueba `/health` de **identidad**, no salud
  de catálogo; no acredita catálogo operativo. Dashboard sigue solicitando
  overview/actividad/realtime antiguos; no se añaden endpoints ni eventos aquí.
  Una prueba de widget con respuestas 404 de overview/actividad/salones comprueba
  navegación desde dashboard a catálogo. El health de identidad y sesión válida
  siguen siendo requisitos de entrada; no se alteran otras features.
- Los diálogos de producto/menú necesitan salones y las asignaciones de catálogo;
  migrar solo transporte no elimina esa dependencia. Las pruebas inyectadas de
  pantalla no equivalen a un recorrido UI integrado con los servicios nuevos.
