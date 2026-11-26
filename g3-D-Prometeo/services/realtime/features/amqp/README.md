# Realtime — amqp

## Alcance

Transporte AMQP 0-9-1/TLS compartido, enlace de consumidor y política de
reconexión. No conoce reglas de negocio, topología de exchanges ni permisos.

## Puntos de entrada

- `transport.h/.cpp`: una conexión TLS con verificación de CA y hostname, un
  canal, timeouts técnicos de 5 s, `consume`/`ack` y `publish` confirmado.
  Cualquier error de transporte lanza; no reintenta por sí mismo.
- `consumer_link.h/.cpp`: interfaz `ConsumerLink` inyectable y enlace real
  `AmqpConsumerLink` (canal abierto y prefetch 1). Declarar cola/binding es
  opcional: los eventos de operación lo hacen y las revocaciones consumen una
  cola preprovisionada.
- `backoff.h/.cpp`: backoff exponencial acotado (1, 2, 4, 8, 16, 30 s…) y
  `wait_for_reconnect`, que respeta `std::stop_token`. Reloj y espera son
  inyectables para probar sin sleeps reales.

## Límites

- La reconexión es local a cada consumidor y no promete entrega, orden ni
  exactly-once.
- El transporte valida la configuración sin efectos de red y nunca incluye
  credenciales en los errores.
- No hay topología de producción, DLQ ni outbox en esta feature.
