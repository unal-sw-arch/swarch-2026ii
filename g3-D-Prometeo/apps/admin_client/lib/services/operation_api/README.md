# operation_api

Transporte del dominio operación del cliente administrativo:
GET `/api/v1/operation/halls`, GET `/api/v1/operation/halls/{id}/layout`,
GET/POST/DELETE de asignaciones (`/halls/{id}/employees` y
`/halls/{id}/employees/{userId}`), alta y ocultación de salón, PATCH parciales
de geometría (`/halls/{id}/tables/{tableId}`, `/halls/{id}/walls/{wallId}`) y
pedidos v1: snapshot `/halls/{id}/orders`, productos `/halls/{id}/products` y
comandos `/orders/{orderId}/...`. No contiene UI ni estado de aplicación.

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
- `orders(hallId)`: `OrderSnapshot` (`hallId`, `ordersVersion` positivo y
  pedidos abiertos). Cada `OperationOrder` valida `tableId`/`external`,
  `status` (`waiting`/`eating`/`closed`), fechas y `total` igual a la suma de
  `unitValue * quantity`; cada `OrderItem` exige `1..99` unidades y
  `deliveredQuantity <= quantity`.
- `products(hallId)`: `HallProductSnapshot` (`hallId` y `products`) con
  `HallProduct` (`id`, `name`, `value` entero no negativo), solo los activos del
  salón.
- Mutaciones de pedido: `createTableOrder(hallId, tableId)` acepta 201 o 200
  (mesa ya ocupada reutiliza el pedido), `createExternalOrder(hallId, [name])`
  (201), `addOrderItem`, `updateOrderItemQuantity`, `removeOrderItem`,
  `deliverOrderItem`, `deliverAll`, `transferOrder` y `closeOrder({paymentMethod})`.
  Todas devuelven el `OperationOrder` completo de `{order}`; nombres y medios de
  pago se recortan y validan 1..80/1..40, ids y cantidades se validan antes de
  enviar (`ArgumentError`) y los errores HTTP del servidor se conservan.
- `OperationApiException(code, statusCode)`: código del servidor
  (`HALL_FORBIDDEN` frente a `HALL_NOT_FOUND`/`TABLE_NOT_FOUND`/`WALL_NOT_FOUND`,
  `ORDER_NOT_FOUND`, `ITEM_NOT_FOUND`, `TABLE_OCCUPIED`, `PRODUCT_UNAVAILABLE`,
  `INVALID_DELIVERY`, `ITEM_ALREADY_DELIVERED`, `VALIDATION_ERROR`,
  `INVALID_SESSION`, ...) o local (`INVALID_RESPONSE`, `HTTP_<estado>`).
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
(`hallId`, `layoutVersion`, `permissionsVersion`, `ordersVersion`); rechaza
versiones inválidas o un identificador de otro salón y conserva los errores
403/404 del servidor. `orders(id)` exige un `ordersVersion` positivo y un
`hallId` coherente con la ruta. La feature `operation_reads` coordina la
reparación por HTTPS, no el transporte.

El endpoint de productos se interpreta como `{"hallId":N,"products":[{...}]}`,
en paralelo al snapshot de pedidos; los campos `active`, `menuId`,
`categoryId` y `hallIds` de la proyección no se modelan porque la respuesta solo
publica productos activos del salón.
