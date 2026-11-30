# Pedidos de operación (v1)

**Estado: contrato de implementación en curso.** Recoge las reglas confirmadas
por el usuario para el primer recorrido de pedidos. No acredita por sí solo la
aceptación E2E; la evidencia se registrará en el plan.

## Reglas de negocio confirmadas

- Un pedido normal nace sobre una mesa **libre** y la ocupa.
- Mientras la mesa tenga un pedido abierto, un nuevo pedido sobre esa mesa **no
  crea otro pedido**: se añaden líneas al pedido existente.
- `waiting`: falta alguna unidad por entregar.
- `eating`: todas las unidades están entregadas y el pedido sigue abierto.
- `closed`: el pedido ya se cobró; no es un estado transitorio.
- Solo se cobra al final. Se pueden añadir líneas después de entregar parte o
  todo el pedido; en ese caso vuelve a `waiting`.
- Admin y mesero pueden crear, editar, trasladar y cobrar. El mesero solo en
  salones asignados y visibles; el admin en cualquiera. Las capacidades extra
  del admin son las de su cliente (cuentas, salones, catálogo, ingredientes,
  productos).
- Los pedidos externos pertenecen al dominio, no ocupan una mesa visible y se
  identifican con `external=true` y `tableId=null`.

## Autorización

- HTTPS por gateway, JWT/DPoP y anti-replay persistente como el resto de
  operación.
- `admin`: cualquier salón existente, incluso oculto.
- `mesero`: solo salón asignado y visible; si no, 403 `HALL_FORBIDDEN`.
- Salón inexistente o id inválido: 404 `HALL_NOT_FOUND`.
- Pedido inexistente: 404 `ORDER_NOT_FOUND`. Mesa fuera del salón:
  404 `TABLE_NOT_FOUND`. Línea fuera del pedido: 404 `ITEM_NOT_FOUND`.
- Todas las respuestas llevan `Cache-Control: no-store`.

## Proyección de catálogo en operación

Operación no consulta la base de catálogo ni llama a su HTTP. Mantiene una
proyección local alimentada por eventos RabbitMQ.

- Exchange `prometeo.catalog.events` (topic, durable), vhost
  `prometeo-operation-lab`.
- Routing key `prometeo.catalog.product`.
- Cola durable `prometeo.operation.catalog.q`, binding
  `prometeo.catalog.product`.
- Cuerpo:

```json
{
  "kind": "product.upserted",
  "productId": 5,
  "product": {
    "id": 5,
    "name": "Café",
    "value": 3500,
    "active": true,
    "menuId": 1,
    "categoryId": 2,
    "hallIds": [1, 2]
  },
  "occurredAt": "2026-11-26T12:00:00Z"
}
```

`value` es entero no negativo en la misma unidad que catálogo (pesos enteros).
`hallIds` son los salones efectivos: el salón primario del menú y los salones
secundarios asignados al producto.

Catálogo publica un `product.upserted` por producto al arrancar (bootstrap) y
tras cada alta, actualización o baja lógica. La baja lógica publica
`active=false`; operación hace upsert idempotente. Una publicación perdida no
se reintenta ni se convierte en outbox: la proyección se reconstruye con el
siguiente bootstrap o evento.

`GET /api/v1/operation/halls/{id}/products` devuelve solo productos
`active=true` disponibles en ese salón, ordenados por `name` e `id`:

```json
{"hallId": 1, "products": [{"id": 5, "name": "Café", "value": 3500}]}
```

`hallId` coincide con el de la ruta. Los clientes pueden ignorar campos
adicionales de producto, pero no un `hallId` distinto.

## Versiones

- `hall.orders_version` es un entero positivo independiente de
  `layout_version` y `permissions_version`.
- Cada comando efectivo de pedido incrementa `orders_version` exactamente una
  vez, en la misma transacción que el cambio y bajo el bloqueo de la fila
  `hall`.
- `GET /halls/{id}/versions` añade `ordersVersion`.
- Los eventos de pedido llevan el `ordersVersion` resultante. Los eventos de
  layout también lo incluyen con el valor vigente.
- Un snapshot de pedidos incluye su `ordersVersion`; un cliente aplica un
  evento solo si es consecutivo y recarga el snapshot ante un hueco.

## Snapshot de pedidos

`GET /api/v1/operation/halls/{id}/orders`

```json
{
  "hallId": 1,
  "ordersVersion": 12,
  "orders": [
    {
      "id": 7,
      "hallId": 1,
      "tableId": 3,
      "external": false,
      "customerName": null,
      "status": "waiting",
      "openedBy": 9,
      "openedAt": "2026-11-26T12:00:00Z",
      "closedAt": null,
      "items": [
        {
          "id": 11,
          "productId": 5,
          "name": "Café",
          "unitValue": 3500,
          "quantity": 2,
          "deliveredQuantity": 1
        }
      ],
      "total": 7000,
      "totalPaid": 0,
      "remaining": 7000,
      "payments": []
    }
  ]
}
```

Solo se devuelven pedidos abiertos (`closed_at IS NULL`). Un pedido cerrado se
elimina de la vista al recibir `order.closed` o al recargar el snapshot.
`total` es la suma de `unitValue * quantity` de las líneas. `payments` contiene
`{id,method,amount,createdBy,createdAt}`; `totalPaid` suma sus importes y
`remaining` es `total - totalPaid`.

## Comandos

### Crear o reutilizar pedido de mesa

`POST /api/v1/operation/halls/{hallId}/tables/{tableId}/orders`

Cuerpo `{}`. Si la mesa está libre crea el pedido y responde **201**
`{"order":{...}}`. Si ya existe un pedido abierto en esa mesa responde **200**
con el mismo pedido, sin crear otro ni incrementar versión. La unicidad la
garantiza la base; una carrera devuelve el pedido existente.

### Crear pedido externo

`POST /api/v1/operation/halls/{hallId}/orders`

Cuerpo `{"external":true,"customerName":"Mostrador"}`. `customerName` es
opcional, 1..80 caracteres. Responde **201** `{"order":{...}}`.

### Añadir línea

`POST /api/v1/operation/orders/{orderId}/items`

Cuerpo `{"productId":5,"quantity":2}`. `quantity` es entero 1..99. El producto
debe existir en la proyección, estar activo y pertenecer al salón del pedido;
si no, 422 `PRODUCT_UNAVAILABLE`. La línea copia `name` y `unitValue`; no se
recalcula si catálogo cambia después. Responde **200** `{"order":{...}}`.

### Cambiar cantidad

`PATCH /api/v1/operation/orders/{orderId}/items/{itemId}`

Cuerpo `{"quantity":3}`. No puede ser menor que `deliveredQuantity`; si lo es,
409 `ITEM_ALREADY_DELIVERED`. Responde **200** `{"order":{...}}`.

### Quitar línea

`DELETE /api/v1/operation/orders/{orderId}/items/{itemId}`

Solo si `deliveredQuantity=0`; si no, 409 `ITEM_ALREADY_DELIVERED`. Responde
**200** `{"order":{...}}`.

### Entregar

`POST /api/v1/operation/orders/{orderId}/items/{itemId}/deliver`

Cuerpo `{"quantity":1}`. Suma unidades entregadas sin superar `quantity`; si se
supera, 422 `INVALID_DELIVERY`. Responde **200** `{"order":{...}}`.

`POST /api/v1/operation/orders/{orderId}/deliver-all` marca todas las unidades
pendientes como entregadas y responde **200** `{"order":{...}}`.

### Trasladar

`POST /api/v1/operation/orders/{orderId}/transfer`

Cuerpo `{"tableId":4}`. La mesa destino debe existir en el mismo salón y estar
libre; si tiene otro pedido abierto, 409 `TABLE_OCCUPIED`. Trasladar a la misma
mesa es no-op **200**. Responde **200** `{"order":{...}}`.

### Cobro v1.1: pagos parciales

Cada pedido puede recibir varios pagos antes de cerrarse. El importe pendiente
es `total - totalPaid`; nunca se admite sobrepago. El pedido se cierra
automáticamente cuando `totalPaid == total`.

`POST /api/v1/operation/orders/{orderId}/payments`

Cuerpo `{"method":"cash","amount":3500}`. `method` es texto 1..40; `amount` es
entero positivo y no puede superar el pendiente (422 `PAYMENT_EXCEEDS_TOTAL`).
Responde **200** `{"order":{...}}` con `payments`, `totalPaid` y `remaining`.
Si el pago cubre el total, el pedido pasa a `closed`, se libera la mesa y el
evento es `order.closed`; si es parcial, el evento es `order.payment_added`.
Un pedido cerrado rechaza pagos con 409 `ORDER_CLOSED`.

`POST /api/v1/operation/orders/{orderId}/close`

Atajo de cobro del resto: cuerpo `{"paymentMethod":"cash"}` **obligatorio si
queda pendiente**. Registra un pago por `remaining` y cierra; si ya está
pagado, es idempotente **200** y no publica evento. Sin método y con pendiente,
422 `PAYMENT_METHOD_REQUIRED`.

El desglose por productos, propina, devoluciones y sobrepago/change quedan fuera
de v1.1.

### Historial reciente

`GET /api/v1/operation/halls/{hallId}/orders/history?status=&limit=50`

Devuelve pedidos del salón filtrados por estado. `limit` es entero 1..200, por
defecto 50. `status` es opcional: `waiting|eating|closed|all`, por defecto
`closed`; un valor inválido responde 400 `VALIDATION_ERROR`. Misma autorización
que el snapshot. `closed` conserva el orden `closedAt DESC, id DESC`; `all` y
los estados abiertos usan `COALESCE(closedAt, openedAt) DESC, id DESC`. Cada
pedido incluye `payments`, `totalPaid` y `remaining`. Sin filtro por fecha ni
zona horaria.

`GET /api/v1/operation/halls/{hallId}/orders/history/summary` (solo admin)
devuelve `{hallId,waiting,eating,closed}` con los conteos de todos los pedidos
del salón. No hay borrado de historial en este contrato.

## Cuentas divididas, propina y cambio (v1.2)

Un pedido puede dividirse en cuentas antes de cerrarse. Cada cuenta es de tipo
`products` (líneas y cantidades enteras) o `amount` (importe exacto sin
producto). La suma de subtotales nunca supera `total`; `unassigned` es lo que
falta por asignar. No se usan medias unidades.

`POST /api/v1/operation/orders/{orderId}/accounts`

Cuerpo `{kind:"products",items:[{itemId,quantity}]}` o
`{kind:"amount",amount}`. No acepta propina: la propina viaja en el cobro.
- Solo pedido abierto y sin pagos directos (`ORDER_HAS_PAYMENTS`).
- Cada línea se asigna como máximo a la cantidad disponible; una cuenta de
  importe exige `amount>0`.
- Responde 200 `{order:{...}}`. Errores: 404 `ORDER_NOT_FOUND`, 409
  `ORDER_CLOSED`, 422 `VALIDATION_ERROR`.

`DELETE /api/v1/operation/orders/{orderId}/accounts/{accountId}`

Solo cuentas `open`; responde 200 `{order:{...}}`. Una cuenta pagada responde
409 `ACCOUNT_PAID`; inexistente 404 `ACCOUNT_NOT_FOUND`.

`POST /api/v1/operation/orders/{orderId}/accounts/{accountId}/pay`

Cuerpo `{method,tip?,tendered?}`. Cobra el subtotal completo de la cuenta; no
hay pagos parciales de una cuenta. `tip` es entero >=0 y no cubre el total.
- Efectivo: `tendered` opcional; si falta se asume `subtotal+tip`; si viene,
  debe ser >= y se calcula `change=tendered-subtotal-tip`.
- Tarjeta/transferencia: `tendered` debe faltar o ser igual al debido; `change=0`.
- Responde 200 `{order:{...}}`; 409 `ACCOUNT_PAID`/`ORDER_CLOSED`; 404
  `ACCOUNT_NOT_FOUND`; 422 `VALIDATION_ERROR`.

Mientras existan cuentas, añadir/cambiar/quitar líneas responde 409
`ACCOUNTS_EXIST`; entrega y traslado siguen permitidos. Un pago directo con
cuentas existentes responde 409 `ACCOUNTS_REQUIRED`. `close` con cuentas exige
todas pagadas (409 `ACCOUNTS_OPEN`) y `accountsTotal==total` (422
`ACCOUNTS_INCOMPLETE`); no crea un pago nuevo.

En pedidos sin cuentas, `payments` y `close` aceptan `tip?` y `tendered?`. El
sobrepago solo se representa en efectivo con `tendered`; `amount` sigue limitado
por `PAYMENT_EXCEEDS_TOTAL`. El snapshot añade `accounts`, `accountsTotal`,
`unassigned` y `totalTip`; `payments` añade `accountId`, `tip`, `tendered` y
`change`. `totalPaid` sigue sumando solo importes aplicados; `totalTip` suma
propinas y el cambio no es venta ni propina.

La migración `0006` añade cuentas, asignaciones y metadatos de pago; los pagos
anteriores quedan con `tip=0`, `account_id=NULL` y `tendered/change=NULL`.

## Personalización de líneas (v1.3)

El pedido acepta una nota general `description` (nulo o <=1000). Cada línea
acepta `specifications` (nulo o <=1000), `removedIngredientIds`,
`parentOrderItemId`, `categoryName` y `categorySpecial`. Los ingredientes
removidos deben pertenecer al producto; el hijo debe ser de categoría especial
y el padre del mismo pedido debe ser no especial. El total sigue siendo la suma
de todas las líneas, incluidas las hijas.

- `POST /orders/{id}/items` acepta
  `{productId,quantity,specifications?,removedIngredientIds?,parentItemId?}`.
- `POST /orders/{id}/items/batch` acepta
  `{description?,items:[{productId,quantity,specifications?,
  removedIngredientIds?,parentIndex?}]}`. Inserta todo o nada, no reemplaza
  líneas y publica un único `order.item_added` con el snapshot completo.
- `PATCH /orders/{id}` solo cambia `description`; sin cambio no publica.
- `PATCH /orders/{id}/items/{itemId}` acepta al menos uno de `quantity`,
  `specifications`, `removedIngredientIds`, `parentItemId`; la cantidad no baja
  de lo entregado y un padre con hijos no se elimina (409 `ITEM_HAS_CHILDREN`).
- `POST /orders/{id}/items/{itemId}/undo-delivery` resta una unidad entregada;
  sin entregas responde 409 `ITEM_NOT_DELIVERED`. No hay histórico por unidad.
- Errores nuevos: `ITEM_HAS_CHILDREN`, `ITEM_NOT_DELIVERED`,
  `PARENT_NOT_FOUND`/`PARENT_NOT_ELIGIBLE`, `INGREDIENT_NOT_IN_PRODUCT`.

`GET /api/v1/operation/halls/{hallId}/orders/history` acepta `from` y `to`
RFC3339 UTC (`from <= closed_at < to`) y `paymentMethod` 1..40; el método
coincide con `payment_method` o con cualquier pago de la venta. Mantiene
`status`, `limit`, autorización y orden. El resumen no cambia.

## Eventos de operación

Se amplía la lista cerrada con:

- `order.created`
- `order.item_added`
- `order.item_updated`
- `order.item_removed`
- `order.delivered`
- `order.transferred`
- `order.payment_added`
- `order.accounts_changed`
- `order.account_paid`
- `order.delivery_undone`
- `order.updated`
- `order.closed`

El envelope mantiene `hallId`, `layoutVersion`, `permissionsVersion`, `kind`,
`entityId`, `fields`, `occurredAt` y añade `ordersVersion` positivo. Para estos
eventos `entityId` es el id del pedido y `fields` contiene el pedido completo:

```json
{"order": { "...": "mismo objeto que el snapshot" }}
```

El evento se publica después del COMMIT; si RabbitMQ falla, el cambio y la
respuesta se conservan y el cliente repara por HTTPS. Sin outbox ni replay.

## Realtime

- Las nuevas clases se aceptan en el consumidor y se reenvían sin cambios.
- `ordersVersion` se valida positivo en el parser del cliente.
- La recuperación de pedidos es independiente de la de layout: snapshot
  `/orders` al abrir, tras `subscribed` y cada 30 s; ante un hueco, snapshot.
- `order.*` no cambia las reglas de retirada por `hall.hidden` o
  `employee.removed`.

## Límites de esta v1

- Pagos parciales, cuentas separadas, propina, cambio en efectivo,
  personalización de líneas e historial filtrable implementados; sin
  devoluciones, borrado de historial, medias unidades ni pedidos externos con
  reparto.
- Sin edición de `productId` de una línea; se quita y se añade otra. Sin
  histórico por unidad entregada: deshacer entrega descuenta una unidad.
- Sin fusión de pedidos entre mesas; trasladar exige mesa libre.
- Sin estado de cocina distinto de entregado/pendiente.
- Sin multi-instancia ni garantías de entrega; la reparación es HTTPS.
