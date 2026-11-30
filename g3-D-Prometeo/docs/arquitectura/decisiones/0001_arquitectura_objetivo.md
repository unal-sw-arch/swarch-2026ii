# 0001 — Arquitectura objetivo local con copias en Cloudflare

**Estado:** aprobada como arquitectura objetivo; implementación pendiente.

## Contexto

El usuario aprobó el diagrama final de componentes y conectores como objetivo de reemplazo completo.
El código existente todavía no representa ese objetivo.
Se reorganiza la documentación sin conservar una descripción anterior como arquitectura normativa alternativa.

La referencia gráfica es [Components-and-connectors-view.png](../../../diagrams/Components-and-connectors-view.png).
El detalle de alcance funcional se mantiene en [requisitos](../../requisitos/README.md).

## Decisión aprobada

- Sustituir completamente el backend anterior, sin preservar un legacy ejecutable ni una transición progresiva.
- Mantener clientes Flutter operativo y administrativo.
- Usar NGINX como reverse proxy de API, sin lógica de negocio.
- Implementar cinco servicios locales C++/Drogon: identidad, catálogo, operación, reportes y tiempo real.
- Separar PostgreSQL por los dominios identidad, catálogo y operación, incluido el historial en operación.
- Usar MongoDB para proyecciones de reportes.
- Integrar servicios mediante RabbitMQ, AMQP 0-9-1 sobre TLS.
- Entregar el catálogo a operación por eventos, sin llamada directa catálogo-operación.
- Disponer de un servicio de tiempo real WSS autenticado.
- Usar un sincronizador local sin negocio para backup horario incremental desde la última actualización confirmada.
- Copiar unidireccionalmente PostgreSQL hacia D1 y documentos MongoDB hacia JSON en Workers KV por API REST HTTPS/TLS.
- Limitar Cloudflare a copias: sin negocio en nube, replicación nativa ni sincronización bidireccional.
- Conservar en lo posible estructura y tablas, separadas por servicio, sin autorizar pérdida de datos.
- Limitar los roles funcionales a mesero y admin.
- Admitir pagos mixtos de tarjeta, efectivo y transferencia en cualquier orden, división por productos y propina porcentual.

Esta aprobación de objetivo no afirma servicios implementados ni autoriza ejecutar el reemplazo o una migración en este cambio documental.

## Consecuencias

La arquitectura de backend cloud único deja de ser el objetivo del proyecto.
Los archivos de código anteriores se usan como mapa de origen de datos y comportamientos, no como especificación normativa del reemplazo.
No se ofrece un plan de convivencia o doble escritura.

Preservar información y tablas requiere revisar relaciones entre dominios, snapshots de precio, pagos e historial.
La separación no permite trasladar sin análisis las claves foráneas ni los mecanismos del backend anterior.
El [mapa por dominio](../datos.md) es una propuesta pendiente de aprobación, no un esquema aprobado.

La frecuencia horaria de backup no establece un RPO de una hora ante fallos.
Las copias cloud no quedan aprobadas para operación de clientes o failover.

## No decidido

- Nombres físicos de bases, esquemas y distribución detallada de tablas.
- Contratos HTTP, eventos y WSS; formatos, nombres técnicos y evolución.
- Autenticación, autorización de suscripciones, sesiones y configuración TLS.
- Detalle de pagos, redondeo y representación de los cambios funcionales aprobados.
- Consistencia y fallos, expresamente aplazados.
- Idempotencia, orden, confirmaciones de eventos, reintentos y reconstrucción.
- Mecanismo incremental y unidad de confirmación del backup, sin imponer checkpoints conjuntos.
- Transformación de tipos, borrados y datos sensibles en las copias.
- RPO, RTO, retención y restauración.
- Herramientas y comandos de compilación, despliegue y verificación de los nuevos servicios.

No se infieren outbox, entrega exactamente una vez ni restore a partir de este diagrama.

## Invariantes no revocadas

- Crear migraciones D1 nuevas; no editar migraciones ya desplegadas.
- Usar `snake_case` y ubicar comportamiento en la feature dueña, con su `README.md`.
- Mantener funciones de foco único y archivos de responsabilidad acotada, sin cifras arbitrarias nuevas.
- No importar código de un cliente Flutter desde el otro salvo la dependencia administrativa a la vista operativa.
- Conservar nombres públicos y comportamiento observable durante refactors; los cambios requeridos por nuevos requisitos deben identificar la aprobación correspondiente.
- No recrear `source/backend`, SQLite local, mDNS, mTLS ni emparejamiento QR sin aprobación específica.
- Mantener las verificaciones aplicables al código aún presente, sin presentarlas como aceptación de servicios todavía no implementados.

## Verificación de esta decisión

Este cambio organiza documentación; no implementa ni prueba los servicios objetivo.
Las comprobaciones existentes y las futuras pruebas propuestas se describen en [verificación](../../development/testing.md).
