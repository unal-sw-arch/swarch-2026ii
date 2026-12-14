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
  líneas 1..99 sin entregar de más, `total == Σ unitValue * quantity`, las
  cuentas divididas y el cobro v1.2:
  - `accounts` (`OrderAccount` con `id`, `kind` `products`/`amount`, `amount`
    solo en cuentas por importe, `items` (`OrderAccountItem` con `itemId` y
    `quantity` entera 1..99) solo en cuentas por productos, `subtotal`,
    `status` `open`/`paid` y `paidAt`). Las asignaciones no superan las
    unidades de su línea, no se repiten y el `subtotal` coincide con
    `Σ unitValue * quantity` o con `amount`.
  - `accountsTotal == Σ subtotal`, `unassigned == total - accountsTotal` no
    negativo y `totalTip == Σ tip` de los pagos.
  - `payments` (`OrderPayment` con `id`, `method` 1..40, `amount` positivo,
    `createdBy`, `createdAt`, `accountId?` de una cuenta existente, `tip` no
    negativo, `tendered?` positivo y `change?`). Un pago con `tendered` exige
    `change == tendered - amount - tip`; sin `tendered`, `change` es nulo o 0.
    `totalPaid == Σ amount`, `remaining == total - totalPaid` no negativo y
    cero en pedidos cerrados.
  - Compatibilidad con respuestas anteriores: si faltan `accounts` se usa una
    lista vacía, `accountsTotal` 0, `unassigned == total` y `totalTip` la suma
    de las propinas presentes (`0` si tampoco existen).
- `orderHistory(hallId, {limit = 50, from, to, paymentMethod})`:
  `OrderHistory(hallId, orders)` con pedidos cerrados ordenados por el
  servidor; exige `limit` 1..200, `from < to` y método de 1..40. `from` y `to`
  se envían como RFC3339 UTC (`toUtc().toIso8601String()`) y el servidor aplica
  `[from, to)`. Cada pedido incluye pagos, líneas personalizadas y
  `remaining == 0`.
- `products(hallId)`: `HallProductSnapshot(hallId, products)` con
  `HallProduct(id, name, value, description?, categoryName, categorySpecial,
  ingredients)`. `ProductIngredient` expone `id` y `name`. Los snapshots
  anteriores sin esos campos se aceptan con `description == null`,
  `categoryName == ''`, `categorySpecial == false` e `ingredients == []`; un
  campo presente con otro tipo falla con `INVALID_RESPONSE`. El contrato solo
  fija la ruta y el filtro; si la respuesta incluye `hallId` debe coincidir.
- Pedidos v1.3: `OperationOrder.description?` (nota general de hasta 1000,
  recortada) y `OrderItem` con `specifications?`, `parentOrderItemId?`,
  `removedIngredientIds`, `categoryName` y `categorySpecial`. Se valida que los
  ids de ingrediente sean positivos y únicos, que el padre exista en el mismo
  pedido, no sea la propia línea ni otra línea especial, y que no haya ciclos.
  Una línea `categorySpecial` exige padre. Los snapshots antiguos que omiten
  estos campos se interpretan con nota nula, sin padre, sin ingredientes y
  categoría vacía/no especial.
- Comandos de pedido: `createTableOrder`, `createExternalOrder`,
  `addOrderItem` (con `specifications`, `removedIngredientIds` y
  `parentItemId`), `addOrderItemsBatch`,
  `updateOrderItem`/`updateOrderItemQuantity`, `removeOrderItem`,
  `deliverOrderItem`, `deliverAll`, `undoDelivery`, `transferOrder`, `payOrder`,
  `closeOrder`, `createOrderAccount`, `deleteOrderAccount` y `payOrderAccount`.
  `addOrderItemsBatch(orderId, items, {description, clearDescription})` exige al
  menos una entrada; `parentIndex` debe apuntar a una entrada anterior.
  `updateOrderItem` envía solo los campos presentes y permite limpiar nota o
  padre con `clearSpecifications`/`clearParent`. `undoDelivery` resta una
  unidad y recarga el snapshot en la vista. `updateOrderDescription` usa
  `PATCH /orders/{id}` con `description` nula para limpiar la nota; el contrato
  P13 no detalla esa ruta, así que la vista la trata como pendiente de backend.
  Devuelven el `OperationOrder` completo de `{"order":{...}}`; crear mesa/externo
  acepta `200` y `201` y conserva los códigos de error HTTP del servidor.
  `payOrder(orderId, method, amount, {tip, tendered})` registra un pago parcial
  o total; el método se recorta a 1..40, el importe es positivo, `tip` no
  negativo y `tendered` positivo. `closeOrder` acepta los mismos `tip`/
  `tendered` opcionales.
- `createOrderAccount(orderId, {kind, items, amount})`: `products` exige
  `items` no vacío, sin duplicados y con cantidades 1..99, y no admite
  `amount`; `amount` exige un importe positivo y no admite `items`. No incluye
  propina. `deleteOrderAccount(orderId, accountId)` elimina una cuenta abierta.
  `payOrderAccount(orderId, accountId, method, {tip, tendered})` cobra el
  subtotal completo de la cuenta; la propina va aparte y solo `cash` admite
  `tendered` con cambio.
- `updateTableGeometry(hallId, tableId, {x, y, width, height, rotation, version})`
  y `updateWallGeometry(...)`: PATCH con **solo** los campos no nulos.
  Devuelven `TableGeometryUpdate`/`WallGeometryUpdate` (entidad completa y
  `layoutVersion`). `version` es informativa y opcional; el cliente la envía
  únicamente si ya conoce la versión del salón.
- `OperationApiException(code, statusCode)`: código del servidor
  (`HALL_FORBIDDEN` frente a `HALL_NOT_FOUND`/`TABLE_NOT_FOUND`/`WALL_NOT_FOUND`,
  `VALIDATION_ERROR`, `INVALID_SESSION`, ...) o local (`INVALID_RESPONSE`,
  `HTTP_<estado>`). Los códigos de cuentas y cobro
  (`ACCOUNT_NOT_FOUND`, `ACCOUNT_PAID`, `ACCOUNTS_EXIST`, `ACCOUNTS_REQUIRED`,
  `ACCOUNTS_OPEN`, `ACCOUNTS_INCOMPLETE`, `ORDER_HAS_PAYMENTS`,
  `PAYMENT_EXCEEDS_TOTAL`, `ORDER_CLOSED`) se conservan tal cual para que la
  vista los traduzca.

El backend decide si el mesero asignado y con salón visible puede escribir; el
cliente no aplica reglas locales de asignación.

Reutiliza la instancia única `clientIdentity` (`client_auth_api.dart`) para la
cabecera `Authorization: DPoP <jwt>` y la prueba DPoP con `htm`/`htu` de la
ruta; no crea sesión ni clave propias. `identity` solo se inyecta en pruebas. El
parseo es estricto: campos ausentes o con otro tipo producen `INVALID_RESPONSE`.

No se inventan versiones para respuestas antiguas: una versión ausente, cero,
negativa o de otro tipo produce `INVALID_RESPONSE`.

Pendiente: otras escrituras de salón; el historial v1.1 ya se consulta con
`orderHistory`.
