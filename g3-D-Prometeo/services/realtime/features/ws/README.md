# Realtime — ws

## Alcance

Controlador WebSocket de Drogon para P5a: handshake, cierre genérico y mensajes
técnicos. No hay datos de negocio ni suscripciones.

## Puntos de entrada

- `ws_controller.h/.cpp`: ruta `/api/v1/realtime`, extracción de
  `Authorization`/`DPoP`, cierre `4401` sin detalle, rechazo de query string y
  mensajes `{"type":"ping"}` → `{"type":"pong"}` /
  `{"type":"error","error":"..."}`.

## Límites

El upgrade HTTP lo completa Drogon antes de `handleNewConnection`; un handshake
inválido se cierra inmediatamente con 4401. `4403`, `4408` y `1012` quedan
reservados para incrementos posteriores. El mensaje máximo es 4096 bytes.
