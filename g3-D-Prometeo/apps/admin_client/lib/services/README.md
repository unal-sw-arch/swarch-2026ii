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
`admin_realtime.dart` traduce el WSS de operación al mensaje que consume el
dashboard. Al arrancar carga los salones visibles con `OperationApi.halls()`,
conecta con `RealtimeClient` (cabeceras DPoP, sin Bearer) y se suscribe a cada
salón. Reconecta con backoff 1, 2, 4, 8, 16 y 30 s; cada intento firma una prueba
DPoP nueva y un `4401` cancela los reintentos. `refreshHalls()` vuelve a leer la
lista y suscribe altas o cancela bajas/ocultos. No existe una suscripción
administrativa única ni un canal global de salones: el alta de un salón fuera de
las suscripciones solo se descubre al arrancar, reconectar o llamar a
`refreshHalls()`.
La implementación compartida de seguridad está en `apps/packages/device_auth`,
sin importar servicios del operativo. Las APIs administrativas usan la sesión
DPoP de `adminIdentity`; no quedan rutas realtime con token Bearer.
