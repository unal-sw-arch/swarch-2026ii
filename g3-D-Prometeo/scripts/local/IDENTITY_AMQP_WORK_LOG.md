# P2b-1 — topología y provisión de laboratorio

## 2026-11-25 — task_88665e1efe04

### Alcance y acciones

- Leídos AGENTS/CONTRIBUTING, plan de reanudación, contrato de identidad,
  ADR 0004/0006, provisión P1 y pruebas de provisión/Compose; cargadas
  `ub-mode` y `orchestration`.
- Consultado al coordinador porque `service_definitions.json` no existía y
  faltaba concretar colas, routing, ACL y archivo de credenciales.
  Su respuesta `msg_b4390b661d2e` confirmó la propuesta de laboratorio.
- Escrito primero un test que falló por ausencia del módulo, seguido de una
  implementación inicial. Se detectaron reemplazos concurrentes de las tres
  rutas nuevas y se pausaron las escrituras para no sobrescribir trabajo ajeno.
  El test actual tiene mtime `2026-11-25 14:54:55 -0500`; provisión y JSON,
  `14:55:54 -0500`. No se identificó al otro escritor ni se iniciaron helpers.
- El coordinador autorizó conservar, revisar y probar la versión actual
  (`msg_b3e6ef8a47e3`, ratificada en `msg_45976b85038b`). Se conserva como
  **trabajo concurrente, sin atribución de autoría exclusiva**; desde esa
  autorización no se modificaron los tres archivos.
- Verificada la red `messaging` ya existente. Compose sigue montando solo
  `definitions.json` de P1; no se modifica esa topología. El nuevo JSON
  independiente se importa explícitamente por el provisionador.

### Estado revisado

`infrastructure/rabbitmq/service_definitions.json` declara únicamente el
vhost `prometeo-p2b-lab`, request direct, reply topic, dos colas durables,
binding request `prometeo.p2b.session.query` y reply
`prometeo.p2b.session.#`. No incluye usuarios ni secretos.

`provision_identity_amqp.py` exige `--credentials-file` regular, no simbólico,
0600, con exactamente `PROMETEO_P2B_CLIENT_USER/PASSWORD` y
`PROMETEO_P2B_WORKER_USER/PASSWORD`. Valida nombres fijos y secretos distintos
hexadecimales de 32 caracteres. Los envía al contenedor solo por stdin;
no reproduce stdout/stderr del broker en errores. No genera credenciales,
no reutiliza las de P1 y rechaza material incompleto antes de llamar a Docker.

La importación también llega por stdin, se escribe a un temporal privado
del contenedor y se importa con `rabbitmqctl import_definitions`; se elimina
solo ese temporal. Esto evita asumir soporte de `-` como entrada estándar.
La convergencia repite la importación aditiva, sincroniza contraseña solo ante
fallo de autenticación código 70 y ping posterior correcto, vacía tags y
aplica ACL acotadas. No elimina guest ni modifica usuarios/vhosts P1.
Dry-run es offline; códigos 0/2/4. Las regex son equivalentes a la propuesta
confirmada, aunque factorizadas. Consumidor identidad limitado a una instancia
según propuesta del coordinador; este incremento no implementa consumidores.

### Verificación ejecutada

Todos los siguientes comandos finalizaron con **exit 0**:

| Comando | Resultado |
|---|---|
| `python3 -B scripts/local/test_provision_identity_amqp.py` | 13/13; apply dos veces, dry-run sin broker, topología, ACL, credenciales, tags, stdin y errores |
| `python3 -B -m unittest discover -s scripts/local -p 'test_provision_rabbitmq.py'` | 24 aprobados, 1 integración omitida sin opt-in |
| `python3 -B scripts/local/test_compose.py` | 23/23; renderiza configuración, no levanta servicios |
| `npm run cloud:typecheck` | Aprobado |
| `npm test` | 13/13 |
| `flutter analyze --no-pub` en ambos clientes | Sin incidencias |
| `flutter test --no-pub` en administrativo / operativo | 47/47 y 39/39 |
| `git diff --check` | Sin errores |

Operativo imprime la excepción offline esperada de un test y termina aprobado.
La corrida intermedia contra archivos concurrentes incompatibles falló
(6/13), antes de la autorización de conservar la versión actual; no se presenta
como resultado final. Las pruebas actuales usan runner falso y secretos
efímeros de fixture, no credenciales ni usuarios reales.

### Límites y continuación

No se ejecutó provisión contra broker real ni se comprobó su disponibilidad:
no hubo opt-in ni autorización para reutilizar recursos conservados.
Creación efectiva de usuarios/ACL/topología e idempotencia en RabbitMQ real
siguen pendientes de aceptación en un proyecto nuevo aislado con credenciales
propias. Los tests verifican el contrato esperado mediante simulación, no
compatibilidad real de `rabbitmqctl` ni garantías de entrega.

Sin instalaciones, arranques, limpieza, commits, staging ni push. Se preservó
el cambio ajeno en `docs/desarrollo/incrementos_tiempo_real_operacion.md`.
No se ejecutaron crapper/dryer/mutator: no se acordó incorporación ni
compatibilidad. Este incremento no modifica identidad, catálogo, realtime
ni recursos de P1; no acredita sesiones AMQP completas, WSS, posesión,
propagación de logout, outbox ni entrega garantizada.

## 2026-11-26 — P5c: evento de revocación de sesión

Task `task_54b4ecd5cc15`, worker OpenCode/Orca sin subagentes; base `29b1bd3`.
Leídos AGENTS/CONTRIBUTING, contrato de identidad, adaptador AMQP P2b, provisión
y pruebas; cargadas `ub-mode`, `orca-cli` y `orchestration`.

### Alcance y diseño

- Logout efectivo (204) publica `prometeo.identity.session.revoked` en el
  exchange topic durable `prometeo.identity.session.events` del vhost
  `prometeo-p2b-lab`. Envelope exacto `sid`, `userId` entero, `client` y
  `revokedAt` RFC3339 UTC; nunca JWT, DPoP, `jkt` ni token.
- `AuthService::logout` revoca la fila ya identificada y solo después publica.
  Un 401 repetido/inválido no publica. El publicador AMQP tiene conexión/canal
  propios, TLS con CA y hostname verificados, `mandatory`, publisher confirm
  positivo, mutex de una publicación en vuelo y timeout técnico de 2 s
  (watchdog de socket 3 s). Un fallo se registra genérico, descarta el canal,
  no reintenta y no altera el 204.
- Con las cuatro `IDENTITY_RABBITMQ_*` ausentes se usa un publicador nulo y el
  logout sigue igual.
- `service_definitions.json` añade exchange, cola
  `prometeo.identity.session.revoked.q` y un binding exacto, sin tocar P2b.
  La provisión amplía el `write` del worker y el `read` del usuario realtime
  P2b (`prometeo_p2b_client`, el que usa realtime en este repositorio) sobre la
  cola de revocación. No se modifica la provisión de operación.
- No hay consumidor realtime ni cierre WSS en este incremento.

### TDD y verificación

| Comando / evidencia | Resultado |
|---|---|
| Rojo de build por fuentes de serialización/publicador ausentes | exit 2 esperado |
| Rojo de provisión con topología/ACL nuevas | 5 fallos esperados |
| Build offline `--network none` desde fuente actual | exit 0 |
| CTest | 7 aprobadas; `identity_postgres` omitida 77 sin opt-in |
| `python3 -B scripts/local/test_provision_identity_amqp.py` | **21/21** |
| E2E real aislado con TLS/ACL y consumidor temporal | exit 0 |
| `git diff --check` (rutas propias y global) | sin errores |

El E2E `/tmp/opencode/p5c-e2e-2fe10093427b/` usó imágenes locales, subredes
propias de `10.250.0.0/16`, PostgreSQL y RabbitMQ TLS, provisión aplicada dos
veces y un consumidor temporal fuera del repo con cola
`prometeo.identity.session.revoked.test.<aleatorio>`. Verificó login 200,
logout 204, **un evento exacto** en la cola temporal y en la cola realtime
preprovisionada vía ACL real, segundo logout 401 sin evento, y con RabbitMQ
detenido logout 204 (0,05 s) más revocación persistida 401 y log genérico sin
secretos.

### Límites y trabajo ajeno

No se implementan consumidor realtime, WSS, outbox, exactly-once ni
multiplexación. Una caída de publicación no garantiza el cierre puntual de ese
socket; la reparación futura es de realtime. Los recursos del E2E quedan
retenidos y el manifiesto enumera los propios. Durante la corrida otro proceso
detuvo el contenedor ajeno `/p5bcontract-e2e-rabbitmq-1`; no lo tocó este
worker y el cambio queda registrado como externo. También apareció trabajo
concurrente sin commit en `services/operation` y su provisión: se conservó
intacto y no forma parte de este incremento. Sin commits, staging, push,
instalaciones, descargas, prune ni `down -v`. Regresiones npm/Flutter quedan
para el coordinador.
