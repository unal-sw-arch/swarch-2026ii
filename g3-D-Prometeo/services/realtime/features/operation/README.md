# Realtime — operation

## Alcance

Consume eventos de operación y valida su envelope para enrutarlos a las
conexiones WSS suscritas. No publica eventos ni conoce reglas de negocio.

## Puntos de entrada

- `events.h/.cpp`: parseo estricto del envelope de ocho campos, lista cerrada
  de 25 `kind`, mensaje WSS `{"type":"event","event":{...}}` y reglas de
  retirada para `hall.hidden`/`employee.removed` que el hub aplica solo a meseros.
  Todos los eventos exigen `ordersVersion` entero positivo; los de layout
  también lo traen con el valor vigente del salón.
- `event_consumer.h/.cpp`: hilo propio con TLS, prefetch 1, ack manual y cola
  exclusiva `prometeo.operation.realtime.<instancia>` ligada a
  `prometeo.operation.events` con `prometeo.operation.hall.*`. No declara
  exchanges. Ante un fallo reintenta con backoff acotado de 1…30 s y, al
  reconectar, vuelve a declarar su cola y binding antes de consumir. Notifica
  pérdida/restauración al hub: suspender envíos protegidos y comprobar permisos
  por RPC por suscripción antes de la primera entrega restablecida.

## Eventos de pedidos (v1.2)

Los `kind` de pedido son `order.created`, `order.item_added`,
`order.item_updated`, `order.item_removed`, `order.delivered`,
`order.transferred`, `order.payment_added`, `order.closed`,
`order.accounts_changed` y `order.account_paid`. Se parsean y
reenvían sin cambios, se enrutan por `hallId` igual que los de layout y no
añaden mensajes de protocolo. En ellos `entityId` es el id del pedido y `fields`
contiene el pedido completo como `{"order":{...}}`, con la misma forma que el
snapshot de `/orders`; incluye `accounts`, `accountsTotal`, `unassigned`,
`totalTip`, `payments`, `totalPaid` y `remaining`. Solo el pago que cubre todas
las cuentas o el total publica `order.closed`.

`ordersVersion` no se interpreta ni se usa para descartar duplicados en este
servicio: se conserva en el modelo y se reenvía tal cual al cliente. La
detección de huecos y la recarga del snapshot son responsabilidad del cliente.

## Límites

- La entrega es de mejor esfuerzo: sin replay, sin exactly-once y con eventos
  perdidos si el broker o la conexión fallan. La reconexión reanuda el consumo,
  no recupera lo publicado durante la caída.
- Una suscripción nueva no recibe eventos anteriores; debe reconstruirse por
  HTTPS.
- El fallo o la reconexión de este consumidor no detiene handshakes ni consultas
  de permisos: corre en su propio hilo.
