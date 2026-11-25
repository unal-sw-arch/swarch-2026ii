# Decisiones de arquitectura

Este registro distingue decisiones aprobadas, propuestas y cuestiones pendientes.
Una referencia al código existente no es una aprobación de sus contratos ni de su arquitectura.

| Decisión | Estado | Alcance |
|---|---|---|
| [0001 — Arquitectura objetivo](0001_arquitectura_objetivo.md) | Aprobada como objetivo; implementación pendiente | Reemplazo completo, servicios locales y Cloudflare solo para backup |
| [0002 — Login local y dispositivos](0002_login_local_y_dispositivos.md) | Aprobada; primer recorrido probado | Un PostgreSQL con tres bases, roles exclusivos por cliente y JWT de 12 horas ligado a una clave de instalación |
| [0003 — Catálogo administrativo local](0003_catalogo_administrativo_local.md) | Aprobada; implementada y E2E de transporte headless verificado | API solo admin, PostgreSQL catálogo, JWT público/DPoP propio y UI independiente de salones; sin eventos ni operación |
| [0004 — Eventos, sesiones y operación mínima](0004_eventos_sesiones_y_operacion_minima.md) | Aprobada; NO implementada | RabbitMQ interservicio, sesiones autorizadas, permisos, layout parcial/versionado y WSS; contratos detallados pendientes |

**Retomar trabajo:** [plan de incrementos y checklist](../../desarrollo/incrementos_tiempo_real_operacion.md).
0004 concreta aprobaciones posteriores sin presentar cambios futuros como producto
actual; su implementación requiere aprobación por parte. La alineación del
generador y diagrama queda para un segundo incremento documental.

## Cómo registrar decisiones posteriores

- Identificar la aprobación y su alcance, sin convertir una propuesta en requisito.
- Separar contexto, decisión, consecuencias y asuntos pendientes.
- Enlazar los [requisitos](../../requisitos/README.md) y documentos de arquitectura afectados.
- Si se cambia un contrato o una regla aprobada, explicitar qué aprobación habilita el cambio.
- No añadir opciones operables de un backend retirado ni duplicar la arquitectura anterior.

El reparto de [datos](../datos.md) fuera de identidad y catálogo sigue siendo una propuesta.
Consistencia, fallos, contratos, autenticación, configuración TLS y recuperación no se consideran resueltos por la decisión inicial.
