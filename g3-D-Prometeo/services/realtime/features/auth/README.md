# Realtime — auth

## Alcance

Valida el pase de acceso y la prueba de posesión del handshake WSS, aplica la
guarda anti-replay local y orquesta la consulta de estado a identidad.

## Puntos de entrada

- `tokens.h/.cpp`: JWT RS256 de identidad; `kid`, `iss`, 12 h, `aud`/`role`,
  `sid`, `cnf.jkt`.
- `dpop.h/.cpp`: prueba ES256/P-256 con `htm`, `htu`, `ath`, `iat` y `jti`.
- `replay_guard.h/.cpp`: mapa en memoria `(jkt, jti)` con TTL y capacidad.
- `authenticator.h/.cpp`: orden JWT → DPoP → replay → sesión `ACTIVE`; devuelve
  `RealtimeSession` solo si todo coincide.
- `crypto.*`, `jose.h`: utilidades criptográficas y parseo JOSE estricto.
- `domain.h`: tipos, pares de rol/cliente y error interno.

## Límites

No emite tokens, no consulta identidad por HTTPS y no autoriza salones. La
extensión de permisos por salón pertenece a P5b y debe partir de
`RealtimeSession` antes de aceptar suscripciones.
