# Servicios

`admin_identity.dart` declara cliente/rol/namespace administrativos.
`admin_api/authentication.dart` adapta login/restauración/logout del contrato de
identidad local; `admin_session_store.dart` declara el registro seguro atómico.
`cloud_api.dart` conserva el nombre público pero configura el gateway HTTPS local
y comprueba salud con el mismo transporte de CA explícita.
La implementación compartida de seguridad está en `apps/packages/device_auth`,
sin importar servicios del operativo. APIs de otros dominios y WebSocket siguen
pendientes de migración: sus cabeceras anteriores no se usan en identidad.
