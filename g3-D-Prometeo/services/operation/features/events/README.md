# Feature eventos de operación (P4-events)

- `domain`: envelope JSON neutral a la persistencia con `hallId`,
  `layoutVersion`, `permissionsVersion`, `ordersVersion`, `kind`, `entityId`,
  `fields` y `occurredAt` RFC3339 UTC. La lista de `kind` es cerrada.
- `publisher`: puerto `EventPublisher` y publicador AMQP de mejor esfuerzo.
  El controlador publica después del COMMIT y solo si la mutación fue efectiva.
- `amqp_publisher`: conexión AMQP 0-9-1/TLS con CA y hostname verificados,
  exchange topic durable `prometeo.operation.events` en el vhost
  `prometeo-operation-lab`, routing key `prometeo.operation.hall.<hallId>`,
  confirmación positiva del broker y un único escritor por canal. No declara
  exchange, colas ni bindings: la topología se aprovisiona fuera del servicio.

Si el broker falla o el `publish` no se confirma, se registra un mensaje
genérico sin secretos, no se reintenta ese evento, no se revierte el cambio y
la respuesta HTTPS no cambia. La reparación futura es la recarga HTTPS; no hay
outbox ni exactly-once.

Tipos y `fields`:

| `kind` | `entityId` | `fields` |
|---|---|---|
| `hall.created` | null | `{name}` |
| `hall.hidden` / `hall.shown` | null | `{hidden}` |
| `employee.assigned` / `employee.removed` | `userId` | null |
| `table.created` | id de mesa | identificador y geometría creados |
| `table.updated` | id de mesa | solo propiedades geométricas cambiadas |
| `table.deleted` | id de mesa | null |
| `wall.created` / `wall.updated` / `wall.deleted` | id de pared | geometría creada, propiedades cambiadas o null |
| `group.created` | id de grupo | `{visibleIdentifier}` |
| `group.deleted` | id de grupo | null |
| `group.member_added` / `group.member_removed` | id de grupo | `{tableId}` |
| `order.created` | id de pedido | `{order:<snapshot completo>}` |
| `order.item_added` / `order.item_updated` / `order.item_removed` | id de pedido | `{order:<snapshot completo>}` |
| `order.delivered` | id de pedido | `{order:<snapshot completo>}` |
| `order.transferred` | id de pedido | `{order:<snapshot completo>}` |
| `order.payment_added` | id de pedido | `{order:<snapshot completo>}` |
| `order.accounts_changed` | id de pedido | `{order:<snapshot completo>}` |
| `order.account_paid` | id de pedido | `{order:<snapshot completo>}` |
| `order.closed` | id de pedido | `{order:<snapshot completo>}` |

Las versiones son las del salón tras el COMMIT. `layoutVersion` sube con la
estructura del layout; `permissionsVersion` con ocultación y asignaciones;
`ordersVersion` con cada comando efectivo de pedido. Los eventos de layout
llevan el `ordersVersion` vigente del salón. Un no-op idempotente (por ejemplo
reutilizar un pedido de mesa, trasladar a la misma mesa o cerrar un pedido ya
cerrado), un conflicto o una petición rechazada no publican. Un pago parcial
publica `order.payment_added`; el pago que cubre el total y el cierre de un
pedido abierto con `remaining=0` (incluido total 0) publican `order.closed`.
