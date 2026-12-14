# 0007 — Balanceo de carga del servicio de operación (Lab 5)

## Estado y autoridad

**Implementada en la rama `lab05-performance-and-scalability` y medida antes y
después el 2026-12-09.** Aprobada por el equipo para el Laboratorio 5
(patrón Load Balancer, escenario de calidad 1). La guía del laboratorio está en
[`laboratory_05/README.md`](../../../laboratory_05/README.md).

## Contexto

`operation` atiende todas las escrituras de pedidos con un solo proceso:
2 hilos de Drogon, un `WorkerPool(2, 32)` y como máximo 256 conexiones
(`services/operation/main.cpp`). Si la cola de 32 tareas se llena, responde
503 `DATABASE_UNAVAILABLE`. El escenario de calidad 1 pide atender 500 usuarios
concurrentes con p95 de 500 ms o menos, al menos 100 peticiones/s exitosas y
menos de 1 % de errores.

## Decisión

- `operation` se despliega con `deploy.replicas: ${OPERATION_REPLICAS:-3}` en
  `docker-compose.yml`. `OPERATION_REPLICAS=1` reproduce la topología anterior.
- El gateway NGINX encamina `/api/v1/operation` al `upstream operation_pool`:
  - `least_conn`, porque el costo de las peticiones varía mucho (un cobro
    bloquea filas más tiempo que una lectura) y round-robin repartiría igual
    peticiones de duración distinta. `ip_hash` no sirve: todas las peticiones
    de JMeter, o de las tablets detrás de un AP con NAT, saldrían de pocas IP.
  - `server operation:8080 resolve` con `resolver 127.0.0.11 valid=10s`: el DNS
    de Docker devuelve una IP por réplica y NGINX vuelve a consultarlo, así que
    una réplica recreada entra al pool sin reiniciar el gateway.
  - Health check pasivo `max_fails=2 fail_timeout=10s`. NGINX open source no
    tiene health checks activos.
  - Sin reenvío de POST: se conserva el `proxy_next_upstream` por defecto, que
    no reintenta peticiones no idempotentes ya enviadas. Un fallo no duplica
    pedidos ni pagos.
  - Sin `keepalive` hacia las réplicas, igual que antes, para que la medición
    antes/después cambie una sola variable.
- `proxy_ssl_name operation` no cambia: las réplicas comparten el certificado
  con SAN `operation`, así que se mantiene la verificación TLS.
- El access log añade `upstream` (`$upstream_addr`) para comprobar el reparto.

No cambian rutas, contratos HTTP, eventos ni esquema de base de datos.

## Consecuencias

- **Estado compartido:** las réplicas no guardan estado propio de petición. El
  replay DPoP está en `public.dpop_replays` de `prometeo_operation`, así que una
  prueba usada en una réplica se rechaza en las demás.
- **PostgreSQL sigue siendo una sola instancia** y las réplicas comparten la CPU
  del servidor. Si el cuello de botella es la base o el host, el balanceo mejora
  poco.
- **Consumidores RabbitMQ:** cada réplica abre sus consumidores. Las colas de
  catálogo y de permisos pasan a tener 3 consumidores que se reparten los
  mensajes (competing consumers).
  - Permisos (petición/respuesta) no se ve afectado: cualquier réplica responde
    leyendo la misma base.
  - Catálogo: la proyección de productos no compara versiones. Dos cambios
    seguidos del mismo producto, procesados por réplicas distintas, podrían
    aplicarse en desorden. **Limitación aceptada para el laboratorio**; nadie
    edita el catálogo durante las pruebas. Corregirla exige cambiar código C++.
- **Eventos de pedidos:** dos réplicas pueden publicar eventos del mismo salón
  en desorden. El cliente operativo ya lo tolera
  (`orders_controller.dart`): un evento con versión antigua se ignora y un hueco
  de versión fuerza recargar el snapshot por HTTPS. El efecto es más recargas,
  no datos incorrectos.
- Más réplicas consumen más memoria y conexiones a PostgreSQL.

## Verificación

- `nginx -t` y las 16 pruebas de `api_gateway/tests/test_gateway.py` pasan sobre
  la imagen `nginx:1.28-alpine`, incluida `test_operation_pool_balances_replicas`.
- `docker compose config` resuelve `replicas: 3` por defecto y `1` con
  `OPERATION_REPLICAS=1`.
- Con el stack completo (2026-12-08): 3 réplicas `healthy`; la prueba de humo
  `laboratory_05/smoke_load_balancer.py` completa 30/30 ciclos con reparto
  31/31/31 en el campo `upstream`; con una réplica detenida no hay errores ni
  tráfico hacia ella, y al arrancarla vuelve al pool sin reiniciar el gateway.
  `OPERATION_REPLICAS=1` envía todo a una IP. Detalle en
  [`laboratory_05/README.md`](../../../laboratory_05/README.md#54-verificación-funcional).
- Medición comparada (2026-12-09, 1 frente a 3 réplicas): la rodilla pasa de
  antes de 50 usuarios a entre 50 y 200. Con una réplica, 50 usuarios dan 91,6 %
  de respuestas 503 y 33,7 peticiones exitosas por segundo; con tres, 0,00 % de
  errores y 73,7 peticiones por segundo. El límite se desplaza de la CPU de
  `operation` a PostgreSQL y a la CPU del host. Tabla y gráficos en la
  [sección 8](../../../laboratory_05/README.md#8-results).
- Entrega WSS con varias réplicas: `laboratory_05/environment/smoke_realtime.py`
  completó 30/30 pedidos con `order.created`, `order.item_added` y
  `order.closed`, con reparto 29/32/29 entre las tres réplicas. No verificado:
  el cliente Flutter real en tablets contra el stack de mediciones.
