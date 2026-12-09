# 0005 — Broker RabbitMQ aislado de laboratorio (P1)

## Estado y autoridad

**Implementado y aceptado en la corrida real del 2026-11-25; los cambios siguen
sin commit.** Esta decisión registra cómo se concretó la parte P1 del
[plan de reanudación](../../desarrollo/incrementos_tiempo_real_operacion.md) y
qué evidencia la respalda. No sustituye a la
[decisión 0004](0004_eventos_sesiones_y_operacion_minima.md), que sigue siendo
la fuente de las reglas de comunicación interservicio: 0004 aprobó RabbitMQ
estricto, pero dejó abiertos imagen, topología, ACL, credenciales y límites.
Aquí se fija solo la **topología de laboratorio** necesaria para probar el
transporte y el aislamiento. El estado global de 0004 («NO implementadas»)
describe el momento de su aprobación; 0005 registra que P1 ya se ejecutó y que
el resto de 0004 sigue pendiente.

La aprobación de P1 permite los archivos de infraestructura y pruebas del
incremento, no productores de catálogo ni contratos de eventos. Cumple el
requisito [RNF-016](../../requisitos/no_funcionales.md#rnf-016-broker-local-amqp-0-9-1tls-aislado)
y **no completa** [RNF-003](../../requisitos/no_funcionales.md#rnf-003-eventos-entre-dominios)
ni [RNF-012](../../requisitos/no_funcionales.md#rnf-012-canales-exclusivos-de-comunicación).
El hash se consulta después de la revisión y el commit del coordinador; no se
inserta en este documento para evitar una referencia circular.

## Contexto

La arquitectura objetivo exige que toda comunicación entre servicios use
RabbitMQ, AMQP 0-9-1 sobre TLS y sin mTLS, incluida la petición/respuesta. Antes
de implementar sesiones, operación o tiempo real hacía falta un broker que
pudiera arrancar aislado, validarse y quedar disponible para los incrementos
siguientes sin abrir puertos al host ni mezclarse con recursos de otras
pruebas.

Términos usados en esta decisión, en lenguaje llano:

- **vhost**: espacio de nombres aislado dentro del broker; separa exchanges,
  colas, usuarios y permisos. Un cliente de un vhost no ve los recursos de otro.
- **exchange**: punto de entrada de una publicación; recibe el mensaje y decide
  a qué colas encaminarlo.
- **cola**: almacén temporal donde esperan los mensajes hasta que un consumidor
  los lee.
- **binding**: regla que une un exchange con una cola.
- **routing key**: etiqueta que pone el publicador; el binding decide si esa
  etiqueta coincide y el mensaje llega a la cola.

Estas nociones describen la mecánica del broker, no un contrato de eventos
aprobado. Nombres, payloads, productores, consumidores, garantías y evolución
siguen pendientes.

## Decisión

### Servicio, aislamiento y persistencia

- Se añade el servicio `rabbitmq` a `docker-compose.yml`, sin `profiles`: arranca
  **siempre** con el stack local habitual.
- Imagen fijada por digest, no por etiqueta móvil:
  `rabbitmq:4.4.1@sha256:aa82e78ca0dfa59f4eeb9e8086ac7b5c8e0b31a7bb978d948c6d32756802fb27`.
- Hostname fijo `rabbitmq` para que el estado del volumen nombrado sobreviva a
  recreaciones.
- Datos en el volumen nombrado `rabbitmq_data`; el broker usa únicamente la red
  `messaging`, exclusiva para él.
- **Cero puertos publicados al host.** El broker no es accesible desde fuera de
  la red `messaging`.
- La CLI interna de Erlang escucha en `25672` dentro del contenedor; no se
  publica y no es un canal de clientes.

### TLS sin mTLS

- Un único listener de clientes: AMQP sobre TLS en `5671`
  (`listeners.ssl.default`).
- `listeners.tcp = none`: AMQP plano en `5672` no escucha. El puerto `15672` de
  management tampoco se abre.
- Solo TLS 1.2 y 1.3.
- Sin mTLS: `ssl_options.verify = verify_none` y
  `ssl_options.fail_if_no_peer_cert = false`. La autenticación es por
  usuario/contraseña AMQP.
- Se reutiliza la CA de desarrollo existente. El servidor usa un certificado EC
  P-256 con SAN únicamente `DNS:rabbitmq`, EKU `serverAuth` y KU
  `digitalSignature`. En el host, los directorios quedan `0700` y los archivos
  `0600`; la CA privada no se monta en el contenedor.
- `enabled_plugins` contiene `[].`: se desactivan todos los plugins de la
  imagen, incluidos management, Prometheus, `management_agent` y
  `web_dispatch`.

El material TLS no se monta directamente en la ruta que lee el servidor. El
entrypoint versionado `infrastructure/rabbitmq/entrypoint.sh` copia
`ca.crt`, `rabbitmq.crt` y `rabbitmq.key` desde `/run/tls-in` a
`/run/tls/rabbitmq`, aplica propietario `999:999` y modos `0400`/`0444`, y
después arranca el entrypoint de la imagen.

Este wrapper corrige un **fallo real observado**: Compose no aplica
`uid`/`gid`/`mode` a secrets de archivo fuera de Swarm, por lo que el broker
recibía binds con el propietario y modo del host y no podía leer el material. Con
la copia interna no se cambian permisos del host, no se versionan secretos y el
servidor sigue ejecutándose como `999:999`.

### Topología de laboratorio importada

`definitions.json` se importa al arrancar con el backend de fichero local, sin
necesitar management:

| Tipo | Nombre | Detalle |
|---|---|---|
| vhost | `prometeo-p1-lab` | único vhost del archivo |
| exchange topic durable | `prometeo.p1.lab.topic` | binding `p1.smoke` |
| cola classic durable | `prometeo.p1.lab.smoke` | recibe `p1.smoke` |
| exchange direct durable | `prometeo.p1.lab.rpc.request` | binding `p1.rpc.request` |
| cola classic durable | `prometeo.p1.lab.rpc.request.q` | recibe `p1.rpc.request` |
| exchange direct durable | `prometeo.p1.lab.rpc.reply` | binding `p1.rpc.reply` |
| cola classic durable | `prometeo.p1.lab.rpc.reply.q` | recibe `p1.rpc.reply` |

El archivo **no declara usuarios** ni credenciales. Tampoco define DLQ/DLX, TTL,
políticas, cuarentena, colas quorum, outbox ni límites de mensaje, cola o
prefetch: se conservan los valores por defecto del broker y **no son contrato
aprobado**. La importación no crea el vhost `/` ni el usuario `guest` en un nodo
vacío.

### Usuarios, ACL y provisión idempotente

`scripts/local/provision_rabbitmq.py` crea el vhost y dos usuarios de
laboratorio **sin tags**, fija permisos exactos y elimina `guest`. No toca otros
vhosts, usuarios, colas o políticas.

| Usuario | configure | write | read |
|---|---|---|---|
| `prometeo_p1_client` | `^$` | `^(prometeo\.p1\.lab\.topic\|prometeo\.p1\.lab\.rpc\.request)$` | `^prometeo\.p1\.lab\.rpc\.reply\.q$` |
| `prometeo_p1_worker` | `^$` | `^prometeo\.p1\.lab\.rpc\.reply$` | `^(prometeo\.p1\.lab\.smoke\|prometeo\.p1\.lab\.rpc\.request\.q)$` |

Las contraseñas se generan en `.local/rabbitmq/credentials.env` con permisos
`0600`, no se imprimen ni se incluyen en el manifiesto. El provisionador lee
secretos y los envía al contenedor por entrada estándar, no como argumentos de
proceso. Admite `--dry-run` y `--check`, es idempotente y usa códigos de salida
`0` correcto, `2` configuración/argumentos, `3` credenciales, `4` broker y `5`
diferencias detectadas por `--check`.

## Evidencia de aceptación

Resultados de la corrida real registrada por la implementación y el
coordinador; el worker documental no los reejecutó:

| Comprobación | Resultado |
|---|---|
| Suite `scripts/local` | 76 OK, con 1 omisión antes de la provisión real |
| `test_compose` | 23/23 |
| Unitarias del provisionador | 19 OK + 1 omitida |
| Provisión real con `--check` | Sin diferencias; repetición idempotente |
| Sonda AMQP manual | 12/12 |
| Unitarias del arnés `infrastructure/rabbitmq/tests` | 42 OK, 25 omitidas |
| Arnés `run_rabbitmq_tests.py` | Exit 0; fases transporte, AMQP, antes y después de reinicio |
| Reinicio | Solo el contenedor propio; marcador persistente; topología y ACL idénticas antes/después |
| Aislamiento | Sin puertos host; sin secretos en manifiesto ni logs |

El arnés levanta recursos nuevos por corrida y no reutiliza `.local/` ni
proyectos anteriores. La evidencia detallada, comandos y manifiesto están en
[`infrastructure/rabbitmq/WORK_LOG.md`](../../../infrastructure/rabbitmq/WORK_LOG.md)
y en [`infrastructure/rabbitmq/tests/README.md`](../../../infrastructure/rabbitmq/tests/README.md).

Recursos conservados de la aceptación, que **no deben tocarse**:

- Proyecto Compose `prometeo-p1-8765f99a7a`.
- Directorio `/tmp/opencode/p1-rabbitmq-8765f99a7a` y su `manifest.json`.
- Contenedor `prometeo-p1-8765f99a7a-rabbitmq-1`, red y volumen homónimos.
- Imagen de pruebas `prometeo-p1-8765f99a7a-tests`.
- Proyecto previo `p1acc7f3d6f` con su volumen conservado.
- Manifiesto histórico `/tmp/opencode/catalog-flutter-e2e-6ms5fffj/manifest.json`.

## Consecuencias

- El stack local dispone de un broker AMQP/TLS aislado, listo para que los
  incrementos posteriores añadan consumidores y productores con contratos
  aprobados.
- La topología y las ACL actuales son de laboratorio; no autorizan a los
  servicios a declarar colas ni a asumir nombres definitivos.
- La provisión es repetible y falla de forma explícita ante credenciales,
  configuración, broker o diferencias, sin imprimir secretos.
- RNF-016 queda implementado y aceptado. RNF-003 (eventos catálogo→operación) y
  RNF-012 (canales exclusivos completos, WSS incluido) siguen pendientes.
- La periodicidad de 30 segundos de 0004 sigue siendo una comprobación
  periódica, no una garantía de latencia máxima. Outbox continúa siendo solo
  una mejora futura.

## Límites

- No demuestra entrega garantizada, exactly-once, confirmaciones de publicación,
  outbox, DLQ, TTL ni durabilidad ante borrado del volumen o caída del nodo. El
  marcador solo acredita supervivencia a un reinicio ordenado con el mismo
  volumen.
- No demuestra contratos de sesiones, permisos ni tiempo real; esos servicios no
  existen todavía.
- TLS 1.0/1.1 no completan handshake en la prueba, pero parte del rechazo puede
  deberse a que el cliente OpenSSL moderno no ofrece esas versiones. No se
  inspeccionó el servidor con un cliente legado externo.
- La CA ajena se representa con el almacén público del sistema del contenedor,
  no con una CA extranjera generada aparte.
- Prefetch, límites de cola y de mensaje quedan en los valores por defecto y no
  son un contrato aprobado.
- Sin management ni puertos host no hay UI ni acceso AMQP desde el exterior de
  la red `messaging`; el healthcheck solo prueba que el nodo responde a
  diagnóstico local.
- La topología de laboratorio no define productores, consumidores, ACK,
  correlación, timeouts, reintentos, idempotencia ni compatibilidad de eventos.

## Pendientes

1. Revisión del coordinador y commit local de P1; el hash se obtiene después y
   no se fija aquí.
2. Proponer P2 (sesiones en identidad) con archivos, contrato, aceptación y
   división en commits, sin implementarlo todavía.
3. Cerrar la topología definitiva, payloads, correlación, timeouts,
   confirmaciones y política de fallos cuando los servicios productores y
   consumidores estén aprobados.
4. Mantener fuera del alcance actual DLQ, TTL, outbox, exactly-once y cualquier
   promesa de entrega garantizada.
