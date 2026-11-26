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
      "total": 7000
    }
  ]
}
```

Solo se devuelven pedidos abiertos (`closed_at IS NULL`). Un pedido cerrado se
elimina de la vista al recibir `order.closed` o al recargar el snapshot.
`total` es la suma de `unitValue * quantity` de las líneas.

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

### Cobrar y cerrar

`POST /api/v1/operation/orders/{orderId}/close`

Cuerpo opcional `{"paymentMethod":"cash"}`. `paymentMethod` es texto 1..40 si
se envía. Marca `status=closed`, `closedAt`, `closedBy`, libera la mesa y
responde **200** `{"order":{...}}`. Cerrar un pedido ya cerrado es idempotente
**200** y no publica evento. El desglose de medios de pago, propina y cuentas
separadas queda para un incremento posterior.

## Eventos de operación

Se amplía la lista cerrada con:

- `order.created`
- `order.item_added`
- `order.item_updated`
- `order.item_removed`
- `order.delivered`
- `order.transferred`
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

- Sin pagos parciales, cuentas separadas, propina, historial consultable ni
  pedidos externos con reparto.
- Sin edición de `productId` de una línea; se quita y se añade otra.
- Sin fusión de pedidos entre mesas; trasladar exige mesa libre.
- Sin estado de cocina distinto de entregado/pendiente.
- Sin multi-instancia ni garantías de entrega; la reparación es HTTPS.
