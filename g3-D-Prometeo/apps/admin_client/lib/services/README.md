# Servicios

`admin_identity.dart` declara cliente/rol/namespace administrativos.
`admin_api/authentication.dart` adapta login/restauración/logout del contrato de
identidad local; `admin_session_store.dart` declara el registro seguro atómico.
`cloud_api.dart` conserva el nombre público para resolver el gateway HTTPS local.
El arranque no hace un chequeo de salud previo: el login real valida el servidor.
`operation_api/` expone las lecturas de salones y layout con la sesión DPoP de
`adminIdentity`; solo transporte y modelos, sin UI.
`reports_api/` expone las lecturas de resumen y ventas cerradas del dominio
reportes (`/api/v1/reports/summary` y `/sales`) con la misma sesión DPoP; solo
transporte y modelos estrictos, sin UI ni estado de aplicación.
La implementación compartida de seguridad está en `apps/packages/device_auth`,
sin importar servicios del operativo. APIs de otros dominios y WebSocket siguen
pendientes de migración: sus cabeceras anteriores no se usan en identidad.
