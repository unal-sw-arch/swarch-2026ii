# Autenticación administrativa

Login y contenedor que entrega al dashboard únicamente una sesión `admin`
aceptada por identidad local. No hay registro inicial.
`admin_auth_view.dart` coordina login/logout; `login_page.dart` conserva la UI
y diferencia credenciales rechazadas, rol incorrecto e indisponibilidad.
Transporte, DPoP y persistencia residen en `services/admin_identity.dart` y el
paquete independiente `device_auth`. La restauración la coordina el splash.
El dashboard no implica que sus dominios tengan ya backend local.
