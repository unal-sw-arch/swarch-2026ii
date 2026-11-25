# Servicios

`client_auth_api.dart`: login/restauración/logout de identidad local con cliente
`operational` y rol `waiter`; adapta respuestas a `ClientSession`.
`client_session_store.dart`: namespace propio de almacenamiento seguro coherente.
DPoP y transporte HTTPS/CA se comparten en el paquete independiente `device_auth`.
`cloud_api.dart` conserva su nombre público pero configura el gateway local HTTPS.
`operation_api/` expone las lecturas de salones y layout con la instancia única
`clientIdentity`; solo transporte y modelos, sin UI.
Las demás APIs HTTP/WebSocket no se migran en este incremento; sus dominios no
están implementados por el nuevo servicio de identidad.
