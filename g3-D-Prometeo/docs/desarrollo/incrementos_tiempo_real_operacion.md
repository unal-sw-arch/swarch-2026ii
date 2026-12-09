# Reanudación: tiempo real y operación mínima

> **Nota de retirada (2026-11-26):** el backend Cloudflare/D1, `apps/cloud_api`,
> `services/metrics_gateway`, `database/d1`, `scripts/catalog`, Wrangler y los
> comandos npm fueron eliminados. Las menciones a D1, `cloud:typecheck`, `npm
> test` o rutas `apps/cloud_api` que aparecen en las bitácoras históricas de
> este documento son registro de incrementos pasados, no código ni comandos
> vigentes. D1/KV solo se mantiene como destino futuro de copias.

> **Estado 2026-11-27:** este plan ya se ejecutó en su mayor parte. Están
> implementados y verificados operación, pedidos, cuentas, cobros, reportes,
> realtime, eventos y la UI Linux de las pantallas nuevas; los APK Android están
> compilados pero no probados en dispositivo físico. Siguen pendientes las
> copias Cloudflare, el TLS interno de MongoDB, el reintento de eventos,
> multi-instancia y la restauración. Úsese el resto del documento como bitácora
> y contexto, no como lista de trabajo pendiente.

## Punto de entrada para el siguiente agente

**Bases históricas: implementación hasta el catálogo `6e3115d`; documentos de
0004 y este plan en `03d5fbd`. P1 está implementado, aceptado y documentado
en `25023b8` (infraestructura `3d292ed`, pruebas `38d820f`/`6af4e14`).
P2a tiene implementación, aceptación real y revisión final independiente
aprobadas y commits `08e4bb6`, `70f95a0`, `4c1b2a6`, `c7809fc`.
P2b tiene topología/provisión, adaptador y E2E real de consulta de estado
implementados, revisados y commiteados. P3–P6 están implementados por partes; la
recuperación por snapshot versionado, su E2E de dos clientes y **pedidos v1.1**
(catálogo→operación→realtime→clientes, cobro parcial e historial) están
commiteados y verificados; reportes/MongoDB, la UI Linux renderizada de
operación, la UI administrativa de reportes, las lecturas administrativas
(historial, actividades, overview en Bogota) y los empleados con baja lógica
también están implementados y verificados; el backend de pagos v1.2 (cuentas,
propina separada y cambio), la propina en reportes y la UI de pagos están
implementados. La personalización de pedidos (notas, ingredientes, especiales,
padre/hijo, undo, historial filtrable y factura agrupada) está implementada en
backend y ambas UI. La UI legacy de salones/layout y rooms se retiró, el
realtime admin usa DPoP y el backend Cloudflare/D1 anterior ya no existe en el
árbol. Quedan la aceptación Linux renderizada de las pantallas nuevas, la
aceptación formal completa, respaldo horario, Android y multi-instancia. **Outbox está descartado definitivamente y la revocación global
de JWT queda fuera de alcance.** Consultar hashes vigentes con `git log` sobre
las rutas afectadas.**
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
| RabbitMQ, realtime, operación mínima y sesiones de 0004 | P1/P2a/P2b aceptados y con commits; operación, realtime, WSS, UI de operación y recuperación por snapshot versionado implementados y commiteados; aceptación funcional completa y E2E conjunto de convergencia pendientes |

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

## Estado vigente, dependencias y aceptación restante

P1, P2a y la consulta de estado P2b ya se ejecutaron en sus alcances aprobados;
P3–P6 y el resto de P2 requieren plan detallado y aprobación. Las pruebas de
P1/0005, P2a/0006 y E2E P2b son resultados registrados, no nuevas ejecuciones
de este cierre documental.

| Parte | Dependencias y archivos candidatos para el plan | Contratos por cerrar y aceptación prevista | División propuesta de commits |
|---|---|---|---|
| P1 Broker aislado — **IMPLEMENTADO Y ACEPTADO** | `docker-compose.yml`, `scripts/local/`, `infrastructure/rabbitmq/` | TLS/ACL/RPC aislados; sin productores catálogo; [0005](../arquitectura/decisiones/0005_rabbitmq_aislado_p1.md) | `3d292ed`, `38d820f`, `6af4e14`, `25023b8` |
| P2a Sesiones HTTPS — **IMPLEMENTADO, aceptación real y revisión final aprobadas** | `services/identity/`, migración identidad 0003, tests DB/HTTPS y contrato | `sid`, registro, consulta activa y logout individual; persistencia, DB caída503, TLS y regresión RS256/DPoP probados; alcance P2a sin AMQP/WSS ni revocación catálogo. Ver 0006 | `08e4bb6`, `70f95a0`, `4c1b2a6`, `c7809fc` |
| P2b Consulta de estado AMQP — **IMPLEMENTADA, E2E REAL REVISADO** | P1+P2a; topología/provisionador P2b, adaptador identidad y arnés | Request/reply, correlación y errores reales descritos en [contrato identidad](../contratos/identidad.md#consulta-de-estado-amqp-p2b-laboratorio-verificado). ACTIVE no es posesión WSS; propagación/cierre socket pendientes | Sin commits; cierre documental en revisión. Propuesta solo documental: `docs(identity): document verified AMQP session queries` |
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

Topología/ACL de producción y garantías RabbitMQ; formatos HTTP/eventos/WSS y
evolución; perfil de posesión WSS y mecanismo/latencia de propagación logout;
CRUD exacto y permisos restantes; snapshot consistente sin rollback; política
detallada de futuro realtime ante indisponibilidad. P2b ya concreta la consulta
de estado, correlación, errores, confirm/ack y tiempos técnicos en el contrato;
ni su laboratorio ni el de P1 son topología definitiva de producción.
Los anteriores 16 conexiones/16 KiB y demás límites no están confirmados.
30 s es periodicidad aprobada de comprobación de permisos/layout, no garantía
de revocación máxima. **Outbox está descartado definitivamente:** no es mejora
futura, pendiente ni trabajo autorizado. La **revocación global de JWT queda
fuera de alcance**; se conserva la revocación individual de identidad y el
cierre de sus WSS. Sin replay de eventos: la reparación es HTTPS+versiones.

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
- [x] P2a: hashes confirmados por rutas (`08e4bb6`, `70f95a0`, `4c1b2a6`, `c7809fc`).
- [x] P2b: topología/provisión, adaptador y consulta de estado AMQP con E2E real revisado.
- [x] P2b: limpieza posterior autorizada de todos los recursos nuevos del E2E; evidencia privada conservada.
- [x] P2b: revisión del cierre documental y commits locales `8376da9`, `c845488`, `b90700e`, `3686338`.
- [ ] P2 completo: quedan multi-instancia segura, reply privada y aceptación
  restante; la posesión WSS y el cierre por logout ya están implementados.
- [x] P3-1: esquema de operación aprobado, migración implementada y pruebas
  unitarias/integración ejecutadas; revisión del coordinador y commits locales.
- [x] P3-2a: contrato y lecturas de operación (admin/waiter, oculto, 403/404),
  replay propio, gateway, Compose y material TLS operación implementados y
  verificados; sin commits ni aceptación funcional completa de P3.
- [x] P3-3a: salones y asignaciones (alta, ocultación, asignación y
  desasignación solo admin) implementados y probados; pendiente revisión del
  coordinador y división de commits.
- [x] P3-3b: estructura del layout (alta/borrado de mesas, paredes y grupos,
  enlaces mesa-grupo) implementada y probada; pendiente revisión del coordinador
  y división de commits.
- [ ] P3: actualización de geometría/edición de layout, comandos parciales, UI
  Linux real y aceptación funcional completa pendientes (P3-2a, P3-3a y P3-3b no
  completan P3).
- [x] P4a: comandos parciales de geometría, versión atómica por salón y orden
  único de bloqueo verificados; eventos, permisos con versión y snapshot
  pendientes.
- [x] P4c: mesero asignado edita geometría; estructura y salones siguen solo
  admin. UI operativa de edición pendiente.
- [x] P3-5: consulta de asignaciones y gestión administrativa de salones en UI.
- [x] P6c: edición de geometría en ambos clientes (administrativo y operativo),
  con el backend como autoridad de permisos.
- [x] P4 eventos: publicación tras commit de layout y permisos, topología y
  provisión aisladas; consumidor realtime implementado en P5d.
- [x] P4 recuperación: snapshot consistente con versiones de layout/permisos y
  `/versions`, sin rollback ni replay.
- [ ] P4: historial de operación y aceptación funcional completa pendientes.
- [x] P5a: contrato realtime y handshake WSS con DPoP, anti-replay local y
  consulta AMQP de sesión; suscripciones, eventos y permisos por salón
  pendientes.
- [x] P5 integración: Compose, TLS, credenciales y E2E real de WSS/AMQP
  verificados; consumidor realtime y P5b pendientes.
- [x] P5b: consulta AMQP de permisos en operación y ACL de realtime.
- [x] P5c: identidad publica `session.revoked` tras logout efectivo.
- [x] P5d: consumidor realtime de eventos y revocaciones, suscripciones,
  permisos por salón y cierre 4401; E2E real de stack verificado.
- [x] P5e: reconexión AMQP con backoff, auditoría de permisos cada 30 s con
  suspensión de envíos, cierre por expiración del JWT y reanudación.
- [x] P5 recuperación: snapshot versionado por HTTPS, `/versions`, ausencia de
  replay y gate de auditoría al restablecer el consumidor AMQP.
- [x] P5 clientes: reconexión WSS con backoff 1–30 s, DPoP nuevo, resuscripción
  del salón vigente y 4401/expiración sin refresh.
- [ ] P5: multi-instancia, reply privada y aceptación funcional completa siguen
  pendientes; outbox descartado y revocación global fuera de alcance.
- [x] P6a–c: transporte de lecturas/escrituras y UI de operación en ambos clientes.
- [x] P6d: transporte WSS real con DPoP y E2E headless verificado.
- [x] P6e: eventos en vivo aplicados en la UI de ambos clientes (con fakes).
- [x] P6 recuperación: controladores de snapshot/versiones en ambos clientes,
  backoff, reparación a 30 s, barrera de permisos y regresiones unitarias.
- [x] P6 E2E conjunto: dos clientes reales editan, uno pierde eventos y
  reconverge por HTTPS; admin conserva oculto; mesero se retira por
  ocultación/desasignación; logout cierra 4401. Stack nuevo retirado con
  inventario sin residuos.
- [x] Pedidos v1.1: catálogo por eventos, ocupación atómica, líneas, entrega,
  traslado, externos, UI en ambos clientes, E2E con pérdida de eventos, pagos
  parciales, restante, cierre exacto, pedido vacío e historial reciente.
- [x] Reportes/MongoDB: servicio Drogon con `libmongoc`, `sales`/`daily`,
  eventos `order.closed`, API y gateway; E2E evento→Mongo→resumen.
- [x] UI Linux renderizada: integration tests opt-in de admin y operativo con
  login real, pedidos, cobro e historial; capturas y stack aislado.
- [x] UI de reportes en cliente administrativo: transporte `reports_api`,
  pantalla por salón/día UTC, resumen y ventas cerradas, estados y pruebas de
  widget; sin endpoints ni reglas nuevas.
- [x] Lecturas administrativas P7: historial filtrable y resumen, actividades
  de operación y overview de reportes en America/Bogota; dashboard e historial
  admin de solo lectura, sin borrado.
- [x] Empleados/usuarios P8: solo mesero/admin, baja lógica con revocación de
  sesiones, auto-baja/último admin, asignaciones por diferencia y UI con
  activo/inactivo.
- [x] Pagos v1.2 backend y UI: cuentas por productos/importe, propina por
  cuenta, tendered/change en efectivo, eventos y propina separada en reportes.
  Sin devoluciones.
- [x] Salones/layout: gestión estructural en `OperationHallsView`, Menús a
  `OperationApi` y retirada del editor legacy; «Operación» es la única vista.
- [x] Realtime admin: `RealtimeClient` con DPoP y suscripción por salón, sin
  Bearer ni `subscribe-admin`.
- [x] Retirada Cloudflare/D1: `apps/cloud_api`, `metrics_gateway`, D1, Wrangler,
  importadores y tooling npm eliminados; datos D1 no se conservan.
- [x] Personalización P13/P14: notas, ingredientes, especiales, padre/hijo,
  lote atómico, undo delivery, historial filtrable y factura agrupada.
- [x] Integration tests Linux de las pantallas nuevas (operativo y admin).
- [x] Exposición LAN: DNS/IP en SAN, WSS directo en `0.0.0.0`, orígenes en clientes.
- [x] Arranque único: imágenes, migraciones, provisión AMQP y `--wait` en un script.
- [x] Descubrimiento LAN por UDP broadcast, host lógico estable y APK recompiladas.
- [x] Canvas visual de salón compartido en admin y operativo, con persistencia por objeto,
  barra Pedido/Mover/Cobrar y acciones de historial/filtro/pedido externo en el operativo.
- [ ] P6: Android, aceptación formal completa y multi-instancia pendientes.
- [ ] Respaldo horario PostgreSQL→D1/KV (destino futuro, sin código actual).

**Siguiente acción vigente:** recuperación, pedidos v1.2, reportes/MongoDB, UI
Linux, lecturas P7, empleados P8, pagos v1.2, salones/layout, realtime admin y
retirada del backend anterior están commiteados y verificados. No repetir
aceptación P1/P2a/P2b, crear servicios no aprobados ni marcar P2/P3/P5
completos. Lo siguiente autorizable es respaldo horario, Android,
multi-instancia y aceptación formal. Nada de ello se infiere de este cierre. Las bitácoras inferiores conservan los estados
históricos, no instrucciones vigentes.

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

### Decisiones aprobadas trasapaso #2 (2026-11-25)

- (1) Si identidad o RabbitMQ no responden, no autorizar nuevas conexiones
  (error temporal de conexión, no contraseña incorrecta).
- Dejar aviso de logout para la parte de tiempo real: P2b ahora solo confirma
  consulta de estado `INVALID` tras logout; separar consulta estado de posesión
  WSS; no considerar ACTIVE como demostración de posesión.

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
modelo JSON, PNG, requisitos u otros documentos; **outbox está hoy descartado
definitivamente** (la frase histórica “mejora futura” ya no es vigente), los 30
segundos no son garantía, los comandos de layout son parciales y la posesión
técnica WSS sigue pendiente de contrato. Comprobaciones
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
no garantía; **outbox está descartado definitivamente**, no es una mejora futura.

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

## Evidencia del incremento aprobado E2E AMQP — task_052a160ec7c5

2026-11-25, worker OpenCode/Orca, sin subagentes: se conservó la base P1/P2a y
P2b Fases 1–2 sin commits. Esta entrada añade evidencia de la autorización
posterior; no reinterpreta los pendientes históricos como decisiones nuevas.
Cambios exclusivos: nuevos `scripts/tests/run_session_amqp_e2e.py` y
`scripts/tests/test_run_session_amqp_e2e.py`, apéndice de
`services/identity/README.md` y este apéndice. El diff inicial de las dos rutas
compartidas y sus copias base están en
`/tmp/opencode/p2b-session-e2e-worker/{base-shared.log,README.md.base,incrementos_tiempo_real_operacion.md.base}`.
No se cambió producción, contrato, ACL, topología, Dockerfile ni Compose del repo.

### TDD y comandos ejecutados

Directorio de trabajo salvo indicación: raíz `g3-D-Prometeo`.
Logs y registro agregado: `/tmp/opencode/p2b-session-e2e-worker/`.

| Comando | Exit / evidencia |
|---|---|
| `python3 -B -m unittest discover -s scripts/tests -p test_run_session_amqp_e2e.py -v` antes del arnés | **1**, `brokerless-red.log`: ausencia esperada del módulo |
| mismo comando tras implementación mínima | **0**, `brokerless-green.log`: 7/7 |
| mismo comando al añadir guarda de namespace antes de implementarla | **1**, `brokerless-fresh-red.log`: falta `require_fresh` |
| mismo comando final | **0**, `brokerless-final.log`: **9/9**, sin broker |
| `python3 -B scripts/tests/run_session_amqp_e2e.py` final | **0**, `real-e2e-final.log`; manifiesto abajo |
| configure CMake offline, build `--parallel 2`, CTest con opt-in DB y grupo `identity_session_amqp` | todos **0**, dentro de identidad nueva, `commands.json`, logs `identity-{configure-offline,build,ctest,amqp}.log`; **7/7**, sin skips |
| `npm run cloud:typecheck` | **0**, `cloud-typecheck.log` |
| `npm test` | **0**, **13/13**, `npm-test.log` |
| `flutter analyze --no-pub`, cwd `apps/admin_client` | **0**, sin issues, `admin_client-analyze.log` |
| `flutter test --no-pub --reporter expanded`, mismo cwd | **0**, **47/47**, `admin_client-test.log` |
| `flutter analyze --no-pub`, cwd `apps/operational_client` | **0**, sin issues, `operational_client-analyze.log` |
| `flutter test --no-pub --reporter expanded`, mismo cwd | **0**, **39/39**, `operational_client-test.log` |

El arnés compara 41 fuentes C++/CMake del árbol con la imagen aceptada; ejecuta
`cmake -S /src -B /build-p2b -DFETCHCONTENT_FULLY_DISCONNECTED=ON
-DFETCHCONTENT_SOURCE_DIR_RABBITMQ_C=/build-p2b/_deps/rabbitmq_c-src`,
`cmake --build /build-p2b --parallel 2` y
`ctest --test-dir /build-p2b --output-on-failure`, con DB TLS nueva habilitada.
También ejecuta CTest `-R identity_session_amqp`; los argv, cwd y exit exactos
están en el `commands.json` del stack final. No requiere instalaciones,
pub get, descargas ni nuevas imágenes; no incorpora herramientas auxiliares
ub-mode no acordadas. La excepción offline esperada del test operativo no falla
la suite.

### Escenarios reales y expectativas

Manifiesto final: `/tmp/opencode/session-amqp-e2e-n8cj8v0m/manifest.json`;
proyecto `session-amqp-e2e-5a20cad98a82`. `results.json` registra:

| Escenario | Expectativa y evidencia observada | Tiempo cliente / proceso |
|---|---|---|
| Sesión activa | Login HTTPS con DPoP **200**; se extrae el SID del JWT real; reply AMQP **ACTIVE**, mismo `sub`, cliente `admin`, username y `exp` del login | 0,069 / 0,757 s |
| Misma sesión tras logout | Logout HTTPS/DPoP **204** con ese token; nueva consulta del **mismo SID** → **INVALID_SESSION** | 0,069 / 0,772 s |
| SID ausente | JSON solo con correlación, propiedad AMQP igual → **INVALID_REQUEST**, no identidad/expiración en respuesta | 0,069 / 0,752 s |
| DB inaccesible | Detención exclusiva del PostgreSQL nuevo; consulta de SID válido en formato → **UNAVAILABLE**, no sesión activa ni credenciales incorrectas; se restaura la DB | 1,857 / 2,549 s |
| Identidad inaccesible | Identidad nueva detenida y broker disponible; no reply antes del plazo → **TEMPORARY_CONNECTION_ERROR**, `identity_timeout`, `authorized=false` | 5,024 / 5,740 s |
| RabbitMQ inaccesible | Broker nuevo detenido; conexión no disponible → **TEMPORARY_CONNECTION_ERROR**, `broker_unavailable`, `authorized=false` | 0,011 / 0,691 s |

Se comprueban ambas correlaciones y el esquema exacto de cada reply; el cliente
usa CA/hostname verificados, usuario P2b con ACL existente, publicación mandatory
y confirm, sin declarar recursos. Espera técnica de reply 5 s; guarda de tiempo
de transporte ≤8 s y timeout del proceso ≤12 s. La clasificación temporal y
rechazo de autorización pertenecen al cliente del arnés, no a un servicio
realtime ni a una UI ya implementados. **No es prueba de posesión WSS**, cierre
de sockets ni aviso/latencia de logout; no completa P2 global ni P3–P6.
No se esperaron 12 h ni se añadieron escenarios reales de expiración,
reconexión, TLS negativo, ACL negativa o cliente operativo en este incremento.
Las pruebas brokerless y fakes C++ no sustituyen esta aceptación real.

### Intentos fallidos conservados y aislamiento

Los siete intentos iniciales terminaron **exit 1**, antes de completar
aceptación; no se presentan como verdes. `real-e2e.log` y `real-e2e-2.log`
detectaron, respectivamente, falta de red API no interna para el puerto HTTPS
y compilación como UID no propietario. El tercero agotó el pool automático de
redes Docker: se añadieron /28 explícitas, descartando solapamiento contra redes
Docker y rutas host, sin borrar recursos. El cuarto detectó `IPAM.Config=null`;
el quinto, el directorio legado `/build` de P2a en la imagen aceptada (el build
AMQP correcto es `/build-p2b`). El sexto detectó el punto de montaje de sonda
demasiado corto para resolver la raíz; el séptimo, el UID predeterminado de la
imagen de sonda sin acceso a la CA privada. Se corrigió solo el arnés.
No se encontró discrepancia del contrato/producto ni se cambió producción.
`real-e2e-8.log` ya es **exit 0**; tras añadir la guarda de no adopción y
evidencia explícita de login/logout se repitió desde un stack nuevo: corrida
final **exit 0** indicada arriba.

Todos los directorios/manifiestos, también fallidos, se retienen:

| Directorio `/tmp/opencode/` | Proyecto `session-amqp-e2e-` |
|---|---|
| `session-amqp-e2e-omhkctk9` | `d6673c92248d` |
| `session-amqp-e2e-z42tj2y4` | `36a1af34b0d3` |
| `session-amqp-e2e-com6jlor` | `764f8efa98dd` |
| `session-amqp-e2e-5_4nqf72` | `4cf4f0cf6980` (sin contenedores creados) |
| `session-amqp-e2e-ersd_zlr` | `f4c4bbdccb52` |
| `session-amqp-e2e-j7l45kam` | `db2911f57b68` |
| `session-amqp-e2e-qgra4pmc` | `b59a40b12ce0` |
| `session-amqp-e2e-wbija5v0` | `2bb03527de03` (primer verde) |
| `session-amqp-e2e-n8cj8v0m` | `5a20cad98a82` (verde final) |

Cada `manifest.json` enumera nombres, IDs de imágenes locales, redes, volúmenes,
sondas y estado final. Los stacks completos tienen tres servicios, seis sondas
terminadas, tres redes exclusivas y dos volúmenes; solo HTTPS se publica en
loopback. En ambos verdes la DB queda arrancada, identidad/broker detenidos por
los escenarios; otros intentos conservan servicios en ejecución. **No se
eliminó ningún recurso ni volumen**: queda limpieza pendiente de autorización.
Los archivos privados de TLS, secretos y envfiles permanecen fuera de Git.
Los logs redactan secretos conocidos; no se afirma una auditoría universal de
ausencia de filtraciones.

`inventory-before.json`/`inventory-after.json` comprueban los contenedores
preexistentes (ID, imagen, mounts, estado/tiempos, reinicios, redes, puertos) y
la conservación de IDs de redes y nombres de volúmenes; todos los intentos
registran `preserved_resources_unchanged=true`. El inventario no lee contenido de
volúmenes ni secretos. También se conserva el inventario Docker inicial de
esta tarea en `/tmp/opencode/p2b-session-e2e-worker/*-before.log`, sin env.
No se tocó P1 ni los recursos conservados de catálogo/P2a.

División futura informada, **sin staging ni commits autorizados**:
(a) arnés/fixtures brokerless; (b) E2E real y documentación de aislamiento.
El coordinador debe revisar delta y evidencia antes de aceptar; no se solicita
repetir la aceptación de P1/P2a ni ampliar a WSS.

Comprobaciones de cierre de este worker: `git diff --check` **exit 0**;
`git status --short` conserva todas las entradas iniciales y añade únicamente
los dos scripts autorizados. Los dos documentos compartidos conservan
íntegramente sus bytes iniciales, con apéndices únicamente. El cotejo global
del inventario de la primera corrida contra el cierre confirma **55 contenedores
preexistentes sin cambios** en los campos inspeccionados, y redes/volúmenes
anteriores presentes. Quedan **37 contenedores, 22 redes y 16 volúmenes nuevos**
retenidos de todos los intentos; inventario exacto:
`/tmp/opencode/p2b-session-e2e-worker/new-resources-final.json`.
Historial ejecutado con exit 0:
`git log --all --oneline -- scripts/tests/run_session_amqp_e2e.py
scripts/tests/test_run_session_amqp_e2e.py services/identity
scripts/local/provision_identity_amqp.py infrastructure/rabbitmq/service_definitions.json
docs/desarrollo/incrementos_tiempo_real_operacion.md`, salida en `log-paths.log`.
Los hashes existentes `c7809fc`, `4c1b2a6` y `70f95a0` pertenecen a P2a,
no a este incremento; no se creó ningún commit.

## Cierre documental P2b — 2026-11-25

Task `task_a633b848f9dd`, worker OpenCode mediante Orca, sin subagentes.
Leídos AGENTS/CONTRIBUTING y cargadas ub-mode/orca-cli/orchestration; capturados
base, diff y estado iniciales antes de editar. Solo se modifican
`docs/contratos/identidad.md`, este plan y `docs/requisitos/trazabilidad.md`.
Se preservan las bitácoras históricas, incluido el apéndice E2E previo sin
reescribirlo; sus pendientes y recursos describen aquel momento.

Estado vigente: topología/provisión P2b y adaptador identidad aceptados; E2E
real completado y revisado por el coordinador. El
[contrato](../contratos/identidad.md#consulta-de-estado-amqp-p2b-laboratorio-verificado)
enlaza código/tests locales y distingue estado de sesión, posesión WSS y
clasificación fail-closed del cliente de aceptación. El resultado tras logout
es `INVALID_SESSION` (el `INVALID` de la nota histórica era abreviado).
Sin commits P2b; revisión documental del coordinador pendiente.

### Limpieza posterior autorizada: completada

Los **37 contenedores, 22 redes y 16 volúmenes nuevos** de los nueve intentos
E2E fueron retirados bajo autorización posterior. Se conservaron intactos los
**55 contenedores originales**, redes/volúmenes/imágenes ajenos y los 701
archivos privados de evidencia/fixtures cotejados por SHA-256. No se afirma
inspección byte a byte del contenido de volúmenes conservados.
Informes locales: `/tmp/opencode/p2b-session-e2e-worker/cleanup-report.md` y
`cleanup-verification.json` en el mismo directorio. Cero recursos autorizados
restantes. Los manifiestos e inventarios E2E anteriores son históricos, **no
servicios aún existentes**; no repetir limpieza ni aceptación. Los recursos
conservados de P1/P2a/catálogo siguen fuera de toda autorización de esta tarea.

### Verificación nueva de este cierre (no aceptación E2E nueva)

| Comando | CWD relativo a `g3-D-Prometeo` | Exit / resultado |
|---|---|---|
| `npm run cloud:typecheck` | raíz | 0 |
| `npm test` | raíz | 0, 13/13 |
| `flutter analyze --no-pub` | `apps/admin_client` | 0, sin incidencias |
| `flutter test --no-pub --reporter expanded` | `apps/admin_client` | 0, 47/47 |
| `flutter analyze --no-pub` | `apps/operational_client` | 0, sin incidencias |
| `flutter test --no-pub --reporter expanded` | `apps/operational_client` | 0, 39/39 |

Dependencias existentes, sin instalaciones, descargas ni pub get.
La excepción offline esperada del test operativo no falla la suite.
Estas regresiones no prueban WSS ni sustituyen la aceptación AMQP histórica.
Revisión cruzada contrato–implementación/tests/evidencia, enlaces relativos y
`git diff --check` registrados en `/tmp/opencode/p2b-doc-closure/`, junto con
base/delta exclusivo, comandos/cwd/exits, estado e historial por rutas.
No se reejecutan CTest, Docker, servicios ni E2E real en este cierre.

Límites observados, no corregidos en código: la cola reply de laboratorio es
compartida; la carga de sesión y username usa conexiones separadas; los tiempos
por operación no son deadline global; no hay reconexión automática. ACTIVE
no verifica token ni posesión; WSS, logout socket, operativo AMQP real,
expiración real y reconexión siguen pendientes, al igual que P2 global/P3–P6.
Sin staging, commits, push, cambios de datos o recursos. Commit **solo
propuesto**, no ejecutado: `docs(identity): document verified AMQP session queries`.

## Evidencia P3-1: esquema de operación

Task `task_ab760953971f`, 2026-11-25, worker OpenCode/Orca sin subagentes.
Alcance ejecutado: solo esquema de layout; sin HTTP, gateway, CRUD, eventos,
permisos de aplicación, historial ni clientes. Cargadas `ub-mode`, `orca-cli` y
`orchestration`; leídos `AGENTS.md`, `CONTRIBUTING.md`, `migrations.py`,
`initialize.py`, `configuration.py`, `sql/`, pruebas DB, migraciones de
identidad/catálogo, README de PostgreSQL, `datos.md` y este plan. Base
`3686338` con árbol limpio; sin commits, staging, push, despliegues ni
instalaciones/descargas.

### Archivos y TDD

Archivos modificados: nueva
`database/postgres/migrations/operation/0001_operation_layout.sql`;
`database/postgres/{migrations.py,initialize.py}`; pruebas
`tests/{test_migrations.py,integration_postgres.py}`; `README.md` de PostgreSQL;
`docs/arquitectura/datos.md`; `docs/requisitos/trazabilidad.md`; este plan.
Con autorización expresa del coordinador (`msg_ff6d2de88c19`) se editó además
`database/postgres/tests/test_commands.py` solo para añadir la llamada esperada
`("0001_operation_layout.sql", "prometeo_operation")`, sin borrar, relajar ni
reordenar casos. `bootstrap.sql` y `domain_permissions.sql` ya incluían operación:
no hubo discrepancia que corregir.

TDD unitario del runner, cwd `g3-D-Prometeo`:

| Comando | Exit / resultado |
|---|---|
| `python3 -B -m unittest discover -s database/postgres/tests -p 'test_migrations.py' -v` antes de implementar | **1**, 6 tests, 3 errores esperados: `operation` no aprobado y falta `migrations/operation/`; log `unit-red.log` |
| mismo comando tras la implementación mínima | **0**, 6/6; log `unit-green.log` |
| suite unitaria completa, antes de la autorización de `test_commands.py` | **1**, 29 tests, 1 fallo esperado por la lista exacta de llamadas; log `unit-all-pre-commands.log` |
| `python3 -B -m unittest discover -s database/postgres/tests -p 'test_*.py' -v` final | **0**, **29/29**; log `unit-all-final.log` |

El rojo se comprobó por el motivo esperado (`ValueError: Dominio sin migraciones
aprobadas` y secuencia ausente), no por errores ajenos. Los casos existentes de
versiones consecutivas, duplicados y checksum se conservan; el caso que exigía
rechazar `operation` ahora rechaza `operations`, `../identity`, vacío y
`unknown`.

### Integración PostgreSQL nueva y aislada

Se construyó una imagen propia desde la imagen local `postgres:17-bookworm`
(`DOCKER_BUILDKIT=0 docker build --network=none -t prometeo-p3-schema-postgres:local
-f database/postgres/Dockerfile .`, cwd `g3-D-Prometeo`, **exit 0**, sin red ni
descargas; la capa `apt` vino de caché local). Stack propio
`prometeo-p3schema-d62bc3f9`: contenedor homónimo `-postgres`, volumen `-data`,
red `-net`, certificado efímero propio con SAN `DNS:postgres`, credenciales
nuevas aleatorias fuera de Git y **cero puertos publicados**. No se reutilizó ni
tocó ningún contenedor, volumen, red o imagen conservado de P1/P2a/P2b/catálogo.

Comando ejecutado (cwd host `/tmp/opencode/p3-schema`, exit **0**,
14/14, log `integration-final.log`):

```sh
docker exec -u postgres -e PGUSER=postgres -e PGHOST=/var/run/postgresql \
  -e PROMETEO_POSTGRES_INTEGRATION=1 prometeo-p3schema-d62bc3f9-postgres \
  python3 -B -m unittest discover -s /opt/prometeo/postgres/tests \
  -p integration_postgres.py -v
```

Cubre las 11 integraciones previas más tres nuevas de operación: forma exacta de
las seis tablas y columnas, ausencia de `status` y de tablas
historial/evento/log/auditoría, seis FK con `confdeltype = 'r'` (sin cascadas),
PKs de asignaciones, unicidad de nombre/identificador por salón/grupo,
dimensiones y rotación rechazadas fuera de rango, `user_id > 0`, baja lógica que
conserva filas, reejecución idempotente y checksum alterado rechazado. Evidencia
de esquema: `operation-schema-evidence.log` y `operation-constraints.log`.

### Regresiones y estado

| Comando | CWD | Exit / resultado |
|---|---|---|
| `npm run cloud:typecheck` | `g3-D-Prometeo` | **0** |
| `npm test` | `g3-D-Prometeo` | **0**, 13/13 |
| `flutter analyze --no-pub` | `apps/admin_client` | **0**, sin incidencias |
| `flutter test --no-pub --reporter expanded` | `apps/admin_client` | **0**, 47/47 |
| `flutter analyze --no-pub` | `apps/operational_client` | **0**, sin incidencias |
| `flutter test --no-pub --reporter expanded` | `apps/operational_client` | **0**, 39/39 |

Dependencias existentes; sin instalaciones ni `pub get`. La excepción offline
esperada del test operativo no falla la suite. El stack se retiró por completo:
contenedor, volumen, red e imagen propios (`stack-removal.log`); el inventario
anterior de 55 contenedores, 16 volúmenes y 25 redes sigue presente y no quedan
recursos nuevos (`docker-*-before/after`, `docker-preserved-check.log`).
Estado Git: solo las rutas listadas arriba modificadas/nueva, sin commits;
`git diff --check` exit 0. Evidencia privada completa:
`/tmp/opencode/p3-schema/` (`report.md`, logs, manifiesto y base/delta).

Límites: P3-1 no implementa ni prueba CRUD, permisos, ocultación como
autorización, eventos, historial, versiones concurrentes, clientes o gateway;
`hidden_at`, las dos versiones y `employee_halls` son solo persistencia. No se
importan datos anteriores ni se completan P3, RF-015/RF-016 ni RNF-013/RNF-014.

## Evidencia P3-2a: lecturas de operación

Task P3-2a, 2026-11-25, worker OpenCode/Orca sin subagentes. Base limpia
`b1c14ea` (`task_3f9d072fedca`). Cargadas `ub-mode`, `orca-cli` y
`orchestration`; leídos `AGENTS.md`/`CONTRIBUTING.md` y el contrato de catálogo
usado como patrón. Sin commits, staging, push, despliegues, instalaciones ni
descargas.

### Alcance implementado

Nuevo `services/operation` C++/Drogon con separación transporte/dominio/
persistencia: JWT RS256 local con pública montada, DPoP ES256 y replay propio
en `prometeo_operation.dpop_replays` (migración acumulativa nueva `0002`).
Solo acepta los pares `admin/admin` y `operational/waiter`. Endpoints
`GET /api/v1/operation/halls`, `GET /api/v1/operation/halls/{id}/layout` y
`GET /health`; gateway con TLS verificado/`proxy_ssl_name operation`; Compose y
material TLS `operation` idempotente. Sin escrituras, pedidos, eventos,
historial, WSS ni consulta a identidad/sesiones.

### TDD rojo/verde

CWD `g3-D-Prometeo`; compilación offline en imagen local con Drogon/jwt-cpp ya
instalados (`prometeo-catalog-worker-test:ctx3cfbe85f845c`, `--network none`).

| Fase | Comando (patrón) | Exit | Log |
|---|---|---|---|
| Rojo de control del dominio | variante temporal sin regla waiter: `operation_domain_tests` | **1** (`check failed`) | `domain-red.log` |
| Rojo del runner | `test_migrations.py` antes de crear `0002` | **1** (esperado: falta versión 0002) | `migrations-red.log` |
| Verde del runner | mismo comando tras `0002_dpop_replays.sql` | **0**, 6/6 | `migrations-green.log` |
| Build y CTest | `cmake … && cmake --build … && ctest` | **0**, **6/6** con PostgreSQL real | `build-op-2.log`, `ctest-final.log` |
| Unitarios DB | `unittest discover -s database/postgres/tests -p 'test_*.py'` | **0**, **29/29** | `unit-all-1.log` |

El rojo de dominio se produjo eliminando en una copia temporal la condición
`assigned && !hidden` del mesero; la prueba falló por el motivo esperado y la
implementación real quedó verde. No se modificó el árbol para fabricar el rojo.

### PostgreSQL nuevo y aislado

- Imagen de pruebas propia desde la imagen local cacheada; contenedor
  `prometeo-operation-test-…` con `--network none`, `tmpfs`, TLS efímero,
  migraciones `operation` montadas y **cero puertos publicados**.
- `services/operation/tests/run_isolated_postgres.sh`: **exit 0**, layout con
  tablas/paredes/grupos, flags `hidden`/`assigned`, orden por `id` y replay
  persistente concurrente (`operation-postgres.log`).
- Suite de integración Python en clúster PostgreSQL **nuevo** con volumen, red y
  credenciales propias: **15/15**, incluidas la tabla de replay de operación,
  checksum `0002`, versiones `0001,0002` y limpieza/purga de replay
  (`postgres-integration.log`). El contenedor, volumen y red propios se
  retiraron después.

### E2E real por el gateway

Stack **nuevo** con proyecto `p3-2a-e2e-10a778296080`, imágenes locales,
certificados de `prepare_dev.py` (SAN `operation`, gateway `localhost`) y puerto
host aislado `18443`. Login real admin y waiter contra identidad; lecturas con
DPoP a través de NGINX; salones/mesas/paredes/grupos insertados solo en la base
del stack. `e2e_check.py` **exit 0** (`e2e-run.log`, `e2e-results.json`):

| Escenario | Resultado observado |
|---|---|
| `GET /api/v1/operation/health` vía gateway | **200** `{status:ok,database:ok}` |
| Salones sin autenticar | **401** `INVALID_SESSION`, `WWW-Authenticate: DPoP`, `no-store` |
| Lista admin (4 salones, uno oculto) | **200**, orden `1..4`, oculto con `hidden=true` |
| Lista waiter | **200**, solo salón asignado no oculto; oculto y no asignados ausentes |
| Layout waiter de salón asignado | **200**, 2 mesas, 1 pared, grupo `G1` con `tableIds:[1,2]` |
| Layout admin de salón oculto | **200**, `hidden=true`, mesa incluida |
| Layout waiter de salón oculto | **403** `HALL_FORBIDDEN` |
| Layout waiter de salón no asignado | **403** `HALL_FORBIDDEN` |
| Layout waiter/admin de salón inexistente | **404** `HALL_NOT_FOUND` |
| `id` de layout no numérico | **404** `HALL_NOT_FOUND` |

El stack E2E se retiró: contenedores, redes, volumen e imágenes propias; el
inventario confirma que no quedan recursos nuevos y que los contenedores
preexistentes no se tocaron. Logs de servicios en `e2e-services.log`.

### Pruebas de componentes y regresiones

| Comando | CWD | Exit / resultado |
|---|---|---|
| `test_gateway.py` sobre NGINX real (11 pruebas) | `api_gateway` | **0** |
| `unittest test_prepare_dev` | `scripts/local` | **0**, 25/25 |
| `unittest test_compose` (Compose renderizado) | `scripts/local` | **0**, 24/24 |
| `npm run cloud:typecheck` | raíz | **0** |
| `npm test` | raíz | **0**, 13/13 |
| `flutter analyze --no-pub` | `apps/admin_client` | **0**, sin incidencias |
| `flutter test --no-pub` | `apps/admin_client` | **0**, 47/47 |
| `flutter analyze --no-pub` | `apps/operational_client` | **0**, sin incidencias |
| `flutter test --no-pub` | `apps/operational_client` | **0**, 39/39 |

### Límites y discrepancias

- No se implementan escrituras/CRUD, edición de layout, pedidos, eventos
  RabbitMQ, historial, versiones de layout/permisos en respuesta, WSS ni
  revocación global. JWT local sigue válido hasta `exp`.
- `400 INVALID_JSON` no tiene caso de uso porque estas lecturas no aceptan
  cuerpo; no se inventó un contrato de cuerpos.
- El E2E usó un binario construido desde el árbol sobre las dependencias
  cacheadas y una imagen runtime existente; la etapa `dependencies` del
  Dockerfile no se reconstruyó por requerir red. El Dockerfile conserva el
  mismo perfil fijado que catálogo/identidad.
- La imagen PostgreSQL base cacheada era anterior a P3-1; para el stack E2E se
  usó una capa derivada que copia `database/postgres/` actual sin descargar
  paquetes. Esto no valida una construcción desde cero de esa imagen.
- No se tocaron recursos conservados de P1/P2a/P2b/catálogo ni se repitieron
  sus aceptaciones. Sin commits, staging ni push; evidencia en
  `/tmp/opencode/p3-2a/`.

## Evidencia P3-3a: salones y asignaciones

Task P3-3a, 2026-11-25, worker OpenCode/Orca sin subagentes. Base limpia
`eaf6c1b` (`task_609d0c746266`). Cargadas `ub-mode`, `orca-cli` y
`orchestration`; leídos `AGENTS.md`, `CONTRIBUTING.md` y el contrato de
operación. Sin commits, staging, push, despliegues, instalaciones ni descargas.

### Alcance implementado

Cuatro escrituras acotadas en `services/operation/features/halls`, exclusivas de
administrador:

| Método y ruta | Resultado |
|---|---|
| POST `/api/v1/operation/halls` | 201 `{id,name,hidden:false}`; nombre único real |
| PATCH `/api/v1/operation/halls/{id}` | 200 `{id,name,hidden}`; `hidden_at` y `permissions_version` si cambia |
| POST `/api/v1/operation/halls/{id}/employees` | 204; asignación idempotente |
| DELETE `/api/v1/operation/halls/{id}/employees/{userId}` | 204; desasignación idempotente |

Cuerpos JSON estrictos (`name`, `hidden`, `userId`), errores 400
`INVALID_JSON`/`VALIDATION_ERROR`, 409 `HALL_EXISTS`, 404 `HALL_NOT_FOUND` y
403 `ADMIN_REQUIRED` para `waiter`. El replay DPoP se consume antes de comprobar
rol o cuerpo. `updated_at` cambia con la fila; las versiones no se devuelven. No
hay geometría, pedidos, eventos, historial, WSS, cambios de gateway, Compose ni
migraciones.

### TDD rojo/verde

CWD `g3-D-Prometeo`; compilación offline en imagen local con Drogon/jwt-cpp ya
instalados (`prometeo-catalog-worker-test:ctx3cfbe85f845c`, `--network none`).

| Fase | Comando (patrón) | Exit | Log |
|---|---|---|---|
| Rojo de dominio/HTTP/repositorio fake | build de `operation_{domain,http,postgres}_tests` antes de implementar símbolos y rutas | **2** (símbolos y expectativas de rol/cuerpos ausentes) | `build-red.log` |
| Verde de compilación | mismo build | **0** | `build-green.log` |
| CTest unitario | `ctest --test-dir /build --output-on-failure` sin base | **0**, 5/6 (postgres omitido 77) | `ctest-unit-2.log` |
| PostgreSQL real | `operation_postgres_tests` contra base TLS nueva y aislada | **0** | `operation-postgres-tests.log` |

### PostgreSQL nuevo y aislado

Contenedor `prometeo-operation-test-p33a-…` con `--network none`, `tmpfs`, TLS
efímero y **cero puertos publicados**; migraciones `operation` `0001`/`0002`
aplicadas dentro del contenedor. La prueba real cubre alta con
`layout_version=1`/`permissions_version=1`, duplicado y concurrencia de nombre
único, ocultación/desocultación con incremento solo al cambiar, `updated_at`
estable en no-op, asignación/desasignación idempotentes, incremento concurrente
una sola vez y 404 de salón inexistente. El contenedor y su imagen de prueba se
retiraron al terminar.

### E2E real por el gateway

Stack **nuevo** con proyecto propio, imágenes locales, certificados de
`prepare_dev.py` (SAN `operation`, gateway `localhost`) y puerto host aislado.
Login real admin y waiter contra identidad; DPoP real en cada llamada. El guion
E2E temporal vive en `/tmp/opencode/p3-3a/` (fuera del repositorio) y reutiliza
`scripts/tests/dpop_client.py` sin modificarlo. Escenarios: admin crea salón,
lo oculta y asigna al mesero; el mesero deja de verlo al ocultar y lo ve al
desocultar; conserva 403 en salón no asignado; las cuatro rutas devuelven 403
`ADMIN_REQUIRED` para mesero; duplicado 409 `HALL_EXISTS`; ids y cuerpos
inválidos 404/400. Resultados y logs en `e2e-results.json`, `e2e-run.log` y
`e2e-services.log`.

### Pruebas de componentes y regresiones

| Comando | CWD | Exit / resultado | Log |
|---|---|---|---|
| `npm run cloud:typecheck` | raíz | **0** | `npm-typecheck.log` |
| `npm test` | raíz | **0**, 13/13 | `npm-test.log` |
| `flutter analyze --no-pub` | `apps/admin_client` | **0** | `admin-analyze.log` |
| `flutter test --no-pub` | `apps/admin_client` | **0**, 47/47 | `admin-test.log` |
| `flutter analyze --no-pub` | `apps/operational_client` | **0** | `operational-analyze.log` |
| `flutter test --no-pub` | `apps/operational_client` | **0**, 39/39 | `operational-test.log` |
| `git diff --check` | raíz | **0** | `git-diff-check-final.log` |

### Límites y discrepancias

- No se implementan geometría, edición de layout, pedidos, eventos RabbitMQ,
  historial, WSS, versiones en respuesta ni revocación global. Un JWT local
  sigue válido hasta `exp`.
- No se verifica que `userId` exista en identidad: bases separadas y sin FK.
- La imagen PostgreSQL base cacheada y las dependencias Drogon/jwt-cpp son
  locales; no se reconstruyó la etapa `dependencies` del Dockerfile por requerir
  red. No se validó una construcción desde cero.
- El clúster PostgreSQL aislado se levantó con los mismos pasos del script
  (`tmpfs`, TLS efímero, `--network none`, migraciones montadas), esperando
  explícitamente a que terminara el reinicio del entrypoint; no se modificó el
  script del repositorio.
- No se tocaron recursos conservados de P1/P2a/P2b/catálogo ni se repitieron
  sus aceptaciones. Sin commits, staging ni push; evidencia en
  `/tmp/opencode/p3-3a/`.

## Evidencia P3-3b: estructura del layout

Task `task_aa350f90deb5`, 2026-11-25, worker OpenCode/Orca sin subagentes.
Base limpia `ab04f53` (`docs(operation): document hall and assignment writes`).
Cargadas `ub-mode`, `orca-cli` y `orchestration`; leídos `AGENTS.md`,
`CONTRIBUTING.md`, el contrato de operación y la evidencia P3-3a. Sin commits,
staging, push, despliegues, instalaciones en el host, cambios en `apps/**`,
gateway, Compose, migraciones ni scripts locales.

### Alcance implementado

Ocho rutas nuevas en `services/operation/features/halls`, exclusivas de
administrador:

| Método y ruta | Resultado |
|---|---|
| POST `/api/v1/operation/halls/{id}/tables` | 201 mesa; unicidad `(hall_id,identifier)` |
| DELETE `/api/v1/operation/halls/{id}/tables/{tableId}` | 204; 409 si está en un grupo |
| POST `/api/v1/operation/halls/{id}/walls` | 201 pared |
| DELETE `/api/v1/operation/halls/{id}/walls/{wallId}` | 204 |
| POST `/api/v1/operation/halls/{id}/groups` | 201 `{id,visibleIdentifier,tableIds:[]}` |
| DELETE `/api/v1/operation/halls/{id}/groups/{groupId}` | 204 borrando enlaces en la misma transacción |
| POST `/api/v1/operation/halls/{id}/groups/{groupId}/tables` | 204 idempotente; 409 si la mesa está en otro grupo |
| DELETE `/api/v1/operation/halls/{id}/groups/{groupId}/tables/{tableId}` | 204 idempotente |

Cuerpos estrictos, geometría finita (`width`/`height` > 0, rotación en
`[0,360)`), identificadores vacíos/NUL rechazados, códigos
`TABLE_EXISTS`/`GROUP_EXISTS`/`RESOURCE_IN_USE`/`*_NOT_FOUND`, scoping por
salón, SQL paramétrico y transacciones donde hay más de una sentencia.
`layout_version` y `updated_at` cambian solo con un alta, baja o enlace
efectivo; `permissions_version` no cambia y las respuestas no devuelven
versiones.

### TDD rojo/verde

CWD `g3-D-Prometeo`; compilación offline con `--network none` en la imagen local
`prometeo-catalog-worker-test:ctx3cfbe85f845c` (Drogon/jwt-cpp ya instalados) y
build en `/tmp/opencode/p3-3b/build`.

| Fase | Comando | Exit | Log |
|---|---|---|---|
| Rojo de dominio | build completo antes de implementar los símbolos nuevos | **2**: `parse_create_table`, `parse_create_wall`, `parse_create_group`, `parse_group_table`, `table_json`, `wall_json`, `group_json` ausentes | `build-red.log` |
| Rojo de HTTP/fake | `cmake --build /build --target operation_http_tests` | **2**: `TableDraft`/`WallDraft` y métodos nuevos del puerto ausentes | `http-red.log` |
| Rojo de repositorio | `cmake --build /build --target operation_postgres_tests` | **2**: métodos `create_table`/`delete_table`/`create_wall`/`delete_wall`/`create_group`/`delete_group`/`add_table_to_group`/`remove_table_from_group` ausentes | `postgres-red.log` |
| Verde de compilación | build completo | **0** | `build-green.log` |
| CTest unitario sin base | `ctest --test-dir /build --output-on-failure` | **0**, 5/6; `operation_postgres` omitido 77 | `ctest-unit-green.log` |

El rojo ocurrió por los símbolos y contratos esperados, no por errores ajenos.
Los tests cubren dominio, transporte con repositorio fake y persistencia real.

### PostgreSQL nuevo y aislado

Imagen propia `prometeo-operation-p33b-test:local` derivada de la imagen local
de pruebas y construida con `--network none`; contenedor
`prometeo-operation-test-p33b-1795646921` con `--network none`, `tmpfs`, TLS
efímero y **cero puertos publicados**, migraciones `operation` montadas. La
prueba real (`operation-postgres.log`, exit **0**) cubre alta de mesa/pared/
grupo, unicidad y concurrencia de identificador, 404 de salón, scoping de mesa
y grupo, conflicto 409 al mover una mesa, borrado 409 de mesa enlazada,
idempotencia de enlace/desenlace, borrado de grupo con enlaces, incrementos de
`layout_version` solo ante cambios, `permissions_version` intacta,
`updated_at` estable en no-ops y concurrencia del mismo enlace. Contenedor e
imagen propios retirados (`pg-container-remove.log`, `pg-image-remove.log`);
sin recursos ajenos.

### E2E real por el gateway

Stack **nuevo** `p33b-e2e-4b494b7cba`, imágenes locales del proyecto,
certificados de `prepare_dev.py` (SAN `localhost`) y puerto aislado **19443**.
Login real admin y waiter contra identidad; DPoP real en cada llamada. Arnés
temporal `/tmp/opencode/p3-3b/e2e_check.py`, fuera del repositorio, reutilizando
`scripts/tests/dpop_client.py` sin modificarlo. `e2e-run.log` exit **0**,
**40 escenarios** en `e2e-results.json`:

| Escenario | Resultado observado |
|---|---|
| `GET /api/v1/operation/health` vía gateway | **200** `{status:ok,database:ok}` |
| Lista sin autenticar | **401** `INVALID_SESSION` |
| Admin crea salón y estructura | mesa 201 con rotación 0, pared 201, grupos 201 con `tableIds:[]` |
| Duplicados | **409** `TABLE_EXISTS` y `GROUP_EXISTS` |
| Validación | **400** `VALIDATION_ERROR` (identificador vacío, ancho 0, rotación 360) y **400** `INVALID_JSON` (campo extra) |
| Salón inexistente | **404** `HALL_NOT_FOUND` |
| Enlace y conflicto | 204, repetido 204 sin versión; mesa en otro grupo **409** `RESOURCE_IN_USE` |
| Mesa enlazada | **409** `RESOURCE_IN_USE` al borrar; no se borran enlaces |
| Desenlace idempotente | 204, repetido 204 sin versión |
| Borrado de grupo con enlace | 204; `table_group_members` queda vacío |
| Borrados y 404 | mesa/pared/grupo 204; repetidos e ids de otro salón 404; pared 404 `WALL_NOT_FOUND` |
| Mesero en las 8 rutas | **403** `ADMIN_REQUIRED`; estado del salón sin cambios |
| Versiones finales | `layout_version=14`, `permissions_version=1`, `updated_at>created_at` (`e2e-final-versions.log`) |

El stack se retiró con `docker compose down` sin `-v`, retirada explícita de sus
dos volúmenes y cinco imágenes propias; el contenedor ajeno `component-1` siguió
intacto y no quedan recursos `p33b` (`docker-*-before/after-removal.txt`).

### Regresiones y estado

| Comando | CWD | Exit / resultado |
|---|---|---|
| Build offline (`--network none`) | `g3-D-Prometeo` | **0** |
| CTest unitario | contenedor de pruebas | **0**, 5/6, PostgreSQL omitido |
| PostgreSQL real aislado | `g3-D-Prometeo` | **0** |
| E2E gateway nuevo | `g3-D-Prometeo` | **0**, 40 escenarios |
| `git diff --check` | `g3-D-Prometeo` | **0** |

No se ejecutaron `npm` ni `flutter`: el encargo asigna esas regresiones al
coordinador y a otro worker, y prohíbe tocar `apps/**`.

### Límites y desviaciones

- No se implementan actualización de posición/tamaño/rotación, comandos
  parciales ni versiones atómicas de comando (P4), pedidos, eventos RabbitMQ,
  historial, permisos adicionales, UI Flutter ni WSS.
- El build unitario y la imagen PostgreSQL de pruebas se hicieron sin red. El
  stack E2E se armó con `docker compose ... up --build` y `--pull never`; las
  capas de dependencias estaban cacheadas salvo paquetes Debian de las etapas
  runtime de PostgreSQL y operación, que se descargaron al reconstruir esas
  imágenes. Esto **no cumple estrictamente** la consigna de build E2E sin
  descargas y se registra para revisión; no hubo instalaciones en el host ni
  descargas de dependencias del proyecto.
- No se tocaron recursos conservados de P1/P2a/P2b/catálogo ni se repitieron
  sus aceptaciones. Sin commits, staging ni push; evidencia completa en
  `/tmp/opencode/p3-3b/`.

## Evidencia P4a: comandos parciales de geometría

Task P4a, 2026-11-25, worker OpenCode/Orca sin subagentes; base `cd2331f` y
`3bfc658` de otro worker en `apps/**`, no tocado. Alcance: `PATCH` parcial de
mesas y paredes, solo admin, con `version` informativa del cliente. Sin eventos,
outbox, historial, snapshots, migraciones, gateway, Compose ni UI.

### Contrato y verificación

Respuestas 200 `{table|wall, layoutVersion}`. Campos enviados únicamente;
400 `INVALID_JSON`/`VALIDATION_ERROR`, 401, 403 `ADMIN_REQUIRED`, 404 de
hall/entidad. `layout_version` sube una vez por cambio efectivo, no en no-ops;
`permissions_version` no cambia. SQL paramétrico con columnas fijas.

| Comando / evidencia | Resultado |
|---|---|
| Rojo de dominio, HTTP y PostgreSQL antes de implementar | exit 2 por símbolos ausentes (`domain-red.log`, `http-red.log`, `postgres-red.log`) |
| Build offline `--network none` y CTest | exit 0; 5/6, `operation_postgres` omitido (opt-in) |
| PostgreSQL real aislado, cuatro ejecuciones | exit 0; actualización parcial, no-op, scoping, límites y concurrencia |
| E2E real por gateway, stack nuevo sin descargas | exit 0; **39 escenarios** (`e2e-run.log`, `e2e-results.json`) |
| Regresiones del coordinador | typecheck 0; npm 13/13; Flutter 61/61 y 53/53 (P6b) |

Los escenarios E2E cubren versión antigua aceptada, no-op, rotación límite,
404 de scoping, 403 de mesero, `PATCH` concurrentes al mismo y distinto salón,
`permissions_version` estable y `Cache-Control: no-store`.

### Corrección de orden de bloqueo (P4b)

La revisión del coordinador detectó que P4a bloqueaba `hall` antes de la
entidad, mientras las escrituras estructurales P3-3b hacían lo contrario: un
`DELETE` de mesa concurrente con un `PATCH` del mismo salón podía provocar
`40P01` y un 500. Se unificó el orden: `lock_hall` adquiere la fila `hall` con
`FOR UPDATE` antes de leer o mutar cualquier entidad en **todas** las
mutaciones (empleados, mesas, paredes, grupos y enlaces). Se conservaron
versiones, idempotencia, no-ops y códigos para salones existentes.

Verificación: rojo con el código anterior (404 y aserción de orden), build
offline y CTest 5/6 con PostgreSQL opt-in, y PostgreSQL real aislado en verde.
Pruebas deterministas: mientras una transacción bloquea una mesa, el `DELETE`
que espera ya mantiene el lock de `hall`; `PATCH` + `DELETE` y `PATCH` + alta en
el mismo salón no producen deadlock ni 503 y las versiones no se pierden. No se
repitió el E2E porque rutas, cuerpos, códigos y respuestas no cambiaron.

Límites: `version` no se persiste ni compara; no hay eventos, historial,
snapshot ni permisos con versión separada. Evidencia en `/tmp/opencode/p4a/` y
`/tmp/opencode/p4b/`. Sin commits del worker; los commits son del coordinador.

## Evidencia P4c: edición de geometría por mesero

Task P4c, 2026-11-25, worker OpenCode/Orca sin subagentes; base `9f3fa0b` y
`b62208d` de otro worker en `apps/admin_client`, no tocado. Alcance: los dos
`PATCH` parciales de geometría admiten mesero **asignado** al salón y con el
salón visible. Crear/borrar estructura, salones, ocultación y asignaciones
siguen solo admin.

Reglas: `hall_for_user` reutiliza el resumen de salón de las lecturas;
`can_edit_layout` decide en dominio; no asignado u oculto devuelve 403
`HALL_FORBIDDEN`; el resto de escrituras de mesero conserva 403
`ADMIN_REQUIRED`. El replay se consume antes de rol, permiso y cuerpo. La
autorización se evalúa antes del comando: una desasignación u ocultación
simultánea se aplica en la siguiente petición, sin prometer revocación
inmediata.

| Comando / evidencia | Resultado |
|---|---|
| Rojo de dominio, HTTP y PostgreSQL | exit 2 por símbolos ausentes (`domain-red.log`, `http-red.log`, `postgres-red.log`) |
| Build offline `--network none` y CTest | exit 0; 5/6, `operation_postgres` omitido (opt-in) |
| PostgreSQL real aislado | exit 0; `hall_for_user` con y sin asignación, oculto y salón inexistente |
| E2E real por gateway, imágenes locales sin descargas | exit 0; **33 escenarios** (`e2e-run.log`, `e2e-results.json`) |
| Regresiones del coordinador | typecheck 0; npm 13/13; Flutter 71/71 y 53/53 |

Escenarios: mesero no asignado 403 sin mutación; reutilizar ese proof devuelve
401 `INVALID_DPOP_PROOF`; tras asignar, `PATCH` de mesa y pared 200 con
`layoutVersion` incrementada y campos no enviados intactos; repetir el mismo
valor no cambia versión ni `updated_at`; mesero no puede crear/borrar
estructura, crear salón, ocultar ni asignar; salón oculto 403 para mesero y 200
para admin; 404 de scoping; layout final verificado como mesero.

Límites: sin UI operativa de edición, eventos RabbitMQ, snapshot, historial,
WSS ni revocación global. Evidencia en `/tmp/opencode/p4c/`. Sin commits del
worker; los commits son del coordinador.

## Evidencia P3-5: asignaciones y gestión administrativa

Task P3-5, 2026-11-25, worker OpenCode/Orca sin subagentes; base `f6da899` y
`c242b58` de otro worker en `apps/operational_client`, no tocado. Alcance:
`GET /api/v1/operation/halls/{hallId}/employees` solo admin, más UI
administrativa de alta/ocultación y asignaciones. Sin eventos, WSS, historial,
migraciones, gateway ni Compose.

Backend: consulta única `LEFT JOIN public.employee_halls` dentro de
`REPEATABLE READ READ ONLY`, orden ascendente y `nullopt` si el salón no existe.
Solo ids, sin nombres. Mesero válido 403 `ADMIN_REQUIRED`; 404 de scoping;
`Cache-Control: no-store`. UI: crear salón, ocultar/mostrar con confirmación,
listar/añadir/quitar asignaciones por id y errores reintentables.

| Comando / evidencia | Resultado |
|---|---|
| Rojo dominio/HTTP/PostgreSQL/UI | exit 2/1 por símbolos y widgets ausentes |
| Build offline `--network none` y CTest | exit 0; 5/6, `operation_postgres` omitido (opt-in) |
| PostgreSQL real aislado | exit 0; ids ordenados, scoping y salón inexistente |
| E2E real por gateway, imágenes locales sin descargas | exit 0; **17 escenarios** |
| Flutter admin | analyze 0; **87/87** pruebas |
| Regresiones del coordinador | typecheck 0; npm 13/13; Flutter admin 87/87 y operativo 65/65 |

E2E: 401 sin autenticar, `{"userIds":[]}` en salón vacío, 403 de mesero, 404 de
salón/id, asignación y listado ascendente sin nombres, scoping entre salones y
bajas idempotentes.

Además, P6c completó la edición de geometría en ambos clientes: el
administrativo y el operativo envían PATCH parciales, actualizan
`layoutVersion` en sitio y distinguen 403/404/401; no replican reglas locales de
asignación. Pruebas: admin 87/87 y operativo 65/65.

Límites: la asignación no verifica existencia del usuario en identidad; la UI
solo muestra ids. Eventos RabbitMQ, snapshot, historial, WSS y revocación global
siguen pendientes. Evidencia en `/tmp/opencode/p3-5/` y `/tmp/opencode/p6c-op/`.
Sin commits del worker; los commits son del coordinador.

## Evidencia P5a: handshake WSS de realtime

Task P5a, 2026-11-25, worker OpenCode/Orca sin subagentes; base `e67c552`.
Alcance: contrato realtime y handshake WSS con DPoP; sin suscripciones,
eventos, permisos por salón, Compose/gateway ni clientes.

Implementado `services/realtime`: listener TLS, ruta fija
`/api/v1/realtime`, rechazo de credenciales o query en URL, JWT RS256 local con
pares aud/role aprobados, DPoP ES256 con `htu`/`ath`, anti-replay en memoria
`(jkt,jti)` con TTL y capacidad acotada, consulta AMQP P2b a identidad y cierre
4401 ante cualquier fallo. Solo `ping`/`pong` y `error`; sin datos de negocio.

| Comando / evidencia | Resultado |
|---|---|
| Rojo inicial con stubs | 5/5 pruebas fallan |
| Build CMake offline `--network none` desde cero | exit 0 |
| CTest final | 5/5 (`security`, `replay`, `identity_contract`, `config`, `network`) |
| WSS real con certificado efímero | handshake válido + ping/pong; 4401 sin credenciales, proof inválido, query y replay |
| Mutantes rol/aud, htu, ath, replay y firma | pruebas fallan |

Límites: la guarda anti-replay es por instancia y se pierde al reiniciar. La
cola reply P2b es compartida y la consume un único servicio con el usuario
`client` (el `worker` no tiene ACL de lectura); una respuesta tardía tras un
timeout puede requerir drenaje y no hay multiplexación acreditada. Sin
suscripciones, eventos en WSS, snapshot, permisos por salón, cierre por logout
ni multi-instancia. Evidencia en `/tmp/opencode/p5a/`; el E2E real del stack se
registra en el incremento de integración. Sin commits del worker; el commit es
del coordinador.

## Evidencia P4-eventos: publicación

Task P4-eventos, 2026-11-25, worker OpenCode/Orca sin subagentes; base
`e67c552`. Alcance: publicador AMQP de operación, topología/provisión y pruebas;
sin consumidor realtime, Compose/TLS de servicio ni clientes.

Contrato: vhost `prometeo-operation-lab`, exchange topic durable
`prometeo.operation.events`, routing `prometeo.operation.hall.<hallId>`, envelope
de siete campos y 15 `kind` cerrados. Publicación tras COMMIT y solo con cambio
efectivo; sin outbox, reintento ni exactly-once. Un fallo del broker no altera
la respuesta HTTPS ni el dato persistido.

| Comando / evidencia | Resultado |
|---|---|
| Rojo de serialización/publicador | exit 2 por símbolos ausentes |
| Build offline `--network none` | exit 0 |
| CTest | 8/8 (`operation_postgres` omitido sin variable) |
| PostgreSQL real aislado | exit 0; versiones/entidad/effective y campos cambiados |
| Provisión | 19/19 sin broker; dos aplicaciones reales idempotentes con ACL exactas |
| E2E por gateway con consumidor temporal | exit 0; 35 escenarios HTTP y **24 eventos** exactos |
| Broker detenido | escritura 201 en 0,05 s, health 200, sin reintento posterior |

E2E verificó los 15 kinds, versiones independientes, orden por salón, ausencia
de eventos en no-op/conflictos, separación entre salones y envelope exacto.
Regresiones del coordinador: typecheck 0; npm 13/13; Flutter 87/87 y 65/65.

Límites: sin consumidor realtime, replay, snapshot, historial ni exactly-once.
Evidencia en `/tmp/opencode/p4-events/`. Sin commits del worker; los commits son
del coordinador.

## Evidencia P5 integración: stack local real

Task de integración, 2026-11-25, worker OpenCode/Orca sin subagentes; base
`00044c1`. Alcance: certificado y credenciales de realtime, Compose con
identidad/operación AMQP y perfil realtime, documentación de scripts y E2E real
aislado. Sin suscripciones ni consumidor de eventos en realtime.

- `prepare_dev.py` genera `tls/realtime` (SAN `realtime` y `localhost`) y tres
  archivos privados `0600` con las credenciales P2b, de operación y de servicios,
  de forma aditiva e idempotente, sin rotar material previo ni imprimir secretos.
- Compose pasa AMQP y CA a identidad y operación; realtime corre bajo el perfil
  `realtime`, publica WSS solo en `127.0.0.1:${REALTIME_HTTPS_PORT:-9443}` y usa
  el usuario P2b `client` porque su ACL permite escribir el exchange request y
  leer la cola reply; el usuario `worker` no puede leer esa cola.
- Sin credenciales, ambos servicios arrancan en modo degradado: operación no
  publica y realtime rechaza todos los handshakes; nunca autoriza por ausencia.

| Comando / evidencia | Resultado |
|---|---|
| Pruebas locales (`scripts/local`) | **125 OK**, 1 skip |
| Build/CTest offline de realtime y operación | 0; 5/5 y 8/8 |
| `docker compose --profile realtime config` con secretos temporales | exit 0 |
| E2E real aislado | exit 0: eventos exactos, WSS admin/mesero, 4401 esperados, logout, paradas de identidad/broker y recuperación, broker caído sin reintento |
| Puerto WSS | solo loopback |
| Inventario/retirada | recursos propios retirados; conservados intactos |

Límites: la cola reply P2b es compartida y una respuesta tardía tras un timeout
puede requerir drenaje; no se acredita multiplexación ni recuperación automática.
Sin suscripciones, permisos por salón, snapshot, cierre por logout ni clientes
WSS. Evidencia en `/tmp/opencode/p5-integration/`. Sin commits del worker; los
commits son del coordinador.

## Evidencia P5b/c: contratos de permisos y revocación

Dos incrementos paralelos, 2026-11-26, workers OpenCode/Orca sin subagentes;
base `29b1bd3`. Rutas disjuntas: operación y su provisión; identidad y la suya.
Sin consumidor realtime.

**P5b (operación).** Consumidor AMQP propio con request/reply estricto,
prefetch 1, ack manual y confirmación; reply con `AUTHORIZED`/`DENIED` según
asignación (no rol), `hidden` y ambas versiones. `UNAVAILABLE` ante request
inválido o base caída; correlación no enrutable sin reply. Topología/ACL
aditivas para `prometeo_operation_service` y `prometeo_operation_realtime`.

**P5c (identidad).** Publicador tras logout efectivo con envelope
`sid,userId,client,revokedAt`; segundo logout 401 sin evento; broker caído
mantiene 204 sin reintento. Exchange/cola/ACL aditivas en el vhost P2b.

| Comando / evidencia | Resultado |
|---|---|
| Build offline y CTest | operación 8/9 (1 opt-in); identidad 7/7 (1 opt-in) |
| PostgreSQL real aislado | verde en ambos |
| Provisión | 19/19 y 21/21 |
| E2E operación (TLS/ACL reales) | admin/waiter asignado AUTHORIZED, no asignado DENIED, oculto hidden=true, inexistente DENIED, DB caída UNAVAILABLE, HTTPS 200 con broker caído |
| E2E identidad | logout 204 → un evento exacto; segundo 401 sin evento; broker caído 204 sin evento; ACL de realtime lee la cola |
| Regresiones del coordinador | typecheck 0; npm 13/13; Flutter 87/87 y 65/65 |

Límites: `AUTHORIZED` no implica rol admin; lo resuelve realtime. La provisión de
operación exige 8 claves y `prepare_dev` aún no las genera (siguiente
integración). Los E2E de P5c retuvieron recursos propios pendientes de limpieza
autorizada. Sin consumidor realtime, exactly-once ni outbox. Evidencia en
`/tmp/opencode/p5b-contract/` y `/tmp/opencode/p5c-revocation/`.

## Evidencia P5d: suscripciones y E2E real

Task de integración final, 2026-11-26, worker OpenCode/Orca sin subagentes;
base `fad0f8c`. Se integró P5d en prepare_dev/Compose (8 claves de operación y
20 variables de servicio) y se corrigió un fallo real autorizado: operación
publica `entityId:null` en eventos de salón y el consumidor exigía entero.
Ahora el modelo conserva opcional y solo permite null en los tres eventos de
salón (`hall.created`, `hall.shown`, `hall.hidden`); el resto exige entero
positivo.

| Comando / evidencia | Resultado |
|---|---|
| Suite local | **134 OK**, 1 skip |
| Build/CTest offline | identidad 7/7, operación 8/8, realtime **6/6** (opt-in omitidos) |
| Compose config con/sin secretos | exit 0 |
| E2E real aislado (stack nuevo, consumidores reales) | `outcome=passed` |
| Regresiones del coordinador | typecheck 0; npm 13/13; Flutter 87/87 y 65/65 |

Escenarios E2E: login y WSS admin/mesero; `subscribed` con versiones; evento
`table.updated` tras editar; mesero asignado recibe eventos; no asignado y oculto
`HALL_FORBIDDEN` sin cerrar; `hall.hidden` retira a ambos con `HALL_FORBIDDEN` y
no llegan eventos posteriores; `employee.removed` retira solo al mesero; logout
de una sesión cierra **solo** su WSS con 4401 y la otra sigue recibiendo; token
revocado cierra 4401; RabbitMQ/identidad caídos dan `UNAVAILABLE`/4401 y se
recuperan reiniciando servicios; modo degradado sin AMQP rechaza todo. Los
consumidores reales se comprobaron con `rabbitmqctl list_consumers`.

Límites: sin snapshot inicial, replay, exactly-once, orden global,
multi-instancia, comprobación periódica de permisos ni reconexión automática;
la revocación es best-effort y la restauración puede requerir purgar la reply
P2b compartida. Sin clientes Flutter WSS ni UI real. Evidencia en
`/tmp/opencode/p5d-integration/`.

## Evidencia P6d/e: transporte WSS y UI en vivo

Tasks 2026-11-26, workers OpenCode/Orca sin subagentes; base `eb021e9`.

**P6d transporte.** `device_auth` expone cabeceras DPoP para una petición
arbitraria (firma `https` y `wss`, token persistido, sin HTTP). Ambos clientes
añaden `realtime_api`: conexión WSS nativa, `subscribe`/`unsubscribe`, parser
estricto, errores y cierre 4401 tipados, con la instancia única de identidad.
E2E real headless: login admin/mesero, suscripción, edición HTTPS con
`OperationApi` y evento `table.updated`, `HALL_FORBIDDEN` y cierre 4401 tras
logout.

**P6e UI.** La vista de operación se suscribe al salón visible, aplica
`table/wall.updated` en sitio, recarga ante altas/bajas/enlaces, limpia la
selección por `hall.hidden`/`employee.removed` y degrada a HTTPS con aviso y
reintento; 4401 pide nueva sesión sin cerrar la app.

| Comando / evidencia | Resultado |
|---|---|
| device_auth | analyze 0; **32/32**, 4 omitidas opt-in |
| Flutter admin | analyze 0; **109/109** (1 opt-in omitida) |
| Flutter operativo | analyze 0; **87/87** |
| E2E WSS real | login, suscripción, evento, 403 y 4401; stack propio retirado |

Límites: sin UI renderizada Linux ni Android, sin integración WSS en otras
pantallas, sin reconexión automática del cliente, heartbeat ni buffering.
Evidencia en `/tmp/opencode/p6d/` y `/tmp/opencode/p6e/`.

## Evidencia P5e: robustez realtime

Task 2026-11-26, worker OpenCode/Orca sin subagentes; base `eb021e9`.
Implementado en `services/realtime`:

- Reconexión AMQP automática con backoff 1–30 s y redeclaración de la cola
  exclusiva y su binding; los eventos perdidos durante la caída no se recuperan.
- Auditoría de permisos cada 30 s con el cliente P5b: denegación definitiva
  retira con `HALL_FORBIDDEN`; si no se puede confirmar (`nullopt`,
  `UNAVAILABLE`, timeout), la suscripción **se suspende**: sigue abierta, deja
  de recibir eventos y avisa una sola vez `PERMISSIONS_UNAVAILABLE`; una
  confirmación posterior reanuda en silencio. Admin se suspende igual. Esto
  aplica la decisión 0004 de suspender envíos protegidos al no haber coherencia.
- Cierre con 4401 al alcanzar el `exp` del JWT, con comprobación también en el
  enrutado; sin refresh.

| Comando / evidencia | Resultado |
|---|---|
| Build CMake offline sin red | exit 0, sin warnings |
| CTest | **7/7** (`security`, `replay`, `identity_contract`, `subscriptions`, `config`, `network`, `resilience`) |
| Rojo por mutaciones | 5 copias: backoff, redeclaración, intervalo 30 s, fail-open y expiración |
| Regresiones del coordinador | typecheck 0; npm 13/13; device_auth 32/32; Flutter 109/109 y 87/87 |

Límites de este incremento histórico: hasta 30 s de latencia de coherencia, sin
replay de eventos perdidos ni multi-instancia. La reconexión automática del
cliente y la auditoría obligatoria tras caída del consumidor se añadieron en el
bloque de recuperación posterior. Evidencia en `/tmp/opencode/p5e/`.

## Evidencia recuperación por snapshot versionado

Bloque de recuperación, 2026-11-26; base `fd436d6`. Tres workers OpenCode/Orca
con rutas disjuntas (`services/operation`+`services/realtime`+contrato/ADR,
`apps/admin_client` y `apps/operational_client`), revisados e integrados por el
coordinador en commits locales:

| Commit | Propósito |
|---|---|
| `ea16ec5` | `feat(operation)`: `/layout` versionado y `/versions` con snapshot consistente |
| `706ee98` | `feat(realtime)`: gate por caída del consumidor y admin conservado en ocultos |
| `c1b55b4` | `docs(operation)`: recuperación por versiones, outbox descartado y revocación global fuera de alcance |
| `432a6f9` | `feat(admin_client)`: convergencia con snapshot versionado |
| `838644d` | `feat(operational_client)`: convergencia con snapshot versionado |

Evidencia de los workers:

| Fase | Resultado | Informe |
|---|---|---|
| Operación | build y **10/10** CTest sin skips con PostgreSQL nuevo; PATCH concurrente con barreras | `/tmp/opencode/recovery-backend/report.md` |
| Realtime | **7/7** CTest, incluidos WSS real de caída/restauración y retención de admin | `/tmp/opencode/recovery-backend/report.md` |
| Admin | `flutter analyze --no-pub` 0; `flutter test --no-pub` **143** y 1 opt-in omitida | `/tmp/opencode/recovery-admin/report.md` |
| Operativo | `flutter analyze --no-pub` 0; `flutter test --no-pub` **112** | `/tmp/opencode/recovery-operational/report.md` |

La recuperación es exclusivamente HTTPS+versiones: no hay replay de eventos ni
`previousVersion`. Outbox se registra como **descartado definitivamente** y la
revocación global de JWT como **fuera de alcance**. La retirada por
`hall.hidden`/`employee.removed` aplica solo a meseros. La caída del consumidor
AMQP suspende envíos y no se reanuda solo por reconectar: exige auditoría por
RPC fresca por suscripción.

Regresiones del coordinador sobre `a792be7`:

| Comando | Resultado | Evidencia |
|---|---|---|
| `npm run cloud:typecheck` | exit 0 | `/tmp/opencode/regressions-20261126/typecheck.log` |
| `npm test` | exit 0 | `/tmp/opencode/regressions-20261126/npm-test.log` |
| `flutter analyze --no-pub` admin/operativo/device_auth | exit 0 | mismos nombres en el directorio anterior |
| `flutter test --no-pub` admin | **143 aprobadas, 2 omitidas** (una nueva E2E) | `admin-test-post-e2e.log` |
| `flutter test --no-pub` operativo | **112 aprobadas** | `operational-test.log` |
| `flutter test --no-pub` device_auth | **32 aprobadas, 4 omitidas** | `device-auth-test.log` |
| CTest operation (contenedor local) | 8/8 unitarias; PostgreSQL/recovery 77 (omitidas sin DB) | `operation-container.log` |
| CTest realtime | **7/7** | `realtime-container.log` |
| CTest identidad | 7/7 unitarias; PostgreSQL 77 (omitida sin DB) | `identity-container.log` |

El worker de backend ya había ejecutado operación **10/10 sin skips** con
PostgreSQL nuevo, incluida la prueba de snapshot concurrente
(`/tmp/opencode/recovery-backend/postgres-final-test.log`).

### E2E real de dos clientes

Prueba opt-in `apps/admin_client/test/operation_recovery_e2e_test.dart`
(`RECOVERY_E2E=true`), ejecutada contra un stack Compose nuevo y aislado, solo
loopback y sin descargas:

- Dos sesiones reales (admin y mesero) crean salón/mesa, asignan al mesero y
  convergen con snapshot versionado y WSS.
- Ambos editan geometría; las ediciones llegan a ambos clientes.
- Se cierra el transporte del admin, el mesero produce dos ediciones que el
  admin no recibe, y al reconectar el admin repara por HTTPS+versiones y
  converge a la última versión (sin replay).
- Ocultar el salón retira al mesero y **no** al admin, que sigue recibiendo
  eventos posteriores; tras desocultar, el mesero vuelve a suscribirse.
- Desasignar retira al mesero; logout de ambas sesiones cierra sus WSS con
  `4401`.

| Evidencia | Resultado |
|---|---|
| `flutter test --no-pub test/operation_recovery_e2e_test.dart --dart-define=RECOVERY_E2E=true ...` | exit 0, **1/1 pasada** |
| Stack | proyecto `recoverye2e828a19682025`, gateway y realtime solo `127.0.0.1` |
| Inventario final | sin contenedores, redes, volúmenes ni imágenes propios; recursos conservados presentes e inmutables |
| Evidencia | `/tmp/opencode/recovery-e2e/run-828a19682025/` (`results.json`, logs, inventarios) |

No se usó UI renderizada, keystore físico, red externa ni `pub get`; las
imágenes de servicio se construyeron desde bases locales y se retiraron. No se
tocaron recursos conservados de P1/P2a/P2b/P5/P6 ni de los workers.

## Evidencia pedidos v1 (catálogo → operación → realtime → clientes)

2026-11-26. Contrato: [pedidos](../contratos/pedidos.md). Base `04ee421`; cinco
workers OpenCode/Orca con rutas disjuntas y revisión del coordinador.

| Commit | Propósito |
|---|---|
| `29f1031` | `feat(catalog)`: eventos `product.upserted`, bootstrap, topología, ACL y Compose |
| `3c94adc` | `feat(operation)`: migración 0003, pedidos, `ordersVersion`, proyección y consumidor |
| `ed85e40` | `feat(realtime)`: siete `order.*` y `ordersVersion` en el envelope |
| `2e79a85` | `feat(flutter)`: pedidos en ambos clientes y E2E opt-in |

Reglas implementadas: mesa libre→ocupada; segundo pedido sobre la mesa reutiliza
el abierto; `waiting`/`eating`/`closed`; cobro al final; admin y mesero pueden
crear, editar, trasladar y cobrar; externos sin mesa; catálogo solo por eventos.

| Verificación | Resultado | Evidencia |
|---|---|---|
| CTest operación | **13/13** (2 integraciones omitidas sin DB en la repetición) | `/tmp/opencode/orders-regressions/operation-ctest.log` |
| PostgreSQL operación | ocupación concurrente, estados, traslado, cierre, snapshots y versiones | `/tmp/opencode/orders-operation/postgres.log` |
| CTest realtime | **7/7** | `/tmp/opencode/orders-regressions/realtime-ctest.log` |
| CTest catálogo | **8/8** (2 integraciones omitidas) | `/tmp/opencode/orders-regressions/catalog-ctest.log` |
| PostgreSQL catálogo | `hallIds` efectivos y bootstrap con inactivos | `/tmp/opencode/orders-catalog/postgres-integration.log` |
| Python local | **134 OK**, 1 omitida | `/tmp/opencode/orders-regressions/python-local.log` |
| Flutter admin | analyze 0; **179** pasadas, 3 opt-in omitidas | `/tmp/opencode/orders-regressions/admin-test-final.log` |
| Flutter operativo | analyze 0; **145** pasadas | `/tmp/opencode/orders-regressions/operational-test.log` |
| npm/typecheck | exit 0 | `/tmp/opencode/orders-regressions/` |

### E2E real de pedidos

Prueba opt-in `apps/admin_client/test/orders_e2e_test.dart`, stack Compose nuevo
y aislado, solo loopback, sin descargas:

- Crea salón/mesas/asignación y un menú/producto por la API de catálogo.
- Espera a que operación reciba el `product.upserted` y lo exponga en
  `/halls/{id}/products` (prueba real catálogo→RabbitMQ→proyección).
- Admin crea pedido de mesa y línea; el mesero lo ve por WSS.
- Entrega total → `eating`; el mesero añade línea → vuelve a `waiting`.
- Se corta el transporte del admin, el mesero añade líneas y el admin reconecta
  y repara por snapshot HTTPS+`ordersVersion`.
- Traslado a mesa libre; pedido externo y cierre; la mesa se libera y admite un
  pedido nuevo; logout cierra ambos WSS con `4401`.

Resultado **1/1 passed**, exit 0. Evidencia:
`/tmp/opencode/orders-e2e/run-ee6d1a6e52c6/`. Inventario final sin
contenedores, redes, volúmenes ni imágenes propios; recursos conservados
intactos.

Límites de esta v1: sin pagos parciales, cuentas separadas, propina, historial
consultable, reportes/MongoDB, UI Linux renderizada, Android ni multi-instancia.
Outbox sigue descartado y la revocación global JWT fuera de alcance.

## Evidencia cobro v1.1 e historial

2026-11-26. Contrato: [pedidos](../contratos/pedidos.md), secciones “Cobro
v1.1” e “Historial reciente”. Cuatro workers OpenCode/Orca con rutas disjuntas.

- Migración `0004_order_payments`, pagos parciales, restante, cierre exacto al
  cubrir el total, cierre de pedido vacío con total 0 y backfill `legacy` para
  pedidos cerrados de v1.
- `POST /orders/{id}/payments`, `close` con método obligatorio si hay pendiente,
  `GET /halls/{id}/orders/history?limit=50`.
- Evento `order.payment_added`; el pago final publica `order.closed`.
- Ambos clientes: diálogo de cobro, pagos/restante, historial y errores de
  sobrepago/método/ORDER_CLOSED.

| Verificación | Resultado | Evidencia |
|---|---|---|
| CTest operación | 11/13 (2 integraciones omitidas sin DB) | `/tmp/opencode/payments-regressions/operation-ctest.log` |
| PostgreSQL operación | pagos concurrentes, cierre, historial y backfill legacy | `/tmp/opencode/payments-operation/final/` |
| CTest realtime | **7/7** | `/tmp/opencode/payments-regressions/realtime-ctest.log` |
| Flutter admin | analyze 0; **197** pasadas, 3 opt-in omitidas | `/tmp/opencode/payments-regressions/admin-test.log` |
| Flutter operativo | analyze 0; **160** pasadas | `/tmp/opencode/payments-regressions/operational-test.log` |

E2E real `orders_e2e_test.dart`: dos clientes, pago parcial visible en ambos,
sobrepago rechazado, cierre con el resto, historial con dos pagos, pedido vacío
cerrado y mesa reutilizada, además del escenario anterior de pérdida de eventos.
Resultado **1/1 passed**, exit 0. Evidencia:
`/tmp/opencode/orders-e2e/run-079bc8fb1cce/`. Stack retirado sin residuos.

Límites: sin propina, cuentas divididas por productos, sobrepago/change,
devoluciones, reportes/MongoDB, UI Linux renderizada, Android ni multi-instancia.

## Evidencia reportes MongoDB y aceptación UI Linux

2026-11-26. Servicio `services/reports` en C++/Drogon con `libmongoc` (API C, sin
`mongocxx`), autorizado por el usuario; MongoDB `8.0` local.

- Exchange/cola `prometeo.reports.operation.q`; consumidor de `order.closed`.
- Proyecciones `sales` (`_id=order.id`) y `daily`; upsert idempotente.
- API admin `/api/v1/reports/summary` y `/sales` por gateway; health con ping
  MongoDB.
- Compose añade `mongo` + volumen `reports_data` + red `analytics`; prepare_dev
  genera credenciales separadas y gateway enruta reportes.
- Pruebas: CTest **5/5** (Mongo opt-in omitido), PostgreSQL/Mongo aislados,
  provisión **19 OK**, compose **29 OK**, prepare **33 OK**, gateway config
  **12 OK**.

### E2E combinado

`orders_e2e_test.dart` ahora valida además:
- pago parcial visible en ambos clientes;
- sobrepago rechazado;
- cierre con el resto e historial con dos pagos;
- pedido vacío cerrado y mesa reutilizada;
- **reportes**: evento `order.closed` → MongoDB → `/api/v1/reports/summary`
  con 4 ventas, total 21000 y producto agregado.

Resultado **1/1 passed**, exit 0. Evidencia:
`/tmp/opencode/orders-e2e/run-3e7356c41d23/`. Stack retirado sin residuos.

### UI Linux renderizada

Ambos clientes tienen `integration_test` opt-in y ejecutaron
`flutter test integration_test -d linux` contra stacks reales aislados:

- admin: **PASS**, 3 capturas reales, 197 pruebas normales;
- operativo: **PASS**, capturas, 160 pruebas normales, aterrizaje directo en
  `OperationHallsView` y sin el bloqueador legacy de reconexión;
- splash sin `verifyCloudApiIsRunning` en ambos.

Evidencia: `/tmp/opencode/ui-admin/report.md` y
`/tmp/opencode/ui-operational/report-landing.md`.

Límites: sin Android, propina, cuentas divididas, respaldo, migración/retiro ni
multi-instancia.

## Evidencia UI de reportes en cliente administrativo

2026-11-26. Incremento de solo lectura completado sobre el backend de reportes
ya implementado; no añade endpoints, reglas de negocio ni dependencias.

- `apps/admin_client/lib/services/reports_api/`: transporte tipado de
  `/api/v1/reports/summary` y `/sales` con validación local, DPoP compartido y
  parseo estricto.
- `apps/admin_client/lib/features/dashboard/reports/`: pantalla por salón y día
  UTC con selector, fecha, refresco, carga paralela, descarte de respuestas
  viejas y estados de carga/error/vacío.
- `admin_dashboard.dart` y `parts/navigation.dart`: sección «Reportes» entre
  «Operación» y «Empleados».
- Resumen: pedidos, total, pagos por método, ticket promedio y productos top.
  Ventas: mesa/externo/pedido, hora local, total, cobrado y pagos.

Pruebas: `reports_api_test.dart` **10/10** y `reports_page_test.dart`
**10/10**, incluidos renderizados sin overflow en 360x800 y 800x600.
Regresiones: admin **217 aprobadas + 3 opt-in omitidas** y analyze limpio;
operativo **160 aprobadas** y analyze limpio; `npm run cloud:typecheck` exit 0
y `npm test` 13/13. Evidencia: `/tmp/opencode/reports-ui-final/`,
`/tmp/opencode/reports-ui-transport/REPORT.md`,
`/tmp/opencode/reports-ui-client/REPORT.md` y
`/tmp/opencode/reports-ui-polish/REPORT.md`.

Límites: pruebas de widget/headless, sin E2E de UI Linux de esta pantalla ni
dispositivo físico. El transporte de ventas no filtra por fecha; se consultan
las 50 ventas cerradas recientes del salón y el resumen del día UTC. Siguen
fuera de alcance propina, cuentas divididas, sobrepago/change, devoluciones,
exportaciones, filtros por rango y push.

## Evidencia lecturas administrativas P7

2026-11-26. Incremento de solo lectura sobre operación y reportes; el usuario
decidió America/Bogota para el dashboard, solo roles mesero/admin con baja
lógica para una fase posterior, y **sin borrado de historial**.

- Operación: migración `0005_activity_log.sql`; `GET /activities?limit=100`
  admin con autor denormalizado desde `fullName`/`username`; registro
  best-effort de mutaciones efectivas de salones, empleados, layout y pedidos.
- Historial: `GET /halls/{id}/orders/history/summary` admin y filtro
  `status=waiting|eating|closed|all` con snapshot completo. Sin borrado.
- Reportes: `GET /reports/overview?period=...&range=...` con America/Bogota
  (UTC-5 fijo, sin DST), buckets minute/hour/day/month/year, `topProduct` y
  `categories=[]` por límite de proyección.
- Cliente admin: overview/actividades usan `ReportsApi`/`OperationApi`;
  historial de solo lectura con filtros y sin botones de borrado; se retiró
  `watchAdminActivities` con Bearer antiguo.

Pruebas: operación CTest 11/13 (2 integradas omitidas) y PostgreSQL aislado
aprobado con 0005; reportes CTest 4/5 (Mongo omitido) y Mongo aislado aprobado;
admin **235 aprobadas + 3 opt-in omitidas** y analyze limpio; operativo **160**
y analyze limpio; `npm run cloud:typecheck` exit 0 y `npm test` 13/13.
Evidencia: `/tmp/opencode/p7-admin-parity/`.

Límites: sin E2E de UI Linux de estas lecturas, sin índice Mongo global por
`closedAt`, sin categorías en overview, sin borrado de historial, sin
empleados/usuarios y sin migración de la pantalla de salones/layout. El
realtime del dashboard sigue usando el canal anterior.

## Evidencia empleados/usuarios P8

2026-11-26. Identidad es dueña de usuarios y sesiones; operación solo lee y
edita asignaciones. Decisión del usuario: solo roles `admin`/`waiter`, baja
lógica y sin borrado físico.

- Identidad: `GET/POST/PATCH/DELETE /api/v1/identity/admin/employees`; migración
  0004 `active`; login solo activos; hash scrypt compatible; auto-baja y último
  admin protegidos; la baja y el cambio de rol revocan todas las sesiones.
- Operación: `GET /api/v1/operation/employees` admin con
  `{userId,hallIds}` ordenado; sin nombres ni consulta a identidad.
- Gateway: `/api/v1/identity` y `/api/v1/identity/health` con DPoP/CORS y
  pruebas de borde.
- Cliente admin: transporte DPoP de identidad + asignaciones, composición de
  empleados, alta/edición por diferencia, baja lógica con limpieza, roles
  waiter/admin y chips Activo/Inactivo.

Pruebas: identidad CTest **9/9** (incluida PostgreSQL aislada con migración
0004); operación CTest **13/13** (incluidas integraciones PostgreSQL); gateway
config-test **15/15**; admin **249 aprobadas + 3 opt-in omitidas** y analyze
limpio; operativo **160** y analyze limpio; `npm run cloud:typecheck` exit 0 y
`npm test` 13/13. Evidencia: `/tmp/opencode/p8-employees/`.

Límites: sin evento realtime de baja/rol; un WSS abierto puede sobrevivir hasta
su siguiente control. El cliente compone identidad y operación; una asignación
puede quedar parcial si falla la segunda llamada. Sin importación de usuarios
legacy ni reactivación desde la UI.

## Evidencia pagos v1.2 backend y propina en reportes

2026-11-26. Decisiones del usuario: propina por cuenta con porcentaje
libre/importe manual; cuentas por productos o importe exacto; sobrepago solo en
efectivo con cambio; sin devoluciones; ventas y propina separadas en reportes.

- Operación: migración 0006 (`order_accounts`, `order_account_items`,
  `account_id`/`tip`/`tendered`/`change` en pagos); snapshot con `accounts`,
  `accountsTotal`, `unassigned`, `totalTip`; endpoints de alta/borrado/cobro de
  cuentas; `payments`/`close` con propina y cambio; bloqueo de líneas con
  cuentas; eventos `order.accounts_changed` y `order.account_paid`.
- Reportes: `summary.tip`, `sales[].tip`, `overview.tipToday`; Mongo guarda
  `tip` en `sales` y `daily`; snapshots antiguos leen 0; ventas/pagos no
  incluyen propina.
- La UI de cuentas/propina/cambio y su presentación en reportes se completó en
  el cierre de UI posterior.

Pruebas: operación CTest **13/13** y PostgreSQL aislado con migración 0006;
realtime **7/7**; reportes CTest **4/5** (Mongo omitido) y Mongo aislado
aprobado. Evidencia: `/tmp/opencode/p9-payments/`.

Límites: sin E2E HTTPS real de cuentas, sin devoluciones y sin
exactly-once/replay. La propina del alta de cuenta no se acepta: solo en el
cobro.

## Evidencia cierre de UI y retirada legacy

2026-11-26. Tras pagos v1.2 se completaron las UI y se retiró el código que ya
no participa en la arquitectura objetivo.

- Cliente operativo: cuentas divididas, propina por cuenta, efectivo con cambio,
  bloqueo de líneas y eventos de cuentas. Se retiró `features/rooms` completo,
  `client_rooms_api`, `client_realtime`, `cloud_api` y sus modelos/pruebas.
- Cliente admin: gestión estructural de mesas/paredes/grupos en
  `OperationHallsView`, Menús a `OperationApi`, eliminación de
  `HallsPage`/`HallLayoutPage`, editor legacy y rutas `/api/v1/halls`; propina
  separada en reportes y overview; realtime del dashboard con `RealtimeClient`
  DPoP por salón, sin Bearer ni `subscribe-admin`.
- Backend anterior: eliminados `apps/cloud_api`, `services/metrics_gateway`,
  `database/d1`, `scripts/catalog`, Wrangler, manifiestos npm/tsconfig,
  Dockerfile raíz y metadatos Windows. D1 no se conserva como backend; solo
  queda como destino futuro de copias.

Pruebas: admin **262 aprobadas + 3 opt-in omitidas**; operativo **149**;
`flutter analyze` limpio en ambos; gateway config-test **15/15**; Compose
`config --quiet` exit 0. Evidencia: `/tmp/opencode/p9-payments/`,
`/tmp/opencode/p10-admin-halls/`, `/tmp/opencode/p10-operational-legacy/`,
`/tmp/opencode/p11-admin-realtime/` y `/tmp/opencode/p12-cloud-cleanup/`.

Límites: no hay E2E UI Linux de las nuevas pantallas, Android ni aceptación
formal. El realtime admin no recibe eventos de catálogo ni descubre salones
nuevos hasta refrescar/reconectar. El respaldo horario sigue sin implementar.

## Evidencia personalización de pedidos P13/P14

2026-11-26. Catálogo, operación, realtime y ambos clientes incorporan las
capacidades del editor legacy con el contrato v1.3.

- Catálogo: `product.upserted` incluye descripción, ruta de categoría,
  `categorySpecial` e ingredientes; operación los proyecta y los copia a la
  línea.
- Operación: migración 0007; nota general/línea, ingredientes removidos,
  padre/hijo especial, alta por lote atómica, PATCH de línea, undo de una
  entrega e historial `[from,to)` con método de pago. Eventos
  `order.updated`/`order.delivery_undone`.
- Clientes: notas, ingredientes, padres/hijos, editor por lote con Deshacer,
  deshacer entrega, factura agrupada e historial filtrable en operativo y admin.

Pruebas: catálogo CTest **8/8**, operación **13/13**, realtime **7/7**;
PostgreSQL aislado con 0007 en catálogo/operación; admin **276** pruebas y
operativo **170**, analyze limpio. Evidencia: `/tmp/opencode/p13-order-customization/`
y `/tmp/opencode/p14-order-ui/`.

Límites: falta integration test Linux de las pantallas nuevas; no hay histórico
por unidad entregada (undo descuenta una unidad); el lote solo enlaza padres del
mismo lote; sin devoluciones.
