# Realtime — ws

## Alcance

Controlador WebSocket de Drogon para P5a/P5d: handshake, cierre genérico,
mensajes técnicos, suscripciones por salón y reenvío de eventos.

## Puntos de entrada

- `ws_controller.h/.cpp`: ruta `/api/v1/realtime`, extracción de
  `Authorization`/`DPoP`, cierre `4401` sin detalle, rechazo de query string,
  `ping`/`pong`, `subscribe`/`unsubscribe` y errores de suscripción.
- `messages.h/.cpp`: parseo estricto del protocolo de texto de cliente.

## Límites

El upgrade HTTP lo completa Drogon antes de `handleNewConnection`; un handshake
inválido se cierra inmediatamente con 4401. `4403`, `4408` y `1012` quedan
reservados. El mensaje máximo es 4096 bytes y el máximo de salones suscritos por
conexión es 100. Los errores de mensaje o suscripción no cierran el WSS.
