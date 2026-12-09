# Eventos y tiempo real

**Estado: decisiones aprobadas y núcleo implementado: realtime WSS,
suscripciones por salón, eventos de operación, integración catálogo→operación y
proyecciones de reportes funcionan con pruebas y E2E. Siguen abiertos outbox,
replay, garantías de entrega y multi-instancia.**
Fuente normativa de las reglas nuevas:
[decisión 0004](decisiones/0004_eventos_sesiones_y_operacion_minima.md).
Broker aislado: [decisión 0005](decisiones/0005_rabbitmq_aislado_p1.md).
Para continuar: [plan y punto de reanudación](../desarrollo/incrementos_tiempo_real_operacion.md).

## Canales y responsabilidades

| Canal | Uso |
|---|---|
| Flutter → HTTPS/TLS → NGINX → REST | Consultas, snapshots y comandos de negocio |
| Servicios ↔ RabbitMQ AMQP 0-9-1/TLS, sin mTLS | Toda comunicación interservicio, incluida petición/respuesta |
| Flutter ↔ WSS directo realtime | Datos de negocio solo hacia Flutter; autenticación DPoP, suscripciones por salón y mensajes de control según el [contrato de tiempo real](../contratos/realtime.md) |

Los clientes no acceden a broker ni bases. Identidad posee sesiones autorizadas
de 12 horas en PostgreSQL; realtime posee sockets y consulta validación por
RabbitMQ. Operación posee layout y permisos; realtime conserva copia versionada
de permisos para autorizar envíos. No hay llamada HTTP interna a identidad.
El diagrama ya no muestra el conector HTTPS directo realtime–identidad: el
segundo incremento documental lo sustituyó por RabbitMQ. [Generación](../../diagrams/README.md).

## Broker de laboratorio P1

P1 deja un broker RabbitMQ 4.4.1 aislado y aceptado: imagen fijada por digest,
arranque siempre con el stack, volumen nombrado `rabbitmq_data`, red exclusiva
`messaging`, **cero puertos publicados**, único listener AMQP/TLS en `5671`
(5672 y 15672 cerrados, 25672 interno sin publicar) y `enabled_plugins` con
`[].`. TLS sin mTLS, CA de desarrollo reutilizada y material
copiado a `/run/tls/rabbitmq` con propietario `999:999` y modos `0400`/`0444`.

La topología importada es **de laboratorio**: vhost `prometeo-p1-lab`, topic
`prometeo.p1.lab.topic` con cola `prometeo.p1.lab.smoke`, y exchanges direct
`prometeo.p1.lab.rpc.request`/`prometeo.p1.lab.rpc.reply` con sus colas. Los
usuarios `prometeo_p1_client` y `prometeo_p1_worker` no tienen tags y llevan ACL
exactas; `guest` se elimina. No hay DLQ/DLX, TTL, políticas, colas quorum ni
outbox, y los límites de mensaje, cola y prefetch quedan en defaults: no son
contrato aprobado.

Evidencia y recursos conservados:
[ADR 0005](decisiones/0005_rabbitmq_aislado_p1.md) y
[WORK_LOG del broker](../../infrastructure/rabbitmq/WORK_LOG.md). El broker no
demuestra entrega garantizada, exactly-once ni durabilidad ante borrado del
volumen, y no completa RNF-003 ni RNF-012.

## Lectura operativa de las decisiones

- Posesión ligada a WSS obligatoria, sin token en URL; implementada con DPoP.
  No se retiran pública JWT, roles ni perfil de seguridad vigente por inferencia.
- Logout invalida la sesión concreta y cierra sus WSS, no otros dispositivos;
  mecanismo y latencia ante pérdida pendientes. Cierre por expiración y
  reconexión solo mientras JWT vigente.
- Permisos: copia completa al arrancar/reconectar/salto de versión y
  comprobación cada 30 s; al detectar desincronización se suspenden envíos
  protegidos. Revocación al aplicar actualización, no instantánea ni acotada
  a 30 s bajo fallos.
- Layout: comandos parciales, versión por salón y cambio+incremento atómicos
  serializados por salón. Se acepta versión vieja: último cambio procesado en
  la misma propiedad prevalece sin borrar cambios de otras propiedades/mesas.
- Eventos llevan versión anterior/nueva: siguiente se aplica, antiguo/duplicado
  se ignora, hueco fuerza snapshot HTTPS. Comprobación de versión al
  abrir/reconectar y cada 30 s mientras visible. Snapshot consistente sin
  rollback por carreras: protocolo detallado pendiente.
- Publicar después de guardar puede perder notificación; reparación periódica.
  No outbox aprobado, no replay desconectado ni exactamente una vez.

## Contratos abiertos y límites vigentes

Los payloads y la topología están implementados y documentados en los contratos,
pero no se garantizan entrega exactly-once, replay desconectado ni outbox. La
publicación es best-effort: un evento que falla tras el commit no se reintenta y
la reparación es una recarga por HTTPS. La topología y ACL de laboratorio de P1
conservan su carácter histórico; los incrementos posteriores añadieron las
colas y usuarios de catálogo, operación, reportes y tiempo real.
La aceptación actual usa ambos Flutter en Linux y APK compilados; Android físico
sigue sin verificar. Números como 16
conexiones/16 KiB no son restricciones confirmadas. Los 30 s aprobados son
periodicidad de comprobación, no garantía de latencia máxima. Las pruebas futuras
se detallan en el plan; la
[evidencia histórica](../development/testing.md) no acredita estos componentes.
