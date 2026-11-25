# Reanudación: tiempo real y operación mínima

## Punto de entrada para el siguiente agente

**Bases históricas: implementación hasta el catálogo `6e3115d`; documentos de
0004 y este plan en `03d5fbd`. P1 está implementado, aceptado y documentado
en `25023b8` (infraestructura `3d292ed`, pruebas `38d820f`/`6af4e14`).
P2a tiene implementación, aceptación real y revisión final independiente
aprobadas; commits pendientes del coordinador. P2 no está completo; P2b/P3–P6 pendientes.
Consultar hashes vigentes con `git log` sobre las rutas afectadas.**
Leer primero `AGENTS.md`, `CONTRIBUTING.md`, cargar `ub-mode` y revisar
`git status` sin revertir cambios ajenos. La
[decisión 0004](../arquitectura/decisiones/0004_eventos_sesiones_y_operacion_minima.md)
centraliza lo aprobado; la
[decisión 0005](../arquitectura/decisiones/0005_rabbitmq_aislado_p1.md)
concreta P1; [tiempo real](../arquitectura/tiempo_real.md) resume canales.
La [decisión 0006](../arquitectura/decisiones/0006_sesiones_persistentes_identidad_p2a.md)
concreta P2a y la concurrencia aprobada; prevalece sobre los pendientes
históricos de identificador/persistencia de 0004.
No interpretar este plan como autorización general para implementar.

### Hecho y evidencia que debe conservarse

| Estado existente | Referencia |
|---|---|
| Identidad local JWT RS256 12 h, DPoP ES256 y replay persistente; P2a añade `sid`, registro y revocación individual | [0002](../arquitectura/decisiones/0002_login_local_y_dispositivos.md), [0006](../arquitectura/decisiones/0006_sesiones_persistentes_identidad_p2a.md), [contrato identidad](../contratos/identidad.md) |
| Esquema PostgreSQL catálogo | `c69860e` |
| Servicio catálogo Drogon, pública JWT montada y replay propio | `185f3c4`, [contrato catálogo](../contratos/catalogo.md) |
| Flutter administrativo con transporte DPoP; catálogo independiente de salones | `6e3115d`, [0003](../arquitectura/decisiones/0003_catalogo_administrativo_local.md) |
| Pruebas previas por componente y E2E transporte headless, no renderizado ni keystore físico | [testing](../development/testing.md), bitácoras abajo |
| RabbitMQ, realtime, operación mínima y sesiones de 0004 | P1 aceptado y con commits; P2a implementado con aceptación real y revisión final independiente aprobadas, commits pendientes; sesiones AMQP/P2b, realtime y operación pendientes |

Leer [bitácora PostgreSQL](../../database/postgres/WORK_LOG.md),
[bitácora catálogo](../../services/catalog/WORK_LOG.md) y
[bitácora infraestructura/Flutter](../../scripts/local/CATALOG_WORK_LOG.md).
Los fallos históricos de carga de salones quedaron corregidos; no tratarlos como
bloqueo actual del catálogo. `/api/v1/halls` no está implementado en el objetivo.

Manifiesto de recursos conservados:
`/tmp/opencode/catalog-flutter-e2e-6ms5fffj/manifest.json`.
No tocar sus contenedores, redes, volúmenes, secretos ni datos; no limpiar.
La aceptación de P1 dejó además el proyecto `prometeo-p1-8765f99a7a`, el
directorio `/tmp/opencode/p1-rabbitmq-8765f99a7a` con su `manifest.json`, el
contenedor, red, volumen e imagen de pruebas homónimos, y el proyecto previo
`p1acc7f3d6f` con su volumen. Tampoco se deben tocar ni limpiar.
Cualquier futura prueba autorizada que requiera servicios utilizará recursos
**nuevos y aislados**, con nombres/puertos/volúmenes propios y manifiesto.
No ejecutar servicios, instalaciones ni migraciones desde esta tarea documental;
esto no prohíbe verificaciones locales sin servicios.
P2a conserva además `/tmp/opencode/identity-sessions-m4u9irfe/manifest.json`
y `/tmp/opencode/identity-sessions-jb01st76/manifest.json`, proyectos
`identity-sessions-3771941d0fa8` y `identity-sessions-f2533e96b1ea`.
Sus contenedores, imágenes, redes, volúmenes, secretos y copias Flutter no se
detienen, reutilizan ni limpian. Inventario y evidencias en 0006 y WORK_LOG.

### Inspección de origen, no especificación

Revisados [D1 inicial](../../database/d1/migrations/0001_initial_schema.sql),
el [mapa de datos](../arquitectura/datos.md), modelos administrativos
`apps/admin_client/lib/features/dashboard/halls/room_layout_models.dart`,
operativos `apps/operational_client/lib/models/client_room.dart` y transporte
`apps/operational_client/lib/services/client_rooms_api.dart`.
Hay geometría, grupos y asignaciones; no copiar cascadas D1, estados de pedidos,
Bearer antiguo, PUT de layout completo ni Idempotency-Key como contrato aprobado.
La propiedad de asignaciones queda concretada en operación por 0004, aunque el
mapa anterior aún la describa como pendiente. Esquema físico sigue abierto.

## Puerta obligatoria para cada parte

1. Comprobar base y evidencia; identificar dependencias realmente implementadas.
2. Proponer alcance mínimo y **lista exacta de archivos**, contratos y pendientes.
   Las rutas de la tabla siguiente son candidatas, no permiso de escritura.
3. Presentar aceptación y división en commits pequeños de un propósito.
4. Obtener aprobación antes de código/servicios/datos. Si falta una decisión,
   preguntar, no completar por inferencia. Subdividir antes que ampliar a ciegas.
5. Implementar y probar comportamiento (rojo/verde cuando sea practicable),
   registrar comandos, resultados, omitidos y límites.
6. Revisión y commits locales solo según autorización; sin push ni limpieza.
   Actualizar checklist, hashes y siguiente punto de entrada.

## Partes futuras, dependencias y aceptación propuesta

P1 y P2a ya se ejecutaron en sus alcances aprobados; las partes restantes
requieren plan detallado y aprobación. Las pruebas de P1/0005 y P2a/0006 son
resultados registrados; las de P2b/P3–P6 son aceptación prevista.

| Parte | Dependencias y archivos candidatos para el plan | Contratos por cerrar y aceptación prevista | División propuesta de commits |
|---|---|---|---|
| P1 Broker aislado — **IMPLEMENTADO Y ACEPTADO** | `docker-compose.yml`, `scripts/local/`, `infrastructure/rabbitmq/` | TLS/ACL/RPC aislados; sin productores catálogo; [0005](../arquitectura/decisiones/0005_rabbitmq_aislado_p1.md) | `3d292ed`, `38d820f`, `6af4e14`, `25023b8` |
| P2a Sesiones HTTPS — **IMPLEMENTADO, aceptación real y revisión final aprobadas** | `services/identity/`, nueva migración identidad 0003, tests DB/HTTPS y contrato | `sid`, registro, consulta activa y logout individual; persistencia, DB caída503, TLS y regresión RS256/DPoP probados; no AMQP/WSS ni revocación catálogo. Ver 0006 | Esquema+tests DB; servicio+tests C++/HTTP; arnés/E2E+evidencia/contrato; docs objetivo. Sin commits aún |
| P2b Sesiones AMQP — **PROPUESTA PENDIENTE** | P1+P2a; lista exacta por aprobar | Cerrar request/reply, correlación, timeout, errores, ACL y propagación; acordar perfil de posesión WSS con P5 antes de implementar. No inventar contrato ni endurecer catálogo | Proponer división pequeña tras cerrar contratos |
| P3 Operación: esquema y CRUD acotado | P2 para seguridad acordada; `database/postgres/migrations/operation/`, futuro `services/operation/`, gateway y contrato HTTP por proponer | Aprobar esquema y matriz CRUD, ocultación y referencias a identidad sin DB compartida. Probar admin todos/mesero asignados, varios meseros por salón, ocultación de contenido sin borrado, geometría/enlaces y persistencia. No pedidos | Esquema; lecturas/CRUD mínimo; permisos/asignaciones con pruebas cercanas |
| P4 Comandos layout, versiones, eventos y permisos | P1+P3; operación, migraciones nuevas necesarias, contratos HTTP/eventos, pruebas | Cerrar propiedades/comandos parciales, eventos y snapshot sin rollback. Probar cambio+versión atómicos, serialización concurrente por salón, versión cliente vieja aceptada, misma propiedad último procesado y distintas conservadas; permisos con versión separada; pérdida publicación reparable sin outbox | Comandos/versiones; eventos/permisos y sincronización, subdivididos si necesario |
| P5 Realtime | P1+P2+P4; futuro `services/realtime/`, configuración TLS y contratos WSS/AMQP | Cerrar posesión ligada a WSS sin token URL, suscripciones, logout y fallos. Probar WSS real, JWT copiado sin clave rechazado, petición/reply identidad, expiración, logout de una sesión y otra intacta; permisos arranque/reconexión/salto/30 s, suspensión al detectar desincronización y revocación al aplicar. No prometer máximo 30 s | Autenticación/sockets; permisos/suscripciones; eventos/recuperación |
| P6 Ambos Flutter y E2E | P2–P5; `apps/packages/device_auth/`, features salones y transportes de ambos clientes, arnés nuevo aislado | Adaptar comandos HTTPS y WSS con contrato cerrado. Probar dos clientes Linux reales, admin todos/mesero asignados, edición también por mesero, concurrencia parcial, duplicados/huecos y snapshot sin rollback, reapertura/reconexión/30 s visible, logout/expiración; diferenciar UI real, transporte y mocks | P6a transporte/modelos; P6b UI admin; P6c UI operativo; P6d E2E Linux, o subdivisión aprobada menor |

P3 puede preparar propuesta de esquema sin ejecutar P2, pero no inventar la
seguridad para saltar dependencias. P4 y P5 necesitan acordar juntos mensajes de
sincronización; ninguna dependencia habilita HTTP interservicio. Cada parte
debe dejarse verificable por separado antes de integrar la siguiente.

### Matriz mínima de fallos para concretar en los contratos

- P1/P2: broker caído, respuesta tardía/perdida, expiración y reinicio; no deducir
  política de autorización disponible durante partición.
- P4: publicación perdida tras commit, escritores simultáneos, evento duplicado,
  antiguo o con hueco; snapshot que llega después de evento más reciente.
- P5: copia de permisos obsoleta, salto de versión, reconexión y pérdida de
  revocación/logout. Distinguir detectar desincronización de no haberla detectado.
- P6: desconexión pierde eventos, recuperación HTTPS, comandos antiguos
  concurrentes y no reemplazo global; sin replay ni exactamente una vez.

## Pendientes que no se deben convertir en norma

Topología/ACL definitivas, payloads, correlación, límites y garantías RabbitMQ;
formatos HTTP/eventos/WSS y evolución; timeouts y confirmaciones; perfil de
posesión WSS; validación AMQP y mecanismo/latencia de propagación logout; CRUD exacto y
permisos restantes; snapshot consistente sin rollback; política detallada ante
indisponibilidad. La topología y ACL de laboratorio de P1 no son norma definitiva.
Los anteriores 16 conexiones/16 KiB y demás límites no están confirmados.
30 s es periodicidad aprobada de comprobación de permisos/layout, no garantía
de revocación máxima. Outbox solo es mejora posible, no implementación aprobada.

No productores catálogo, reportes, pagos, backup ni negocio pedidos en P1–P6.
Guardar como requisito futuro sin ejecutar: pedido sobre mesa libre la ocupa,
no segundo hasta liberar y validación+ocupación atómicas.
Android es objetivo posterior; aceptación ahora **admin Linux + operativo Linux**,
sin emulador. No confundir E2E de transporte histórico con UI Linux real.

## Checklist durable

- [x] Base y hashes previos identificados; contratos y bitácoras leídos.
- [x] Decisiones nuevas separadas de implementación y pendientes en 0004.
- [x] Plan de partes con dependencias y aceptación futura, sin ejecución global.
- [x] Revisión del coordinador y revisión independiente del incremento documental.
- [x] Entrega documental revisada y preparada para el commit local; obtener su hash con el comando indicado al final.
- [x] Segundo incremento documental, parte documentos: CONTRIBUTING, arquitectura/README, datos y nota de diagrama en 0004 alineados con lo aprobado (bitácora del 2026-11-25, segunda entrada).
- [x] Segundo incremento documental, parte diagrama: PNG regenerado sin HTTPS directo realtime-identidad, interfaces broker adaptadas a publicación-suscripción + petición/respuesta, y `diagrams/README.md` con la generación; PNG, modelo JSON y enlaces comprobados.
- [x] P1: plan aprobado, implementado, pruebas y aceptación reales; commits por rutas indicados arriba.
- [x] P2a: implementación y aceptación real registradas en WORK_LOG y manifiestos; concurrencia aprobada.
- [x] P2a: tres casos deterministas de interleaving verdes con fakes; regresiones generales actuales del coordinador aprobadas (testing).
- [x] P2a: revisión final independiente `ctx_9ec90d32752d` aprobada, sin bloqueos críticos/altos/medios.
- [ ] P2a: commits del coordinador y confirmación de hashes por rutas pendientes.
- [ ] P2b / P2 completo: contratos AMQP/WSS pendientes, propuesta y aprobación antes de implementar.
- [ ] P3: plan aprobado / implementado / pruebas / revisión / hash.
- [ ] P4: plan aprobado / implementado / pruebas / revisión / hash.
- [ ] P5: plan aprobado / implementado / pruebas / revisión / hash.
- [ ] P6a–d: planes aprobados / implementación / pruebas / revisión / hashes.

**Siguiente acción vigente:** confirmar los commits de P2a a cargo del coordinador;
luego proponer P2b con contratos AMQP y perfil de posesión WSS
pendientes antes de implementar. No repetir la revisión final de P2a ya
aprobada, tocar catálogo ni marcar P2 completo.

### Propuesta histórica anterior a P2a (no es la siguiente acción vigente)

Se propuso el alcance mínimo de P2 (sesiones en identidad)
con lista exacta de archivos, contratos, aceptación y división en commits,
sujeto a aprobación; **no implementar todavía**. La propuesta debe incluir:

- Archivos candidatos: `services/identity/` (almacenamiento de sesiones,
  consumidor/publicador AMQP y pruebas), una migración nueva en
  `database/postgres/migrations/identity/`, `docs/contratos/identidad.md`,
  variables/montajes acotados en `docker-compose.yml`, y actualizaciones de
  requisitos/trazabilidad. No se reescriben migraciones ya aplicadas.
- Contratos por cerrar: identificador y esquema de sesión, mensajes
  petición/respuesta por RabbitMQ, correlación, timeout, errores y logout;
  identidad no guarda sockets físicos.
- Aceptación prevista: registrar dos sesiones de 12 h y validarlas por
  petición/respuesta real; expiración sin renovación silenciosa; persistencia y
  reinicio; sesión revocada rechazada y otra instalación intacta; regresión de
  RS256/ES256, roles, clave pública montada y HTTPS. Sin prometer revocación
  inmediata ni máximo de 30 s bajo fallos.
- Commits propuestos: migración e invariantes; servicio y contrato; integración
  RabbitMQ y pruebas, subdividiendo si excede una revisión pequeña.

El segundo incremento documental (documentos y diagrama) quedó completo y revisado;
su hash se consulta con `git log --all -- diagrams/` sin insertarlo aquí.
`diagrams/prometeo-cc-final.py` y `diagrams/prometeo-cc-final.modelo.json` fueron
añadidos por el usuario, autorizados e incorporados con la guía de generación.
El HTTPS realtime–identidad ya no aparece en el diagrama; queda anotado en 0004.

## Bitácora de esta tarea documental — 2026-11-25

Task `task_56b71f9f9411`: cargadas `ub-mode` y `orchestration`, leídos
`AGENTS.md`/`CONTRIBUTING.md`, requisitos/trazabilidad, decisiones, contratos,
testing y tres bitácoras anteriores para no atribuir cobertura inexistente.
Inspeccionados D1, modelos/transporte Flutter, diagrama y generador solo en lectura.
Escritos únicamente ADR 0004, índice de decisiones, resumen tiempo real y este plan:
motivo, preservar las aprobaciones de la conversación y un punto seguro de reanudación.

Comprobaciones de entrega: revisión de diff, whitespace y enlaces relativos locales
de estos cuatro documentos; resultados concretos en el informe del worker.
Los workers documentales no ejecutaron pruebas funcionales ni las suites
npm/Flutter; sus comprobaciones no sustituyen las del coordinador registradas
abajo. No se atribuyen como propias las pruebas históricas ni las del coordinador.
Sin commits, staging, push, modificaciones de datos ni limpieza de recursos.

### Verificación del coordinador — 2026-11-25

Resultados comunicados por el coordinador en la tarea de ajuste
`task_1e77925789d5`; no son ejecuciones de este worker. Todos los comandos
terminaron con **exit 0**:

| Comando / ubicación | Resultado |
|---|---|
| `npm run cloud:typecheck` en la raíz del proyecto | Aprobado |
| `npm test` en la raíz del proyecto | 13/13 aprobadas |
| `flutter analyze` en `apps/admin_client` | Sin incidencias |
| `flutter analyze` en `apps/operational_client` | Sin incidencias |
| `flutter test` en `apps/admin_client` | 47/47 aprobadas |
| `flutter test` en `apps/operational_client` | 39/39 aprobadas |

El operativo imprime una excepción offline esperada del caso de prueba; no es
un fallo de la suite. Estas regresiones verifican el código existente, no
implementan ni acreditan RabbitMQ, sesiones autorizadas nuevas, operación o WSS.
La revisión del coordinador y la revisión independiente `ctx_a81fd96075f7`
aprobaron integrar sin bloqueos altos ni medios, según confirmación del
coordinador en `task_bf8c1181c493`. La revisión posterior detectó una dependencia
circular en la prioridad de RF-015; el autor la corrigió y el coordinador comprobó
su alineación con P1–P6 antes de integrar. Las pruebas por sí solas no completan
revisión ni commit.

### Observaciones bajas para un incremento posterior

El revisor identificó alineaciones menores que se propuso incluir con el segundo
incremento documental de diagrama/generador, **sujeto a aprobación**. Las tres
alineaciones de texto fueron aplicadas por `task_8282fc6e6b5f` el 2026-11-25:

- [x] `CONTRIBUTING.md`: distingue identidad y catálogo implementados del resto pendiente.
- [x] `docs/arquitectura/datos.md`: `employee_halls` como propiedad de operación aprobada con esquema físico pendiente; sesiones de 12 horas como futuro de identidad sin copiar `cloud_sessions`.
- [x] `docs/arquitectura/README.md`: RabbitMQ estricto con petición/respuesta realtime-identidad y reglas de permisos/versiones enlazadas a 0004.
- [x] Diagrama y generador realineados en `diagrams/` por `task_25a713932d06`.

Estas líneas eran referencias de revisión, no posiciones estables.
El autor de requisitos completó los ajustes de prioridad de RF-015 y snapshot
de RF-018; el coordinador revisó esas correcciones.

Esta actualización registra la revisión sin crear commits. Para obtener el hash
del commit documental que contendrá este mismo archivo, consultar después
`git log --all -- docs/desarrollo/incrementos_tiempo_real_operacion.md`;
no se inserta un hash del propio commit en su contenido para evitar una referencia
circular.

## Bitácora del segundo incremento documental — 2026-11-25

Task `task_8282fc6e6b5f`, solo documentación: cargadas `ub-mode` y
`orchestration`, releídos `AGENTS.md`, `CONTRIBUTING.md`, decisiones 0001–0004,
`tiempo_real.md`, este plan y `datos.md`. Escritura exclusiva en
`CONTRIBUTING.md`, `docs/arquitectura/README.md`, `docs/arquitectura/datos.md`,
la nota de discrepancia de diagrama en 0004 y este plan. Alineaciones aplicadas:
estado de implementación identidad/catálogo frente a lo pendiente, comunicación
interservicio estrictamente RabbitMQ con petición/respuesta realtime-identidad,
reglas de permisos/versiones enlazadas a 0004 sin fingir implementación,
`employee_halls` como propiedad de operación con esquema físico pendiente y
sesiones de 12 horas como futuro de identidad sin copiar `cloud_sessions`.

Restricciones respetadas: sin código, infraestructura, servicios, datos,
instalaciones, commits, staging ni push; sin editar `diagrams/`, generador,
modelo JSON, PNG, requisitos u otros documentos; outbox sigue siendo solo una
mejora futura, los 30 segundos no son garantía, los comandos de layout son
parciales y la posesión técnica WSS sigue pendiente de contrato. Comprobaciones
de este worker: relección del diff final, whitespace y enlaces relativos de los
cinco archivos editados. No se ejecutaron pruebas funcionales ni suites
npm/Flutter; no se atribuyen pruebas históricas del coordinador.

Pendientes que quedan registrados para el siguiente agente:
propuesta de P1 broker aislado con archivos y aceptación exactos, y contratos
técnicos de 0004 que siguen abiertos. No marcar P1–P6 sin plan aprobado,
ejecución y revisión.

## Segunda parte: diagrama y cierre del incremento — 2026-11-25

Task `task_25a713932d06` (solo `diagrams/`): con autorización expresa del usuario
sobre los archivos que aportó, se incorporaron `prometeo-cc-final.py` y
`prometeo-cc-final.modelo.json`, se añadieron `diagrams/README.md` y
`diagrams/test_diagram.py`, y se regeneró
`Components-and-connectors-view.png`. Se retiró el conector `C09`
(HTTPS directo realtime→identidad) con sus dos puertos (50→48) y quedaron 25
conectores: los cinco servicio–broker siguen siendo `AMQP 0-9-1 / TLS`, con las
interfaces renombradas para reflejar petición/respuesta. Los 18 componentes, los
conectores de base de datos `C10–C13`, los del gateway `C05–C08` y las copias
`C19–C26` se conservan. No se añadió topología, payload ni ACL.

Verificación del coordinador en esta sesión: `python3 diagrams/test_diagram.py`
terminó **exit 0 con 29/29 PASS**, incluidas las dos corridas del generador con
SVG idéntico (`sha256 75a0ed22d8dd3ea4…`). Lectura propia del modelo confirmó
18 nodos, 48 puertos, 25 conectores y que `IdentityPort` es ahora un puerto del
broker, no un enlace directo a identidad.

Revisión independiente `ctx_dd1ed7399fcd` (solo lectura): regeneró el PNG en
`/tmp/opencode` y obtuvo bytes idénticos al del repositorio
(`sha256 445c494424e50362fa7e0934c89d51dcf406f0e1ac7feb2e4465c3f386ae758b`,
9000×8850), auditó el SVG sin rastros de `C09`/`rt_identity`/`id_rt`/`AuthPort`,
y no halló bloqueos. Sus ajustes se aplicaron antes de integrar: se corrigieron
las cláusulas desactualizadas de `0004` y `tiempo_real.md`, se eliminó una
variable muerta de `test_diagram.py` y `diagrams/README.md` ahora declara que la
corrida roja inicial no es reproducible porque el modelo previo no estaba
versionado. La exportación de imagen no fue verificada visualmente por lectura
directa, solo por píxeles y auditoría textual del SVG.

## Bitácora de P1: broker aislado — 2026-11-25

Task `task_415a8bf8137a`, solo documentación. Cargadas `ub-mode` y
`orchestration`; releídos `AGENTS.md`, `CONTRIBUTING.md`, decisión 0004,
`tiempo_real.md`, este plan, requisitos/trazabilidad, `docker-compose.yml`,
`infrastructure/rabbitmq/**`, `scripts/local/{README.md,provision_rabbitmq.py,run_rabbitmq_tests.py}`
y el informe `/tmp/opencode/p1-rabbitmq-acceptance-report.md`. Escritura limitada
a la nueva [decisión 0005](../arquitectura/decisiones/0005_rabbitmq_aislado_p1.md),
el nuevo [`infrastructure/rabbitmq/WORK_LOG.md`](../../infrastructure/rabbitmq/WORK_LOG.md),
los índices de arquitectura/decisiones, `tiempo_real.md`, este plan,
`no_funcionales.md`, `trazabilidad.md` y `requisitos/README.md`. Sin tocar
código, Compose, scripts, pruebas, `.env.example`, `diagrams/`, datos,
contenedores ni recursos conservados; sin commits, staging ni push.

P1 quedó **implementado y aceptado** con: broker RabbitMQ 4.4.1 fijado por
digest `sha256:aa82e78ca0dfa59f4eeb9e8086ac7b5c8e0b31a7bb978d948c6d32756802fb27`;
arranque siempre con el stack; volumen nombrado `rabbitmq_data`; red exclusiva
`messaging`; cero puertos publicados; listener único AMQP/TLS `5671` con `5672`,
`15672` cerrados y `25672` interno no publicado; `enabled_plugins` con `[].`.
TLS sin mTLS con CA de desarrollo, certificado EC P-256 SAN `DNS:rabbitmq` y
EKU `serverAuth`; el material del host queda `0700`/`0600` y se copia a
`/run/tls/rabbitmq` con `uid/gid 999` y `0400`/`0444` mediante el entrypoint,
porque Compose no aplica `uid`/`mode` a secrets fuera de Swarm (fallo real
observado y corregido).

La topología importada es de laboratorio: vhost `prometeo-p1-lab`, topic
`prometeo.p1.lab.topic` con cola `prometeo.p1.lab.smoke` (clave `p1.smoke`), y
exchanges direct `prometeo.p1.lab.rpc.request`/`prometeo.p1.lab.rpc.reply` con
sus colas. Sin usuarios en `definitions.json`, sin DLQ/DLX, TTL, políticas,
quorum ni outbox. Usuarios `prometeo_p1_client` y `prometeo_p1_worker` sin tags,
con ACL exactas, `guest` eliminado y provisión idempotente con
`--dry-run`/`--check` y códigos `0`/`2`/`3`/`4`/`5`.

Resultados reales registrados, no reejecutados por este worker documental:
suite `scripts/local` 76 OK con 1 omisión antes de la provisión real;
`test_compose` 23/23; unitarias del provisionador 19 OK + 1 omitida; ejecución
real con `--check` sin diferencias y repetición idempotente; sonda AMQP manual
12/12; unitarias del arnés `infrastructure/rabbitmq/tests` 42 OK con 25
omitidas; `run_rabbitmq_tests.py` exit 0 con fases transporte/AMQP/reinicio.
El reinicio afectó solo al contenedor propio, el marcador persistió y topología
y ACL quedaron idénticas antes/después; no hubo puertos host ni secretos en
manifiesto o logs.

Recursos conservados sin limpieza: proyecto `prometeo-p1-8765f99a7a`, directorio
`/tmp/opencode/p1-rabbitmq-8765f99a7a`, `manifest.json`, contenedor
`prometeo-p1-8765f99a7a-rabbitmq-1`, red y volumen homónimos, e imagen de pruebas
`prometeo-p1-8765f99a7a-tests`. También se conservan el proyecto previo
`p1acc7f3d6f` y su volumen, y el manifiesto histórico
`/tmp/opencode/catalog-flutter-e2e-6ms5fffj/manifest.json`; no se tocaron.

Límites que no deben convertirse en promesa: P1 no demuestra exactly-once,
entrega garantizada, outbox, DLQ, confirmaciones ni durabilidad ante borrado del
volumen; no cubre contratos de sesiones, permisos o realtime. TLS 1.0/1.1 no
completan handshake, pero parte del rechazo puede venir del cliente moderno; la
CA ajena se representó con el almacén público del sistema. Prefetch y límites de
cola/mensaje quedan en defaults y no son contrato aprobado. RNF-003 y RNF-012
completos siguen pendientes. Los 30 s siguen siendo periodicidad de comprobación,
no garantía, y outbox solo una mejora futura.

Pendiente inmediato: revisión del coordinador y commit local de P1 (el hash se
consulta después, no se fija aquí). La siguiente propuesta es P2 (sesiones en
identidad) según el alcance y la aceptación descritos arriba, sin implementarla
todavía.

## Bitácora de cierre documental P2a — 2026-11-25

Task `task_66824af4afca`: cargadas `ub-mode`/`orchestration`, leídos
AGENTS/CONTRIBUTING, 0004/0005, requisitos, testing, WORK_LOG de identidad,
ambos manifiestos y `results.json` final. Se consultó `git status` y `git log`
por rutas para distinguir trabajo ajeno, P1 ya versionado y P2a sin commit.
Las bitácoras anteriores describen sus momentos históricos; este apartado y
0006 fijan el estado para retomar.

Escritura exclusiva en los cuatro documentos de requisitos, este plan,
`docs/development/testing.md`, índice de decisiones y nuevo ADR 0006.
Motivo: registrar alcance real, concurrencia aprobada y evidencia sin atribuir
AMQP, WSS ni revocación global. No se tocaron contrato, servicio identidad,
catálogo, infraestructura, scripts, DB ni otros documentos. Sin commits,
staging, servicios, instalaciones, datos ni limpieza.

Evidencia del autor, no reejecutada aquí: dos arneses exit 0; DB Python 11/11,
CTest 5/5 sin skips, HTTPS 14/14 y Flutter headless 4/4 (MemoryStorage
simulada); persistencia tras reinicios, DB caída503 y TLS negativo. Expiración
con fixture vencido, no espera de 12h. Catálogo no consulta sesiones y puede
aceptar pases sin `sid` o revocados hasta `exp`.

La revisión previa `ctx_02a88699a123` detectó hallazgos; el autor registra
correcciones FK con sid distinto, cotejo de tiempos y cleanup explícito.
Después el autor añadió tres casos de interleaving deterministas verdes con
fakes, sin hilos/sleeps: build exit0, cinco grupos CTest aprobados y DB omitida
sin opt-in; no reemplaza DB real previa 5/5 sin skips. La aprobación del usuario
y la actualización posterior de WORK_LOG/contrato quedan enlazadas en 0006.
Mensaje Orca `msg_7fc6dfd8eeb0`: coordinador comunica regresión actual aprobada
typecheck/npm13/13, analyze ambos sin issues, tests admin47/47 y operativo39/39;
no se confunden con las pruebas históricas. Revisión final independiente
`ctx_9ec90d32752d` ya recibida y aprobada sin bloqueos críticos, altos ni medios;
FK, cotejo temporal, cleanup, contrato e interleaving aprobados por inspección
y evidencia. Commits pendientes del coordinador.

Verificación documental ejecutada: diff releído, `git diff --check` sin errores
y 100 enlaces locales (rutas y anclas) correctos en las ocho rutas; ADR nuevo
comprobado también sin whitespace final. Después de los
commits, obtener hashes con `git log --all --` sobre migración, servicio,
arnés/contrato y docs, sin insertar el hash del propio commit.
Continuación: confirmar commits P2a y proponer P2b con archivos/contratos/aceptación/commits,
sin repetir la revisión final ya aprobada;
P3–P6, UI Linux real, Android/keystore nativo y AMQP/WSS siguen pendientes.

### Ajuste final tras revisión — task_8378029b5d4c

Actualizadas únicamente las ocho rutas documentales autorizadas para registrar
la aprobación independiente final `ctx_9ec90d32752d` y el contrato ya alineado,
sin nuevos requisitos ni commits. La reanudación debe confirmar primero los
commits del coordinador y luego proponer P2b, sin solicitar otra vez una revisión
ya aprobada. Obtener hashes reales con `git log --all --` sobre las rutas de
migración/tests DB, servicio/tests C++, arnés/E2E/contrato y documentación;
no inventarlos ni insertar el hash del commit que contiene esta bitácora,
evitando circularidad.
