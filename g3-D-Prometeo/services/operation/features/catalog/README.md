# Feature proyección de catálogo (operación)

- `domain`: parser estricto de `product.upserted` del contrato de pedidos.
- `projection`: puerto `CatalogProjection` y upsert idempotente PostgreSQL en
  `public.catalog_products`.
- `amqp_consumer`: hilo propio, TLS verificado, prefetch 1, ack manual y
  reconexión con backoff 1–30 s. Consume la cola ya provisionada
  `prometeo.operation.catalog.q` del vhost `prometeo-operation-lab`; no declara
  exchange, cola ni binding.

Un mensaje mal formado se ack y se descarta. Si la base falla durante el upsert
el mensaje no se ack; al cerrarse el canal vuelve a la cola. Sin configuración
RabbitMQ el consumidor no arranca: la proyección queda vacía y añadir líneas
responde 422 `PRODUCT_UNAVAILABLE`, mientras HTTPS sigue operativo. Un broker
caído no impide el arranque del servicio.
