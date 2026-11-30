# Servicios

`client_auth_api.dart`: login/restauración/logout de identidad local con cliente
`operational` y rol `waiter`; adapta respuestas a `ClientSession`.
`client_session_store.dart`: namespace propio de almacenamiento seguro coherente.
DPoP y transporte HTTPS/CA se comparten en el paquete independiente `device_auth`.
`operation_api/`: transporte y modelos tipados de `/api/v1/operation` (salones,
layout, productos, pedidos, cuentas, cobros e historial) con la instancia única
`clientIdentity`; sin UI.
`realtime_api/`: conexión WSS autenticada con DPoP, suscripción y eventos de
operación; sin UI.
