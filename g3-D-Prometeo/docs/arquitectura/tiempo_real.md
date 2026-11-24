# Eventos y tiempo real

**Estado: componentes y recorridos aprobados; contratos e implementación pendientes.**

## Canales distintos

| Canal | Propósito aprobado |
|---|---|
| HTTPS/TLS cliente → NGINX → servicios REST | Consultas y comandos de la aplicación |
| AMQP 0-9-1 sobre TLS mediante RabbitMQ | Publicación-suscripción entre servicios |
| WSS cliente → servicio de tiempo real | Actualizaciones para conexiones autenticadas y suscripciones autorizadas |

El servicio de tiempo real es uno de los cinco servicios C++/Drogon.
Se integra con identidad para autenticar el acceso y con RabbitMQ para consumir eventos.
No sustituye a los servicios propietarios de las reglas de negocio.
Los clientes no acceden directamente al broker ni a las bases de datos.

## Recorridos del objetivo

- Catálogo publica cambios mediante RabbitMQ; operación recibe el catálogo por eventos.
- No hay llamada directa catálogo-operación ni se propone una consulta síncrona como alternativa implícita.
- Identidad y operación participan en la integración por eventos; reportes construye sus proyecciones MongoDB a partir de la información de los dominios.
- Tiempo real recibe eventos y distribuye actualizaciones a clientes autenticados según sus suscripciones y permisos.

Las conexiones del diagrama no definen nombres de eventos, exchanges, colas, claves de encaminamiento, mensajes ni endpoints.
Tampoco aprueban un mecanismo de autenticación, tokens, duración de sesiones o modo de revocación.
Los roles funcionales aprobados son mesero y admin; los identificadores técnicos y la matriz detallada de permisos siguen pendientes.

## Aspectos útiles del origen para evaluar, no contratos nuevos

El código existente contiene actualizaciones pequeñas, versiones por recurso y comparación de versiones al reconectar.
Estas capacidades pueden servir para caracterizar necesidades, pero no obligan a reproducir un Durable Object ni su protocolo.

Conviene evaluar actualizaciones acotadas al recurso y evitar recargas globales innecesarias.
La invalidación del catálogo debe analizarse aparte de cambios que no afectan al menú.
El alcance de caché, los recursos, la resincronización y los mensajes se acordarán antes de implementar; no se fijan aquí nuevas garantías.

## Decisiones aplazadas

Consistencia y tratamiento de fallos están aplazados.
RabbitMQ y WSS no demuestran por sí mismos entrega exactamente una vez, recuperación completa o ausencia de mensajes perdidos.

Quedan por definir:

- Contratos de eventos y WSS, serialización, evolución y compatibilidad.
- Suscripciones, audiencias, autorización y revocación de accesos en conexiones abiertas.
- Terminación TLS, certificados, credenciales y protección de datos sensibles en registros.
- Orden, duplicados, confirmaciones, reintentos y eventos tardíos o ausentes.
- Comportamiento de operación cuando su información de catálogo no esté actualizada.
- Reconexión de clientes, resincronización y reconstrucción de proyecciones de reportes.
- Consistencia entre una operación confirmada, su publicación y lo observado por clientes.

No se aprueban outbox, colas de errores, retenciones, algoritmos de idempotencia ni umbrales operativos.
Las [pruebas propuestas](../development/testing.md) deberán concretarse cuando se decidan esos comportamientos.
