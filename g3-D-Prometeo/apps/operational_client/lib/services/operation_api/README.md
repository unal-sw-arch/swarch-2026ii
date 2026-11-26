# operation_api

Transporte del dominio operación del cliente operativo:
GET `/api/v1/operation/halls`, GET `/api/v1/operation/halls/{id}/layout`,
GET `/api/v1/operation/halls/{id}/versions`, lecturas de pedidos y productos,
PATCH parciales de geometría
(`/halls/{id}/tables/{tableId}`, `/halls/{id}/walls/{wallId}`) y comandos de
pedidos. No contiene UI ni estado de aplicación.

## Puntos de entrada

- `OperationApi(token: ..., identity: ...).halls()`: lista de `HallSummary`
  (`id`, `name`, `hidden`).
- `OperationApi(token: ..., identity: ...).layout(hallId)`: `HallLayout` con
  `hall`, `tables`, `walls` y `groups` inmutables y las versiones obligatorias
  positivas `layoutVersion`/`permissionsVersion` del mismo snapshot.
- `versions(hallId)`: `HallVersions(hallId, layoutVersion, permissionsVersion,
  ordersVersion)`, todos enteros positivos, con los mismos permisos/403/404 que
  `layout`. `ordersVersion` es independiente de layout y permisos.
- `orders(hallId)`: `OrderSnapshot(hallId, ordersVersion, orders)` con solo
  pedidos abiertos. Cada `OperationOrder` valida `tableId`/`external`,
  `customerName` opcional 1..80, `status` (`waiting`/`eating`/`closed`), fechas,
  líneas 1..99 sin entregar de más y `total == Σ unitValue * quantity`.
- `products(hallId)`: `HallProductSnapshot(hallId, products)` con
  `HallProduct(id, name, value)`. El contrato de pedidos solo fija la ruta y el
  filtro; si la respuesta incluye `hallId` debe coincidir con el solicitado.
- Comandos de pedido: `createTableOrder`, `createExternalOrder`,
  `addOrderItem`, `updateOrderItemQuantity`, `removeOrderItem`,
  `deliverOrderItem`, `deliverAll`, `transferOrder` y `closeOrder`. Devuelven el
  `OperationOrder` completo de `{"order":{...}}`; crear mesa/externo acepta
  `200` y `201` y conserva los códigos de error HTTP del servidor.
- `updateTableGeometry(hallId, tableId, {x, y, width, height, rotation, version})`
  y `updateWallGeometry(...)`: PATCH con **solo** los campos no nulos.
  Devuelven `TableGeometryUpdate`/`WallGeometryUpdate` (entidad completa y
  `layoutVersion`). `version` es informativa y opcional; el cliente la envía
  únicamente si ya conoce la versión del salón.
- `OperationApiException(code, statusCode)`: código del servidor
  (`HALL_FORBIDDEN` frente a `HALL_NOT_FOUND`/`TABLE_NOT_FOUND`/`WALL_NOT_FOUND`,
  `VALIDATION_ERROR`, `INVALID_SESSION`, ...) o local (`INVALID_RESPONSE`,
  `HTTP_<estado>`).

El backend decide si el mesero asignado y con salón visible puede escribir; el
cliente no aplica reglas locales de asignación.

Reutiliza la instancia única `clientIdentity` (`client_auth_api.dart`) para la
cabecera `Authorization: DPoP <jwt>` y la prueba DPoP con `htm`/`htu` de la
ruta; no crea sesión ni clave propias. `identity` solo se inyecta en pruebas. El
parseo es estricto: campos ausentes o con otro tipo producen `INVALID_RESPONSE`.

No se inventan versiones para respuestas antiguas: una versión ausente, cero,
negativa o de otro tipo produce `INVALID_RESPONSE`.

Pendiente: otras escrituras de salón e historial.
