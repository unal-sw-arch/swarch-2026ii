# Autenticación

Formulario de acceso de meseros contra identidad local, sin rediseño visual.
`login_page.dart` diferencia credenciales rechazadas, rol incorrecto y servidor
no disponible; `services/client_auth_api.dart` declara cliente `operational` y
rol `waiter`, adapta modelos y delega DPoP/persistencia al paquete `device_auth`.
La restauración del splash requiere clave de instalación y respuesta válida del
servidor; fallos de red no borran la sesión y permiten reintento.
Las vistas posteriores conservadas no son aceptación de sus dominios backend.
