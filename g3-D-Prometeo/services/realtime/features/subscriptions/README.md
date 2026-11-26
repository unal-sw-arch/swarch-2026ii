# Realtime — subscriptions

## Alcance

Decide y registra las suscripciones WSS por salón de P5d. La decisión de rol se
toma en realtime; operación solo informa asignación, visibilidad y versiones.

## Puntos de entrada

- `permissions.h/.cpp`: interfaz `PermissionClient` inyectable, cliente
  deshabilitado y `decide_subscription`. Admin siempre autorizado pero necesita
  una respuesta para conocer versiones; mesero exige `AUTHORIZED`,
  `assigned=true` y `hidden=false`. `UNAVAILABLE`, timeout o ausencia de reply
  nunca autorizan.
- `contract.h/.cpp`: request/reply estrictos de
  `prometeo.operation.permissions.*`, con correlación en propiedad y cuerpo.
- `permissions_amqp.h/.cpp`: consulta AMQP por suscripción con TLS, timeout
  técnico de 5 s y sin declarar recursos.
- `hub.h/.cpp`: registro en memoria por conexión, límite de 100 salones,
  enrutado por `hallId` y retirada por `hall.hidden`/`employee.removed`.

## Límites

- El registro es por instancia y se pierde al reiniciar; no hay compartición
  entre réplicas.
- Los permisos se evalúan al suscribir, no de forma periódica. Una
  desasignación solo retira la suscripción si llega el evento
  `employee.removed`; `employee.assigned` y `hall.shown` no suscriben solos.
- Sin replay, snapshot inicial ni exactly-once.
