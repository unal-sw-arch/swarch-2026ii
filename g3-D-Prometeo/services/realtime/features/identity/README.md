# Realtime — identity

## Alcance

Consulta el estado de una sesión por SID usando el contrato AMQP P2b de
identidad. No valida JWT ni DPoP y `ACTIVE` no es por sí solo una autorización.

## Puntos de entrada

- `session_status.h`: interfaz `SessionStatusClient`, resultado `IdentitySession`
  y cliente deshabilitado que siempre devuelve `nullopt`.
- `session_contract.h/.cpp`: request/reply estrictos, correlación en propiedad y
  cuerpo, estados y generación de correlación.
- `amqp_client.h/.cpp`: transporte AMQP 0-9-1/TLS, request a
  `prometeo.p2b.session.request` y reply por `prometeo.p2b.session.reply.q`,
  timeouts de 5 s, sin retry.
- `revocation_contract.h/.cpp`: envelope exacto `sid`, `userId`, `client` y
  `revokedAt` de `prometeo.identity.session.revoked`.
- `revocation_consumer.h/.cpp`: hilo propio que consume la cola preprovisionada
  `prometeo.identity.session.revoked.q` con prefetch 1 y ack manual; no declara
  recursos. Ante un fallo reintenta con backoff acotado de 1…30 s y vuelve a
  consumir la misma cola preprovisionada.

## Límites

- La cola reply de laboratorio es compartida; P5a asume una instancia y no
  acredita multiplexación.
- Sin broker o identidad accesibles, la consulta devuelve `nullopt` y el
  handshake se rechaza.
- La revocación es de mejor esfuerzo: si el broker falla o el evento se pierde,
  el socket permanece hasta que cierre el cliente o expire el JWT. La
  reconexión no recupera revocaciones perdidas. Un fallo del consumidor no
  afecta handshakes nuevos.
- El E2E real queda para la integración de stack; las pruebas de este servicio
  usan un cliente inyectado.
