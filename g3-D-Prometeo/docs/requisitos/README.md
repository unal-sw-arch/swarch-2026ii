# Requisitos de Prometeo

Esta es la línea documental del sistema objetivo aprobado. Se autorizaron login
local, el incremento administrativo de catálogo, el broker aislado P1 y las sesiones P2a con NGINX,
Drogon, PostgreSQL, Flutter y RabbitMQ de laboratorio. Login y catálogo tienen
aceptación registrada, incluido E2E de transporte Flutter headless contra stack
real; P1 tiene aceptación real y commits, P2a tiene aceptación real y revisión
final independiente aprobadas, con commits pendientes. UI/web y keystore
físicos siguen sin verificar. La aprobación de alcance no acredita por sí sola
verificación.

Base histórica de catálogo: `6e3115d`; P1 documentado en `25023b8`. RabbitMQ
tiene broker de laboratorio aislado y aceptado. Identidad, catálogo, operación,
realtime, ambos clientes Flutter, pedidos v1.1, cuentas divididas, propina y
cambio, reportes/MongoDB y la UI visual de salón están implementados con pruebas
y E2E. La UI Linux renderizada de operación está aceptada; la administrativa
tiene pruebas de widget; las lecturas administrativas P7 (historial, actividades
y overview en America/Bogota) y los empleados/usuarios con baja lógica están
implementados y verificados. También están completos los integration tests Linux
renderizados de las pantallas nuevas, la exposición LAN (DNS/IP en SAN, WSS
directo y CA en los builds), el descubrimiento automático por UDP en la misma
red y el canvas visual compartido. La UI operativa usa páginas completas para
pedido, cobro, historial y personalización; el pedido nuevo y el existente
comparten catálogo, el cobro permite dividir cuentas y el traslado mueve el
pedido a una mesa libre. Los APK Android están compilados con orígenes y CA
embebidos, sin aceptación en dispositivo físico.
Quedan respaldo horario, TLS interno de MongoDB, outbox/reintento de eventos,
multi-instancia, restauración, UI web y aceptación formal completa.
Outbox está descartado definitivamente y la revocación global JWT queda fuera
de alcance.

## Lectura y autoridad

- [Requisitos funcionales](funcionales.md): decisiones de comportamiento confirmadas e inventario todavía no aprobado.
- [Requisitos no funcionales](no_funcionales.md): restricciones arquitectónicas y de evolución confirmadas.
- [Trazabilidad](trazabilidad.md): requisitos, componentes, evidencia del código existente y verificaciones propuestas.
- [Arquitectura objetivo](../arquitectura/README.md) y [decisión arquitectónica](../arquitectura/decisiones/0001_arquitectura_objetivo.md).
- [Diagrama objetivo](../../diagrams/Components-and-connectors-view.png).
- [Contrato de identidad](../contratos/identidad.md) y [decisión del primer recorrido](../arquitectura/decisiones/0002_login_local_y_dispositivos.md).
- [Contrato de catálogo](../contratos/catalogo.md) y [decisión del incremento administrativo](../arquitectura/decisiones/0003_catalogo_administrativo_local.md).
- [ADR 0004: tiempo real y operación](../arquitectura/decisiones/0004_eventos_sesiones_y_operacion_minima.md), ampliación futura de las decisiones anteriores.
- [ADR 0005: broker RabbitMQ aislado P1](../arquitectura/decisiones/0005_rabbitmq_aislado_p1.md) y su [bitácora](../../infrastructure/rabbitmq/WORK_LOG.md).
- [ADR 0006: sesiones persistentes P2a](../arquitectura/decisiones/0006_sesiones_persistentes_identidad_p2a.md), concurrencia y límites de revocación.
- [Plan de reanudación e incrementos para próximos agentes](../desarrollo/incrementos_tiempo_real_operacion.md).

La fuente de aprobación son las decisiones expresas del usuario recogidas en este incremento. Un README anterior, una ruta existente o una prueba declarada no aprueban por sí mismos requisitos del reemplazo.

El objetivo es reemplazar completamente el backend anterior, no mantenerlo ejecutable como alternativa ni diseñar transición o coexistencia. El nuevo Compose corresponde al primer recorrido local; retirar código de los demás dominios exige su incremento autorizado. No se conservan versiones documentales anteriores como alternativas vigentes.

## Convenciones

| Campo | Significado |
| --- | --- |
| `RF-XXX` / `RNF-XXX` | Identificador estable del requisito |
| Descripción | Alcance confirmado, sin completar decisiones pendientes por inferencia |
| Prioridad | Pendiente de priorización general; login y después catálogo administrativo son incrementos seleccionados por el usuario |
| Estado | Aprobado pendiente, en implementación o verificado según evidencia; nunca se infiere éxito del código anterior |
| Criterios de aceptación | Verificaciones futuras; su enumeración no implica ejecución ni aprobación de pruebas |
| Inventario no aprobado | Capacidades observadas que requieren confirmación antes de incorporarse al alcance |

Las decisiones pendientes no crean contratos HTTP, mensajes, umbrales ni garantías de consistencia. Los criterios solo permiten aceptar el alcance que ya está definido; no cierran las partes pendientes.

## Decisiones pendientes

| ID | Decisión necesaria | Requisitos relacionados |
| --- | --- | --- |
| PEN-01 | Matriz CRUD restante, perfil técnico de posesión WSS y mecanismo/latencia de cierre ante fallos. P2a ya registra sesiones PostgreSQL de 12h y revoca solo esa sesión en identidad; sin revocación global. Administrador todos los salones, meseros solo asignados y edición por mesero siguen como objetivo futuro | RF-001, RF-006, RF-007, RF-009, RF-013 a RF-016, RNF-009 |
| PEN-02 | Interacción entre pago mixto y cuenta dividida; importes parciales, saldos, sobrepagos y cierre | RF-002, RF-003 |
| PEN-03 | Selección por producto, línea o cantidad; fracciones y medias unidades; reparto de productos repetidos | RF-003 |
| PEN-04 | Porcentajes disponibles, base de cálculo, alcance por cuenta/pedido, moneda y redondeo de propina | RF-004 |
| PEN-05 | Fallos/reintentos, idempotencia y consistencia no concretados fuera del mínimo. Para layout ya aprobados como futuro: cambios parciales, último procesado por campo, orden/versión atómica por salón, detección de huecos y reparación periódica sin outbox; no se promete entrega fiable ni retirada instantánea | RF-002 a RF-005, RF-017, RF-018, RNF-013, RNF-014 |
| PEN-06 | Solo si se acuerda importar datos anteriores: tratamiento de roles kitchen/cashier/manager; este recorrido usa base nueva, sin importación | RF-001, RNF-007 |
| PEN-07 | Asignación detallada de tablas, migración entre motores, preservación del historial, borrados y retención | RNF-002, RNF-007, RNF-008 |
| PEN-08 | Reloj, zona horaria y anclaje del respaldo horario; primer respaldo; alcance y checkpoint multidominio; confirmación, atomicidad/snapshot y representación de borrados | RF-005, RNF-005 |
| PEN-09 | RPO, RTO, restauración, retención y comportamiento ante respaldos fallidos | RF-005, RNF-005 |
| PEN-10 | Contratos futuros HTTP, WSS y RabbitMQ: exchanges, vhost, routing, payloads, límites, permisos técnicos y compatibilidad no aprobados. Identidad y catálogo HTTPS/DPoP siguen vigentes; no extender automáticamente su perfil a WSS | RNF-001, RNF-003, RNF-004, RNF-009, RNF-011 a RNF-014 |
| PEN-11 | Detalles CRUD de operación, pedidos/liberación de mesa, historial, reportes y ampliaciones de catálogo. RF-015 a RF-019 delimitan solo decisiones mínimas futuras | RNF-001, RNF-002, RF-010, RF-015 a RF-019 |

**Una hora es el período de respaldo aprobado, no un RPO ni un RTO.** El checkpoint solo avanza por una actualización confirmada; el mecanismo de confirmación y su coordinación entre dominios siguen pendientes.

## Alcance del incremento de login

- Implementar gateway NGINX en `api_gateway/`, identidad Drogon y PostgreSQL con tres bases; en ese primer recorrido solo identidad tenía esquema funcional.
- Adaptar login, restauración y logout de ambos clientes, sin rediseño visual ni registro inicial.
- Usar base nueva con dos fixtures explícitos de desarrollo; no importar ni borrar datos anteriores.
- Validar DPoP, HTTPS y separación de roles y bases; registrar las pruebas efectivamente ejecutadas.
- Fuera de alcance: catálogo, operación, reportes, RabbitMQ, tiempo real, respaldo horario y descubrimiento automático.

Los cambios de alcance, las prioridades y las decisiones pendientes deben confirmarse antes de convertirse en requisitos aprobados.

## Alcance documental de tiempo real y operación

- Se registran RF-013 a RF-019 y RNF-012 a RNF-015 sin implementar servicios,
  editar contratos vigentes ni atribuir pruebas nuevas al código de identidad/catálogo.
- P2a ya añade registro persistente e invalidación individual en identidad
  (ADR 0006); la evidencia del primer recorrido se conserva como histórica.
  No existe revocación de otros dispositivos aprobada ni revocación global.
- La comunicación entre servicios será estrictamente RabbitMQ AMQP 0-9-1/TLS,
  sin mTLS; clientes HTTPS por NGINX y WSS directo. P1 ya aporta topología y ACL
  de laboratorio; nombres definitivos, payloads, límites y permisos técnicos de
  los eventos siguen sin aprobar.
- Aceptación futura en ambos Flutter Linux; operativo Android pendiente, sin
  emulador. RF-019 es regla de un incremento posterior de pedidos y **no**
  pertenece a la aceptación actual ni al mínimo de layout.
- Sin productores de catálogo, reportes, pagos ni backups en este recorrido;
  RNF-003 permanece pendiente aunque P1 haya habilitado el broker de laboratorio.
- Cada incremento futuro exige propuesta nueva con alcance, archivos,
  aceptación, división en commits y aprobación antes de implementar.
  Esta aprobación documental no autoriza código, migraciones ni tocar datos.

## Alcance del incremento P1 (broker aislado)

- Implementado y aceptado el 2026-11-25; commits de infraestructura/pruebas
  `3d292ed`, `38d820f`, `6af4e14`, documentación `25023b8`: servicio `rabbitmq`
  4.4.1 fijado por digest, siempre arrancado, volumen nombrado, red `messaging`,
  cero puertos host, único listener AMQP/TLS `5671`, 5672/15672 cerrados, 25672
  interno no publicado y plugins desactivados.
- TLS sin mTLS con CA de desarrollo; material del host `0700`/`0600` copiado a
  `/run/tls/rabbitmq` con `999:999` y `0400`/`0444` por el entrypoint. Topología
  y ACL de laboratorio; usuarios sin tags, `guest` eliminado y provisión
  idempotente con `--dry-run`/`--check`.
- Evidencia: RNF-016, [ADR 0005](../arquitectura/decisiones/0005_rabbitmq_aislado_p1.md),
  [bitácora del broker](../../infrastructure/rabbitmq/WORK_LOG.md) y
  [trazabilidad](trazabilidad.md#incremento-p1-broker-rabbitmq-aislado).
- **No completa RNF-003 ni RNF-012**: no hay productores de catálogo,
  consumidores, operación, sesiones, WSS ni contratos definitivos de eventos.
  No demuestra exactly-once, entrega garantizada, confirmaciones, outbox, DLQ ni
  durabilidad ante borrado del volumen. La topología de laboratorio no es norma
  definitiva; 30 s sigue siendo periodicidad, no garantía, y outbox solo mejora
  futura.

## Alcance del incremento de catálogo

- RF-010: lecturas y comandos administrativos del contrato, solo admin.
- RF-011: catálogo mínimo opt-in de desarrollo sin salones ni sobrescrituras.
- RF-012: UI carga catálogo independientemente de salones, preservando asignaciones.
- RNF-011: HTTPS/DPoP propio, pública JWT montada, transacciones serializadas,
  moneda BIGINT segura y migraciones PostgreSQL acumulativas.
- Catálogo tiene esquema funcional; operación permanece vacía. Sin eventos,
  RabbitMQ, operación, reportes, WSS, importación previa ni copias/restauración.
- Pruebas por componente registradas en [verificación](../development/testing.md);
  E2E de transporte headless contra stack real aprobado; no acredita UI/web ni keystore físicos.

## Alcance de P2a (sesiones persistentes)

- JWT con `sid` obligatorio, registro antes de entregar token y consulta activa
  en `/session` y `/logout`; logout revoca solo ese `sid`.
- Aceptación real: DB Python 11/11, CTest 5/5 sin skips, HTTPS 14/14,
  Flutter headless 4/4 con MemoryStorage simulada; no UI ni Android/keystore.
- Identidad rechaza JWT anteriores sin `sid`. Catálogo no consulta sesiones y
  puede aceptar esos pases y los revocados hasta `exp`; no se modifica.
- Concurrencia aprobada y tres casos deterministas de interleaving verdes con
  repositorios fake; regresiones generales actuales aprobadas por coordinador.
  Revisión final independiente `ctx_9ec90d32752d` aprobada sin bloqueos
  críticos/altos/medios; commits pendientes del coordinador, P2 no completo.
- Próximo incremento propuesto: P2b, cerrando contratos AMQP y posesión WSS
  antes de implementar, tras confirmar commits P2a; cierre de sockets en P5.
  No repetir la revisión final ya aprobada. P3–P6 no implementados.
