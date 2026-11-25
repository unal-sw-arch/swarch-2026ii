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

## Límites

- La cola reply de laboratorio es compartida; P5a asume una instancia y no
  acredita multiplexación.
- Sin broker o identidad accesibles, la consulta devuelve `nullopt` y el
  handshake se rechaza.
- El E2E real queda para la integración de stack; las pruebas de este servicio
  usan un cliente inyectado.
