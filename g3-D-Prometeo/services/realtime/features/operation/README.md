# Realtime — operation

## Alcance

Consume eventos de operación y valida su envelope para enrutarlos a las
conexiones WSS suscritas. No publica eventos ni conoce reglas de negocio.

## Puntos de entrada

- `events.h/.cpp`: parseo estricto del envelope de siete campos, lista cerrada
  de 15 `kind`, mensaje WSS `{"type":"event","event":{...}}` y reglas de
  retirada para `hall.hidden`/`employee.removed` que el hub aplica solo a meseros.
- `event_consumer.h/.cpp`: hilo propio con TLS, prefetch 1, ack manual y cola
  exclusiva `prometeo.operation.realtime.<instancia>` ligada a
  `prometeo.operation.events` con `prometeo.operation.hall.*`. No declara
  exchanges. Ante un fallo reintenta con backoff acotado de 1…30 s y, al
  reconectar, vuelve a declarar su cola y binding antes de consumir. Notifica
  pérdida/restauración al hub: suspender envíos protegidos y comprobar permisos
  por RPC por suscripción antes de la primera entrega restablecida.

## Límites

- La entrega es de mejor esfuerzo: sin replay, sin exactly-once y con eventos
  perdidos si el broker o la conexión fallan. La reconexión reanuda el consumo,
  no recupera lo publicado durante la caída.
- Una suscripción nueva no recibe eventos anteriores; debe reconstruirse por
  HTTPS.
- El fallo o la reconexión de este consumidor no detiene handshakes ni consultas
  de permisos: corre en su propio hilo.
