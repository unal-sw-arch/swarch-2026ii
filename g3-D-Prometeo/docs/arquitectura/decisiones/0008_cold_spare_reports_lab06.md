# 0008 — Repuesto frío del servicio de reportes (Lab 6)

## Estado y autoridad

**Implementada en la rama `lab06-reliability`.** Aprobada por el equipo para la
Parte B del Laboratorio 6 (patrón Cold Spare, táctica Redundant Spare). La
guía del laboratorio está en
[`laboratory_06/README.md`](../../../laboratory_06/README.md). Las mediciones
de failover se registran en esa guía; esta decisión no las presupone.

## Contexto

`reports` es una sola instancia. Si su proceso cae, el administrador pierde las
métricas (`/api/v1/reports/*`) hasta que alguien lo reinicie: Compose no define
`restart:`. Los cobros no dependen de `reports`: `operation` solo publica
`order.closed` en RabbitMQ, que lo guarda en la cola durable
`prometeo.reports.operation.q` hasta que un consumidor lo confirma.

`reports` no guarda estado propio. Las ventas proyectadas viven en MongoDB
(`sales` con `_id` = id del pedido y `daily`), y el consumidor confirma cada
mensaje solo después de guardarlo, con upsert idempotente.

## Decisión

- **Patrón Cold Spare.** `reports-spare` es una segunda instancia del mismo
  build, con los mismos secretos, usuario y redes (`private_api`, `analytics`,
  `messaging`). Pertenece al perfil Compose `cold-spare` y se **crea apagada**
  (`docker compose create`): no corre, no consume CPU ni memoria y no atiende
  tráfico mientras el activo funciona.
- **Mismo nombre de red.** El repuesto se une a las tres redes con el alias
  `reports`, así que usa el certificado existente (SAN `reports`) y la ruta del
  gateway sin cambios de TLS ni de URL.
- **Gateway.** `/api/v1/reports` pasa al `upstream reports_pool` con
  `server reports:8080 resolve` (y `resolver 127.0.0.11 valid=10s`, el mismo de
  `operation`). Al arrancar el repuesto, NGINX lo encuentra al volver a resolver
  el nombre, sin reiniciarse.
- **Detector y disparador.** `laboratory_06/cold_spare/monitor.py` hace
  Ping/Echo a `/api/v1/reports/health` por el gateway cada 2 s. Tras 3 fallos
  seguidos de transporte, 502 o 504 ejecuta
  `docker compose --profile cold-spare up -d --no-deps --no-build --no-recreate reports-spare`
  y espera la primera respuesta 200. **Un 503 no dispara el failover**: indica
  que MongoDB no responde y el repuesto también respondería 503.
- **El monitor corre fuera del stack**, como herramienta del operador en el
  contenedor de `laboratory_05/environment/lab05-docker.sh`, para no dar el
  socket de Docker a ningún servicio de Compose.
- **Vuelta manual.** `monitor.py failback` arranca `reports`, espera 200 y
  detiene `reports-spare`. No hay vuelta automática.

No cambian rutas, contratos HTTP, eventos, esquema ni código C++.

## Consecuencias

- **Estado.** No hay que copiar estado al repuesto. Los `order.closed`
  publicados durante la ventana sin consumidor esperan en la cola durable
  (mensajes persistentes) y el repuesto los procesa al arrancar. El upsert por
  id evita duplicados si un mensaje se entrega dos veces.
- **Ventana sin reportes.** Detección (unos 6 s), arranque del contenedor y
  re-resolución DNS del gateway (hasta 10 s). Los cobros no se ven afectados.
- **Convivencia.** Si el activo y el repuesto corren a la vez (durante la
  vuelta manual), el DNS devuelve ambas IP y los dos consumen la misma cola
  compitiendo; el upsert mantiene el resultado correcto.
- **Riesgos nuevos.** El monitor es un componente crítico y necesita el socket
  de Docker, que da control total del daemon: solo debe usarse en máquinas de
  laboratorio. Si MongoDB y `reports` caen a la vez, el repuesto arranca pero
  responde 503.
- **Diferencia con la Parte A.** El reemplazo no es un reinicio del activo ni
  una réplica gestionada por un orquestador: es una instancia distinta, inactiva
  hasta que un detector externo la activa.

## Verificación

- `nginx -t` y las 17 pruebas de `api_gateway/tests/test_gateway.py`, incluida
  `test_reports_pool_resolves_cold_spare`, pasan en la etapa `config-test` sin
  `--add-host reports`.
- `scripts/local/test_compose.py::test_reports_cold_spare_is_inactive_and_mirrors_reports`
  comprueba que el repuesto refleja build, entorno, volúmenes, usuario y redes
  del activo, con el alias `reports`, sin puertos ni `restart`, y que no se
  renderiza sin el perfil `cold-spare`.
- Pruebas sin red de `laboratory_06/cold_spare/tests`: umbral, 503 ignorado,
  una sola activación, tiempo límite de restauración, resumen de la sonda y
  comparación PostgreSQL/MongoDB.
- Failover de punta a punta: ver la sección 8 de la guía del laboratorio.
