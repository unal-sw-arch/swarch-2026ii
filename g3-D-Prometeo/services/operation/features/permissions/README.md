# Permisos de operación por AMQP (P5b-contract)

Consulta puntual de autorización por salón para que realtime decida la
suscripción inicial. No es el consumidor de eventos ni sustituye la actualización
posterior por `prometeo.operation.events`.

## Contrato

- Vhost `prometeo-operation-lab`; el servicio consume una cola ya provisionada y
  no declara recursos.
- Request: exchange direct durable `prometeo.operation.permissions.request`,
  cola `prometeo.operation.permissions.request.q`, routing
  `prometeo.operation.permissions.query`.
- Reply: exchange topic durable `prometeo.operation.permissions.reply`, cola
  `prometeo.operation.permissions.reply.q` con binding
  `prometeo.operation.permissions.#`; routing por correlación
  `prometeo.operation.permissions.<correlation_id>`.
- Request estricto `{"correlation_id":string,"userId":int>0,"hallId":int>0}`;
  la propiedad AMQP `correlation_id` debe coincidir. Correlación de 1 a 200
  caracteres ASCII `[A-Za-z0-9_-]`.
- Reply exacto `{"correlation_id","status","hallId","assigned","hidden",
  "layoutVersion","permissionsVersion"}`.

## Decisión

`AUTHORIZED` significa **asignado** en `public.employee_halls`; no significa rol
admin. Operación no almacena usuarios ni roles. Realtime conoce el rol por el
JWT: el admin queda autorizado sin consultar para autorizar; un waiter exige
`status=AUTHORIZED`, `assigned=true` y `hidden=false`.

- Salón existente: `AUTHORIZED` si hay asignación, `DENIED` si no la hay.
- `hidden=true` se informa siempre; no se niega aquí. La decisión de negocio del
  waiter sobre un salón oculto es de realtime.
- Salón inexistente: `DENIED`, `hidden=false`, `assigned=false`, versiones 0.
- Request inválido o fallo de base/validación: `UNAVAILABLE`, versiones 0,
  `assigned=false`, `hidden=false`.
- Correlación no enrutable: ack sin reply. Correlación enrutable con request
  inválido: reply `UNAVAILABLE`.

## Configuración y transporte

`OPERATION_PERMISSIONS_RABBITMQ_URL`, `_USER`, `_PASSWORD`, `_TLS_CA` son todas
o ninguna; si faltan las cuatro el consumidor queda deshabilitado y HTTPS sigue
funcionando. Es un usuario distinto del publicador de eventos
(`OPERATION_RABBITMQ_*`) porque sus ACL son distintas.

Un hilo propio, una conexión y un canal, TLS con CA y hostname verificados,
prefetch 1, ack manual, confirm de publicación y sin reconexión automática. Un
error terminal detiene el consumidor con un log genérico, sin afectar Drogon.
La parada del proceso cierra el hilo de forma limpia.

Topología y ACL:
[`infrastructure/rabbitmq/operation_definitions.json`](../../../infrastructure/rabbitmq/operation_definitions.json)
y
[`scripts/local/provision_operation_amqp.py`](../../../scripts/local/provision_operation_amqp.py).
