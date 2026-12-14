# RabbitMQ — bitácora de P1

## 2026-11-25 — Broker aislado implementado y aceptado (sin commit)

### Alcance

Parte P1 del [plan de reanudación](../../docs/desarrollo/incrementos_tiempo_real_operacion.md):
broker AMQP 0-9-1/TLS de laboratorio, aislado del resto del stack. La decisión
concreta está en el
[ADR 0005](../../docs/arquitectura/decisiones/0005_rabbitmq_aislado_p1.md).
No se implementaron productores ni consumidores de negocio, sesiones, tiempo
real, operación, outbox ni contratos de eventos.

Archivos de la implementación:

- `docker-compose.yml`: servicio `rabbitmq`, volumen, red `messaging`, montajes
  read-only y healthcheck.
- `infrastructure/rabbitmq/rabbitmq.conf`, `definitions.json`,
  `enabled_plugins` y `entrypoint.sh`.
- `scripts/local/prepare_dev.py`, `dev_tls.py`, `provision_rabbitmq.py`,
  `test_compose.py`, `test_prepare_dev.py` y `test_provision_rabbitmq.py`.
- `infrastructure/rabbitmq/tests/` y `scripts/local/run_rabbitmq_tests.py`,
  `rabbitmq_test_resources.py`.
- `scripts/local/README.md` (material TLS y credenciales del broker).

Esta bitácora no modifica código; registra lo ejecutado durante la
implementación y la aceptación. Los resultados se tomaron del informe
`/tmp/opencode/p1-rabbitmq-acceptance-report.md`, de los logs de la corrida y
del manifiesto conservado.

### Configuración aplicada

- Imagen `rabbitmq:4.4.1` fijada por digest
  `sha256:aa82e78ca0dfa59f4eeb9e8086ac7b5c8e0b31a7bb978d948c6d32756802fb27`.
- Arranque **siempre** con el stack, sin profile; hostname `rabbitmq`; volumen
  nombrado `rabbitmq_data`; red exclusiva `messaging`; **cero puertos
  publicados**.
- Listener único AMQP/TLS en `5671`; `5672` y `15672` cerrados. `25672` queda
  dentro del contenedor para la CLI y el clustering, sin publicar.
- `enabled_plugins` contiene `[].`: management, Prometheus,
  `management_agent` y `web_dispatch` desactivados.
- TLS sin mTLS; solo TLS 1.2/1.3; CA de desarrollo reutilizada; certificado de
  servidor EC P-256 con SAN `DNS:rabbitmq` y EKU `serverAuth`.
- Material del host en `0700`/`0600`; copia interna en `/run/tls/rabbitmq` con
  propietario `999:999` y modos `0400`/`0444`.

Fallo real corregido: Compose no aplica `uid`/`gid`/`mode` a secrets de archivo
fuera de Swarm. El broker no podía leer el material montado con el propietario
del host. Se sustituyeron los secrets por un entrypoint versionado que copia y
ajusta la copia interna sin tocar los permisos del host ni versionar secretos.

### Topología y provisión

- vhost `prometeo-p1-lab`; exchange topic `prometeo.p1.lab.topic` con binding
  `p1.smoke` hacia la cola `prometeo.p1.lab.smoke`.
- Petición/respuesta con exchanges direct `prometeo.p1.lab.rpc.request` y
  `prometeo.p1.lab.rpc.reply`, sus bindings y colas `...rpc.request.q` y
  `...rpc.reply.q`.
- `definitions.json` no declara usuarios. Sin DLQ/DLX, TTL, políticas, colas
  quorum, outbox ni límites explícitos: valores por defecto, no contrato.
- Usuarios `prometeo_p1_client` y `prometeo_p1_worker`, sin tags, con ACL
  exactas; `guest` eliminado. Provisionador idempotente con `--dry-run`,
  `--check` y códigos `0`/`2`/`3`/`4`/`5`; contraseñas por stdin y nunca en
  argumentos, stdout o manifiesto.

### Evidencia ejecutada

| Comprobación | Resultado real |
|---|---|
| Suite `scripts/local` | 76 OK, 1 omitida antes de la provisión real |
| `test_compose` | 23/23 |
| Unitarias de `provision_rabbitmq` | 19 OK + 1 omitida |
| Provisión real con `--check` | Sin diferencias; segunda ejecución idempotente |
| Sonda AMQP manual | 12/12 |
| Unitarias de `infrastructure/rabbitmq/tests` | 42 OK, 25 omitidas |
| `python3 -B scripts/local/run_rabbitmq_tests.py` | Exit 0; `Resultado: passed` |
| Fase transporte | 20 tests OK: TLS 1.2/1.3, sin handshake TLS 1.0/1.1, CA ajena/hostname incorrecto rechazados, 5672 y 15672 cerrados, credenciales/vhost/`guest` rechazados |
| Fase AMQP/ACL | 17 tests OK: topic, petición/respuesta con `correlation_id`, negativos cruzados con cierre 403 |
| Fase antes de reinicio | 1 test OK: marcador JSON `delivery_mode=2` y captura de topología/usuarios/ACL |
| Fase después del reinicio | 4 tests OK: marcador consumido, instantáneas idénticas (`differences={}`, `topology_gaps=[]`), ACL y ruta positiva siguen funcionando |

El reinicio fue `docker restart` **solo** del contenedor de la corrida, seguido
de espera healthy. No se borró el volumen. No se publicaron puertos host y se
comprobó que ninguno de los secretos de `credentials.env` aparece en el
manifiesto ni en los logs.

### Recursos conservados

| Recurso | Valor |
|---|---|
| Proyecto Compose | `prometeo-p1-8765f99a7a` |
| Directorio | `/tmp/opencode/p1-rabbitmq-8765f99a7a` (`0700`) |
| Manifiesto | `/tmp/opencode/p1-rabbitmq-8765f99a7a/manifest.json` (`0600`) |
| Contenedor | `prometeo-p1-8765f99a7a-rabbitmq-1`, `running|healthy` |
| Red | `prometeo-p1-8765f99a7a_messaging` |
| Volumen | `prometeo-p1-8765f99a7a_rabbitmq_data` |
| Imagen de pruebas | `prometeo-p1-8765f99a7a-tests` |

También se conservan, y **no deben tocarse**, el proyecto previo
`p1acc7f3d6f` con su volumen y el manifiesto histórico
`/tmp/opencode/catalog-flutter-e2e-6ms5fffj/manifest.json`. Los recursos del
intento fallido `prometeo-p1-420bfe39a2` se limpiaron antes de la corrida
definitiva; el fallo se debió a rutas de `/tmp/opencode` inexistentes en la
imagen y a dos negativos TLS sin `kind="client"`, y quedó corregido.

### Límites de la evidencia

- No demuestra exactly-once, entrega garantizada, confirmaciones, outbox, DLQ,
  TTL, cuarentena ni durabilidad ante borrado del volumen o caída del nodo.
- El marcador solo acredita supervivencia a un reinicio ordenado con el mismo
  volumen.
- TLS 1.0/1.1 no completan handshake, pero parte del rechazo puede venir del
  cliente OpenSSL moderno, que no ofrece esas versiones; no se usó un cliente
  legado externo.
- La CA ajena se representó con el almacén público del sistema, no con una CA
  extranjera generada aparte.
- Prefetch, límites de cola y de mensaje quedan en defaults y no son contrato
  aprobado.
- No hay contratos de sesiones, permisos, realtime, productores de catálogo ni
  eventos de negocio. RNF-003 y RNF-012 completos siguen pendientes.
- La frase de `README.md` sobre la copia TLS real pendiente de ejecución
  describe el estado previo al arnés; la corrida de aceptación la ejecutó y la
  dejó verificada, sin que este incremento documental edite ese README.

### Pendientes

1. Revisión del coordinador y commit local; el hash se consultará después.
2. Propuesta de P2 (sesiones en identidad), sin implementar en este incremento.
3. Contratos definitivos de topología, payloads, correlación, timeouts,
   confirmaciones y fallos antes de añadir servicios.

## 2026-11-25 — P2b-1: topología y provisión propuestas, sin broker real

Task `task_985dae830e02`. Leídos AGENTS/CONTRIBUTING, contrato identidad,
ADR 0004/0006, plan de reanudación y provisionador/tests P1; cargadas
`ub-mode` y `orchestration`. Detectado cambio ajeno previo en el plan de
reanudación: no se modifica ni revierte. Comprobada por lectura la red
`messaging` ya existente; Compose y `definitions.json` P1 quedan intactos.

Ante ausencia de ACL y topología completas en los documentos se consultó al
coordinador; respuesta `msg_8b5ea43853d5` autoriza esta propuesta concreta,
credenciales explícitas y pruebas sin integración real:

- Nuevo `service_definitions.json`, separado del import de arranque P1:
  vhost `prometeo-p2b-lab`; exchange direct durable
  `prometeo.p2b.session.request`, cola durable
  `prometeo.p2b.session.request.q`, binding `prometeo.p2b.session.query`;
  exchange topic durable `prometeo.p2b.session.reply`, cola durable
  `prometeo.p2b.session.reply.q`, binding `prometeo.p2b.session.#`.
  Sin políticas, TTL, DLQ, usuarios ni secretos en las definiciones.
- `provision_identity_amqp.py` importa aditivamente esa topología y sincroniza
  exclusivamente los usuarios `prometeo_p2b_client` y `prometeo_p2b_worker`,
  sin tags. Configure denegado; cliente escribe solo exchange request y lee
  solo reply.q; worker escribe solo exchanges request/reply y lee request.q.
  Regex ancladas. No elimina guest ni altera usuarios/ACL P1 u otros vhosts.
- Credenciales obligatorias mediante `--credentials-file`, archivo regular
  no simbólico y exactamente `0600`, cuatro claves
  `PROMETEO_P2B_CLIENT_USER`, `PROMETEO_P2B_CLIENT_PASSWORD`,
  `PROMETEO_P2B_WORKER_USER`, `PROMETEO_P2B_WORKER_PASSWORD`; usuarios exactos
  y secretos distintos de 32 hex minúsculos. No genera secretos ni toma
  credenciales P1. Valores ficticios solo en tests, nunca en Git como secretos.
- Reutiliza solo transporte/configuración P1; secretos exclusivamente por
  stdin al contenedor. Import mediante archivo temporal privado del
  contenedor eliminado al finalizar; sin management plugin ni cambios Compose.
  `--dry-run` valida y muestra el plan offline sin invocar Docker.
  Códigos 0 correcto, 2 configuración/argumentos/credenciales, 4 broker.
  Comprueba disponibilidad antes de importar y ante fallo de autenticación
  antes de modificar password; errores del proceso no se imprimen.

TDD: primera ejecución de `test_provision_identity_amqp.py` falló porque
el módulo aún no existía; después se implementó y amplió la cobertura.
Verificación final ejecutada:

| Comando | Resultado |
|---|---|
| `python3 -B scripts/local/test_provision_identity_amqp.py` | exit 0, 17/17 |
| `python3 -B -m unittest discover -s scripts/local -p 'test_provision*.py'` | exit 0, 42 casos, 1 integración P1 omitida |
| `npm run cloud:typecheck` | exit 0 |
| `npm test` | exit 0, 13/13 |
| `flutter analyze --no-pub` en ambos clientes | exit 0, sin incidencias |
| `flutter test --no-pub` administrativo / operativo | exit 0, 47/47 y 39/39 |
| `git diff --check` | exit 0 |

Los tests usan runner falso para comprobar topología/ACL, segunda aplicación
con estado idéntico, preservación de P1/guest, secretos solo stdin,
credenciales incompletas/inseguras, broker caído y caída durante autenticación.
El dry-run también se ejecuta como proceso Python real con exit 0.
El operativo emite la excepción offline esperada de su test y termina verde.
No se incorporaron crapper/dryer/mutator: incorporación no acordada.

No se contactó, aprovisionó ni inspeccionó ningún broker real, tampoco el
conservado P1; no se crearon recursos Docker, instalaciones, commits ni push.
La evidencia de usuarios creados y ACL acotadas es simulada, no aceptación
AMQP real. Esta topología sigue siendo de laboratorio propuesta, no nombres
definitivos de producción; la correlación en payload corresponde a etapas
posteriores y no se implementa aquí. Faltan revisión del coordinador y futura
aceptación opt-in sobre recursos nuevos aislados con credenciales privadas.
Sin garantía de entrega, outbox, posesión WSS, propagación logout ni P2 completo.

### Revalidación — task_10a6fb93ec3f

Tras consultar las ambigüedades, el coordinador confirmó mediante
`msg_61879294f733` conservar la implementación concurrente ya presente.
Este worker no se atribuye su autoría ni sobrescribió sus tres archivos.
Revisó definición, provisión y tests, y reejecutó sin broker
`python3 -B scripts/local/test_provision_identity_amqp.py` (17/17, exit 0),
`python3 -B scripts/local/test_provision_rabbitmq.py` (24 aprobados,
1 integración omitida, exit 0) y `git diff --check` (exit 0).
Las regresiones npm/Flutter fueron comunicadas por el coordinador, no
reejecutadas por este worker. No se accedió a recursos conservados ni se
ejecutaron instalaciones, commits o push; la aceptación real sigue pendiente.
