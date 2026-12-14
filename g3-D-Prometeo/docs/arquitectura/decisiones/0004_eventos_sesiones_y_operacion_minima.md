# 0004 — Eventos, sesiones y operación mínima

## Estado y autoridad

**Decisiones aprobadas por el usuario.** La aprobación no acredita
implementación ni aceptación E2E; los contratos de cada servicio y los informes
de pruebas separan lo implementado de la evidencia ejecutada.
Esta decisión recoge la conversación posterior al catálogo y es la fuente durable
de las reglas nuevas. El [plan de reanudación](../../desarrollo/incrementos_tiempo_real_operacion.md)
separa ejecución, contratos pendientes y puertas de aprobación.

Amplía explícitamente el incremento originalmente de tiempo real a operación
mínima y ambos Flutter. No autoriza implementar globalmente ese alcance: cada
parte requiere plan de archivos, contratos, aceptación, commits y aprobación.
Complementa [0001](0001_arquitectura_objetivo.md),
[0002](0002_login_local_y_dispositivos.md) y
[0003](0003_catalogo_administrativo_local.md). Los contratos actuales de
[identidad](../../contratos/identidad.md) y [catálogo](../../contratos/catalogo.md)
siguen describiendo lo implementado, no estas ampliaciones futuras.

## Comunicación y sesiones

- Comunicación entre servicios estrictamente por RabbitMQ, AMQP 0-9-1 sobre
  TLS, sin mTLS; incluye petición/respuesta, no solo publicación-suscripción.
  HTTPS de clientes por gateway y WSS directo de clientes no son comunicación
  interservicio. No se añade HTTP interno realtime→identidad.
- Identidad registrará sesiones autorizadas en su PostgreSQL durante las
  12 horas del JWT. Realtime pedirá su validación a identidad por
  petición/respuesta RabbitMQ. Identidad no almacena sockets físicos:
  realtime es dueño de las conexiones.
- Se conserva JWT RS256 de 12 horas y la prueba de posesión existente ES256;
  debe ligarse a WSS según el [contrato realtime](../../contratos/realtime.md):
  no basta copiar un
  JWT, no se admite token en URL ni se presume que DPoP HTTPS sea trasladable
  literalmente al handshake. DPoP no revoca un par token+clave comprometido.
  La **revocación global de JWT queda fuera del objetivo**, sin cambiar la
  validación local de catálogo ni su contrato.
- La clave pública JWT montada, los roles y el perfil vigente no desaparecen
  automáticamente. Esta decisión no elimina la validación criptográfica local
  del catálogo ni le impone introspección nueva por solicitud.
- Logout invalidará **esa sesión** y cerrará sus WSS, sin cerrar otros
  dispositivos de la cuenta. La propagación por evento se describe en los
  contratos de identidad/realtime; no se promete revocación inmediata durante
  fallos ni recuperación de eventos perdidos.
  Se conserva la revocación individual persistida en identidad y el cierre de
  los WSS de esa sesión, sin ampliar el cierre a otras sesiones/dispositivos.

## Operación mínima y permisos

Operación será propietaria de salones, mesas, paredes, posiciones, tamaños,
enlaces lógicos entre mesas y asignaciones de meseros. La inspección de D1 y
Flutter orienta el modelo, no aprueba copiar automáticamente tablas, cascadas,
estados, rutas o payloads del origen.

- Administrador accede a todos los salones; mesero solo a los asignados.
  Varios meseros pueden estar asignados a un mismo salón.
- Los meseros también modifican layout mediante los PATCH parciales de geometría
  del contrato de operación; esto no concede toda mutación a meseros. El resto
  de la matriz administrativa se concreta en ese contrato.
- Ocultar un salón oculta su contenido, conservando registros por trazabilidad.
  No es borrado físico ni autorización para ejecutar cascadas del origen.
- Operación es la fuente de permisos; realtime consulta **por suscripción**
  mediante RPC AMQP, no mediante snapshot global. La versión de permisos es
  independiente de la de layout.
- Comprobar cada suscripción al arrancar/restablecer consumo y cada **30
  segundos**. Al perder el consumidor AMQP o detectar incoherencia, realtime
  suspende envíos protegidos hasta una auditoría confirmada; reconectar el
  transporte por sí solo no reanuda. Se reutiliza `PERMISSIONS_UNAVAILABLE`,
  sin nuevo mensaje de restauración. Admin conserva autorización en ocultos y
  no se retira por `hall.hidden` ni `employee.removed` como si fuera mesero.
- La revocación se hace efectiva al aplicar la actualización de permisos.
  No existe garantía de inmediatez ni de máximo 30 segundos ante fallos.
  Las políticas detalladas de indisponibilidad deben acordarse en el contrato.

## Layout concurrente y reparación

- Los comandos HTTPS son parciales (posición, tamaño u otra propiedad acordada).
  No reemplazan todo el salón ni todas las propiedades de una mesa.
- Versión por salón: modificación e incremento son atómicos y las escrituras
  se serializan por salón, incluso entre instancias.
- Se aceptan comandos de clientes con versión vieja, en orden de procesamiento.
  El último cambio procesado de la **misma propiedad** prevalece; cambios de
  distintas propiedades o mesas se conservan. No se adopta rechazo general por
  versión antigua ni reemplazo global como resolución de conflictos.
- Eventos con versiones nuevas, sin exigir `previousVersion`: siguiente
  `current+1`, antiguo/duplicado `<=current` y hueco `>current+1`. Ante hueco,
  recargar estado por HTTPS; comparar permisos por su versión independiente.
- Comprobar versión al abrir/reconectar y cada **30 segundos mientras el salón
  esté visible**. Recuperar un snapshot consistente sin retroceder ante carreras
  entre respuesta y eventos. `/layout` incluye datos, `layoutVersion` y
  `permissionsVersion` de la misma transacción PostgreSQL `REPEATABLE READ READ
  ONLY`; `/versions` devuelve `{hallId,layoutVersion,permissionsVersion}` con
  idéntica autorización. No etiquetar datos viejos con versiones nuevas.
- **Outbox descartado definitivamente: no se implementará, no queda pendiente
  ni es una mejora futura.** Guardar y después publicar puede perder o
  reordenar notificaciones; la reparación HTTPS periódica por versiones es
  parte del diseño aceptado. **No hay replay de eventos.**

## WSS y alcance de entrega

Datos de negocio solo realtime→Flutter. Se permiten mensajes técnicos de
autenticación/mantenimiento y controles de suscripción necesarios, con contrato
pendiente. Los comandos de negocio siguen por HTTPS vía gateway.

Reconectar mientras el JWT siga vigente; cerrar al expirar. Los eventos durante
desconexión se pierden: sin replay y sin garantía de exactamente una vez.
La recarga HTTPS y las comprobaciones de versión reparan el estado, no reproducen
una historia completa.

## Límites y decisiones abiertas

Aceptación actual: cliente administrativo Linux y operativo Linux reales.
Android es objetivo diferido, sin emulador en esta aceptación.
Quedan fuera productores de catálogo, reportes, pagos, respaldo y negocio de
pedidos. Requisito futuro, **no implementar ahora**: crear pedido sobre mesa
libre la ocupa, impide un segundo hasta liberarla y exige validación+ocupación
atómicas; ciclo de liberación pendiente.

Las decisiones originales requerían concretar topología RabbitMQ,
exchanges/colas/routing, ACL, credenciales, versión de imagen, límites,
correlación/timeouts, confirmaciones y fallos; HTTP/eventos/WSS, posesión WSS,
sesiones, logout, CRUD y snapshot sin rollback. Los contratos de identidad,
operación y realtime documentan esas concreciones y sus límites actuales;
esta lista histórica no convierte lo ya contratado en pendiente ni prueba su
aceptación integrada. Valores anteriores como 16 conexiones o 16 KiB son propuestas no
confirmadas: no son norma. Solo se confirma aquí la periodicidad de 30 segundos,
no un SLO. No se aprueban implícitamente DLQ, retención ni idempotencia de negocio.

El [diagrama](../../../diagrams/Components-and-connectors-view.png) ya no
muestra el conector HTTPS directo realtime-identidad: esta decisión lo sustituye
por RabbitMQ y el segundo incremento documental alineó el dibujo, el generador
`diagrams/prometeo-cc-final.py` y el modelo
`diagrams/prometeo-cc-final.modelo.json`, añadidos por el usuario y autorizados.
La guía de generación y sus límites están en `diagrams/README.md`. El diagrama
sigue sin definir topología, payloads ni ACL, que continúan pendientes.

## Consecuencias y comprobación

Se privilegian cambios pequeños y reparación explícita sobre promesas de entrega
inexistentes. Los criterios de aceptación por parte están en el plan; documentarlos
no equivale a ejecutarlos. El bloque backend añade pruebas HTTP y PostgreSQL
opt-in de snapshot/versiones con un PATCH concurrente y barreras, y regresiones
de suspensión/reconexión y rol admin en realtime. Sus resultados se registran
en el informe de ejecución; no prueban por sí solos convergencia de dos
clientes reales ni sustituyen la integración coordinada posterior.
Los requisitos anteriores que aún enumeran permisos/consistencia como pendientes
se concretan solo en los puntos expresamente aprobados aquí; lo restante sigue abierto.
