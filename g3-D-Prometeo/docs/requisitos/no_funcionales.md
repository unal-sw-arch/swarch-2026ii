# Requisitos no funcionales

Restricciones confirmadas del sistema objetivo, según la [arquitectura](../arquitectura/README.md) y su [decisión](../arquitectura/decisiones/0001_arquitectura_objetivo.md). Los criterios no implican ejecución; los resultados registrados se identifican explícitamente.

## RNF-001 Componentes de la arquitectura objetivo

- **Descripción:** los clientes serán Flutter, la entrada será un API gateway NGINX y los servicios locales de identidad, catálogo, operación, reportes y realtime se implementarán con C++/Drogon.
- **Prioridad:** pendiente de priorización.
- **Estado:** implementación parcial: identidad probada y catálogo con pruebas por componente; operación, reportes y realtime pendientes.
- **Criterios de aceptación:**
  - El inventario de despliegue identifica clientes Flutter, gateway NGINX y los cinco servicios locales C++/Drogon con sus responsabilidades.
  - Las consultas y comandos HTTPS de los clientes pasan por el gateway hacia los servicios REST; las conexiones WSS se dirigen al servicio de tiempo real como muestra el diagrama.
- **Pendientes:** contratos fuera de identidad y catálogo administrativo y detalle de capacidades: PEN-01, PEN-10 y PEN-11; no se adopta automáticamente el contrato del Worker.

## RNF-002 Propiedad de datos por servicio

- **Descripción:** un servidor PostgreSQL tendrá tres bases separadas para identidad, catálogo y operación; el historial pertenece a operación; reportes tendrá proyecciones en MongoDB.
- **Prioridad:** pendiente de priorización.
- **Estado:** tres bases y credenciales separadas implementadas; esquemas de identidad y catálogo presentes, operación y MongoDB pendientes.
- **Criterios de aceptación:**
  - El mapa de propiedad y la configuración de datos distinguen los PostgreSQL de identidad, catálogo y operación y el MongoDB de proyecciones de reportes.
  - El historial tiene a operación como servicio propietario y no se documenta como otro almacén de negocio independiente.
  - Los datos de reportes se identifican como proyecciones, no como reemplazo de los datos propietarios de esos dominios.
- **Pendientes:** asignación fina de tablas, infraestructura física, migración, retención y garantías de actualización de proyecciones: PEN-05 y PEN-07.

## RNF-003 Eventos entre dominios

- **Descripción:** la comunicación de catálogo hacia operación será exclusivamente por eventos, mediante RabbitMQ con TLS.
- **Prioridad:** pendiente de priorización.
- **Estado:** aprobado — pendiente de implementación. El broker aislado de P1
  no satisface este requisito: no existen productores de catálogo ni consumo en
  operación.
- **Criterios de aceptación:**
  - Los cambios de catálogo necesarios para operación se demuestran mediante eventos transportados por RabbitMQ con TLS.
  - La inspección de ese recorrido no encuentra una llamada síncrona ni una consulta directa al almacén de catálogo como canal alternativo hacia operación.
- **Pendientes:** nombres, payloads, versiones, orden, entrega, duplicados y recuperación: PEN-05 y PEN-10; no se define semántica de entrega ni tecnología adicional.

## RNF-004 Realtime mediante WSS

- **Descripción:** el servicio realtime Drogon ofrecerá conexiones WSS autenticadas directamente a los clientes, según el diagrama.
- **Prioridad:** pendiente de priorización.
- **Estado:** aprobado — pendiente de implementación.
- **Criterios de aceptación:**
  - Se establece una conexión WSS autenticada desde cada uno de los dos clientes Flutter en Linux al servicio realtime Drogon; criterio futuro, todavía no verificado.
  - La conexión y el evento de prueba se atribuyen al servicio realtime objetivo, no al Durable Object anterior.
- **Pendientes:** perfil técnico de prueba de posesión WSS, suscripciones, mensajes y demás contratos: PEN-01, PEN-05 y PEN-10; RF-013 a RF-018 y RNF-012 a RNF-015 concretan el objetivo futuro, no su implementación.

## RNF-005 Cloudflare solo para respaldo

- **Descripción:** Cloudflare tendrá exclusivamente la función de respaldo horario incremental; el sincronizador local, sin lógica de negocio, enviará copias lógicas de PostgreSQL a D1 y documentos MongoDB como JSON a Workers KV, de forma unidireccional.
- **Prioridad:** pendiente de priorización.
- **Estado:** aprobado — pendiente de implementación.
- **Criterios de aceptación:**
  - Los recorridos de identidad, catálogo, operación, reportes y realtime del sistema objetivo no usan Cloudflare como backend de producto.
  - El componente que escribe el respaldo se ejecuta localmente, dirige las copias PostgreSQL a D1 y los documentos MongoDB a JSON en Workers KV, sin sincronización inversa.
  - Su código se limita a la sincronización, sin reglas de pagos, pedidos, permisos de negocio ni cálculo de reportes.
  - Su planificación e incrementalidad cumplen RF-005.
- **Pendientes:** alcance exacto de datos, checkpoint, confirmación, fallos y recuperación: PEN-05, PEN-08 y PEN-09; período de una hora no significa RPO/RTO acordados.

## RNF-006 Reemplazo completo

- **Descripción:** el objetivo final reemplazará el backend anterior por completo, sin conservarlo ejecutable como alternativa ni mantener transición o coexistencia como arquitectura objetivo.
- **Prioridad:** pendiente de priorización.
- **Estado:** aprobado — pendiente de implementación.
- **Criterios de aceptación:**
  - La documentación vigente describe una única arquitectura objetivo, sin versiones anteriores como opciones soportadas.
  - En el incremento futuro de reemplazo, el inventario ejecutable y de despliegue no ofrece el backend anterior como alternativa ni como parte de un esquema de coexistencia.
- **Límite actual:** el Compose local no ofrece el backend cloud; su código restante no es alternativa soportada y retirarlo requiere incremento autorizado.

## RNF-007 Datos y tablas existentes

- **Descripción:** se conservarán en lo posible las tablas existentes, separadas por servicio según la arquitectura; esta decisión no autoriza borrar datos ni define una migración concreta.
- **Prioridad:** pendiente de priorización.
- **Estado:** aprobado — pendiente de implementación.
- **Criterios de aceptación:**
  - Antes de modificar datos, una propuesta de asignación relaciona tablas existentes con sus servicios propietarios y señala las excepciones de conservación que requieran decisión.
  - Las decisiones pendientes de migración, roles anteriores e historial permanecen explícitas y no se presentan como autorizaciones de borrado o transformación.
  - La entrega de este incremento no contiene operaciones de migración ni de borrado de datos.
- **Pendientes:** viabilidad de conservación, diseño de migración, usuarios legacy, historial y borrados: PEN-06 y PEN-07.

## RNF-008 Migraciones D1 acumulativas

- **Descripción:** los cambios futuros de esquema D1 se realizarán con migraciones nuevas; no se editarán migraciones ya desplegadas.
- **Prioridad:** pendiente de priorización.
- **Estado:** aprobado — pendiente de implementación.
- **Criterios de aceptación:**
  - Una revisión futura de cambios de esquema D1 encuentra migraciones añadidas, no reescrituras de las identificadas como desplegadas.
  - El incremento de catálogo no modifica migraciones D1; añade migraciones
    acumulativas PostgreSQL propias, incluida 0003 para BIGINT (RNF-011).
- **Pendientes:** esquema del respaldo y plan de migración autorizado: PEN-07 y PEN-08.

## RNF-009 Tokens de 12 horas y prueba de posesión

- **Descripción:** el JWT de acceso usa RS256 y duración fija de 12 horas, valida localmente emisor y destinatario, y exige prueba DPoP de la clave de instalación sobre HTTPS.
- **Prioridad:** primer recorrido seleccionado por el usuario.
- **Estado:** implementado y verificado en identidad y transporte Flutter; despliegue en dispositivos físicos pendiente.
- **Criterios de aceptación:**
  - El token firmado tiene `exp - iat = 43200` y una huella de clave pública en `cnf.jkt`.
  - Se rechazan tokens alterados, expirados, de otro emisor/destinatario, o usados como Bearer sin DPoP.
  - Se rechazan pruebas de otra clave, repetidas, alteradas, antiguas o para otro método/URL; se comprueba `ath`.
  - Las claves privadas de instalación no se envían al servidor.
  - El gateway verifica TLS hacia identidad y esta hacia PostgreSQL; Flutter no desactiva validación de certificados.
  - Las claves, CA privada y secretos de infraestructura se generan fuera de Git; no aparecen en logs.
- **Límites:** DPoP no garantiza seguridad ante compromiso de la instalación o robo conjunto de token y clave. P2a añade registro e invalidación individual en identidad (RF-013/RF-014), con aceptación propia sin alterar retrospectivamente estas pruebas. JWT anteriores sin `sid` reciben 401 allí; catálogo no consulta sesiones y puede aceptar esos pases y los revocados hasta `exp`. No revocación global.
- **Ampliación P2a:** `sid` CSPRNG de 32 bytes, base64url de 43 caracteres; fila activa cotejada con `sub/aud/jkt/iat/exp`, 503 ante DB caída. Concurrencia aprobada: solicitud ya autorizada puede terminar tras logout; lecturas posteriores a revocación 401, logout simultáneos pueden 204 y repetido secuencial 401. Sin locks ni inmediatez; tres casos deterministas de interleaving aprobados con repositorios fake, no concurrencia PostgreSQL con hilos. Evidencia y límites en [ADR 0006](../arquitectura/decisiones/0006_sesiones_persistentes_identidad_p2a.md).

## RNF-010 Separación de responsabilidades y código limpio

La revisión final de P2a `ctx_9ec90d32752d` aprobó por inspección y evidencia
FK, cotejo temporal, cleanup, contrato e interleaving, sin bloqueos críticos,
altos ni medios. Solo quedan sus commits a cargo del coordinador; no se
solicita de nuevo esa revisión para retomar P2b tras confirmar los commits.

- **Descripción:** aplicar `ub-mode` al modificar código; separar transporte, negocio, persistencia y presentación en archivos de responsabilidad acotada, también en los encargos a workers.
- **Prioridad:** transversal, solicitada por el usuario.
- **Estado:** aplicado al incremento; sin métricas cuantitativas de herramientas auxiliares.
- **Criterios de aceptación:**
  - `AGENTS.md` exige cargar la skill antes de modificar código y conserva las restricciones de autorización.
  - Los componentes y features nuevos tienen README y pruebas de comportamiento cercanas.
  - La revisión identifica funciones de propósito único y evita concentrar todo el recorrido en un controlador o pantalla.
  - No se afirman métricas de crapper/dryer/mutator sin comprobar herramientas, compatibilidad y ejecución.
- **Pendiente:** acordar herramientas cuantitativas adicionales; no se impone un umbral nuevo de tamaño o complejidad.

## RNF-011 Seguridad, consistencia y evolución de catálogo

- **Descripción:** catálogo local usa HTTPS por gateway y TLS verify-full a su
  PostgreSQL, JWT RS256 público montado y replay DPoP persistente propio;
  comandos atómicos serializados y pesos enteros seguros en BIGINT.
- **Prioridad:** incremento de catálogo seleccionado por el usuario.
- **Estado:** implementado y verificado por componentes y E2E de transporte
  Flutter headless contra stack real, incluido reinicio PostgreSQL/catálogo;
  almacenamiento seguro físico y renderizado UI/web no verificados.
- **Criterios de aceptación:**
  - Solo pública JWT montada read-only en catálogo; issuer/kid, `aud=admin`,
    `role=admin`, `exp-iat=43200` y `cnf.jkt` se validan localmente.
  - DPoP vincula firma, clave, método, URL HTTPS externa sin query/fragment,
    `ath`, frescura y jti; no se confía en Host/Forwarded y cabeceras duplicadas
    se rechazan. Replay concurrente acepta una sola prueba, consumida incluso
    si falla después JSON/dominio, sin consultar identidad.
  - Mutaciones de instancias distintas comparten bloqueo asesor transaccional:
    validación, posiciones y relaciones se confirman juntas o revierten.
  - Pesos 2147483648 y 9007199254740991 persisten/emiten exactamente como enteros;
    negativos, fracciones y 9007199254740992 se rechazan.
  - Migraciones catálogo 0001/0002 no se reescriben: 0003 amplía a BIGINT y
    conserva mínimo 0 con máximo seguro; reejecución no cambia registros y
    checksum alterado se rechaza. No se modifica D1.
  - Timeout/saturación devuelve error sin secretos; ninguna prueba o documento
    atribuye deduplicación de negocio a `Idempotency-Key`.
- **Límites:** no garantiza reintento seguro ante respuesta perdida, consistencia
  distribuida, eventos ni restauración; PEN-05/PEN-09 siguen abiertos fuera de
  las transacciones locales aprobadas.

## RNF-012 Canales exclusivos de comunicación

- **Descripción:** los servicios se comunicarán estrictamente mediante RabbitMQ, AMQP 0-9-1 sobre TLS sin mTLS, incluida petición/respuesta. Los clientes usarán HTTPS por NGINX para lecturas/comandos y WSS directo a realtime.
- **Prioridad:** base del siguiente recorrido futuro.
- **Estado:** APROBADO PENDIENTE. P1 entrega solo el broker aislado de
  laboratorio; los canales completos entre servicios, WSS y sus contratos
  siguen pendientes.
- **Aceptación futura:** inspeccionar y probar recorridos sin HTTP entre servicios, acceso de clientes al broker ni consultas cruzadas de bases; verificar TLS del broker sin mTLS. WSS solo entrega datos de negocio servicio → Flutter; admite mensajes técnicos de autenticación/mantenimiento, nunca comandos de negocio del cliente.
- **Pendientes:** exchanges, vhost, routing, payloads, límites y permisos
  técnicos definitivos no aprobados; P1 solo fija laboratorio. Un broker
  funcionando no demuestra RNF-003: productores de catálogo y su integración con
  operación siguen fuera del recorrido mínimo.

## RNF-013 Copia versionada de permisos en realtime

- **Descripción:** realtime mantendrá copia de permisos propiedad de operación, con versión separada de layout; sincronizará al arrancar, reconectar o detectar hueco y verificará cada 30 segundos.
- **Prioridad:** antes de distribuir datos protegidos de operación.
- **Estado:** APROBADO PENDIENTE.
- **Aceptación futura:** probar arranque, reconexión, hueco y comprobación periódica contra operación exclusivamente por RabbitMQ; al detectar desincronía, suspender datos protegidos hasta recuperar permisos consistentes. Probar retirada de asignación sin afectar accesos permitidos.
- **Límites:** no se garantiza retirada instantánea ni máximo de 30 segundos ante fallos; detección y recuperación no equivalen a disponibilidad garantizada.

## RNF-014 Versionado y reparación sin outbox

- **Descripción:** operación procesará ordenadamente por salón e incrementará su versión atómicamente con cada cambio de layout; publicará después de guardar, sin outbox en el alcance aprobado.
- **Prioridad:** junto con RF-017/RF-018.
- **Estado:** APROBADO PENDIENTE.
- **Aceptación futura:** demostrar versiones consecutivas por salón bajo concurrencia y orden coherente con los comandos parciales; simular pérdida de publicación tras guardar y comprobar reparación por revisión periódica y recarga del estado, sin prometer replay ni entrega exactamente una vez. Las revisiones de permisos y vista siguen RNF-013/RF-018.
- **Límites:** guardar y publicar no es atómico y puede perderse la publicación. Outbox solo es mejora futura, no requisito implementado ni parte de la aceptación actual.

## RNF-015 Plataformas de aceptación futuras

- **Descripción:** el recorrido realtime/operación se aceptará en ambos Flutter sobre Linux. El operativo Android queda para una aceptación futura pendiente, sin emulador en este alcance.
- **Prioridad:** transversal a los próximos incrementos.
- **Estado:** APROBADO PENDIENTE.
- **Aceptación futura:** registrar ejecución real y resultados separados para administrativo y operativo Linux, incluyendo WSS y recuperación; no presentar pruebas headless previas, mocks, web o una sola aplicación como verificación de ambas. Android no se presume verificado.

## RNF-016 Broker local AMQP 0-9-1/TLS aislado

- **Descripción:** el stack local incluye un broker RabbitMQ de laboratorio que
  arranca siempre, queda aislado del host, expone un único listener AMQP sobre
  TLS, persiste en un volumen nombrado y se provisiona de forma idempotente con
  topología y ACL de prueba. No es un contrato de eventos ni una configuración
  de producción.
- **Prioridad:** incremento P1 seleccionado por el usuario.
- **Estado:** implementado y aceptado el 2026-11-25; documentación en `25023b8`. Decisión
  y evidencia en [ADR 0005](../arquitectura/decisiones/0005_rabbitmq_aislado_p1.md)
  y [bitácora del broker](../../infrastructure/rabbitmq/WORK_LOG.md).
- **Criterios de aceptación:**
  - La imagen está fijada por digest
    `rabbitmq:4.4.1@sha256:aa82e78ca0dfa59f4eeb9e8086ac7b5c8e0b31a7bb978d948c6d32756802fb27`;
    el servicio arranca siempre con el stack, usa el volumen nombrado
    `rabbitmq_data`, solo la red `messaging` y no publica puertos al host.
  - El único listener de clientes es AMQP/TLS en `5671`; `5672` y `15672` están
    cerrados, `25672` no se publica y `enabled_plugins` contiene `[].`.
  - TLS sin mTLS: CA de desarrollo reutilizada, certificado de servidor EC P-256
    con SAN `DNS:rabbitmq` y EKU `serverAuth`; material del host en `0700`/`0600`
    y copia interna en `/run/tls/rabbitmq` con propietario `999:999` y modos
    `0400`/`0444`.
  - `definitions.json` importa el vhost `prometeo-p1-lab`, el topic
    `prometeo.p1.lab.topic` con cola `prometeo.p1.lab.smoke`, y los exchanges
    direct de petición/respuesta con sus colas; no declara usuarios ni define
    DLQ/DLX, TTL, políticas, quorum u outbox.
  - `prometeo_p1_client` y `prometeo_p1_worker` no tienen tags, llevan ACL
    exactas, `guest` se elimina y el provisionador admite `--dry-run`/`--check`
    con códigos `0`/`2`/`3`/`4`/`5`, sin imprimir secretos.
  - Evidencia ejecutada: suite `scripts/local` 76 OK con 1 omisión, `test_compose`
    23/23, provisionador 19 OK + 1 omitida, `--check` real sin diferencias,
    sonda AMQP 12/12, arnés 42 OK con 25 omitidas y corrida completa exit 0;
    reinicio solo del contenedor propio con topología/ACL idénticas y marcador
    persistente, sin puertos host ni secretos en manifiesto o logs.
- **Límites:** no demuestra exactly-once, entrega garantizada, confirmaciones,
  outbox, DLQ ni durabilidad ante borrado del volumen. La topología y ACL son de
  laboratorio; prefetch y límites de cola/mensaje quedan en defaults y no son
  contrato aprobado. **No completa RNF-003 ni RNF-012**: faltan productores,
  consumidores, canales completos entre servicios y WSS. Tampoco acredita
  contratos de sesiones, permisos o tiempo real.

## Cualidades propuestas o pendientes, no aprobadas

No se fijan objetivos de latencia, volumen, disponibilidad, RPO, RTO ni tiempos de recuperación. Las comprobaciones cada 30 segundos no son un máximo garantizado ante fallos. Replay DPoP y transacciones locales de catálogo están implementados; el orden por salón, los conflictos parciales y la recuperación descritos arriba están aprobados pero pendientes. Otros órdenes entre dominios, idempotencia de negocio, transacciones distribuidas, reintentos y operación offline siguen abiertos. Outbox queda solo como mejora futura. Las medidas presentes en el código anterior son evidencia de inventario, no decisiones sobre el sistema objetivo.
