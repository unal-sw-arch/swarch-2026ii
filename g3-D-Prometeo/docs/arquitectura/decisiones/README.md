# Decisiones de arquitectura

Este registro distingue decisiones aprobadas, propuestas y cuestiones pendientes.
Una referencia al código existente no es una aprobación de sus contratos ni de su arquitectura.

| Decisión | Estado | Alcance |
|---|---|---|
| [0001 — Arquitectura objetivo](0001_arquitectura_objetivo.md) | Aprobada como objetivo; implementación pendiente | Reemplazo completo, servicios locales y Cloudflare solo para backup |
| [0002 — Login local y dispositivos](0002_login_local_y_dispositivos.md) | Aprobada; primer recorrido probado | Un PostgreSQL con tres bases, roles exclusivos por cliente y JWT de 12 horas ligado a una clave de instalación |
| [0003 — Catálogo administrativo local](0003_catalogo_administrativo_local.md) | Aprobada; implementada y E2E de transporte headless verificado | API solo admin, PostgreSQL catálogo, JWT público/DPoP propio y UI independiente de salones; sin eventos ni operación |
| [0004 — Eventos, sesiones y operación mínima](0004_eventos_sesiones_y_operacion_minima.md) | Aprobada; parcial: P1 aceptado y P2a con aceptación real; P2b/P3–P6 pendientes | RabbitMQ interservicio, sesiones, permisos, layout/versiones y WSS; contratos restantes abiertos |
| [0005 — Broker RabbitMQ aislado de laboratorio (P1)](0005_rabbitmq_aislado_p1.md) | Implementada y aceptada; documentación en `25023b8` | Imagen fijada, TLS 5671 sin mTLS, sin puertos host, volumen nombrado, topología y ACL de laboratorio; no completa RNF-003/RNF-012 |
| [0006 — Sesiones persistentes en identidad (P2a)](0006_sesiones_persistentes_identidad_p2a.md) | Implementada con aceptación real y revisión final independiente aprobadas; commits pendientes | `sid`, registro y revocación individual en identidad; concurrencia aprobada, sin revocación global ni AMQP/WSS |
| [0007 — Balanceo de carga de operación (Lab 5)](0007_balanceo_operation_lab05.md) | Implementada y medida antes/después (2026-12-09) | Réplicas de `operation` tras `upstream` NGINX `least_conn`; sin cambios de contrato |
| [0008 — Repuesto frío de reportes (Lab 6)](0008_cold_spare_reports_lab06.md) | Implementada | `reports-spare` inactivo con alias `reports`, `upstream` resoluble y monitor Ping/Echo externo; sin cambios de contrato |

**Retomar trabajo:** [plan de incrementos y checklist](../../desarrollo/incrementos_tiempo_real_operacion.md).
0004 concreta aprobaciones posteriores sin presentar cambios futuros como producto
actual; su implementación requiere aprobación por parte. 0005 concreta solo P1
(broker aislado): la topología y los usuarios son de laboratorio, no un contrato
definitivo de eventos. La alineación del generador y diagrama quedó en el
segundo incremento documental.

0004/0005 describen su momento histórico; 0006 actualiza el estado de sesiones
sin reescribir esas decisiones ni declarar completo P2.

## Cómo registrar decisiones posteriores

- Identificar la aprobación y su alcance, sin convertir una propuesta en requisito.
- Separar contexto, decisión, consecuencias y asuntos pendientes.
- Enlazar los [requisitos](../../requisitos/README.md) y documentos de arquitectura afectados.
- Si se cambia un contrato o una regla aprobada, explicitar qué aprobación habilita el cambio.
- No añadir opciones operables de un backend retirado ni duplicar la arquitectura anterior.

El reparto de [datos](../datos.md) fuera de identidad y catálogo sigue siendo una propuesta.
Consistencia, fallos, contratos, autenticación, configuración TLS y recuperación no se consideran resueltos por la decisión inicial.
