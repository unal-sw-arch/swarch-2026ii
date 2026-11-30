# Realtime — subscriptions

## Alcance

Decide y registra las suscripciones WSS por salón de P5d. La decisión de rol se
toma en realtime; operación solo informa asignación, visibilidad y versiones.

## Puntos de entrada

- `permissions.h/.cpp`: interfaz `PermissionClient` inyectable, cliente
  deshabilitado y `decide_subscription`. Admin siempre autorizado pero necesita
  una respuesta para conocer versiones; mesero exige `AUTHORIZED`,
  `assigned=true` y `hidden=false`. `UNAVAILABLE`, timeout o ausencia de reply
  nunca autorizan.
- `contract.h/.cpp`: request/reply estrictos de
  `prometeo.operation.permissions.*`, con correlación en propiedad y cuerpo.
- `permissions_amqp.h/.cpp`: consulta AMQP por suscripción con TLS, timeout
  técnico de 5 s y sin declarar recursos.
- `hub.h/.cpp`: registro en memoria por conexión (`userId`, rol, `sid`,
  `expires_at`), límite de 100 salones, enrutado por `hallId`, retirada por
  `hall.hidden`/`employee.removed` **solo para meseros**, retirada puntual, suspensión/reanudación de
  envío y cierre 4401 por expiración.
- `audit.h/.cpp`: `SubscriptionAuditor` consulta cada salón con el mismo
  `PermissionClient`; retira y envía `HALL_FORBIDDEN` solo ante denegación
  definitiva. Si la consulta falla, mantiene la suscripción pero la suspende,
  envía una sola vez `PERMISSIONS_UNAVAILABLE` y deja de reenviar eventos; una
  revisión posterior que confirme permisos reanuda el envío. `PeriodicAudit`
  agenda la revisión cada 30 s con reloj inyectable.
- `hub.consumer_connected`: la caída del consumidor suspende todas las
  suscripciones con el aviso existente, sin duplicarlo; mientras está caído
  tampoco una auditoría ni re-suscripción reanuda envíos. Tras restablecer
  consumo, se consulta por RPC cada suscripción antes de la primera entrega.
  Una generación invalida resultados de auditorías anteriores a la caída.
  Los permisos no confirmados permanecen suspendidos hasta la próxima revisión.
- `maintenance.h/.cpp`: hilo propio que cierra conexiones en `exp` y ejecuta la
  revisión periódica; nunca se ejecuta en el hilo WSS.

## Límites

- El registro es por instancia y se pierde al reiniciar; no hay compartición
  entre réplicas.
- Los permisos se evalúan al suscribir y cada 30 s; una desasignación puede
  tardar hasta la siguiente revisión. `employee.assigned` y `hall.shown` no
  suscriben solos.
- Mientras la coherencia de permisos no se pueda confirmar, la suscripción queda
  suspendida (sin eventos y sin cierre), con un único aviso
  `PERMISSIONS_UNAVAILABLE`. La reanudación es silenciosa; una denegación
  definitiva retira con `HALL_FORBIDDEN`. El admin se suspende igual ante fallo.
- La revisión no recupera eventos perdidos ni crea suscripciones; sin replay,
  snapshot inicial ni exactly-once.
  Los clientes reparan por HTTPS+versiones y re-suscripción/polling, sin nuevo
  mensaje de restauración; no se implementará outbox.
- Tras `exp`, la conexión deja de recibir eventos y se cierra con 4401; el hilo
  de mantenimiento revisa cada segundo.
