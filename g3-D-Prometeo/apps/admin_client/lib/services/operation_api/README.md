# operation_api

Transporte del dominio operación del cliente administrativo:
GET `/api/v1/operation/halls`, GET `/api/v1/operation/halls/{id}/layout`,
GET/POST/DELETE de asignaciones (`/halls/{id}/employees` y
`/halls/{id}/employees/{userId}`), alta y ocultación de salón, alta/baja de
mesas, paredes y grupos (`/halls/{id}/tables`, `/walls`, `/groups` y sus
enlaces), PATCH parciales de geometría (`/halls/{id}/tables/{tableId}`,
`/halls/{id}/walls/{wallId}`),
pedidos v1.1: snapshot `/halls/{id}/orders`, historial
`/halls/{id}/orders/history`, resumen `/orders/history/summary`, productos
`/halls/{id}/products`, pagos `/orders/{orderId}/payments` y comandos
`/orders/{orderId}/...`. También lee el registro administrativo
`/api/v1/operation/activities`. No contiene UI ni estado de aplicación.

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
- `createTable(hallId, {identifier, x, y, width, height, rotation})` (201) y
  `createWall(hallId, {x, y, width, height, rotation})` (201) devuelven la
  entidad completa. `createGroup(hallId, visibleIdentifier)` (201) devuelve el
  grupo con `tableIds` vacío. Identificadores, geometría finita, dimensiones
  positivas y rotación `[0,360)` se validan antes de enviar (`ArgumentError`);
  los cuerpos usan exactamente los campos del contrato y no incluyen versiones.
- `deleteTable`, `deleteWall` y `deleteGroup` aceptan 204; `addTableToGroup` y
  `removeTableFromGroup` envían `{tableId}` o borran el enlace y aceptan 204.
  Ids no positivos se rechazan antes de enviar. Un 409 `RESOURCE_IN_USE` al
  borrar una mesa enlazada o enlazar una mesa ya agrupada se conserva.
- `orders(hallId)`: `OrderSnapshot` (`hallId`, `ordersVersion` positivo y
  pedidos abiertos). Cada `OperationOrder` valida `tableId`/`external`,
  `status` (`waiting`/`eating`/`closed`), fechas, `total` igual a la suma de
  `unitValue * quantity`, `payments` con ids únicos y `totalPaid`/
  `remaining` coherentes (`remaining = total - totalPaid`; un pedido cerrado
  queda a cero). `OrderPayment` modela `{id,method,amount,createdBy,createdAt}`.
- `activities({limit = 100})`: lista de `ActivityEntry` (`id > 0`, `authorId > 0`,
  `author`/`type`/`modification` no vacíos, `hallId` nulo o positivo y
  `createdAt` en UTC). `limit` se valida 1..200 antes de enviar.
- `historySummary(hallId)`: `OrderHistorySummary` (`hallId` positivo y conteos
  `waiting`/`eating`/`closed` no negativos). El `hallId` debe coincidir con el
  solicitado.
- `history(hallId, {limit = 50, status = 'closed'})`: `OrderHistory` con el
  filtro de estado (`waiting|eating|closed|all`) y query exacta
  `?status=...&limit=...`. Con `all` puede incluir pedidos abiertos. `limit` se
  valida 1..200 y un estado desconocido lanza `ArgumentError` antes de enviar.
- `orderHistory(hallId, {limit = 50})`: lectura heredada de solo cerrados, con
  la query anterior `?limit=...`; conserva la validación de que todos los
  pedidos estén cerrados.
- `products(hallId)`: `HallProductSnapshot` (`hallId` y `products`) con
  `HallProduct` (`id`, `name`, `value` entero no negativo), solo los activos del
  salón.
- Mutaciones de pedido: `createTableOrder(hallId, tableId)` acepta 201 o 200
  (mesa ya ocupada reutiliza el pedido), `createExternalOrder(hallId, [name])`
  (201), `addOrderItem`, `updateOrderItemQuantity`, `removeOrderItem`,
  `deliverOrderItem`, `deliverAll`, `transferOrder`, `closeOrder({paymentMethod})`
  y `payOrder(orderId, method, amount)` (pago parcial o total, 200).
  Todas devuelven el `OperationOrder` completo de `{order}`; nombres y medios de
  pago se recortan y validan 1..80/1..40, ids, cantidades e importes se validan
  antes de enviar (`ArgumentError`) y los errores HTTP del servidor se conservan.
- `OperationApiException(code, statusCode)`: código del servidor
  (`HALL_FORBIDDEN` frente a `HALL_NOT_FOUND`/`TABLE_NOT_FOUND`/`WALL_NOT_FOUND`/
  `GROUP_NOT_FOUND`, `TABLE_EXISTS`, `GROUP_EXISTS`, `RESOURCE_IN_USE`,
  `ORDER_NOT_FOUND`, `ITEM_NOT_FOUND`, `TABLE_OCCUPIED`, `PRODUCT_UNAVAILABLE`,
  `INVALID_DELIVERY`, `ITEM_ALREADY_DELIVERED`, `PAYMENT_EXCEEDS_TOTAL`,
  `PAYMENT_METHOD_REQUIRED`, `ORDER_CLOSED`, `VALIDATION_ERROR`,
  `INVALID_SESSION`, ...) o local (`INVALID_RESPONSE`, `HTTP_<estado>`).
Reutiliza la instancia única `adminIdentity` (`device_auth`) para la cabecera
`Authorization: DPoP <jwt>` y la prueba DPoP con `htm`/`htu` de la ruta; no crea
sesión ni clave propias. `identity` solo se inyecta en pruebas. El parseo es
estricto: campos ausentes o con otro tipo producen `INVALID_RESPONSE`.

Cualquier otro endpoint no documentado queda fuera de este transporte.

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

## Personalización de pedidos (P14)

- `products(hallId)`: `HallProduct` añade `description` (máx. 500, recortada),
  `categoryName`, `categorySpecial` e `ingredients`
  (`ProductIngredient{id,name}`). Los snapshots anteriores sin esos campos se
  aceptan con `description == null`, `categoryName == ''`,
  `categorySpecial == false` e `ingredients == []`; un campo presente con otro
  tipo falla con `INVALID_RESPONSE`.
- Pedidos: `OperationOrder.description` (nota general de hasta 1000, recortada)
  y `OrderItem` con `specifications`, `parentOrderItemId`,
  `removedIngredientIds`, `categoryName` y `categorySpecial`. Se validan ids
  positivos y únicos, padre existente/no propio/no especial y ausencia de
  ciclos; una línea especial exige padre.
- `addOrderItem(orderId, productId, quantity, {specifications,
  removedIngredientIds, parentItemId})`: envía solo los campos informados.
  `addOrderItemsBatch(orderId, items, {description})` exige al menos una
  entrada y `parentIndex` anterior; `description` en blanco limpia la nota.
- `updateOrderItem(orderId, itemId, {quantity, specifications,
  clearSpecifications, removedIngredientIds, parentItemId, clearParent})`
  envía solo los campos presentes y permite limpiar nota o padre con `null`
  explícito. `updateOrderItemQuantity` se conserva como atajo.
- `undoDelivery(orderId, itemId)`: `POST .../undo-delivery`, resta una unidad
  entregada y devuelve el pedido completo.
- `updateOrderDescription(orderId, description)`: `PATCH /orders/{orderId}`
  con `description`. **Límite:** el contrato P13 no detalla esta ruta y el
  backend actual solo expone `GET` del pedido; queda pendiente de backend.
- `history` y `orderHistory` aceptan `from`, `to` y `paymentMethod`. Las fechas
  se envían en UTC RFC3339 (`[from, to)`) y el método se recorta de 1..40; un
  rango invertido o un método vacío se rechazan antes de enviar.
