# Requisitos de Prometeo

Esta es la línea documental del sistema objetivo aprobado. Tras el incremento documental, se autorizó implementar login local con NGINX, identidad Drogon, PostgreSQL y clientes Flutter. La aprobación no acredita por sí sola que una funcionalidad esté verificada.

## Lectura y autoridad

- [Requisitos funcionales](funcionales.md): decisiones de comportamiento confirmadas e inventario todavía no aprobado.
- [Requisitos no funcionales](no_funcionales.md): restricciones arquitectónicas y de evolución confirmadas.
- [Trazabilidad](trazabilidad.md): requisitos, componentes, evidencia del código existente y verificaciones propuestas.
- [Arquitectura objetivo](../arquitectura/README.md) y [decisión arquitectónica](../arquitectura/decisiones/0001_arquitectura_objetivo.md).
- [Diagrama objetivo](../../diagrams/Components-and-connectors-view.png).
- [Contrato de identidad](../contratos/identidad.md) y [decisión del primer recorrido](../arquitectura/decisiones/0002_login_local_y_dispositivos.md).

La fuente de aprobación son las decisiones expresas del usuario recogidas en este incremento. Un README anterior, una ruta existente o una prueba declarada no aprueban por sí mismos requisitos del reemplazo.

El objetivo es reemplazar completamente el backend anterior, no mantenerlo ejecutable como alternativa ni diseñar transición o coexistencia. El nuevo Compose corresponde al primer recorrido local; retirar código de los demás dominios exige su incremento autorizado. No se conservan versiones documentales anteriores como alternativas vigentes.

## Convenciones

| Campo | Significado |
| --- | --- |
| `RF-XXX` / `RNF-XXX` | Identificador estable del requisito |
| Descripción | Alcance confirmado, sin completar decisiones pendientes por inferencia |
| Prioridad | Pendiente de priorización general; el usuario seleccionó login como primer recorrido |
| Estado | Aprobado pendiente, en implementación o verificado según evidencia; nunca se infiere éxito del código anterior |
| Criterios de aceptación | Verificaciones futuras; su enumeración no implica ejecución ni aprobación de pruebas |
| Inventario no aprobado | Capacidades observadas que requieren confirmación antes de incorporarse al alcance |

Las decisiones pendientes no crean contratos HTTP, mensajes, umbrales ni garantías de consistencia. Los criterios solo permiten aceptar el alcance que ya está definido; no cierran las partes pendientes.

## Decisiones pendientes

| ID | Decisión necesaria | Requisitos relacionados |
| --- | --- | --- |
| PEN-01 | Permisos de negocio y revocación anticipada: acceso exclusivo por cliente, JWT RS256 de 12 horas, multidentidad por instalación y ausencia de registro inicial ya confirmados | RF-001, RF-006, RF-007, RF-009, RNF-009 |
| PEN-02 | Interacción entre pago mixto y cuenta dividida; importes parciales, saldos, sobrepagos y cierre | RF-002, RF-003 |
| PEN-03 | Selección por producto, línea o cantidad; fracciones y medias unidades; reparto de productos repetidos | RF-003 |
| PEN-04 | Porcentajes disponibles, base de cálculo, alcance por cuenta/pedido, moneda y redondeo de propina | RF-004 |
| PEN-05 | Consistencia, orden, duplicados, idempotencia, conflictos, confirmaciones y tratamiento de fallos/reintentos | RF-002 a RF-005, RNF-002 a RNF-005 |
| PEN-06 | Solo si se acuerda importar datos anteriores: tratamiento de roles kitchen/cashier/manager; este recorrido usa base nueva, sin importación | RF-001, RNF-007 |
| PEN-07 | Asignación detallada de tablas, migración entre motores, preservación del historial, borrados y retención | RNF-002, RNF-007, RNF-008 |
| PEN-08 | Reloj, zona horaria y anclaje del respaldo horario; primer respaldo; alcance y checkpoint multidominio; confirmación, atomicidad/snapshot y representación de borrados | RF-005, RNF-005 |
| PEN-09 | RPO, RTO, restauración, retención y comportamiento ante respaldos fallidos | RF-005, RNF-005 |
| PEN-10 | Contratos fuera de identidad, WSS, eventos y compatibilidad: las rutas de login/session/logout y su perfil DPoP ya están concretados | RNF-001, RNF-003, RNF-004, RNF-009 |
| PEN-11 | Alcance detallado de catálogo, operación, historial y reportes, además del comportamiento expresamente confirmado | RNF-001, RNF-002 |

**Una hora es el período de respaldo aprobado, no un RPO ni un RTO.** El checkpoint solo avanza por una actualización confirmada; el mecanismo de confirmación y su coordinación entre dominios siguen pendientes.

## Alcance del incremento de login

- Implementar gateway NGINX en `api_gateway/`, identidad Drogon y PostgreSQL con tres bases; solo identidad tiene esquema funcional.
- Adaptar login, restauración y logout de ambos clientes, sin rediseño visual ni registro inicial.
- Usar base nueva con dos fixtures explícitos de desarrollo; no importar ni borrar datos anteriores.
- Validar DPoP, HTTPS y separación de roles y bases; registrar las pruebas efectivamente ejecutadas.
- Fuera de alcance: catálogo, operación, reportes, RabbitMQ, tiempo real, respaldo horario y descubrimiento automático.

Los cambios de alcance, las prioridades y las decisiones pendientes deben confirmarse antes de convertirse en requisitos aprobados.
