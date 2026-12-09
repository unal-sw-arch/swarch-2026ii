# Verificación

## Estado y alcance

La [arquitectura objetivo](../arquitectura/README.md) está aprobada y su núcleo
está implementado: identidad, catálogo, operación (layout, pedidos, cuentas,
cobros e historial), reportes sobre MongoDB, tiempo real WSS, eventos AMQP y
ambos clientes Flutter. Hay E2E de transporte, UI Linux renderizada y pruebas
por componente; no acreditan UI web, keystore físico ni aceptación en Android
físico. Siguen pendientes las copias Cloudflare, el TLS interno de MongoDB, el
reintento de eventos y la restauración.
Las pruebas de un dominio no demuestran disponibilidad, consistencia o recuperación de los demás.
El resultado de las comprobaciones ejecutadas se informa al entregar el incremento, no se presupone en este documento.

Las comprobaciones del código aún presente se mantienen mientras ese código exista.
Esto no implica preservar un backend anterior ejecutable, definir una transición progresiva ni usar sus pruebas como contrato de los nuevos servicios.

## Comprobaciones ejecutadas (2026-11-27)

| Comando | Resultado |
|---|---|
| `flutter analyze --no-pub` en `apps/operational_client` | Sin incidencias |
| `flutter test --no-pub` en `apps/operational_client` | 210 aprobadas, 1 omitida (opt-in) |
| `flutter analyze --no-pub` en `apps/admin_client` | Sin incidencias |
| `flutter test --no-pub` en `apps/admin_client` | 292 aprobadas, 3 omitidas (opt-in) |
| `flutter analyze --no-pub` en `apps/packages/hall_layout_editor` | Sin incidencias |
| `flutter test --no-pub` en `apps/packages/hall_layout_editor` | 76 aprobadas |

APK release compilados con `https://prometeo:8443`, `wss://prometeo:9443` y la CA
de `.local` embebidos en las tres ABI:

| Cliente | Tamaño | SHA-256 |
|---|---|---|
| Operativo | 58 311 141 B | `1c094c6926cb6ad711e4248ecd4488a6b0a6dc5c1f53f67de2980ba7b2ee44f4` |
| Admin | 60 330 205 B | `ffb47df9844c3e3bde6c3c0dc866dc7d7da547d58d879b7dd39398af74c3486b` |

Firma v2 válida con certificado Android Debug (desarrollo). No se instalaron ni
probaron en un dispositivo Android físico. Las integraciones Linux opt-in del
operativo pasaron con capturas; el arnés admin no se ejecutó por sus borrados de
fixture.

## Comprobaciones del código existente

El backend Cloudflare/D1 y sus scripts `npm` fueron retirados; las menciones a
`npm run cloud:typecheck`, `npm test` y `npm run typecheck` que aparecen más
abajo son históricas y no comandos vigentes. Desde la raíz del proyecto solo
quedan las comprobaciones de los servicios locales y los clientes.

En cada cliente, `apps/operational_client/` y `apps/admin_client/`:

```bash
flutter analyze --no-pub
flutter test --no-pub
```

Su ejecución debe informarse con resultado y alcance; no se presupone que hayan pasado.
Las pruebas que reflejen requisitos sustituidos deben revisarse contra la aprobación nueva, no convertir el comportamiento de origen en norma.

Las pruebas de [identidad](../../services/identity/README.md),
[catálogo](../../services/catalog/README.md), [PostgreSQL](../../database/postgres/README.md),
[gateway](../../api_gateway/README.md), [preparación](../../scripts/local/README.md)
y [autenticación Flutter](../../apps/packages/device_auth/README.md) tienen comandos propios.
MongoDB de reportes y el flujo de eventos entre servicios están implementados y
tienen pruebas propias; el broker RabbitMQ aislado P1 conserva su evidencia en
la bitácora. No se anuncian pipelines de integración interservicio inexistentes.

## Cobertura por área

Las filas marcadas como implementadas tienen pruebas en los servicios y
clientes correspondientes; el resto sigue siendo evidencia por diseñar.

| Área | Estado y evidencia |
|---|---|
| Contratos HTTP y clientes | Compatibilidad de nombres públicos, respuestas, errores y consumidores; identificar cambios aprobados |
| Roles y acceso | Solo mesero/admin; acceso a operaciones y suscripciones según permisos acordados |
| Cobros | Implementado y probado: pagos directos y por cuenta, efectivo/tarjeta/transferencia, propina y cambio; la división usa cantidades enteras |
| Migración de datos | Preservación de usuarios, relaciones, importes, snapshots e historial; validación del reparto por dominio sin pérdida de datos |
| Catálogo por eventos | Implementado: operación consume la proyección por RabbitMQ; la publicación es best-effort, sin outbox ni reintento |
| Tiempo real | Implementado con DPoP, suscripciones por salón, revisión de permisos y revocación; sin replay ni exactly-once |
| Caché | Invalidación y alcance por recurso conforme a la política que se acuerde |
| Copias cloud | **No implementado**: falta el sincronizador, la serialización y el checkpoint |
| Consistencia y fallos | Casos de duplicados, retrasos, desconexiones, ejecuciones incompletas y reintentos, sin fijar todavía la respuesta esperada |
| Recuperación | Integridad de copias, sesiones restauradas, retención, RPO/RTO y procedimiento de restore una vez aprobados |

La lista identifica pruebas por diseñar; no establece idempotencia, outbox, checkpoints conjuntos, failover ni umbrales.
Consistencia y fallos están aplazados y no deben darse por resueltos por la existencia de esta lista.
Una copia programada cada hora no demuestra RPO de una hora ante caídas.

## Comprobaciones documentales

- Enlaces relativos e índice de requisitos, arquitectura y decisiones coherentes.
- Diagrama en `diagrams/Components-and-connectors-view.png` y cinco servicios con responsabilidades consistentes.
- Distinción entre objetivo aprobado, implementación pendiente y propuestas sin aprobar.
- Ausencia de una segunda arquitectura normativa en `docs/architecture/`.
- Ninguna afirmación de pruebas ejecutadas, migraciones realizadas o nuevos servicios disponibles sin evidencia.

## Resultado del incremento documental

**Histórico (2026-11-25, antes de preparar dependencias).** No describe el
estado actual: hoy los paquetes están resueltos y las suites se ejecutan. Se
conserva como registro del bloqueo de entonces.

| Comando y ubicación | Resultado observado |
|---|---|
| `npm run cloud:typecheck`, raíz del proyecto | Error de ejecución: `tsc: command not found`, salida 127; typecheck bloqueado |
| `npm test`, raíz del proyecto | Error de ejecución: `tsx: command not found`, salida 127; suite bloqueada |
| `flutter analyze --no-pub`, cliente operativo | Salida 1, 4027 incidencias; paquetes sin resolver, incluido `package:flutter/material.dart`; análisis no aprobado |
| `flutter test --no-pub`, cliente operativo | Salida 1 antes de ejecutar casos: no resuelve `package:flutter_test`/`package:test` |
| `flutter analyze --no-pub`, cliente administrativo | Salida 1, 3890 incidencias; paquetes sin resolver, incluido `package:flutter/material.dart`; análisis no aprobado |
| `flutter test --no-pub`, cliente administrativo | Salida 1 antes de ejecutar casos: no resuelve `package:flutter_test`/`package:test` |

Ambos `pubspec.yaml` ya declaran `flutter_test`: no se concluye que falte esa declaración ni que cada diagnóstico del análisis represente un defecto independiente.
Se usó `--no-pub` para evitar resolución e instalación automática de dependencias en este incremento.
Preparar dependencias y repetir las comprobaciones queda pendiente; los resultados anteriores no validan ni los clientes ni el backend existente.

## Resultado del incremento funcional de login

El coordinador resolvió dependencias locales con `npm ci` y los clientes con
`flutter pub get` durante el trabajo del worker. No se instalaron herramientas
globales de clean code ni se desactivó verificación TLS.

| Verificación | Resultado |
|---|---|
| `npm run cloud:typecheck` | Aprobada |
| `npm test` | 13/13 aprobadas |
| `flutter analyze --no-pub`, ambos clientes y paquete `device_auth` | Sin incidencias en los tres |
| `flutter test --no-pub`, operativo | 39/39 aprobadas |
| `flutter test --no-pub`, administrativo | 39/39 aprobadas |
| Suite normal de `device_auth` | 22 aprobadas, 4 integraciones omitidas sin opt-in |
| Integración Flutter opt-in contra HTTPS real | 4/4 aprobadas; almacenamiento en memoria, no dispositivo físico |
| `python3 -B -m unittest discover -s scripts/local -p 'test_*.py' -v` | 19/19 aprobadas, incluye validación X.509 estricta |
| Unitarias PostgreSQL | 25/25 aprobadas |
| Integración PostgreSQL aislada, worker Orca | 7/7 antes y después de reinicio, TLS/ACL/migraciones/replays |
| CTest identidad en Docker | Seguridad, configuración y HTTP aprobados; integración DB separada se omite sin opt-in |
| Build runtime identidad | Aprobado; arranque sin root y UID alternativo comprobados |
| Pruebas de gateway en build aislado, worker Orca | 5/5 HTTPS/CORS/rutas/cabeceras/logs, `nginx -t` aprobado |
| E2E independiente `scripts/tests/test_identity_e2e.py` | 12/12 aprobadas contra NGINX, Drogon y PostgreSQL reales |
| Compilación web release de ambos clientes, worker Orca | Aprobada |

La integración real se ejecutó con origen `https://localhost:18443`, certificado
confiado explícitamente y un proyecto Compose de validación independiente,
publicando solo loopback. No se probaron dispositivos físicos, almacenes de claves
de Android/iOS, acceso LAN desde otra máquina, rendimiento, rotación o revocación global.

### Fallos reproducidos y corregidos al integrar

1. El generador omitía `Authority Key Identifier`; Python/OpenSSL estricto
   rechazó el certificado. Nueva prueba roja y luego verde al generar SKI/AKI;
   no se relajó TLS.
2. El registro de rutas pasaba una lambda local como lvalue; Drogon conservaba
   una referencia que quedaba colgante. GDB reprodujo SIGSEGV en
   `WorkerPool::submit`. Se registran handlers propietarios temporales; E2E real
   y pruebas Flutter pasan después de la corrección.

Los workers de PostgreSQL, infraestructura y clientes entregaron evidencia.
El worker de identidad y el encargo Flutter adicional se interrumpieron por
límite de uso; el coordinador terminó, revisó y verificó ese trabajo directamente,
sin marcar sus dispatches fallidos como exitosos ni iniciar sustitutos.

## Resultado del incremento de catálogo

Evidencia consultada el 2026-11-25: bitácoras de workers y artefactos de aceptación
conjunta indicados abajo. No se volvió a ejecutar producto desde la tarea
documental; el E2E de transporte se registra aprobado por evidencia explícita,
no por silencio de otros workers.

| Evidencia registrada | Resultado y alcance |
|---|---|
| `database/postgres/WORK_LOG.md`, ampliación de precios | 27 unitarias y 10 integraciones PostgreSQL reales aprobadas; BIGINT, límites 0..9007199254740991, migración 0003 acumulativa, checksum y reejecución; no D1 ni importación |
| `services/catalog/WORK_LOG.md`, compilación C++ | Build test/runtime aprobado; CTest 5 suites aprobadas, 2 integraciones omitidas en build por opt-in ausente |
| Misma bitácora, PostgreSQL aislado | Suite `catalog_postgres` ejecutada aparte y aprobada sobre DB sintética TLS verify-full: mutaciones, rollback, orden, concurrencia y replay persistente |
| Misma bitácora, runtime HTTPS | `catalog_network_tests` aprobado contra listener/router Drogon y libpq reales, UID 10001; no pasa por gateway ni Flutter |
| `scripts/local/CATALOG_WORK_LOG.md`, infraestructura/transporte | 33 pruebas locales, nginx -t y 8 pruebas HTTPS de gateway aprobadas; upstreams de prueba no acreditan stack real |
| Misma bitácora, paquete `device_auth` | 28 pruebas aprobadas, 4 integraciones identidad omitidas por opt-in; 2 pruebas TLS reales efímeras incluidas; análisis sin incidencias |
| Misma bitácora, carga parcial salones | 7 widgets nuevos aprobados; administrativo 47 tests, operativo 39; analyze ambos sin incidencias, cloud:typecheck y npm 13 tests aprobados |
| `services/catalog/tests/run_flutter_e2e.py` y `flutter_catalog_e2e_test.dart` | E2E de transporte real aprobado en dos ejecuciones Flutter independientes: initial (1 test) y restored (1 test), sin sumarlas a suites anteriores |

Las cifras pertenecen a las ejecuciones citadas, no se suman como una única
suite conjunta. Las pruebas de widgets usan dependencias inyectadas; el nuevo
E2E usa sockets reales con el plugin de almacenamiento seguro simulado.
Ninguno prueba almacenamiento físico, renderizado web ni dispositivo LAN.
Los resultados de identidad de la sección anterior son históricos y no
sustituyen regresión conjunta del incremento actual.

### Aceptación conjunta de transporte Flutter y reinicio

Arnés `services/catalog/tests/run_flutter_e2e.py`; fixture
`services/catalog/tests/flutter_catalog_e2e_test.dart`, copiada con los clientes
y `device_auth` a un workspace temporal. Manifiesto:
`/tmp/opencode/catalog-flutter-e2e-6ms5fffj/manifest.json`; resultado:
`/tmp/opencode/catalog-flutter-e2e-6ms5fffj/result.json` (`outcome=passed`).
Los logs `flutter-initial.log` y `flutter-restored.log` registran cada uno
`All tests passed!`, con origen `https://localhost:46013`.

- Fase initial: login admin real y restauración por identidad, transporte
  administrativo/device_auth → NGINX → identidad/catálogo Drogon → PostgreSQL
  reales, CA nueva verificada y rechazo de CA no confiable; health, CRUD,
  snapshot, ordenación, baja lógica y asignación a salón externo.
- Pesos BIGINT exactos hasta 9007199254740991 y rechazo de límites inválidos;
  Bearer, replay y proof usado en otra ruta devuelven 401, mesero recibe 401
  en catálogo y 403 al intentar login administrativo.
- Reinicio real de PostgreSQL sobre el mismo volumen y después catálogo:
  fase restored comprueba sesión, precio exacto y baja lógica persistentes.
  Un proof ya consumido aún fresco se rechaza (no por caducidad) y uno nuevo
  funciona; versiones/checksums/applied_at de migraciones permanecen idénticos.
- Cuatro logs de contenedores pasan búsqueda de las contraseñas del arnés,
  token/proof guardados y marcador de clave privada; junto con los dos logs
  Flutter hay seis logs de evidencia sin esos secretos detectados. La búsqueda
  es concreta, no una garantía universal de ausencia de filtraciones.

`result.json` declara explícitamente `storage_plugin=mocked` y
`ui_rendering=not tested`: ejecución headless con plugin secure storage
simulado, instalación persistida mediante fixture privada, sin UI/navegador
ni keystore físico. No se infiere esa cobertura del uso de Flutter.
Los recursos sintéticos se conservan según manifiesto, no se limpiaron desde
esta tarea documental.

Pendiente: verificación física, renderizado UI/web, carga/rendimiento y fallos
durante COMMIT. Reinicio no es recuperación desde copias: eventos/RabbitMQ,
operación, sincronizador y pruebas de copias/restauración siguen fuera del
incremento, pendientes y no aprobadas.

### Registro de actualización documental

- Cargada `ub-mode` y revisados reglas, contrato y bitácoras antes de editar.
- Alineados README/índices, RF-010..012, RNF-011, trazabilidad, mapa de datos
  y decisión nueva 0003 para separar aprobación, implementación y evidencia.
- Conservados contrato de catálogo, contrato de identidad, decisiones previas
  y código sin cambios desde esta tarea; sin commits, push ni operaciones Docker.
- Validación documental ejecutada: enlaces locales de README y docs correctos,
  `git diff --check -- README.md docs` sin errores; no son pruebas de producto.
- No se repitieron npm/Flutter en esta tarea documental: se citan las ejecuciones
  de los workers y los artefactos E2E posteriores revisados; no se crean commits.
- Actualizados estados y trazabilidad tras revisar manifest/result y ambos logs
  Flutter del E2E real; separados reinicio, widgets y almacenamiento simulado
  de copias/restauración y dispositivos físicos.

## Resultado de P2a: sesiones persistentes

Evidencia del autor leída el 2026-11-25, **no reejecutada por este worker
documental**: [WORK_LOG de identidad](../../services/identity/WORK_LOG.md),
manifiestos `/tmp/opencode/identity-sessions-m4u9irfe/manifest.json` y
`/tmp/opencode/identity-sessions-jb01st76/manifest.json`, y `results.json`
final (`outcome=passed`). Decisión y concurrencia aprobada en
[0006](../arquitectura/decisiones/0006_sesiones_persistentes_identidad_p2a.md).
P2a tiene revisión final independiente aprobada; commits pendientes del coordinador.

Comandos registrados por el autor desde raíz:

```sh
python3 -B services/identity/tests/run_sessions_e2e.py
python3 -B -m unittest discover -s database/postgres/tests -p 'test_*.py' -v
```

El arnés se ejecutó dos veces con exit 0; los argv, cwd, códigos y logs
detallados están en `commands.json` de cada corrida. No repetir estos comandos
sin aprobación de recursos nuevos aislados; este documento no autoriza servicios.

| Verificación registrada | Resultado y alcance |
|---|---|
| Python sin base | 27/27 OK |
| PostgreSQL Python real | 11/11 OK sin skips: TLS/ACL, migraciones, checksum de identity0003sessions y constraints |
| CTest con DB TLS verify-full y opt-in | 5/5 OK sin skips; incluye `identity_postgres` |
| Python HTTPS → gateway → identidad → PostgreSQL | 14/14 OK; `sid`, revocación individual, otra instalación válida, segundo logout 401 y JWT sin `sid` rechazado |
| Flutter `device_auth` headless | 4/4 OK con HTTPS/DPoP reales; **MemoryStorage simulada** |
| Reinicio identidad y stop/start PostgreSQL | Revocada 401, otra 200; filas y versiones/checksums/applied_at sin cambios |
| DB detenida | Login/session/logout 503 `DATABASE_UNAVAILABLE` |
| TLS negativo | CA/hostname cliente→gateway rechazados; hostname gateway→identidad erróneo produce 502 y restaurado 200; negativos DB en suite Python |
| Logs | Escaneo concreto de secretos conocidos aprobado; no garantía universal de ausencia |

El negativo TLS gateway→identidad fue suplementario sobre el stack final,
después de la segunda ejecución; configuración restaurada. El build habitual
y las primeras pruebas sin opt-in omitían DB: esos resultados históricos
4 aprobadas+1 omitida **no** son los 5/5 reales de aceptación.
El rojo inicial de compilación no es TDD conductual; la mutación temporal de
`require_active` sí produjo fallos de seguridad/HTTP, según WORK_LOG.

### Omisiones y pendientes de P2a

- Expiración mediante claims vencidos firmados por fixture, no espera real de
  12 horas. Sin UI Linux visible, Android, dispositivo físico ni keystore nativo.
- Catálogo no participó en este arnés y no consulta sesiones; puede aceptar JWT
  antiguos sin `sid` y revocados hasta `exp`. Sin revocación global, AMQP de
  sesiones ni cierre WSS.
- Concurrencia aprobada permite completar solicitudes ya autorizadas tras otro
  logout y 204 de logout simultáneos; nuevas lecturas tras revocación 401,
  repetición secuencial 401. Tres casos deterministas añadidos después están
  verdes según el registro suplementario abajo, no dentro de las cifras previas.
- La revisión previa `ctx_02a88699a123` halló FK enmascarada por sid colisionado,
  cotejo temporal y cleanup silencioso; la revisión final independiente
  `ctx_9ec90d32752d` aprobó sus correcciones, contrato e interleaving por
  inspección y evidencia, sin bloqueos críticos, altos ni medios.
- Las regresiones generales actuales fueron ejecutadas por el coordinador
  (tabla suplementaria abajo), no por este worker. Las cifras de las secciones
  anteriores siguen siendo históricas, no se sustituyen ni se suman.
- Recursos de ambos manifiestos conservados sin limpieza ni parada: tres
  servicios, CTest detenido exit 0, cuatro imágenes, redes, volumen y material
  privado por corrida. No se inspeccionó ni alteró su estado desde esta tarea.

### Evidencia suplementaria actual de concurrencia y regresiones

Autor: `session_interleaving_tests.cpp`, tres casos deterministas con
AuthService y firmas RSA/EC reales, reloj/repositorios fake y callback, sin
hilos ni sleeps. Caracterizan GET autorizado→logout→GET completa, dos logout
solapados y rechazo de replay pese a lectura activa. No prueban carreras
PostgreSQL con hilos ni introducen locks.

`docker build --target test -t prometeo-identity-interleaving-93e7e0ff22a7 services/identity`
terminó exit0: **cinco grupos CTest aprobados**, incluido
`identity_session_interleaving`, y **uno omitido**, `identity_postgres`, sin
opt-in. Evidencia en `/tmp/opencode/identity-interleaving-iu9exnif/{build.log,result.json}`.
Los **5/5 sin skips** de DB real corresponden a la aceptación anterior;
DB/HTTPS/Flutter no se repitieron en este suplemento del autor.

El coordinador comunicó por Orca `msg_7fc6dfd8eeb0` estas regresiones actuales,
todas exit0:

| Comprobación | Resultado |
|---|---|
| Typecheck npm | OK |
| `npm test` | 13/13 |
| `flutter analyze`, ambos clientes | Sin issues |
| `flutter test`, administrativo | 47/47 |
| `flutter test`, operativo | 39/39 |

Logs comunicados: `/tmp/opencode/p2a-admin-tests.log` y
`/tmp/opencode/p2a-operational-tests.log`. Revisión final independiente
`ctx_9ec90d32752d` aprobada; commits pendientes del coordinador. No atribuir estas ejecuciones
al worker documental ni declarar el conjunto P2 completo.

Confirmados los commits, la continuación es proponer P2b; no volver a pedir
la revisión final de P2a ya aprobada.

### Verificación de este cierre documental

Solo revisión de diff, whitespace y enlaces locales de las ocho rutas
autorizadas; no prueba de producto ni nueva ejecución funcional. Bitácora
durable y continuación en el
[plan](../desarrollo/incrementos_tiempo_real_operacion.md#bitácora-de-cierre-documental-p2a--2026-11-25).

## Resultado de la UI administrativa de reportes

2026-11-26. Incremento de solo lectura sobre el backend de reportes ya
implementado. Modifica el transporte `reports_api`, la feature
`features/dashboard/reports/` y el alta de la sección en el dashboard; no cambia
contratos, backend, dependencias ni recursos.

| Verificación | Resultado |
|---|---|
| `flutter analyze --no-pub`, `apps/admin_client` | Sin incidencias |
| `flutter test --no-pub test/reports_api_test.dart` | 10/10 aprobadas |
| `flutter test --no-pub test/reports_page_test.dart` | 10/10 aprobadas; incluye 360x800 y 800x600 sin overflow |
| `flutter test --no-pub`, suite administrativa | **217 aprobadas**, 3 opt-in omitidas |
| `flutter analyze --no-pub`, `apps/operational_client` | Sin incidencias |
| `flutter test --no-pub`, suite operativa | **160 aprobadas** |
| `npm run cloud:typecheck` | Exit 0 |
| `npm test` | 13/13 |

La pantalla lista salones con `OperationApi.halls()`, envía el día UTC visible
como `YYYY-MM-DD`, carga resumen y ventas en paralelo y descarta respuestas
viejas al cambiar salón o fecha. Cubre estados de carga, error con reintento y
vacío; muestra pedidos, total, pagos por método, ticket promedio y productos
top, además de las ventas cerradas recientes con hora local, total, cobrado y
pagos. Reutiliza `adminIdentity` (DPoP) y `formatPesos`; no añade escrituras,
filtros por rango, propina, cuentas divididas, change ni devoluciones.

Evidencia: `/tmp/opencode/reports-ui-final/` (logs de análisis y suites),
`/tmp/opencode/reports-ui-transport/REPORT.md`,
`/tmp/opencode/reports-ui-client/REPORT.md` y
`/tmp/opencode/reports-ui-polish/REPORT.md`.

Límites: pruebas de widget/headless; no se ejecutó un E2E de UI Linux de esta
pantalla ni se probaron dispositivos físicos. El transporte `sales` no filtra
por fecha: la pantalla consulta las 50 ventas recientes del salón y el resumen
del día UTC. El antiguo `npm run typecheck`/`cloud:typecheck` se retiró junto
con el backend Cloudflare/D1; estas menciones son históricas y ya no son
comandos vigentes.

## Resultado de lecturas administrativas P7

2026-11-26. Incremento de solo lectura para el dashboard administrativo:
historial filtrable y resumen, actividades de operación y overview de reportes
en America/Bogota. No se añadió borrado de historial ni pagos avanzados.

| Verificación | Resultado |
|---|---|
| CTest operación (`prometeo-operation-p7:20261126-1`) | 13 pruebas: 11 pasadas, 2 integradas omitidas sin DB |
| PostgreSQL aislado de operación | Pasó; migración 0005 aplicada, historial/resumen y `activity_log` |
| CTest reportes (`prometeo-reports-p7:e6393a77`) | 5 pruebas: 4 pasadas, Mongo omitido sin base |
| Mongo aislado de reportes | Pasó; overview global, buckets y día local |
| `flutter analyze --no-pub`, admin | Sin incidencias |
| `flutter test --no-pub`, admin | **235 aprobadas**, 3 opt-in omitidas |
| `flutter analyze --no-pub`, operativo | Sin incidencias |
| `flutter test --no-pub`, operativo | **160 aprobadas** |
| `npm run cloud:typecheck` | Exit 0 |
| `npm test` | 13/13 |

Operación expone `GET /activities?limit=100` y
`GET /halls/{id}/orders/history/summary`; el historial acepta
`status=waiting|eating|closed|all` sobre el snapshot completo. El registro de
actividades es best-effort y no cambia la respuesta de la mutación. Reportes
expone `GET /overview?period=...&range=...` con series en America/Bogota
(UTC-5 fijo), `topProduct` y `categories=[]`.

El cliente admin migra overview, actividades, resumen de historial y entradas
de historial a `ReportsApi`/`OperationApi`; la pantalla de historial deja de
borrar y solo consulta. Se retiró el flujo `watchAdminActivities` con Bearer
antiguo; el realtime del dashboard sigue pendiente de migración.

Evidencia: `/tmp/opencode/p7-admin-parity/` (logs de build, CTest, PostgreSQL,
Mongo y Flutter) y los informes `operation-REPORT.md`, `reports-REPORT.md` y
`admin-client-REPORT.md`. Límites: sin E2E de UI Linux de estas lecturas, sin
índice Mongo global por `closedAt`, sin categorías en overview, sin borrado de
historial y sin empleados/usuarios.

## Resultado de empleados/usuarios P8

2026-11-26. Identidad administra usuarios con baja lógica; operación solo lee
asignaciones. Solo roles `admin`/`waiter`; sin borrado físico.

| Verificación | Resultado |
|---|---|
| CTest identidad | **9/9**; `identity_postgres` opt-in ejecutada aparte con migración 0004 |
| CTest operación | **13/13**; integraciones PostgreSQL ejecutadas aparte |
| Gateway `config-test` | **15/15**; preflight/upstream `/api/v1/identity` |
| `flutter analyze --no-pub`, admin | Sin incidencias |
| `flutter test --no-pub`, admin | **249 aprobadas**, 3 opt-in omitidas |
| `flutter analyze --no-pub`, operativo | Sin incidencias |
| `flutter test --no-pub`, operativo | **160 aprobadas** |
| `npm run cloud:typecheck` | Exit 0 |
| `npm test` | 13/13 |

Identidad expone listado, alta, edición y baja lógica; el login solo consulta
usuarios activos. La baja y el cambio de rol revocan todas las sesiones en la
misma transacción. Auto-baja y último admin devuelven 409. Operación expone
`GET /employees` agrupado por usuario. El cliente compone ambas lecturas y
aplica asignaciones por diferencia.

Evidencia: `/tmp/opencode/p8-employees/` y los informes `backend-REPORT.md` y
`admin-client-REPORT.md`. Límites: sin evento realtime de baja/rol, sin E2E
HTTPS real de empleados, sin concurrencia de dos procesos reales y sin
reactivación desde la UI.

## Resultado de pagos v1.2 backend y propina en reportes

2026-11-26. Cuentas divididas, propina separada y cambio en efectivo en el
backend; propina agregada aparte en reportes. La UI de ambos clientes se
completó después (ver P10).

| Verificación | Resultado |
|---|---|
| CTest operación | **13/13**; PostgreSQL aislado con migración 0006 |
| Realtime CTest | **7/7**; kinds `order.accounts_changed`/`order.account_paid` |
| CTest reportes | **4/5**; Mongo omitido sin base |
| Mongo aislado reportes | Pasó; `tip` en summary/sales y `tipToday` |
| `git diff --check` | Sin errores |

Operación añade cuentas por productos/importe, propina por cuenta, `tendered`
y `change`, cierre que exige `accountsTotal==total` y bloqueo de líneas con
cuentas. Reportes mantiene `total` como productos y expone `tip`/`tipToday`
aparte. Documentos Mongo antiguos sin propina se leen como 0.

Evidencia: `/tmp/opencode/p9-payments/` y los informes `backend-REPORT.md` y
`reports-REPORT.md`. Límites: sin E2E HTTPS real de estos flujos y sin
devoluciones.

## Resultado de UI de pagos y retirada legacy

2026-11-26. Se completaron las pantallas de cuentas/propina/cambio, se retiraron
las rutas y UI legacy y se eliminó el backend Cloudflare/D1.

| Verificación | Resultado |
|---|---|
| `flutter analyze --no-pub`, admin | Sin incidencias |
| `flutter test --no-pub`, admin | **262 aprobadas**, 3 opt-in omitidas |
| `flutter analyze --no-pub`, operativo | Sin incidencias |
| `flutter test --no-pub`, operativo | **149 aprobadas** |
| Gateway `config-test` | **15/15** |
| `docker compose config --quiet` | Exit 0 |
| `git diff --check` | Sin errores |

Se eliminaron `apps/cloud_api`, `services/metrics_gateway`, `database/d1`,
`scripts/catalog`, Wrangler, manifiestos npm/tsconfig y el Dockerfile raíz. Los
clientes ya no llaman a `/api/v1/halls`, `/api/v1/admin/halls` ni al realtime
Bearer; el admin usa `RealtimeClient` DPoP por salón. No se conservan datos D1.

Evidencia: `/tmp/opencode/p10-admin-halls/`,
`/tmp/opencode/p10-operational-legacy/`, `/tmp/opencode/p11-admin-realtime/` y
`/tmp/opencode/p12-cloud-cleanup/`. Límites: sin E2E UI Linux de las nuevas
pantallas, sin Android, sin respaldo horario y sin multi-instancia.

## Resultado de personalización de pedidos P13/P14

2026-11-26. Se recuperaron las capacidades legacy del editor en la arquitectura
nueva: notas, ingredientes removibles, categorías especiales, padre/hijo, undo
de entrega, historial filtrable y factura agrupada.

| Verificación | Resultado |
|---|---|
| CTest catálogo | **8/8**; PostgreSQL aislado con migración 0007 |
| CTest operación | **13/13**; PostgreSQL aislado con migración 0007 |
| Realtime CTest | **7/7**; `order.delivery_undone`/`order.updated` |
| `flutter analyze --no-pub`, admin | Sin incidencias |
| `flutter test --no-pub`, admin | **276 aprobadas**, 3 opt-in omitidas |
| `flutter analyze --no-pub`, operativo | Sin incidencias |
| `flutter test --no-pub`, operativo | **170 aprobadas** |
| `git diff --check` | Sin errores |

Catálogo publica descripción, ruta de categoría, `categorySpecial` e
ingredientes; operación los proyecta y conserva en cada línea. La nota general
(`PATCH /orders/{id}`), línea, lote atómico, padre/hijo, ingredientes, undo de
entrega e historial `[from,to)`/método están implementados y probados con
mocks/widgets. La migración 0007 añade las columnas/tablas.

La aceptación Linux renderizada se ejecutó después contra stacks reales
aislados: operativo y admin `passed`, con 9 y 7 capturas, y el admin con
Reportes/Mongo reales y propina. Evidencia: `/tmp/opencode/p13-order-customization/`,
`/tmp/opencode/p14-order-ui/` y `/tmp/opencode/p15-linux-ui/`. Límites: sin
histórico por unidad entregada; el lote solo enlaza padres del mismo lote; no se
probaron dispositivos físicos Android/iOS.

## Configuración LAN

2026-11-26. El WSS sigue siendo directo al servicio; el gateway no lo proxifica.

- `prepare_dev.py --host <dns> [--host <ip>]` deriva
  `REALTIME_PUBLIC_ORIGIN=wss://<primer-host>:9443` y
  `REALTIME_HTTPS_BIND=0.0.0.0`; con `localhost` conserva loopback y
  `wss://localhost:9443`. `--realtime-port` cambia el puerto externo.
- Gateway y realtime incluyen todos los hosts en el SAN. Reejecutar sobre un
  `.local` existente migra manifiestos v1 y reemite solo el certificado público
  que no cubra los hosts, conservando CA, JWT y secretos; lo anterior queda en
  `backups/`. Cambiar hosts/puertos/CORS se aplica en sitio; cambiar fixtures
  exige `--overwrite`.
- `run_flutter.sh` propaga `RESTAURANT_API_URL`,
  `REALTIME_PUBLIC_ORIGIN` y `PROMETEO_CA_CERT_BASE64`. En Android/iOS el define
  de CA es la vía fiable porque el transporte de Dart no usa el almacén de CAs
  de usuario del sistema.
- `scripts/local/start_stack.sh` arranca todo con un comando: espera
  PostgreSQL/RabbitMQ, aplica migraciones pendientes con `initialize.py`,
  provisiona AMQP y levanta el perfil `realtime` con `--wait`.
- Descubrimiento LAN: `services/discovery` escucha UDP `5354` con
  `network_mode: host` y anuncia la IP de la ruta hacia cada cliente. El
  cliente conserva `prometeo` para TLS/SNI/DPoP y solo cambia el socket; cachea
  la IP 5 minutos, la invalida al fallar y cae a DNS si no hay anuncio. No
  descubre con `localhost`, IP literal o `PROMETEO_DISCOVERY=false`.

| Verificación | Resultado |
|---|---|
| `test_prepare_dev` + `test_compose` + `test_run_flutter` + `test_start_stack` | **87/87** |
| `services/discovery` unitarias | **9/9** |
| Compose renderizado con host LAN | gateway `8443→443`; realtime `0.0.0.0:9443→8443`; discovery `host` |
| `.local` real migrado | secretos intactos, SAN realtime con `prometeo` e IP LAN |
| Arranque único real | **10/10** contenedores; gateway `/health` 200 |
| Descubrimiento real sin DNS | IP `192.168.1.157`; login/sesión/halls 200 |
| WSS real sin DNS | handshake DPoP completo con `RealtimeClient` |
| `flutter test` device_auth | 36 aprobadas + 5 opt-in omitidas |
| `flutter test` operativo / admin | 170 + 1 opt-in / 276 + 3 opt-in |
| APK release con descubrimiento | operativo 57.8 MB y admin 60.3 MB |

Evidencia: `/tmp/opencode/p16-lan/`. Límites: sin prueba con un teléfono físico;
redes con broadcast bloqueado o aislamiento de clientes no permiten descubrir;
iOS exige permiso de red local; DNS/firewall los configura el operador; una CA
pública con DNS-01 queda fuera de alcance.

## Editor visual de salón P18

2026-11-26. Se recuperó el canvas visual eliminado en la migración de salones
como paquete compartido `apps/packages/hall_layout_editor`, sin backend viejo.

- El paquete aporta `LayoutDocument`/`LayoutTable`/`LayoutWall`/`LayoutGroup`,
  controlador y canvas con `InteractiveViewer`, pan/zoom, drag de ratón y
  long-press táctil, resize y rotación con handles, snap a rejilla/objetos,
  colisiones locales, multiselección, menú contextual, copiar/pegar,
  agrupar/desagrupar, crear y borrar por callbacks, colores
  `available`/`waiting`/`eating` y sincronización diferida con el padre.
  Lienzo lógico fijo de 30000×30000 con origen (12000,12000): coordenadas
  negativas y lejanas sin recortes durante el arrastre.
- Admin: canvas sobre la lista existente para manipular, agrupar/desagrupar,
  copiar/pegar, borrar y editar geometría; las altas de mesa/pared/grupo se
  hacen desde la sidebar/panel de estructura. Operativo: lienzo en vivo con
  barra inferior Pedido/Mover/Cobrar, botones flotantes de Historial/Filtrar
  historial/Pedido sin mesa, colores por estado y sin listas textuales.
- Persistencia inmediata por objeto; sin batch, undo transaccional ni bloqueo
  optimista. El backend no valida colisiones ni límites; `version` es
  informativa. Copiar/pegar una mesa exige un identificador nuevo.

| Verificación | Resultado |
|---|---|
| `hall_layout_editor` analyze/test | 0 issues; **75/75** |
| Admin analyze/test | 0 issues; **284 aprobadas**, 3 opt-in |
| Operativo analyze/test | 0 issues; **185 aprobadas**, 1 opt-in |
| Integración Linux admin (canvas) | `passed`; 7 capturas reales |
| Integración Linux operativo (canvas) | `passed`; 9 capturas reales |
| APK release con canvas | operativo 58.4 MB y admin 60.9 MB; barra/acciones y CA embebidas |

El operativo final usa una barra inferior Pedido/Mover/Cobrar, botones
flotantes de Historial/Filtrar historial/Pedido sin mesa y ya no muestra las
listas textuales de Mesas/Paredes/Grupos. El admin crea estructura desde la
sidebar y el canvas solo manipula. El integration test operativo usa
`layout-table-<id>` y revela el panel de pedidos. Evidencia:
`/tmp/opencode/p18-canvas/` y los `run-*` de `/tmp/opencode/ui-admin/` y
`/tmp/opencode/ui-operational/`. Límites: el canvas guarda objeto a objeto; un
fallo intermedio deja cambios parciales y se repara recargando; no hay undo
global, renombrado ni geometría de grupo.

## Lab 5: entorno, datos y monitoreo (P3)

Herramientas de [`laboratory_05/environment/`](../../laboratory_05/environment/README.md)
para el servidor de mediciones: carga de datos por la API, respaldo y
restauración de las bases, monitoreo cada 5 s, prueba WSS con varias réplicas,
comprobación de la máquina de JMeter y revisión del README. `lab05-docker.sh`
las ejecuta, junto con `start_stack.sh`, en un contenedor de herramientas: en
el servidor solo se necesitan Docker y git.

| Verificación | Resultado |
|---|---|
| `python3 -B -m unittest discover -s laboratory_05/environment/tests` | **21/21** como usuario no root, en el host y dentro del contenedor (`lab05-docker.sh test`) |
| Recorrido con `lab05-docker.sh` y Docker real, usuario no root | `seed` (dos veces, sin duplicar), `smoke-wss`, `snapshot backup` y `restore --databases all`, `monitor`, `collect`, `check-jmeter` y `check-readme` correctos contra un stack falso HTTPS/WSS y un contenedor PostgreSQL 16 etiquetado como servicio `postgres` del proyecto, inicializado con `database/postgres/initialize.py` |
| `db_snapshot.py` | filas, ACL de la base y permisos del rol de servicio iguales tras restaurar sobre datos modificados |
| Stack dentro del contenedor | `prepare_dev.py`, `docker compose config` (3 réplicas, binds con rutas del host) y `start-stack --dry-run` correctos. La imagen de herramientas se probó con un equivalente local, porque ese entorno no tenía acceso al registro de imágenes |
| Stack real de Docker Compose y `docker build` de la imagen `docker:29-cli` | **Ejecutado el 2026-12-09** en la máquina de medición: stack completo con 1 réplica en `df3cf1e` y con 3 réplicas en `fb39e58`, `seed`, `snapshot backup`/`restore --databases all`, `monitor`, `collect` y `smoke-wss`; resultados en la sección 5.4 de `laboratory_05/README.md` |
