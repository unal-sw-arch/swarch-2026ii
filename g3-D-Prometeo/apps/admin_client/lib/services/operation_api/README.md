# operation_api

Transporte del dominio operación del cliente administrativo:
GET `/api/v1/operation/halls`, GET `/api/v1/operation/halls/{id}/layout`,
GET/POST/DELETE de asignaciones (`/halls/{id}/employees` y
`/halls/{id}/employees/{userId}`), alta y ocultación de salón y PATCH parciales
de geometría (`/halls/{id}/tables/{tableId}`, `/halls/{id}/walls/{wallId}`).
No contiene UI ni estado de aplicación.

## Puntos de entrada

- `OperationApi(token: ..., identity: ...).halls()`: lista de `HallSummary`
  (`id`, `name`, `hidden`).
- `OperationApi(token: ..., identity: ...).layout(hallId)`: `HallLayout` con
  `hall`, `tables`, `walls`, `groups` y versiones de layout/permisos inmutables.
- `updateTableGeometry(hallId, tableId, {x, y, width, height, rotation, version})`
  y `updateWallGeometry(...)`: PATCH con **solo** los campos no nulos.
  Devuelven `TableGeometryUpdate`/`WallGeometryUpdate` (entidad completa y
  `layoutVersion`). `version` es informativa y opcional; el cliente la envía
  únicamente si ya conoce la versión del salón.
- `createHall(name)` (201) y `setHallHidden(hallId, hidden)` (200): devuelven el
  `HallSummary` resultante.
- `employees(hallId)`: lista de ids ordenada, sin identidad; `assignEmployee` y
  `removeEmployee` aceptan 204 y no devuelven cuerpo.
- `OperationApiException(code, statusCode)`: código del servidor
  (`HALL_FORBIDDEN` frente a `HALL_NOT_FOUND`/`TABLE_NOT_FOUND`/`WALL_NOT_FOUND`,
  `VALIDATION_ERROR`, `INVALID_SESSION`, ...) o local (`INVALID_RESPONSE`,
  `HTTP_<estado>`).

Reutiliza la instancia única `adminIdentity` (`device_auth`) para la cabecera
`Authorization: DPoP <jwt>` y la prueba DPoP con `htm`/`htu` de la ruta; no crea
sesión ni clave propias. `identity` solo se inyecta en pruebas. El parseo es
estricto: campos ausentes o con otro tipo producen `INVALID_RESPONSE`.

Pendiente: historial y cualquier otro endpoint no documentado.

## Snapshot versionado y reparación

`layout(id)` exige `layoutVersion` y `permissionsVersion` enteros positivos;
no hay valores por defecto para versiones ausentes. El backend devuelve
datos y versiones consistentes en una transacción. `versions(id)` consulta
`GET /api/v1/operation/halls/{id}/versions` y devuelve `HallVersions`
(`hallId`, `layoutVersion`, `permissionsVersion`); rechaza versiones inválidas
o un identificador de otro salón y conserva los errores 403/404 del servidor.
La feature `operation_reads` coordina la reparación por HTTPS, no el transporte.
