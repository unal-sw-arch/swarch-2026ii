# operation_api

Transporte de las lecturas de operación del cliente operativo
(GET `/api/v1/operation/halls` y `/api/v1/operation/halls/{id}/layout`).
No contiene UI, navegación, estado de aplicación ni escrituras.

## Puntos de entrada

- `OperationApi(token: ..., identity: ...).halls()`: lista de `HallSummary`
  (`id`, `name`, `hidden`).
- `OperationApi(token: ..., identity: ...).layout(hallId)`: `HallLayout` con
  `hall`, `tables`, `walls` y `groups` inmutables.
- `OperationApiException(code, statusCode)`: código del servidor
  (`HALL_FORBIDDEN` frente a `HALL_NOT_FOUND`, `INVALID_SESSION`, ...) o local
  (`INVALID_RESPONSE`, `HTTP_<estado>`).

Reutiliza la instancia única `clientIdentity` (`client_auth_api.dart`) para la
cabecera `Authorization: DPoP <jwt>` y la prueba DPoP con `htm`/`htu` de la
ruta; no crea sesión ni clave propias. `identity` solo se inyecta en pruebas. El
parseo es estricto: campos ausentes o con otro tipo producen `INVALID_RESPONSE`.

Pendiente: UI, escrituras de salón, WSS y cualquier otro endpoint.
