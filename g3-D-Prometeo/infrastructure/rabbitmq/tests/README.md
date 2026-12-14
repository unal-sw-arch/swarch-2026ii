# Arnés de aceptación aislado de P1 (broker RabbitMQ)

Verifica el **transporte y la configuración de laboratorio** del broker de
`infrastructure/rabbitmq/` sobre recursos nuevos por corrida. No valida reglas
de negocio ni contratos de eventos: la
[decisión 0004](../../../docs/arquitectura/decisiones/0004_eventos_sesiones_y_operacion_minima.md)
mantiene pendientes topología definitiva, nombres de eventos, payloads,
correlación/timeouts, confirmaciones y fallos.

## Qué prueba

Fase (a) — transporte, desde un contenedor de la red del proyecto:

- TLS con la CA preparada y `server_hostname=rabbitmq`; versión negociada
  TLS 1.2 o 1.3.
- TLS 1.0 y 1.1 no completan handshake.
- CA ajena (almacén público del sistema) rechazada.
- Hostname distinto de `rabbitmq` rechazado.
- Puertos 5672 (AMQP plano) y 15672 (management) cerrados en la red.
- Contraseña inválida, vhost inexistente y usuario `guest` rechazados.

Fase (b) — AMQP y ACL:

- `client` publica en `prometeo.p1.lab.topic` con routing key `p1.smoke` y
  `worker` consume de `prometeo.p1.lab.smoke`.
- Petición/respuesta por exchanges direct `rpc.request`/`rpc.reply` con
  `correlation_id` conservado y `reply_to` en la petición.
- Negativos cruzados para **ambos** usuarios: escritura, lectura y
  `configure` denegados con cierre 403 del broker.

Fase (c) — antes de reiniciar:

- `client` publica un marcador JSON con `delivery_mode=2` en el exchange topic.
- El orquestador captura topología, usuarios y ACL con `rabbitmqctl`.
- No se declara topología: los usuarios de laboratorio tienen `configure=^$`.

Fase (d) — después de reiniciar **solo** el contenedor de esta corrida:

- El marcador se consume de la cola durable y conserva `delivery_mode=2`.
- Topología, usuarios, ACL y bindings comparados antes/después: iguales.
- Una denegación ACL y una ruta positiva siguen funcionando.

## Detalle verificado: `basic_publish` es asíncrono

`basic_publish` devuelve antes de que el broker evalúe la ACL. Una escritura
denegada **no** lanza en la llamada: el broker cierra el canal con 403 y el
error aparece al forzar E/S (`process_data_events`). Las pruebas afirman
explícitamente ese orden (`returned_while_open`) para no confundir una entrega
aceptada con una denegación diferida. No se usan confirms ni `mandatory`; por
tanto el éxito de publicación solo prueba que el broker aceptó el frame.

## Oráculo de denegación ACL

Una denegación solo se acepta si el **broker cierra el canal** con
`reply_code=403` y texto `ACCESS_REFUSED`. El oráculo comprueba el tipo de
cierre, el código y el texto; no usa valores por defecto. Un cierre iniciado por
el cliente, un `ChannelWrongStateError` local o un cierre de conexión hacen
fallar la prueba. Publicar sin forzar E/S no es una denegación: el canal sigue
abierto y el oráculo lo rechaza; una prueba dedicada demuestra ese falso
positivo. `ChannelWrongStateError` ya no figura entre los errores aceptados.

## Comandos

Requisitos: Linux nativo con UID/GID distintos de cero, Python 3 estándar con
`openssl` en PATH, Docker Engine con Compose, la imagen local
`python:3.11-slim` y acceso a PyPI para instalar `pika==1.5.0` al construir la
imagen de pruebas. No se instalan paquetes en el host.

Suite unitaria pura (sin Docker, sin broker; las de integración se omiten):

```sh
python3 -B -m unittest discover -s infrastructure/rabbitmq/tests -p 'test_*.py'
```

Arnés completo (deja recursos para revisión):

```sh
python3 -B scripts/local/run_rabbitmq_tests.py
```

Arnés completo y limpieza de **esta** corrida al terminar:

```sh
python3 -B scripts/local/run_rabbitmq_tests.py --cleanup
```

El manifiesto saneado queda en
`/tmp/opencode/p1-rabbitmq-<run_id>/manifest.json` con proyecto, directorio,
IDs de contenedor, imágenes/digests, códigos de salida por fase, diferencias de
topología y nombres de red/volumen. No contiene contraseñas: las claves
sensibles y cualquier token hexadecimal de 32 caracteres se sustituyen por
`<oculto>`.

### Integración opcional del provisionador

`scripts/local/test_provision_rabbitmq.py` contiene una prueba de integración
que escribe usuarios/ACL reales. Además de `PROMETEO_RABBITMQ_IT=1`, exige como
variables **obligatorias**:

```text
PROMETEO_RABBITMQ_IT_LOCAL_DIR=/tmp/opencode/p1-rabbitmq-<run_id>
PROMETEO_RABBITMQ_IT_PROJECT_NAME=prometeo-p1-<run_id>
```

El directorio debe terminar en `p1-rabbitmq-<run_id>` y contener `dev.env`,
`rabbitmq/credentials.env` y el marcador `.harness.json` con el mismo `run_id` y
`project`; el proyecto debe ser `prometeo-p1-<mismo run_id>`. Si faltan ambas
variables, la prueba se omite; si el par no coincide, apunta a `.local/`, a un
proyecto compartido o el marcador no corresponde, **falla**. Nunca usa
`.local/` por defecto.

## Aislamiento por corrida

- `run_id` aleatorio de 10 hex; proyecto Compose `prometeo-p1-<run_id>` pasado
  con `--project-name` en cada orden.
- `PROMETEO_LOCAL_DIR` propio: `/tmp/opencode/p1-rabbitmq-<run_id>` con `0700`.
  El runner quita del entorno heredado `PROMETEO_*`, `POSTGRES_*`, `PUBLIC_*`,
  `JWT_*`, `DPOP_*` y `COMPOSE_*` para que el shell no desvíe rutas ni proyecto.
- Solo se levanta `rabbitmq` con `up -d --no-deps rabbitmq`; el resto del stack
  no arranca. Red `<proyecto>_messaging`, volumen `<proyecto>_rabbitmq_data` e
  imagen `<proyecto>-tests` son exclusivos.
- Ningún `ports`: el broker y las pruebas de integración se comunican solo por
  la red del proyecto (`rabbitmq:5671`).
- No se toca `.local/`, ni
  `/tmp/opencode/catalog-flutter-e2e-6ms5fffj`, ni contenedores/volúmenes de
  otros proyectos o corridas anteriores.
- Las pruebas corren con `--user <uid>:<gid>`, `--read-only`, `/tmp` tmpfs y
  montajes read-only de la CA y `credentials.env` (0600). La contraseña nunca
  viaja en argumentos de proceso.

El arnés **no depende de que la red sea no-internal**: usa la red
`<proyecto>_messaging` del Compose, que ya está marcada `internal: true`. El
contenedor de pruebas solo necesita hablar con `rabbitmq:5671` dentro de la
misma red; no requiere salida a Internet, puertos host ni servicios externos.
La construcción de la imagen y la instalación de `pika` ocurren antes de unirse
a esa red. No se modifica `docker-compose.yml` desde el arnés.

## Limpieza

Por defecto no se limpia nada: el contenedor, la red, el volumen y el
directorio quedan para que el coordinador los revise. `--cleanup` exige el
marcador `.harness.json` de la corrida y ejecuta, imprimiendo cada paso:

1. `docker compose ... --project-name prometeo-p1-<run_id> down --volumes
   --remove-orphans` (solo ese proyecto);
2. `docker image rm prometeo-p1-<run_id>-tests`;
3. eliminación de `/tmp/opencode/p1-rabbitmq-<run_id>`.

Nunca se ejecuta `down -v` sin `--project-name` ni sobre un proyecto ajeno.

## Límites de interpretación

- Los negativos de TLS 1.0/1.1 prueban que no se establece canal. Parte del
  rechazo puede originarse en el OpenSSL del cliente, que no ofrece versiones
  obsoletas; no se inspecciona el servidor con un cliente legado real.
- "Puerto cerrado" significa inalcanzable desde la red del proyecto; no se
  afirma nada sobre firewalls del host ni sobre otros oyentes.
- La CA ajena se representa con el almacén público del sistema operativo del
  contenedor; no se genera una CA extranjera adicional.
- El marcador demuestra supervivencia a un `docker restart` ordenado del mismo
  contenedor con el mismo volumen nombrado. **No** demuestra durabilidad ante
  borrado del volumen, caída del nodo, clusterización, confirmaciones de
  publicación ni entrega exactamente una vez.
- La comparación de ACL usa la salida de `rabbitmqctl`, no el plugin de
  management (deshabilitado). Que la ACL siga igual y una denegación funcione no
  prueba la matriz completa de permisos.
- Provisionar es de laboratorio: `prometeo_p1_client`/`prometeo_p1_worker`,
  `guest` eliminado y vhost `prometeo-p1-lab`. No es un contrato de producción.
- No se añaden límites de mensaje/cola, TTL, DLQ, outbox, políticas ni
  idempotencia; tampoco se usa management, Prometheus ni puertos host.
- Quedan fuera: contratos de negocio, entrega garantizada, exactly-once,
  realtime/WSS, sesiones, autenticación de usuarios finales, migraciones y
  respaldo.

## Archivos

- `Dockerfile`, `requirements.txt`: imagen no root `python:3.11-slim` con
  `pika==1.5.0`, sin secretos.
- `rabbitmq_test_support.py`: configuración, credenciales, saneado, snapshots y
  utilidades AMQP compartidas.
- `test_rabbitmq_transport.py`: unitarias del arnés y fase (a).
- `test_rabbitmq_amqp.py`: unitarias de snapshots/credenciales/oráculo y fase (b).
- `test_rabbitmq_before_restart.py`: fase (c).
- `test_rabbitmq_after_restart.py`: fase (d).
- `scripts/local/rabbitmq_test_resources.py`: orquestación y limpieza.
- `scripts/local/run_rabbitmq_tests.py`: entrada única del arnés.

## Evidencia de la corrida de aceptación

Corrida real del 2026-11-25, sin `--cleanup` para revisión:

| Elemento | Valor |
|---|---|
| Proyecto Compose | `prometeo-p1-8765f99a7a` |
| `PROMETEO_LOCAL_DIR` | `/tmp/opencode/p1-rabbitmq-8765f99a7a` (0700) |
| Contenedor | `prometeo-p1-8765f99a7a-rabbitmq-1` (`beb1ecc2945c…`) |
| Imagen de pruebas | `prometeo-p1-8765f99a7a-tests` (`sha256:07574560…`) |
| Red / volumen | `prometeo-p1-8765f99a7a_messaging` / `prometeo-p1-8765f99a7a_rabbitmq_data` |
| Manifiesto | `/tmp/opencode/p1-rabbitmq-8765f99a7a/manifest.json` |
| Log completo | `/tmp/opencode/p1-rabbitmq-acceptance-final.log` |

Resultados de la corrida original: suite unitaria `42 tests OK (25 skipped)`;
corrida completa con código 0. Fase (a) `20 tests OK`, fase (b) `17 tests OK`,
fase (c) `1 test OK`, fase (d) `4 tests OK`; topología, usuarios y ACL idénticos
antes/después; el marcador persistente se consumió tras el reinicio. El
manifiesto no contiene las contraseñas y no se publicó ningún puerto host.

### Revisión del oráculo ACL (sin contenedores)

Tras endurecer el oráculo, la suite unitaria se ejecutó de nuevo sin broker ni
contenedores, con estas variables de integración sin definir:

```text
infrastructure/rabbitmq/tests: 48 tests OK (28 skipped)   exit 0
scripts/local:                 81 tests OK (1 skipped)    exit 0
```

Logs: `/tmp/opencode/p1-rabbitmq-review-unit.log` y
`/tmp/opencode/p1-rabbitmq-review-scripts-local.log`. La prueba de integración
del provisionador se omitió porque `PROMETEO_RABBITMQ_IT` no estaba definida.
La corrida completa **no se reejecutó** en esta revisión por indicación expresa;
queda pendiente revalidar las fases (b) y (d) con el oráculo endurecido antes de
volver a declarar la aceptación. Los recursos conservados de la corrida
histórica no se tocaron. El Compose actual marca `messaging` como
`internal: true`; esa modificación es ajena a esta revisión y el arnés no la
necesita desactivada, pero la compatibilidad con la red interna tampoco se
reejecutó por la misma indicación de no levantar contenedores.
