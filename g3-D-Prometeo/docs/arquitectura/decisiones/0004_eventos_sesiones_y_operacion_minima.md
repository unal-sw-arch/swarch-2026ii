# 0004 — Eventos, sesiones y operación mínima

## Estado y autoridad

**Decisiones aprobadas por el usuario; NO implementadas en HEAD `6e3115d`.**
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
  debe ligarse a WSS. Su perfil/formato WSS está pendiente: no basta copiar un
  JWT, no se admite token en URL ni se presume que DPoP HTTPS sea trasladable
  literalmente al handshake.
- La clave pública JWT montada, los roles y el perfil vigente no desaparecen
  automáticamente. Esta decisión no elimina la validación criptográfica local
  del catálogo ni le impone introspección nueva por solicitud.
- Logout invalidará **esa sesión** y cerrará sus WSS, sin cerrar otros
  dispositivos de la cuenta. Mecanismo de propagación y latencia ante pérdida
  están pendientes; no se promete revocación inmediata durante fallos.
  Esto amplía el logout local histórico de 0002, todavía implementado.

## Operación mínima y permisos

Operación será propietaria de salones, mesas, paredes, posiciones, tamaños,
enlaces lógicos entre mesas y asignaciones de meseros. La inspección de D1 y
Flutter orienta el modelo, no aprueba copiar automáticamente tablas, cascadas,
estados, rutas o payloads del origen.

- Administrador accede a todos los salones; mesero solo a los asignados.
  Varios meseros pueden estar asignados a un mismo salón.
- Los meseros también modifican layout. El CRUD exacto y el resto de la matriz
  administrativa siguen **pendientes**; esto no concede toda mutación a meseros.
- Ocultar un salón oculta su contenido, conservando registros por trazabilidad.
  No es borrado físico ni autorización para ejecutar cascadas del origen.
- Operación es la fuente de permisos; realtime conserva una copia para sus
  conexiones. La versión de permisos es independiente de la de layout.
- Sincronización completa de permisos al arrancar, reconectar o detectar salto
  de versión; comprobación cada **30 segundos**. Al detectar desincronización,
  realtime suspende envíos protegidos hasta recuperar coherencia.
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
- Eventos con versión anterior/nueva: aplicar el siguiente, ignorar antiguo
  o duplicado y, ante hueco, recargar estado por HTTPS.
- Comprobar versión al abrir/reconectar y cada **30 segundos mientras el salón
  esté visible**. Recuperar un snapshot consistente sin retroceder ante carreras
  entre respuesta y eventos; el detalle de ese protocolo sigue pendiente.
- No hay outbox aprobado. Guardar y después publicar puede perder la notificación;
  la reparación periódica es parte del diseño aceptado. Outbox es únicamente
  una posible mejora futura, no trabajo autorizado ni garantía actual.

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

Antes de implementar faltan topología RabbitMQ, exchanges/colas/routing, ACL,
credenciales, versión de imagen, límites, correlación/timeouts, confirmaciones
y fallos; contratos HTTP/eventos/WSS, perfil de posesión WSS, identificador y
persistencia de sesión, propagación de logout, matriz CRUD y snapshot sin
rollback. Valores anteriores como 16 conexiones o 16 KiB son propuestas no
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
no equivale a ejecutarlos. No se han probado funcionalmente estas decisiones.
Los requisitos anteriores que aún enumeran permisos/consistencia como pendientes
se concretan solo en los puntos expresamente aprobados aquí; lo restante sigue abierto.
