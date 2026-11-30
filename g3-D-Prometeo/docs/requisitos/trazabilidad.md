# Trazabilidad de requisitos

La aprobación procede del usuario y se limita al alcance expresado en [funcionales](funcionales.md) y [no funcionales](no_funcionales.md). La evidencia de código corresponde al backend/clientes anteriores inspeccionados en `8f7547fba9503ab2600624c73601cb0d0d4e9b1d`; sirve como referencia, no certifica implementación del reemplazo ni obliga a conservar sus contratos.

El backend Cloudflare/D1, `services/metrics_gateway`, `scripts/catalog`, `wrangler`
y `apps/cloud_api` fueron retirados del árbol actual. Las rutas
`apps/cloud_api/...`, `database/d1/...` y `scripts/catalog/...` que aparecen en
tablas históricas son nombres de evidencia retirada, no archivos vigentes; su
contenido solo puede consultarse en Git. Las comprobaciones `npm run
cloud:typecheck`/`npm test` citadas en bitácoras son históricas y ya no son
comandos del proyecto.

## Estado actual (2026-11-27)

La matriz y las bitácoras siguientes son **históricas** y describen el punto de
partida y los incrementos por separado. El estado vigente del código es:

- **Implementado y probado:** identidad (login, restauración, logout, sesiones,
  empleados y asignaciones), catálogo administrativo y semilla demo, operación
  (layout visual, pedidos, personalización, entrega, traslado, cuentas
  divididas, propina, cambio, cobros, cierre, historial y actividades), reportes
  (`summary`, `sales`, `overview`), tiempo real WSS, eventos AMQP entre
  servicios, gateway NGINX, descubrimiento LAN y ambos clientes Flutter.
- **Verificado en Linux:** UI renderizada de ambos clientes, E2E de transporte
  e integraciones opt-in contra el stack real.
- **No verificado:** UI web, keystore físico, aceptación en Android/iOS físicos.
- **Pendiente:** sincronizador y copias Cloudflare D1/KV, TLS interno de
  MongoDB, outbox/reintento de eventos, multi-instancia y restauración.

Los contratos vigentes están en [contratos](../contratos/README.md) y las
comprobaciones en [verificación](../development/testing.md).

## Matriz

La matriz inicial conserva verificaciones propuestas para los dominios pendientes.
Las referencias al stack anterior de esa matriz son evidencia histórica; el
Compose vigente ya incorpora identidad y catálogo locales, no el backend cloud.
El primer recorrido de identidad tiene pruebas concretas en la sección siguiente;
sus resultados se registran en [verificación](../development/testing.md).
Las decisiones pendientes del [índice](README.md#decisiones-pendientes) limitan
la aceptación de sus partes todavía indefinidas.

| Requisito aprobado | Componentes objetivo | Evidencia existente y diferencia con el objetivo | Verificación propuesta |
| --- | --- | --- | --- |
| [RF-001](funcionales.md#rf-001-roles-del-sistema) Roles | Flutter, identidad Drogon | `apps/cloud_api/features/admin/routes.ts:16-18` admite waiter/kitchen/cashier/manager además del admin; no acredita dos roles | Inspeccionar roles disponibles y probar cuentas mesero/administrador; validar permisos y tratamiento legacy cuando se decidan PEN-01/PEN-06 |
| [RF-002](funcionales.md#rf-002-medios-de-pago-combinables) Pagos | Flutter, operación Drogon, PostgreSQL operación | `apps/cloud_api/features/orders/helpers.ts:279` enumera tres medios; `routes.ts:434-545` en esa feature registra un medio por cuenta separada; la pantalla `apps/operational_client/lib/features/rooms/multiple_payment_placeholder_page.dart:3-18` está vacía | Demostrar cada medio, cada par y los tres en todas las permutaciones; comprobar que se conserva la combinación registrada; completar reglas de PEN-02/PEN-05 |
| [RF-003](funcionales.md#rf-003-cuenta-por-productos-seleccionados) División | Flutter, operación Drogon | `apps/cloud_api/features/orders/routes.ts:367-431` persiste asignaciones en medias unidades; esa granularidad no está aprobada para el reemplazo | Seleccionar subconjunto de productos distintos y comprobar la cuenta presentada y los no seleccionados; ampliar tras PEN-02/PEN-03 |
| [RF-004](funcionales.md#rf-004-propina-porcentual) Propina | Flutter, operación Drogon | `apps/cloud_api/features/orders/routes.ts:483-491` calcula propina con reglas anteriores, no aprobadas para el objetivo | Inspeccionar botón y porcentaje; verificar importe solo después de aprobar base y redondeo en PEN-04 |
| [RF-005](funcionales.md#rf-005-respaldo-horario-incremental-confirmado) Respaldo | Sincronizador local, D1/KV | `wrangler.jsonc:29-35` configura D1 como base del backend anterior, no un respaldo; no se identificó sincronizador horario incremental objetivo | Verificar período de una hora, punto de partida incremental y avance solo confirmado; concretar escenarios de checkpoint con PEN-08 |
| [RNF-001](no_funcionales.md#rnf-001-componentes-de-la-arquitectura-objetivo) Componentes | Flutter, NGINX, cinco servicios Drogon | `apps/cloud_api/index.ts:1-14,131-146` compone Hono/Worker, no servicios Drogon; `docker-compose.yml:31-118` describe el stack anterior | Revisar inventario, despliegue, HTTPS por gateway hacia REST y WSS directo a tiempo real; definir contratos con PEN-10 |
| [RNF-002](no_funcionales.md#rnf-002-propiedad-de-datos-por-servicio) Datos | PostgreSQL identidad/catálogo/operación, Mongo reportes | `database/d1/migrations/0001_initial_schema.sql:4-312` mezcla dominios en D1; `0012_drop_sales_metrics.sql:9-13` elimina métricas D1; no acredita PostgreSQL por servicio | Revisar propiedad de datos, historial de operación y proyecciones Mongo contra la asignación de PEN-07 |
| [RNF-003](no_funcionales.md#rnf-003-eventos-entre-dominios) Eventos | Catálogo, operación, RabbitMQ TLS | `apps/cloud_api/features/orders/validation.ts:42-75` consulta catálogo en la misma D1; no demuestra intercambio por RabbitMQ | Trazar un cambio catálogo → RabbitMQ TLS → operación e inspeccionar ausencia de canal síncrono alternativo; completar PEN-05/PEN-10 |
| [RNF-004](no_funcionales.md#rnf-004-realtime-mediante-wss) Realtime | Flutter, realtime Drogon, identidad, RabbitMQ | `apps/cloud_api/index.ts:109-128` y `infrastructure/realtime/restaurant_coordinator.ts:93-105` dentro de cloud_api usan Durable Object, no Drogon | Establecer WSS autenticado directamente al servicio objetivo y recibir un evento; ampliar autorización/reconexión tras PEN-01/PEN-05/PEN-10 |
| [RNF-005](no_funcionales.md#rnf-005-cloudflare-solo-para-respaldo) Nube acotada | Sincronizador local, D1/KV | `apps/cloud_api/index.ts:58-77` reenvía mutaciones de producto al coordinador cloud; no satisface la exclusividad de respaldo | Revisar recorridos sin Cloudflare como backend y sincronizador sin negocio; contrastar RF-005 |
| [RNF-006](no_funcionales.md#rnf-006-reemplazo-completo) Reemplazo | Documentación e inventario ejecutable objetivo | `wrangler.jsonc:3-4,15-35` conserva el backend anterior; permanece sin cambios en este incremento documental | Revisar una sola arquitectura documentada ahora; comprobar retiro ejecutable únicamente en un incremento posterior autorizado |
| [RNF-007](no_funcionales.md#rnf-007-datos-y-tablas-existentes) Conservación | Propietarios de datos, diseño de migración | `database/d1/migrations/0001_initial_schema.sql:4-312`, `0002_cloud_sessions.sql:9-20` y `0010_split_order_payments.sql:1-34` son fuentes de inventario, no un plan de migración | Revisar mapa tabla-servicio y excepciones propuestas antes de autorizar migración; comprobar ausencia de borrados en este incremento |
| [RNF-008](no_funcionales.md#rnf-008-migraciones-d1-acumulativas) Evolución D1 | Esquema del respaldo D1 | `database/d1/migrations/README.md:1-3` establece evolución acumulativa; migraciones presentes 0001–0013 | Revisar diff de futuras migraciones e inventario de desplegadas; catálogo no cambia D1, sus nuevas migraciones PostgreSQL se trazan en RNF-011 |

Las rutas abreviadas dentro de una misma celda pertenecen a la feature o carpeta indicada expresamente en ella; no son endpoints públicos ni ubicaciones de los servicios futuros.

## Primer recorrido de identidad

| Requisito | Componentes y contrato | Pruebas asociadas | Estado |
|---|---|---|---|
| RF-006 | Identidad, gateway y ambos logins; `docs/contratos/identidad.md` | `services/identity/tests/security_tests.cpp`, `scripts/tests/test_identity_e2e.py`, `apps/admin_client/test/admin_identity_test.dart`, `apps/operational_client/test/client_identity_test.dart` | Aprobadas; 12 E2E HTTPS y 4 integraciones Flutter reales para el recorrido |
| RF-007 | JWT, clave de instalación, almacenamiento seguro y restauración | `apps/packages/device_auth/test/installations_test.dart`, `identity_integration_test.dart`, `scripts/tests/test_identity_e2e.py` | Aprobadas con instalaciones simuladas; hardware pendiente |
| RF-008 | Bootstrap PostgreSQL, fixtures opt-in y retirada del registro inicial | `database/postgres/tests/test_commands.py`, `integration_postgres.py`, pruebas de widgets administrativas y E2E | Aprobadas |
| RF-009 | Logout HTTP y eliminación local de token/clave | `apps/packages/device_auth/test/identity_client_test.dart`, `secure_storage_test.dart`, `identity_integration_test.dart`, pruebas de wrappers y E2E | Aprobadas; almacenamiento real físico pendiente |
| RNF-002 | Un PostgreSQL, tres bases y credenciales separadas | `database/postgres/tests/integration_postgres.py`: acceso propio/cruzado, permisos y TLS | 7/7 integraciones aisladas antes/después de reinicio y recorrido conjunto aprobados |
| RNF-009 | RS256, DPoP y HTTPS de extremo a extremo | Tests C++ de seguridad/HTTP/configuración, tests de clave/transporte Flutter, `api_gateway/tests/test_gateway.py` y E2E independiente | Aprobadas; test C++ DB aislado se omite sin opt-in, aceptación E2E usa conexiones reales |
| RNF-010 | `AGENTS.md`, features, READMEs y separación por responsabilidad | Revisión de código y registros TDD de cada componente | Sin métricas cuantitativas de herramientas auxiliares |

Las rutas abreviadas de pruebas de esta sección se resuelven dentro del directorio
de pruebas nombrado en la misma celda. Los registros de workers distinguen pruebas
simuladas de conexiones reales; no reemplazan una ejecución en dispositivo físico.

## Incremento administrativo de catálogo

Contrato normativo: [catálogo](../contratos/catalogo.md); decisión
[0003](../arquitectura/decisiones/0003_catalogo_administrativo_local.md).
El estado es **implementado con pruebas por componente y E2E de transporte
Flutter headless contra stack real aprobado**, sin atribuir E2E a mocks o a un
listener aislado. RF-012 conserva evidencia de widgets separada: el E2E no
prueba renderizado ni keystore físico.

| Requisito | Componentes / implementación | Pruebas y evidencia |
|---|---|---|
| RF-010 | `services/catalog/features/catalog/{domain,mutations,read_model,http_controller}.cpp` | `services/catalog/tests/{domain,http,postgres,network}_tests.cpp`: contrato, rollback, permutaciones, concurrencia, asignación hall externa, baja lógica; resultados en `services/catalog/WORK_LOG.md` |
| RF-011 | `database/postgres/seed_development.py`, `seeds/catalog_development.sql` en ese componente | `database/postgres/tests/{test_commands,integration_postgres}.py`: opt-in, no sobrescritura, secuencias, semilla concurrente; `database/postgres/WORK_LOG.md` |
| RF-012 | `apps/admin_client/lib/features/dashboard/menus/` | `apps/admin_client/test/catalog_partial_loading_test.dart`: 7 widgets incluyendo espera/fallo/recuperación, preservación de IDs y entrada dashboard; `scripts/local/CATALOG_WORK_LOG.md`, sección carga parcial |
| RNF-011 seguridad | `services/catalog/features/auth/`, `api_gateway/default.conf.template`, `apps/packages/device_auth/lib/src/identity_client.dart` | Tests seguridad/HTTP/network C++; `api_gateway/tests/test_gateway.py`; `apps/packages/device_auth/test/{identity_client_test,resource_tls_test}.dart`; `apps/admin_client/test/catalog_transport_test.dart`; bitácoras servicio/infraestructura |
| RNF-011 datos | `database/postgres/migrations/catalog/0001_catalog.sql`, `0002_dpop_replays.sql`, `0003_product_value_bigint.sql`; `services/catalog/features/catalog/mutations.cpp` | `database/postgres/tests/{test_migrations,integration_postgres}.py`, `services/catalog/tests/postgres_tests.cpp`: límites exactos, checksums, replay atómico, serialización; bitácoras DB/servicio |
| RNF-001 / RNF-002 | `docker-compose.yml`, `scripts/local/dev_tls.py`, `database/postgres/initialize.py` | `scripts/local/{test_prepare_dev,test_compose}.py` y pruebas DB de TLS/ACL; operación sigue sin esquema, no valida los cinco servicios objetivo |
| RF-010 / RNF-011 conjunto | Transporte admin y `device_auth` → NGINX → identidad/catálogo Drogon → PostgreSQL reales | `services/catalog/tests/run_flutter_e2e.py` y `flutter_catalog_e2e_test.dart`: fases initial/restored aprobadas, CA verificada, login, contrato, autorización y persistencia tras reinicio; evidencia detallada en verificación |
| RNF-003 / RF-005 / RNF-005 | Eventos y sincronizador fuera del incremento | Sin pruebas de aceptación ejecutadas para RabbitMQ, copias ni restauración; siguen pendientes, no aprobadas |

Resultados, omisiones y límites concretos:
[verificación de catálogo](../development/testing.md#resultado-del-incremento-de-catálogo).
Los nombres entre llaves en esta tabla agrupan archivos del mismo directorio,
no designan un archivo literal.

## Incremento P1: broker RabbitMQ aislado

La decisión es [0005](../arquitectura/decisiones/0005_rabbitmq_aislado_p1.md).
P1 está **implementado y aceptado** el 2026-11-25, documentado en `25023b8`
(el texto de 0005 conserva el momento previo al commit). La topología y las ACL son de laboratorio: no son el contrato definitivo
de eventos y no añaden productores ni consumidores de negocio. La evidencia
detallada está en [infrastructure/rabbitmq/WORK_LOG.md](../../infrastructure/rabbitmq/WORK_LOG.md).

| Requisito | Componentes / implementación | Pruebas y evidencia | Estado |
|---|---|---|---|
| [RNF-016](no_funcionales.md#rnf-016-broker-local-amqp-0-9-1tls-aislado) | `docker-compose.yml` (servicio `rabbitmq`), `infrastructure/rabbitmq/{rabbitmq.conf,definitions.json,enabled_plugins,entrypoint.sh}`, `scripts/local/{prepare_dev.py,dev_tls.py,provision_rabbitmq.py}` | Suite `scripts/local` 76 OK (1 omitida), `test_compose` 23/23, provisionador 19 OK + 1 omitida, `--check` real sin diferencias, sonda AMQP 12/12, arnés 42 OK (25 omitidas) y `run_rabbitmq_tests.py` exit 0 con reinicio propio | **Implementado y aceptado**; documentación `25023b8` |
| [RNF-012](no_funcionales.md#rnf-012-canales-exclusivos-de-comunicación) | Solo el broker aislado; sin servicios consumidores ni WSS | El arnés comprueba TLS sin mTLS, 5671 único, 5672/15672 cerrados y AMQP petición/respuesta; no prueba canales completos entre servicios | **Parcial**: P1 no completa el requisito |
| [RNF-003](no_funcionales.md#rnf-003-eventos-entre-dominios) | Sin productores de catálogo ni consumo en operación | No hay prueba catálogo→RabbitMQ→operación; instalar el broker no satisface el requisito | **Pendiente** |
| [RNF-010](no_funcionales.md#rnf-010-separación-de-responsabilidades-y-código-limpio) | Configuración, entrypoint, provisionador y arnés con archivos de responsabilidad acotada | Revisión de estructura; sin métricas de herramientas auxiliares | Aplicado a P1, sin métricas |

El reinicio de la aceptación afectó solo al contenedor de la corrida; el marcador
persistió y topología/ACL quedaron idénticas. No se publicaron puertos host y no
aparecieron secretos en el manifiesto ni en los logs. No se demuestran
exactly-once, entrega garantizada, confirmaciones, outbox, DLQ ni durabilidad
ante borrado del volumen.

### Validación de este incremento documental P1

El worker documental releyó los archivos permitidos y el informe de aceptación,
pero **no reejecutó** las pruebas ni los contenedores; los resultados de la tabla
proceden de la corrida de aceptación y del informe. No se modificaron código,
Compose, scripts, pruebas, `.env.example`, `diagrams/`, datos ni recursos
conservados. Sin commits, staging ni push.

## Incremento P2a: sesiones persistentes en identidad

Decisión [0006](../arquitectura/decisiones/0006_sesiones_persistentes_identidad_p2a.md);
aceptación real y revisión final independiente aprobadas; commits
`08e4bb6`, `70f95a0`, `4c1b2a6`, `c7809fc` confirmados por historial.
P2 no está completo. La evidencia procede del
[WORK_LOG de identidad](../../services/identity/WORK_LOG.md) y
[verificación P2a](../development/testing.md#resultado-de-p2a-sesiones-persistentes),
no de ejecuciones de este worker.

| Requisito | Componentes / implementación | Evidencia real / pendiente |
|---|---|---|
| RF-013 parcial, RF-007, RNF-002 | `database/postgres/migrations/identity/0003_sessions.sql` (`identity0003sessions`), `services/identity/features/sessions/` y `features/auth/` | Registro antes de entregar JWT, `sid` CSPRNG 32 bytes/base64url43 y consulta activa cotejando sub/aud/jkt/iat/exp; Python DB 11/11 y CTest 5/5 sin skips; persistencia tras reinicios |
| RF-014 parcial, RF-009 | AuthService, sesiones y controlador HTTP de identidad | HTTPS 14/14: revocada401, otra200, segundo logout401 y JWT sin sid401; cierre WSS no implementado |
| RNF-009 | JWT RS256/12h/cnf.jkt, DPoP y TLS existentes | Regresión HTTPS, TLS negativo y DB caída503; Flutter headless4/4 con MemoryStorage simulada, no UI/Android/keystore; expiración con fixture, no espera12h |
| RF-014 / RNF-009 concurrencia | Consulta activa y actualización de revocación separadas, sin locks nuevos | `services/identity/tests/session_interleaving_tests.cpp`: tres casos deterministas verdes con AuthService/JWT/DPoP reales y repositorios fake, sin hilos/sleeps; solicitud ya autorizada termina tras logout, nuevas lecturas401, logout simultáneos pueden204 y secuencial repetido401; replay aún rechazado |
| RF-013/014 restantes, RNF-004/012 | Consulta de estado AMQP P2b y futuro WSS P5 | P2b implementado y E2E real revisado, ver sección siguiente; posesión WSS y cierre/propagación pendientes |

Catálogo sigue validando JWT localmente sin consultar `sessions`: puede aceptar
pases sin `sid` y revocados hasta `exp`. No hay prueba ni garantía de
revocación global. La revisión previa `ctx_02a88699a123` halló defectos de
prueba/validación/cleanup; sus correcciones fueron aprobadas por inspección y
evidencia en la revisión final `ctx_9ec90d32752d`, junto con contrato e
interleaving, sin bloqueos críticos, altos ni medios.
Regresiones actuales comunicadas por coordinador: typecheck aprobado, npm13/13,
analyze ambos sin incidencias y Flutter admin47/47, operativo39/39. Build
interleaving: cinco grupos aprobados y DB omitida sin opt-in; no sustituye
DB real previa 5/5. Revisión final `ctx_9ec90d32752d` aprobada; con
los commits del coordinador ya registrados, P2b avanzó según la sección siguiente;
no repetir esa revisión.
Manifiestos conservados:
`/tmp/opencode/identity-sessions-m4u9irfe/manifest.json` y
`/tmp/opencode/identity-sessions-jb01st76/manifest.json`.

## Incremento P2b: consulta de estado AMQP verificada

Topología/provisión y adaptador implementados y aceptados; E2E real completado
y revisado por el coordinador, sin commits P2b. Cierre documental sujeto a su
revisión. [Contrato vigente](../contratos/identidad.md#consulta-de-estado-amqp-p2b-laboratorio-verificado):
**ACTIVE es estado de sesión, no posesión ni autorización WSS**.

| Requisito existente | Implementación / referencia portable | Evidencia registrada y límite |
|---|---|---|
| RF-013 parcial / RNF-012 parcial | [Adaptador AMQP](../../services/identity/features/sessions/amqp_transport.cpp), [configuración](../../services/identity/config.cpp), [tests C++](../../services/identity/tests/session_amqp_tests.cpp) | Consulta SID por AMQP/TLS: ACTIVE; validaciones estrictas, correlación propiedad+cuerpo, confirm antes de ack y estados negativos. CTest histórico 7/7 sin skips; unitarios usan fakes, no prueban posesión WSS |
| RF-014 parcial / RF-009 | [E2E real](../../scripts/tests/run_session_amqp_e2e.py), [9 tests brokerless del arnés](../../scripts/tests/test_run_session_amqp_e2e.py) | Login HTTPS/DPoP 200 → ACTIVE; logout 204 → INVALID_SESSION para el mismo SID. No aviso ni propagación/cierre socket |
| RNF-009 / RNF-012 parciales | Mismo adaptador y arnés; [topología](../../infrastructure/rabbitmq/service_definitions.json), [provisión](../../scripts/local/provision_identity_amqp.py), [tests de provisión](../../scripts/local/test_provision_identity_amqp.py) | TLS con CA/hostname, ACL de laboratorio separadas P1; sin SID → INVALID_REQUEST, DB inaccesible → UNAVAILABLE. Identidad/broker inaccesibles → error temporal cerrado del cliente de aceptación, no realtime implementado. Sin SLO ni garantías de entrega |
| RNF-004 / RF-013/014 restantes | Futuro realtime/WSS y ambos clientes | Pendientes posesión WSS, propagación/cierre socket, cliente operativo AMQP real, expiración real de 12 h y reconexión; P2 global/P3–P6 no aceptados |

Resultados históricos, no reejecutados por este cierre: 9 brokerless,
CTest 7/7, npm 13/13 y Flutter 47/47 / 39/39; analyze/typecheck exit 0.
Detalle y distinción de nuevas regresiones documentales en
[plan](../desarrollo/incrementos_tiempo_real_operacion.md#cierre-documental-p2b--2026-11-25).
Evidencia local no portable: `/tmp/opencode/p2b-session-e2e-worker/report.md`
y `/tmp/opencode/session-amqp-e2e-n8cj8v0m/results.json`. Las referencias al
código/tests anteriores permiten revisión desde el repositorio, no certifican
por sí solas otra ejecución de aceptación.

Limpieza posterior autorizada completada: 37 contenedores, 22 redes y 16
volúmenes nuevos retirados; 55 contenedores originales intactos en los campos
inspeccionados. Evidencias/fixtures privados conservados; manifiestos E2E
anteriores históricos, no inventario de servicios aún existentes. Informes
locales `cleanup-report.md` y `cleanup-verification.json` en el directorio del
informe E2E. No se ha repetido aceptación ni limpieza en esta tarea.

## Incremento P3-1: esquema de operación

El esquema físico mínimo de layout está **implementado y probado**; no se
declara aceptado P3 ni satisfechas las aceptaciones funcionales de RF-015/RF-016.

| Requisito | Implementación / referencia portable | Evidencia y límite |
|---|---|---|
| RF-015 parcial / RF-016 parcial | [`0001_operation_layout.sql`](../../database/postgres/migrations/operation/0001_operation_layout.sql), [`migrations.py`](../../database/postgres/migrations.py), [`initialize.py`](../../database/postgres/initialize.py) | `hall`, `hall_tables`, `hall_walls`, `table_groups`, `table_group_members`, `employee_halls`; nombre único, identificador único por salón, dimensiones/rotación, PKs de asignaciones, baja lógica por `hidden_at`, versiones separadas. Sin HTTP, CRUD, permisos, eventos, historial ni UI |
| RNF-002 parcial | Base `prometeo_operation` con usuario propio y migraciones registradas en su `prometeo_migrations.versions` | Unitarios del runner (dominio aprobado, secuencia y checksum) e integración PostgreSQL opt-in: tablas/constraints, reejecución idempotente, checksum alterado rechazado y ausencia de `status`/historial. Sin importación ni copia a D1 |

El detalle de comandos, resultados y límites consta en el
[plan](../desarrollo/incrementos_tiempo_real_operacion.md#evidencia-p3-1-esquema-de-operación).

## Incremento P3-2a: contrato y lecturas de operación con gateway

Implementadas **solo lecturas** de salones/layout, autorización emparejada,
replay propio de operación, gateway y Compose. No se declara aceptado P3 ni
satisfechas las aceptaciones funcionales completas de RF-015/RF-016.

| Requisito | Implementación / referencia portable | Evidencia y límite |
|---|---|---|
| RF-015 parcial | [`services/operation`](../../services/operation), [contrato](operacion.md), [`0002_dpop_replays.sql`](../../database/postgres/migrations/operation/0002_dpop_replays.sql) | Admin lista todos (ocultos con `hidden=true`) y obtiene cualquier layout; waiter solo asignados no ocultos. No asignado u oculto para waiter: 403; inexistente: 404. Sin escrituras, edición de layout, pedidos, eventos ni UI |
| RF-016 parcial | `hidden_at` leído como `hidden`; assignment desde `employee_halls` | El salón oculto desaparece para waiter y sigue visible para admin, conservando tablas/paredes/grupos. No hay comando de baja lógica ni historial en este incremento |
| RNF-002 parcial | `services/operation` + `prometeo_operation` + `public.dpop_replays` | Consultas transaccionales de solo lectura por `id`, replay persistente con unicidad `(jkt,jti)` y migración acumulativa propia. Sin llamada a identidad, sesiones o catálogo |
| RNF-001 parcial | Gateway `api_gateway/default.conf.template`, Compose | Rutas `/api/v1/operation/` con TLS verificado, `proxy_ssl_name operation`, CORS/duplicados y `/health` reescrito; servicio sin puerto al host |

El detalle de comandos, resultados y límites consta en el
[plan](../desarrollo/incrementos_tiempo_real_operacion.md#evidencia-p3-2a-lecturas-de-operación).

## Incremento P3-3a: salones y asignaciones

Implementadas **cuatro escrituras acotadas** de salón, exclusivas de
administrador. No se declara aceptado P3 ni satisfechas las aceptaciones
funcionales completas de RF-015/RF-016; geometría, otros CRUD, UI y eventos
siguen pendientes.

| Requisito | Implementación / referencia portable | Evidencia y límite |
|---|---|---|
| RF-015 parcial | [`services/operation`](../../services/operation), [contrato](operacion.md) | `POST /api/v1/operation/halls` (201, nombre único, 409 `HALL_EXISTS`), `PATCH /halls/{id}` (200, ocultar/desocultar), asignación y desasignación idempotentes (204). Solo admin; waiter válido 403 `ADMIN_REQUIRED`. Sin geometría, edición de layout, pedidos ni UI |
| RF-016 parcial | `hidden_at`, `permissions_version`, `updated_at` | Ocultación lógica sin borrado; la versión de permisos solo cambia con ocultación o asignación efectiva. Sin historial, eventos ni retirada física |
| RNF-002 parcial | `services/operation` + `prometeo_operation` | Escrituras paramétricas en transacción, unicidad real en base (sin preconsulta TOCTOU) e idempotencia; pruebas PostgreSQL opt-in de persistencia, concurrencia y versiones. Sin consulta a identidad ni verificación de usuarios asignados |

El detalle de comandos, resultados y límites consta en el
[plan](../desarrollo/incrementos_tiempo_real_operacion.md#evidencia-p3-3a-salones-y-asignaciones).

## Incremento P3-3b: estructura del layout

Implementadas **ocho escrituras acotadas** de mesas, paredes, grupos y enlaces,
exclusivas de administrador. No se declara aceptado P3 ni satisfechas las
aceptaciones funcionales completas de RF-015/RF-016; actualización de
geometría, comandos parciales, UI y eventos siguen pendientes.

| Requisito | Implementación / referencia portable | Evidencia y límite |
|---|---|---|
| RF-015 parcial | [`services/operation`](../../services/operation), [contrato](operacion.md) | Alta/borrado de mesas y paredes, alta/borrado de grupos y enlace/desenlace idempotente mesa-grupo. Solo admin; waiter válido 403 `ADMIN_REQUIRED`. Identificadores únicos por salón, 409 `TABLE_EXISTS`/`GROUP_EXISTS`, 409 `RESOURCE_IN_USE` al borrar o mover una mesa enlazada y 404 de scoping. Sin edición de posición/tamaño, pedidos ni UI |
| RF-016 parcial | `layout_version`, `updated_at`, borrado transaccional de grupo y enlaces | `layout_version` sube solo con entidad o enlace efectivo; `permissions_version` no cambia; `updated_at` acompaña los cambios efectivos. Sin historial ni eventos |
| RNF-002 parcial | `services/operation` + `prometeo_operation` | SQL paramétrico, transacciones para más de una sentencia, unicidad en base sin preconsulta TOCTOU y pruebas PostgreSQL opt-in de unicidad, scoping, conflictos, idempotencia, borrado con enlaces y concurrencia |

El detalle de comandos, resultados y límites consta en el
[plan](../desarrollo/incrementos_tiempo_real_operacion.md#evidencia-p3-3b-estructura-del-layout).

## Incremento P4a: comandos parciales de geometría

Implementados `PATCH` parciales de mesa y pared, exclusivos de administrador,
con versión de layout atómica y serialización por salón. No se declaran eventos,
historial, snapshots ni aceptación completa de RF-017.

| Requisito | Implementación / referencia portable | Evidencia y límite |
|---|---|---|
| RF-017 parcial | [`services/operation/features/halls`](../../services/operation/features/halls), [contrato](operacion.md) | Solo se actualizan propiedades enviadas; propiedades distintas concurrentes se conservan y en el mismo campo gana el último procesado. `version` de cliente es informativa: una versión vieja no rechaza. `layout_version` sube una vez por cambio efectivo; no-op no incrementa |
| RF-015 parcial | Mismas rutas y pruebas | Solo admin; waiter 403 `ADMIN_REQUIRED`; 404 de hall/entidad y scoping estricto por salón. Sin UI de edición ni escrituras en clientes |
| RNF-002 parcial | `postgres.cpp`, pruebas PostgreSQL opt-in | Todas las mutaciones bloquean primero la fila `hall` y después la entidad; pruebas deterministas de `PATCH` concurrente con `DELETE` y con alta sin deadlock ni pérdida de actualizaciones/incrementos. SQL paramétrico con columnas fijas |

El detalle consta en el
[plan](../desarrollo/incrementos_tiempo_real_operacion.md#evidencia-p4a-comandos-parciales-de-geometría).
Eventos RabbitMQ, permiso con versión separada, snapshot sin rollback e historial
siguen pendientes.

## Incremento P4c: edición de geometría por mesero asignado

Los dos `PATCH` de geometría admiten ahora al mesero **asignado** al salón y con
el salón visible; el resto de escrituras siguen siendo solo de administrador. No
se declaran completas RF-015/RF-017 ni la aceptación funcional.

| Requisito | Implementación / referencia portable | Evidencia y límite |
|---|---|---|
| RF-015 parcial | `can_edit_layout` + `hall_for_user` en [`services/operation/features/halls`](../../services/operation/features/halls), [contrato](operacion.md) | Mesero asignado y visible edita geometría; no asignado u oculto 403 `HALL_FORBIDDEN`; estructura, salones y asignaciones 403 `ADMIN_REQUIRED`. Sin UI operativa de edición ni permisos adicionales |
| RF-017 parcial | Reutiliza los `PATCH` de P4a | Se conservan cuerpo parcial, `layoutVersion` atómica, no-op y orden único de bloqueo. La autorización se evalúa antes del comando; la revocación no es inmediata |

El detalle consta en el
[plan](../desarrollo/incrementos_tiempo_real_operacion.md#evidencia-p4c-edición-de-geometría-por-mesero).

## Incremento P3-5: asignaciones y gestión administrativa

Añade la consulta de asignaciones por salón y lleva la gestión de salones y
asignaciones a la UI administrativa. Los clientes pueden editar geometría en su
vista de operación, con el backend como autoridad de permisos.

| Requisito | Implementación / referencia portable | Evidencia y límite |
|---|---|---|
| RF-015 parcial | `GET /halls/{id}/employees` en [`services/operation/features/halls`](../../services/operation/features/halls), [contrato](operacion.md), UI admin en [`operation_reads`](../../apps/admin_client/lib/features/operation_reads) | Admin lista ids ascendentes y gestiona crear/ocultar/asignar/quitar; mesero 403 `ADMIN_REQUIRED`; 404 de scoping. UI muestra solo ids, sin nombres de identidad |
| RNF-002 parcial | Consulta `LEFT JOIN` paramétrica en `REPEATABLE READ READ ONLY` | Distingue salón vacío de inexistente sin segunda consulta; pruebas PostgreSQL opt-in y E2E de gateway con asignación, orden, scoping y baja |
| RF-015 UI | Clientes `operation_reads` de admin y operativo | Edición de geometría desde ambas apps; admin ve ocultos y gestiona; el operativo traduce 403/404/401 y no replica reglas locales |

El detalle consta en el
[plan](../desarrollo/incrementos_tiempo_real_operacion.md#evidencia-p3-5-asignaciones-y-gestión-administrativa).

## Incremento P5a: handshake WSS de realtime

Implementado el upgrade WSS con DPoP en cabeceras, anti-replay local y consulta
de sesión a identidad por AMQP. No hay suscripciones, eventos, permisos por
salón, cierre por logout ni integración de stack; no completa P5.

| Requisito | Implementación / referencia portable | Evidencia y límite |
|---|---|---|
| RF-013 parcial | [`services/realtime`](../../services/realtime), [contrato](realtime.md) | JWT RS256 local con aud/role emparejados y DPoP ES256 en el upgrade; `htu` sin query, sin token en URL; anti-replay `(jkt,jti)` en memoria; solo ACTIVE de identidad acepta. Sin introspección de token ni revocación global |
| RNF-009 parcial | Mismo servicio y pruebas | TLS de listener; consulta AMQP TLS con verificación y 5 s; fallo de identidad/broker rechaza con 4401. Sin multi-instancia segura ni persistencia del anti-replay |
| RNF-012 parcial | WSS directo al servicio, AMQP P2b para sesión | Solo ping/pong/error; sin datos de negocio ni suscripciones. Integrado en Compose bajo perfil `realtime`, en loopback para hosts locales y en `0.0.0.0` para un host LAN explícito; el gateway no participa |

El detalle consta en el
[plan](../desarrollo/incrementos_tiempo_real_operacion.md#evidencia-p5a-handshake-wss-de-realtime).

La integración local (Compose, certificados, credenciales y puerto WSS) y el
E2E real de WSS con identidad por AMQP quedaron verificados en un incremento
posterior: login real, `ping`/`pong`, 4401 sin cabeceras/proof inválido/replay/
token en query/sesión tras logout, paradas de identidad o broker y recuperación.
La cola reply P2b es compartida, con un solo consumidor previsto.

## Incremento P4-eventos: publicación de eventos de operación

Operación publica eventos de layout y permisos después del COMMIT en un exchange
topic aislado. No hay consumidor realtime todavía; no completa RF-018.

| Requisito | Implementación / referencia portable | Evidencia y límite |
|---|---|---|
| RF-018 parcial | [`services/operation/features/events`](../../services/operation/features/events), [contrato](operacion.md#eventos-amqp-de-operación-p4) | 15 kinds con `hallId`, versiones de layout/permisos, entidad, campos cambiados y `occurredAt`. Sin consumidor, replay ni snapshot en cliente |
| RNF-014 parcial | Publicación posterior al COMMIT y solo si la mutación fue efectiva | Best effort sin outbox ni reintento: un fallo no revierte ni cambia la respuesta; reparación por recarga HTTPS. Sin orden global ni exactly-once |
| RNF-012 parcial | [`operation_definitions.json`](../../infrastructure/rabbitmq/operation_definitions.json), [provisión](../../scripts/local/provision_operation_amqp.py) | Vhost propio, exchange topic durable, TLS, publicador con write al exchange y consumidor limitado a colas realtime. Sin integración Compose todavía |

El detalle consta en el
[plan](../desarrollo/incrementos_tiempo_real_operacion.md#evidencia-p4-eventos-publicación).

## Incrementos P5b/P5c: contratos de permisos y revocación

Operación responde consultas AMQP de asignación/visibilidad y identidad publica
la revocación de una sesión tras logout. Realtime aún no los consume.

| Requisito | Implementación / referencia portable | Evidencia y límite |
|---|---|---|
| RF-015 parcial | [`services/operation/features/permissions`](../../services/operation/features/permissions), [contrato](operacion.md#consulta-amqp-de-permisos-p5b) | Reply con asignación, oculto y versiones; sin roles. 9/9 CTest (1 opt-in), PostgreSQL real y E2E TLS/ACL con admin, meseros, oculto, inexistente y DB caída |
| RF-014 parcial | [`services/identity/features/sessions`](../../services/identity/features/sessions), [contrato](identidad.md#evento-de-revocación-de-sesión-p5c) | Evento `session.revoked` solo tras logout efectivo; broker caído no cambia el 204 ni reintenta. Sin consumidor realtime todavía |
| RNF-012 parcial | Topología/provisión aditivas en ambos vhosts | ACL de publicador/consumidor acotadas; provisioning 19/19 y 21/21. Sin consumes realtime ni exactly-once |

El detalle consta en el
[plan](../desarrollo/incrementos_tiempo_real_operacion.md#evidencia-p5bc-contratos-de-permisos-y-revocación).

## Incremento P5d: suscripciones y eventos realtime

Realtime acepta suscripciones por salón, consulta permisos a operación, reenvía
eventos reales y cierra los WSS de una sesión revocada. Integrado en Compose y
verificado con consumidores AMQP reales.

| Requisito | Implementación / referencia portable | Evidencia y límite |
|---|---|---|
| RF-018 parcial | [`services/realtime/features/subscriptions`](../../services/realtime/features/subscriptions), [contrato](realtime.md) | `subscribe`/`unsubscribe`/`event` con versiones; admin siempre, mesero asignado y visible; `hall.hidden` y `employee.removed` retiran con `HALL_FORBIDDEN`. Sin snapshot ni replay |
| RF-014 parcial | Consumidor de `session.revoked` | Logout real cierra 4401 solo la sesión revocada; la otra sigue recibiendo eventos. Sin garantía si el evento se pierde |
| RNF-012 parcial | Topología/ACL y Compose | Consumidores reales con prefetch 1 y ack; 8 claves de operación y 20 variables; cola de eventos por instancia. Reconexión AMQP con backoff; sin multi-instancia ni reconexión del cliente WSS |

El detalle consta en el
[plan](../desarrollo/incrementos_tiempo_real_operacion.md#evidencia-p5d-suscripciones-y-e2e-real).

## Incremento P5e: robustez realtime

Los consumidores AMQP reconectan con backoff acotado, la auditoría de permisos
corre cada 30 s y el JWT vencido cierra el WSS. Si la auditoría no puede
confirmar permisos, la suscripción **no recibe eventos** hasta confirmar
(suspensión con aviso único), conforme a 0004; una denegación definitiva retira.

| Requisito | Implementación / referencia portable | Evidencia y límite |
|---|---|---|
| RNF-013/RF-014 parciales | [`subscriptions/audit`](../../services/realtime/features/subscriptions/audit.cpp), [contrato](realtime.md) | Auditoría 30 s, suspensión ante incoherencia, reanudación solo con consumidor conectado y RPC fresca, y cierre 4401 por exp. Sin replay de eventos perdidos |
| RNF-012 parcial | [`amqp/backoff`](../../services/realtime/features/amqp/backoff.cpp) | Reconexión 1–30 s con redeclaración de cola; sin exactly-once ni recuperación de backlog |

El detalle consta en el
[plan](../desarrollo/incrementos_tiempo_real_operacion.md#evidencia-p5e-robustez-realtime).

## Incrementos P6d/P6e: transporte WSS y UI en vivo

Ambos clientes obtienen cabeceras DPoP reutilizables, un cliente WSS nativo y la
vista de operación aplica eventos en vivo. El E2E es de transporte headless, no
UI renderizada.

| Requisito | Implementación / referencia portable | Evidencia y límite |
|---|---|---|
| RF-018 parcial | [`realtime_api`](../../apps/admin_client/lib/services/realtime_api) en ambos clientes, [contrato](realtime.md) | WSS con DPoP, `subscribe`/`unsubscribe`, eventos y cierre 4401 tipado. E2E real: login, suscripción, edición HTTPS y evento; sin UI renderizada |
| RF-015 parcial | Vistas `operation_reads` de ambos clientes | Aplican `table/wall.updated` en sitio, recargan altas/bajas y degradan a HTTPS con reintento. El mesero limpia por ocultación o baja propia; el admin conserva ocultos y no infiere retirada por evento. Sin edición concurrente de listas/asignaciones |
| RNF-009 parcial | `device_auth` | Firma WSS con la clave persistida y token propio; no hay segunda sesión. Solo nativo `dart:io`, no web |

El detalle consta en el
[plan](../desarrollo/incrementos_tiempo_real_operacion.md#evidencia-p6de-transporte-wss-y-ui-en-vivo).

## Recuperación por snapshot versionado

Operación lee datos, asignación, visibilidad y ambas versiones en una
transacción `REPEATABLE READ READ ONLY` y expone `/versions`; ambos clientes
reparan por HTTPS, ignoran duplicados/antiguos, aplican deltas consecutivos y
reconectan con backoff. La caída del consumidor AMQP suspende envíos y exige
auditoría fresca por suscripción antes de reanudar. No hay replay ni outbox.

| Requisito | Implementación / referencia portable | Evidencia y límite |
|---|---|---|
| RF-017 parcial | [`services/operation/features/halls`](../../services/operation/features/halls), [contrato operación](operacion.md) | `layoutVersion`/`permissionsVersion` en `/layout` y `/versions`, snapshot consistente y reparación por versión. 10/10 CTest con PostgreSQL nuevo y PATCH concurrente; sin replay |
| RF-018 parcial | `parts/recovery_controller.dart` (admin), `parts/hall_recovery.dart` (operativo), [contrato realtime](realtime.md) | Huecos, duplicados, carreras, polling 30 s, reconexión 1–30 s, DPoP nuevo y 4401/exp sin refresh. 143+112 pruebas; E2E conjunto real **1/1**: dos clientes editan, uno pierde eventos y reconverge, ocultación/desasignación y logout 4401 |
| RNF-013 parcial | [`subscriptions/hub`](../../services/realtime/features/subscriptions/hub.cpp) | Pérdida del consumidor suspende todas las suscripciones con aviso único; reconectar no reanuda sin auditoría fresca; admin conserva ocultos |
| RNF-014 / RNF-004 | Operación → RabbitMQ → realtime → clientes Flutter | Snapshot HTTPS+versiones como reparación verificada en E2E con pérdida de eventos; **outbox descartado definitivamente** y revocación global JWT fuera de alcance; revocación individual y cierres WSS conservados |

El coordinador ejecutó las regresiones completas (typecheck, npm, Flutter de
ambos clientes y `device_auth`, CTest de operación/realtime/identidad) y un E2E
real de dos clientes con stack nuevo aislado: edición desde ambos, caída del
transporte de uno, pérdida de eventos, reconexión y convergencia por HTTPS,
ocultación conservada por el admin, retirada del mesero por
ocultación/desasignación y cierres `4401` por logout. Inventario final sin
recursos propios y recursos conservados intactos.

El detalle consta en el
[plan](../desarrollo/incrementos_tiempo_real_operacion.md#evidencia-recuperación-por-snapshot-versionado)
y en `/tmp/opencode/regressions-20261126/` y
`/tmp/opencode/recovery-e2e/run-828a19682025/`.

## Pedidos v1.1: catálogo → operación → realtime → clientes

Contrato: [pedidos](../contratos/pedidos.md). Implementa mesa libre→ocupada,
un solo pedido abierto por mesa, líneas, entrega, traslado, externos, pagos
parciales, cierre exacto, pedido vacío, historial reciente, proyección de
catálogo por eventos y eventos `order.*` con `ordersVersion`.

| Requisito | Implementación / referencia portable | Evidencia y límite |
|---|---|---|
| RF-019 parcial | [`services/operation/features/orders`](../../services/operation/features/orders), migraciones 0003/0004/0006 | Ocupación atómica, reutilización, traslado, pagos parciales, cuentas por productos/importe, propina y cambio en efectivo; PostgreSQL, realtime y UI de ambos clientes. Sin devoluciones ni aceptación formal |
| RF-002 parcial | Misma feature y ambos clientes | v1.2 con pagos combinados, cuentas, propina separada y cambio; UI implementada. Sin devoluciones ni E2E HTTPS real |
| RF-016 parcial | Historial de solo lectura | Pedidos cerrados/abiertos con filtro `waiting/eating/closed/all`, resumen por estado y pagos; PostgreSQL aislado. Sin borrado, filtro por fecha ni zona horaria |
| RNF-001/RNF-010, admin reads | [`services/operation/features/activities`](../../services/operation/features/activities), [`http_controller`](../../services/operation/features/halls/http_controller.cpp), migración 0005 | `GET /activities` admin y registro best-effort de mutaciones; autor denormalizado desde JWT. Sin auditoría transaccional ni retención definida |
| RNF-003 | [`services/catalog/features/catalog/product_events`](../../services/catalog/features/catalog/product_events.cpp), consumidor en operación | E2E real demuestra producto creado→RabbitMQ→proyección→`/products`; sin consulta directa catálogo→operación |
| RNF-012/RNF-014 | Exchange/cola/ACL, eventos tras COMMIT | E2E real de dos clientes con pérdida de eventos, pagos y reparación HTTPS; sin outbox ni replay |

El detalle consta en el
[plan](../desarrollo/incrementos_tiempo_real_operacion.md#evidencia-cobro-v11-e-historial)
y en `/tmp/opencode/orders-e2e/run-079bc8fb1cce/`.

## Reportes y MongoDB

Contrato: [reportes](../contratos/reportes.md). Servicio `services/reports`
Drogon con `libmongoc` C, consumidor de `order.closed` y proyecciones `sales` y
`daily` en MongoDB.

| Requisito | Implementación / referencia portable | Evidencia y límite |
|---|---|---|
| RNF-001 | [`services/reports`](../../services/reports), Compose, gateway | Quinto servicio Drogon con TLS, JWT/DPoP y ruta `/api/v1/reports`; E2E real de evento→Mongo→resumen |
| RNF-002 | [`mongo_repository`](../../services/reports/features/reports/mongo_repository.cpp), [`infrastructure/mongo`](../../infrastructure/mongo) | Base `prometeo_reports`, usuario separado, `sales`/`daily`, upsert idempotente; sin TLS interno (red aislada) |
| RNF-003/RNF-012 | Cola `prometeo.reports.operation.q` | Consumo exclusivo por AMQP/TLS de eventos de operación; sin HTTP entre servicios |
| RNF-014 | Upsert por `_id=order.id` y recálculo diario | Duplicado no duplica venta; sin outbox/replay; fallo de Mongo deja mensaje sin ack |
| RNF-001/RNF-002, UI admin | [`reports_page.dart`](../../apps/admin_client/lib/features/dashboard/reports/reports_page.dart), [`reports_api`](../../apps/admin_client/lib/services/reports_api/) | Pantalla de solo lectura con salón y día UTC, resumen y ventas cerradas, estados de carga/error/vacío; pruebas de widget y regresiones del cliente. Sin exportación ni escrituras |
| RNF-001/RNF-002, overview | [`overview`](../../services/reports/features/reports/domain.cpp), [`reports_api`](../../apps/admin_client/lib/services/reports_api/) | `GET /reports/overview` agrega ventas por periodo en America/Bogota (UTC-5 fijo), top product y series; dashboard admin consume. `categories` vacío por límite de proyección; sin índice global por `closedAt` |

Límites: UI administrativa de reportes y overview implementados; sin filtros
por rango de fechas en la pantalla de ventas, sin TLS Mongo interno, sin
multi-instancia.

## Empleados administrativos P8

Identidad es dueña de usuarios y sesiones; operación solo lee/edita sus
asignaciones por salón. Solo se aceptan roles `admin`/`waiter` y la baja es
lógica (`active=false`), sin borrado físico.

| Requisito | Implementación / referencia portable | Evidencia y límite |
|---|---|---|
| RF-001 | [`services/identity/features/employees`](../../services/identity/features/employees), migración identidad 0004, [`employees_page.dart`](../../apps/admin_client/lib/features/dashboard/employees/employees_page.dart) | Alta/edición/listado, roles cerrados, baja lógica, hash scrypt, auto-baja/último admin y revocación de sesiones; CTest identidad 9/9 e integración PostgreSQL aislada |
| RNF-001/RNF-009 | Rutas `/api/v1/identity/admin/employees`, gateway `/api/v1/identity`, DPoP admin | `ADMIN_REQUIRED` para no admin; gateway config-test 15/15; sin cambio de login/session/logout |
| RNF-002 | [`operation/features/halls`](../../services/operation/features/halls), `GET /api/v1/operation/employees` | Asignaciones agrupadas por usuario, solo admin, sin nombres ni consulta a identidad; PostgreSQL aislado |
| RNF-010 | Servicio/repositorio/UI separados y READMEs propios | Pruebas unitarias, HTTP y widgets; sin E2E HTTPS real de empleados ni concurrencia de dos procesos reales |

Límites: la baja/rol no publica evento realtime; un WSS abierto puede sobrevivir
hasta su siguiente control. El cliente compone dos servicios y una asignación
puede quedar parcial si falla la segunda llamada. Sin importación de usuarios
legacy ni reactivación desde la UI.

## Pagos v1.2: cuentas, propina y cambio

Backend implementado en operación, proyección de propina en reportes y UI de
cuentas/propina/cambio en ambos clientes. Quedan pruebas HTTPS/E2E reales y
aceptación formal.

| Requisito | Implementación / referencia portable | Evidencia y límite |
|---|---|---|
| RF-002/RF-003/RF-004 | [`operation/features/orders`](../../services/operation/features/orders), migración 0006, [`reports`](../../services/reports/features/reports), clientes | Cuentas por productos/importe, propina por cuenta, tendered/change, cierre que exige cubrir el total; PostgreSQL aislado, CTest y UI. Sin devoluciones |
| RF-019 | Misma feature y eventos | `order.accounts_changed`/`order.account_paid` en operación y realtime; snapshot con `accounts`, `accountsTotal`, `unassigned`, `totalTip`; sin exactly-once |
| Reportes | [`summary`](../../services/reports/features/reports/domain.cpp), Mongo | `summary.tip`, `sales[].tip`, `overview.tipToday`; ventas y propina separadas; documentos previos leen 0 |

Límites: las pruebas reales HTTPS/E2E de cuentas y la aceptación formal siguen
pendientes. No hay devoluciones, medias unidades ni propina en el alta de
cuenta (solo en el cobro).

## Decisiones futuras de tiempo real y operación

Base histórica: catálogo `6e3115d`; P1 documentado en `25023b8`. Se conserva toda la
evidencia anterior y el hash histórico `8f7547fba9503ab2600624c73601cb0d0d4e9b1d`;
no se reejecutó esa aceptación en este incremento documental. Identidad y
catálogo conservan sus pruebas históricas; P2a añade sesiones y revocación
solo en identidad según la sección anterior, sin operación ni WSS.

RF-013/RF-014, RF-015…RF-019, RNF-003/004/012/013/014 están implementados o
verificados en el alcance descrito; respaldo, migración, historial con filtros
por fecha, Android y multi-instancia siguen pendientes. Reportes/MongoDB, la UI
Linux renderizada de operación, el historial de solo lectura, las actividades y
la UI administrativa de reportes ya cuentan con evidencia en las secciones
anteriores. La columna describe el límite vigente, no una promesa de producción.

| Requisito | Responsable objetivo | Aceptación futura / límite |
|---|---|---|
| RF-013 | Identidad PostgreSQL, RabbitMQ, realtime | P2a cubre registro/consulta HTTPS, P2b la consulta AMQP y P5a la posesión WSS con DPoP, anti-replay y sesión ACTIVE. Queda aceptación funcional completa y multi-instancia; no revocación global |
| RF-014 | Identidad, realtime, ambos Flutter | P2a y P5c cubren revocación individual persistida y evento de sesión; realtime cierra solo los WSS de ese `sid` con 4401. La revocación global de JWT está **fuera de alcance**, no pendiente; el mejor esfuerzo ante pérdida sigue documentado |
| RF-015 | Operación PostgreSQL, ambos Flutter | Lecturas, escrituras de salón, estructura, geometría, gestión, eventos, permisos por salón, versiones y recuperación por snapshot implementados: admin todos (ocultos visibles), waiter asignados no ocultos, 403/404, UI administrativa y edición desde ambos clientes. Pendientes: otros permisos CRUD y aceptación funcional completa/E2E conjunto |
| RF-016 | Operación e historial | Ocultación lógica conservando contenido y trazabilidad, sin borrado físico; el admin conserva acceso a ocultos y no se retira por evento. Historial de cambios sigue pendiente |
| RF-017 | Operación | **PARCIAL**: cambios parciales, último procesado por campo, versión atómica por salón, snapshot consistente y `/versions`; E2E real. Pendientes: historial y aceptación formal; sin replay |
| RF-018 | Ambos Flutter Linux, HTTPS y WSS | Snapshot versionado, secuencia consecutiva, duplicados/antiguos, reparación HTTPS, revisión al abrir/reconectar/cada 30 s, reconexión 1–30 s, 4401 sin refresh y barrera de permisos. E2E real 1/1; sin replay |
| RF-019 | Operación, dominio de pedidos | **PARCIAL v1.2**: mesa libre/ocupada, reutilización, traslado, pagos parciales, cuentas, propina, cambio, cierre, liberación y UI. Aceptación formal y E2E HTTPS pendientes; sin devoluciones |
| RNF-012 | Todos los servicios, RabbitMQ TLS, NGINX, realtime | AMQP 0-9-1/TLS sin mTLS entre servicios; HTTPS por gateway y WSS directo, datos de negocio solo hacia Flutter. Canales P1/P2b/operación/realtime implementados con E2E de transporte; multi-instancia y reply privada pendientes |
| RNF-013 | Operación → RabbitMQ → realtime | Permisos por suscripción con versión aparte; auditoría al abrir/restablecer consumo y cada 30 s; suspensión ante incoherencia o caída del consumidor, con auditoría fresca antes de reanudar. No retirada instantánea ni máximo de 30 s ante fallos |
| RNF-014 | Operación, realtime y ambos Flutter | Publicación después de guardar puede perderse; la reparación es snapshot HTTPS+versiones y suscripción, sin replay. **Outbox descartado definitivamente**; sin exactly-once |
| RNF-015 / RNF-004 | Ambos clientes Flutter Linux | Transporte WSS, reconexión y recuperación implementados y ejecutados en E2E conjunto real de convergencia (1/1). Sin UI Linux renderizada; Android operativo futuro pendiente, sin emulador |
| RNF-003 | Catálogo → RabbitMQ → operación | Implementado y verificado con E2E real: `product.upserted` desde catálogo, cola durable y proyección local en operación; sin HTTP ni consulta cruzada. |

### Validación del incremento documental anterior

Esta sección pertenece al incremento documental previo a P1. Se revisan IDs no
colisionados, campos y aceptación futura, enlaces locales, coherencia con
contratos vigentes y diff limitado a los cuatro documentos de requisitos. El registro de acciones es: lectura de AGENTS/CONTRIBUTING,
decisiones y contratos para fijar la línea base; incorporación de decisiones
aprobadas sin inventar contratos; actualización de pendientes y trazabilidad;
comprobación documental final. Este worker no ejecutó servicios, instalaciones,
migraciones, cambios de datos ni pruebas funcionales, npm o Flutter.
El coordinador sí ejecutó las regresiones: `cloud:typecheck` aprobado,
`npm test` 13/13, `flutter analyze` sin incidencias en ambos clientes y
`flutter test` administrativo 47/47 y operativo 39/39; resultados comunicados
por el coordinador y registrados en la
[bitácora del plan](../desarrollo/incrementos_tiempo_real_operacion.md#verificación-del-coordinador--2026-11-25).
No son ejecuciones de este worker ni aceptación de RabbitMQ, operación,
nuevas sesiones o WSS.

## Pruebas existentes: alcance limitado (evidencia conservada)

Las pruebas del backend Cloudflare/D1 y de la UI legacy de rooms se retiraron con
su código; no se conservan como suites ejecutables. La evidencia vigente es la
de los servicios y clientes actuales.

| Archivo existente | Qué declara verificar | Qué no demuestra del objetivo |
| --- | --- | --- |
| `apps/admin_client/test/admin_catalog_invalidation_test.dart:5-77` | Clasificación de mensajes para invalidar recursos | Transporte WSS, permisos de dos roles o servicios objetivo |
| `apps/operational_client/test/client_session_restore_test.dart:13-52` | Restauración y conservación/limpieza del token con dependencias inyectadas | Política de sesiones o migración de roles todavía pendientes |

El [registro del incremento documental](../development/testing.md#resultado-del-incremento-documental)
conserva sus bloqueos históricos. En el incremento funcional se instalaron las
dependencias locales del proyecto y el coordinador ejecutó typecheck y las 13
pruebas npm con éxito. Esto no valida los nuevos servicios por sí solo.
