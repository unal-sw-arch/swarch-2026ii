# Requisitos de Prometeo

Esta es la línea documental del sistema objetivo aprobado, no una descripción de funcionalidades ya implementadas. El primer incremento es exclusivamente documental: no cambia ni retira código ni migra datos; las comprobaciones existentes no acreditan la implementación del objetivo.

## Lectura y autoridad

- [Requisitos funcionales](funcionales.md): decisiones de comportamiento confirmadas e inventario todavía no aprobado.
- [Requisitos no funcionales](no_funcionales.md): restricciones arquitectónicas y de evolución confirmadas.
- [Trazabilidad](trazabilidad.md): requisitos, componentes, evidencia del código existente y verificaciones propuestas.
- [Arquitectura objetivo](../arquitectura/README.md) y [decisión arquitectónica](../arquitectura/decisiones/0001_arquitectura_objetivo.md).
- [Diagrama objetivo](../../diagrams/Components-and-connectors-view.png).

La fuente de aprobación son las decisiones expresas del usuario recogidas en este incremento. Un README anterior, una ruta existente o una prueba declarada no aprueban por sí mismos requisitos del reemplazo.

El objetivo es reemplazar completamente el backend anterior, no mantenerlo ejecutable como alternativa ni diseñar transición o coexistencia. Su código permanece intacto en este incremento; retirarlo exige un incremento posterior autorizado. No se conservan versiones documentales anteriores como alternativas vigentes.

## Convenciones

| Campo | Significado |
| --- | --- |
| `RF-XXX` / `RNF-XXX` | Identificador estable del requisito |
| Descripción | Alcance confirmado, sin completar decisiones pendientes por inferencia |
| Prioridad | **Pendiente de priorización** en todos los requisitos: no se acordaron prioridades |
| Estado | **Aprobado — pendiente de implementación**: aprobación del objetivo, no certificación del código existente |
| Criterios de aceptación | Verificaciones futuras; su enumeración no implica ejecución ni aprobación de pruebas |
| Inventario no aprobado | Capacidades observadas que requieren confirmación antes de incorporarse al alcance |

Las decisiones pendientes no crean contratos HTTP, mensajes, umbrales ni garantías de consistencia. Los criterios solo permiten aceptar el alcance que ya está definido; no cierran las partes pendientes.

## Decisiones pendientes

| ID | Decisión necesaria | Requisitos relacionados |
| --- | --- | --- |
| PEN-01 | Matriz de permisos de mesero/administrador, sesiones, credenciales, registro y revocación | RF-001, RNF-001 |
| PEN-02 | Interacción entre pago mixto y cuenta dividida; importes parciales, saldos, sobrepagos y cierre | RF-002, RF-003 |
| PEN-03 | Selección por producto, línea o cantidad; fracciones y medias unidades; reparto de productos repetidos | RF-003 |
| PEN-04 | Porcentajes disponibles, base de cálculo, alcance por cuenta/pedido, moneda y redondeo de propina | RF-004 |
| PEN-05 | Consistencia, orden, duplicados, idempotencia, conflictos, confirmaciones y tratamiento de fallos/reintentos | RF-002 a RF-005, RNF-002 a RNF-005 |
| PEN-06 | Tratamiento de usuarios existentes con roles kitchen/cashier/manager, sin asignarles un nuevo rol automáticamente | RF-001, RNF-007 |
| PEN-07 | Asignación detallada de tablas, migración entre motores, preservación del historial, borrados y retención | RNF-002, RNF-007, RNF-008 |
| PEN-08 | Reloj, zona horaria y anclaje del respaldo horario; primer respaldo; alcance y checkpoint multidominio; confirmación, atomicidad/snapshot y representación de borrados | RF-005, RNF-005 |
| PEN-09 | RPO, RTO, restauración, retención y comportamiento ante respaldos fallidos | RF-005, RNF-005 |
| PEN-10 | Rutas y formatos HTTP, mensajes WSS, contratos/versiones de eventos y compatibilidad que se decida conservar | RNF-001, RNF-003, RNF-004 |
| PEN-11 | Alcance detallado de catálogo, operación, historial y reportes, además del comportamiento expresamente confirmado | RNF-001, RNF-002 |

**Una hora es el período de respaldo aprobado, no un RPO ni un RTO.** El checkpoint solo avanza por una actualización confirmada; el mecanismo de confirmación y su coordinación entre dominios siguen pendientes.

## Fuera de este incremento

- Implementar servicios, gateway, mensajería, sincronizador o interfaces.
- Retirar código anterior, modificar contratos ejecutables o elegir una estrategia de migración.
- Borrar datos, reescribir migraciones D1 desplegadas o resolver roles anteriores automáticamente.
- Afirmar que las pruebas existentes acreditan la arquitectura nueva.

Los cambios de alcance, las prioridades y las decisiones pendientes deben confirmarse antes de convertirse en requisitos aprobados.
