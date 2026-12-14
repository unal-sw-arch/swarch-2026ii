# RabbitMQ de laboratorio (P1)

## Alcance

Configuración del broker AMQP 0-9-1/TLS que usa el stack local de P1. Es una
**topología de laboratorio**, no un contrato de eventos ni una decisión de
negocio: los nombres, productores, consumidores, ACL y payloads definitivos
siguen pendientes en la [decisión 0004](../../docs/arquitectura/decisiones/0004_eventos_sesiones_y_operacion_minima.md).

- `rabbitmq.conf`: listeners, TLS e importación de definiciones.
- `definitions.json`: vhost, exchanges, colas y bindings iniciales.
- `enabled_plugins` (`[].`): desactiva todos los plugins, incluidos los que la
  imagen habilita por defecto.
- `entrypoint.sh`: wrapper que prepara la copia TLS con el usuario de la imagen.
- Este README: alcance y verificación.

El servicio `rabbitmq` de `docker-compose.yml` arranca **siempre** con el stack
habitual, sin profile. La imagen está fijada por digest:
`rabbitmq:4.4.1@sha256:aa82e78ca0dfa59f4eeb9e8086ac7b5c8e0b31a7bb978d948c6d32756802fb27`.

## Servicio y montajes

| Elemento | Valor |
|---|---|
| Datos | volumen nombrado `rabbitmq_data:/var/lib/rabbitmq` |
| Red | `messaging` con `internal: true` (sin salida a Internet), solo el broker; no usa `api`, `database` ni la red por defecto |
| Puertos al host | ninguno |
| Management | no se habilita el plugin ni el puerto 15672 |
| Plugins | `enabled_plugins` contiene `[].`; sin prometheus (15692) ni `management_agent`/`web_dispatch` |
| Hostname | `rabbitmq`, fijo, para que el estado del volumen sobreviva a recreaciones |
| Healthcheck | `rabbitmq-diagnostics -q ping`, cada 10 s, con `start_period` de 60 s |

Montajes read-only:

| Origen | Destino |
|---|---|
| `${PROMETEO_LOCAL_DIR}/tls/rabbitmq` | `/run/tls-in` |
| `infrastructure/rabbitmq/entrypoint.sh` | `/usr/local/bin/prometeo-rabbitmq-entrypoint.sh` |
| `infrastructure/rabbitmq/rabbitmq.conf` | `/etc/rabbitmq/rabbitmq.conf` |
| `infrastructure/rabbitmq/definitions.json` | `/etc/rabbitmq/definitions.json` |
| `infrastructure/rabbitmq/enabled_plugins` | `/etc/rabbitmq/enabled_plugins` |

El material TLS (`ca.crt`, `rabbitmq.crt`, `rabbitmq.key`) se monta en
`/run/tls-in` y **no se usa directamente**. El servicio declara como entrypoint
el wrapper versionado `entrypoint.sh` (0755): arranca como root —comportamiento
por defecto de la imagen antes de `gosu`—, crea `/run/tls/rabbitmq`, copia los
tres archivos, aplica `chown 999:999` y `chmod 0400` a la clave y `0444` a la CA
y al certificado, y termina con
`exec /usr/local/bin/docker-entrypoint.sh rabbitmq-server`.

El motivo es que Compose 5.8.0 no aplica `uid`/`gid`/`mode` a secrets de archivo
fuera de Swarm (quedan como bind mounts con el modo del host) y
`prepare_dev.py` genera el material `0600` del UID del host, mientras el
servidor corre como `999:999`. Con el wrapper no hay secrets, no se cambian
permisos del host y el material sigue sin versionarse. No se publica ningún
puerto: los consumidores deben estar en la red `messaging`.

## Listeners y TLS

- Único listener de clientes: TLS en `5671` (`listeners.ssl.default`).
- TCP plano deshabilitado: `listeners.tcp = none` (AMQP 5672 no escucha).
- TLS 1.2 y 1.3 únicamente.
- Sin mTLS: `ssl_options.verify = verify_none` y
  `ssl_options.fail_if_no_peer_cert = false`. El cliente no presenta
  certificado; la autenticación AMQP es por usuario/contraseña (ver abajo).
- El certificado y la clave se leen de `/run/tls/rabbitmq/` (copia preparada por
  el wrapper); la CA se usa como `cacertfile`.
- `enabled_plugins` se monta read-only con el contenido exacto `[].`: no se
  activan `rabbitmq_prometheus` (15692), `rabbitmq_management`,
  `management_agent` ni `web_dispatch`. La imagen oficial habilita prometheus
  por defecto, por eso el archivo es explícito.
- El puerto `25672` es el listener interno de distribución Erlang para la CLI de
  RabbitMQ (`rabbitmqctl`/`rabbitmq-diagnostics`) y el clustering; solo existe
  dentro del contenedor, no se publica al host y no es un canal de clientes.

Las claves de configuración anteriores están verificadas contra la documentación
de RabbitMQ 4.4 (`configure`, `ssl` y `definitions`), no inferidas.

## Definiciones importadas

`rabbitmq.conf` importa el JSON al arrancar con las claves de la versión 4.4:

```text
definitions.import_backend = local_filesystem
definitions.local.path = /etc/rabbitmq/definitions.json
```

No requiere el plugin de management. Si el nodo está vacío, la importación no
crea el vhost `/` ni el usuario `guest`; el archivo **no declara usuarios**, así
que el provisionador es quien debe crear usuarios, permisos y ACL. No hay
credenciales ni secretos en este directorio.

Topología de laboratorio:

| Tipo | Nombre | Detalle |
|---|---|---|
| vhost | `prometeo-p1-lab` | único vhost del archivo |
| exchange topic durable | `prometeo.p1.lab.topic` | binding `p1.smoke` |
| cola classic durable | `prometeo.p1.lab.smoke` | recibe `p1.smoke` |
| exchange direct durable | `prometeo.p1.lab.rpc.request` | binding `p1.rpc.request` |
| cola classic durable | `prometeo.p1.lab.rpc.request.q` | recibe `p1.rpc.request` |
| exchange direct durable | `prometeo.p1.lab.rpc.reply` | binding `p1.rpc.reply` |
| cola classic durable | `prometeo.p1.lab.rpc.reply.q` | recibe `p1.rpc.reply` |

Sin DLQ/DLX, TTL, políticas, cuarentena ni colas quorum, y sin límites de
mensaje, cola o prefetch: se conservan los valores por defecto del broker. El
JSON está ordenado por claves para que el diff sea estable.

`operation_definitions.json` es el archivo aditivo del laboratorio de operación,
importado por `scripts/local/provision_operation_amqp.py`, no por el arranque
del broker. Declara en `prometeo-operation-lab` el exchange topic durable
`prometeo.catalog.events`, la cola durable `prometeo.operation.catalog.q` y el
binding `prometeo.catalog.product`; el publicador de catálogo y el consumidor de
operación se aprovisionan con ACL separadas. Tampoco contiene usuarios,
contraseñas ni políticas.

## Verificación

Sin contenedores (contrato de archivos y Compose renderizado):

```sh
python3 -B -m unittest scripts.local.test_compose -v
docker compose --env-file .local/dev.env config --quiet
```

Con el stack arrancado por el operador (esta tarea no inicia contenedores ni
descarga imágenes):

```sh
docker compose --env-file .local/dev.env ps rabbitmq
docker compose --env-file .local/dev.env exec rabbitmq rabbitmq-diagnostics -q ping
docker compose --env-file .local/dev.env exec rabbitmq rabbitmq-diagnostics listeners
```

`listeners` debe mostrar un listener `amqp/ssl` en 5671 y ninguno `amqp` en
5672; no debe existir 15672. Para comprobar la topología importada:

```sh
docker compose --env-file .local/dev.env exec rabbitmq rabbitmqctl list_vhosts
docker compose --env-file .local/dev.env exec rabbitmq rabbitmqctl list_exchanges -p prometeo-p1-lab
docker compose --env-file .local/dev.env exec rabbitmq rabbitmqctl list_queues -p prometeo-p1-lab name type durable
```

## Límites conocidos

- El healthcheck solo prueba que el nodo responde a diagnóstico local; no
  valida TLS, autenticación, publicación ni consumo.
- No hay puertos host ni management, así que no se puede abrir `localhost:15672`
  ni conectar un cliente AMQP desde fuera de la red `messaging`.
- En la aceptación real con el proyecto aislado el broker arrancó **healthy**:
  `5671` con TLS operativo, `5672` y `15672` cerrados, sin puertos publicados
  al host, con prometheus y management deshabilitados, y el reinicio del
  contenedor propio conservó la topología y las ACL. La red `messaging` es
  `internal: true`, por lo que el broker y sus clientes no dependen de salida a
  Internet.
- Siguen sin probarse la durabilidad ante borrado del volumen, las garantías de
  entrega (ACK, reintentos, idempotencia) y los contratos de eventos; este
  broker de laboratorio no los promete.
