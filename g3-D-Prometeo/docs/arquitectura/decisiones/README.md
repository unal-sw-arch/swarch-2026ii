# Decisiones de arquitectura

Este registro distingue decisiones aprobadas, propuestas y cuestiones pendientes.
Una referencia al código existente no es una aprobación de sus contratos ni de su arquitectura.

| Decisión | Estado | Alcance |
|---|---|---|
| [0001 — Arquitectura objetivo](0001_arquitectura_objetivo.md) | Aprobada como objetivo; implementación pendiente | Reemplazo completo, servicios locales y Cloudflare solo para backup |
| [0002 — Login local y dispositivos](0002_login_local_y_dispositivos.md) | Aprobada; primer recorrido probado | Un PostgreSQL con tres bases, roles exclusivos por cliente y JWT de 12 horas ligado a una clave de instalación |

## Cómo registrar decisiones posteriores

- Identificar la aprobación y su alcance, sin convertir una propuesta en requisito.
- Separar contexto, decisión, consecuencias y asuntos pendientes.
- Enlazar los [requisitos](../../requisitos/README.md) y documentos de arquitectura afectados.
- Si se cambia un contrato o una regla aprobada, explicitar qué aprobación habilita el cambio.
- No añadir opciones operables de un backend retirado ni duplicar la arquitectura anterior.

El reparto detallado de tablas de [datos](../datos.md) sigue siendo una propuesta.
Consistencia, fallos, contratos, autenticación, configuración TLS y recuperación no se consideran resueltos por la decisión inicial.
