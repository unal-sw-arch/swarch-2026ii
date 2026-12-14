# 0006 — Sesiones persistentes en identidad (P2a)

## Estado y autoridad

**P2a implementado, con aceptación real y revisión independiente final
aprobadas el 2026-11-25; commits pendientes del coordinador. P2 no está completo.**
Concreta solo el registro y revocación local de sesiones de
[0004](0004_eventos_sesiones_y_operacion_minima.md), sin modificar sus canales.
El usuario aprobó explícitamente la semántica de concurrencia descrita abajo.
La evidencia está en la [bitácora de identidad](../../../services/identity/WORK_LOG.md)
y en [verificación](../../development/testing.md#resultado-de-p2a-sesiones-persistentes).
El [contrato de identidad](../../contratos/identidad.md) ya fue alineado por
su autor y aprobado en la revisión final, sin editarlo desde esta tarea documental.

0004 y 0005 conservan el contexto histórico de sus aprobaciones: los pendientes
de identificador/persistencia se concretan aquí; AMQP y WSS no. P1 ya tiene
commits: infraestructura `3d292ed`, transporte `38d820f`, ACL/RPC/reinicio
`6af4e14`, documentación `25023b8` (consultados por rutas con `git log`).

## Decisión

- Migración acumulativa de identidad `0003_sessions.sql`, versión
  `identity0003sessions`; no reescribir migraciones aplicadas ni copiar
  `cloud_sessions`. Identidad es propietaria de las filas, no de sockets.
- `sid` obligatorio en el JWT: 32 bytes CSPRNG, base64url sin padding de
  43 caracteres. Se mantienen RS256, 43200 segundos, `cnf.jkt`, DPoP ES256,
  replay y roles; no hay renovación silenciosa.
- Login registra la sesión antes de entregar el token; no reutiliza una fila
  ante colisión. `/session` y `/logout`, además de verificar JWT/DPoP, exigen
  fila activa y coincidencia con `sub`, `aud`, `cnf.jkt`, `iat` y `exp`.
  Se rechazan tiempos de emisión futuros.
- Fila ausente, revocada, expirada o incompatible: 401. Base indisponible:
  503 `DATABASE_UNAVAILABLE` para login, session y logout.
- Logout revoca exclusivamente el `sid` presentado. No revoca las demás
  instalaciones de la cuenta; se conserva el borrado local de credenciales.
- Los JWT anteriores sin `sid` reciben 401 en identidad: hay que iniciar
  sesión otra vez, sin período de gracia.

### Concurrencia aprobada

Consulta activa y revocación son operaciones separadas. Una solicitud ya
autorizada al leer una sesión activa puede terminar aunque otro logout
complete primero; nuevas lecturas tras revocación reciben 401. Dos logout
simultáneos que hayan pasado la lectura pueden devolver 204; un logout
repetido secuencial recibe 401. La actualización de la fila es idempotente,
no lo es el resultado HTTP secuencial. No se añaden locks, serialización nueva
ni revocación instantánea.

### Frontera de seguridad

**Catálogo sigue validando JWT criptográficamente de forma local y no consulta
`sessions`.** Puede aceptar pases anteriores sin `sid` y pases revocados en
identidad hasta `exp`. P2a no cambia catálogo ni acredita revocación global.
La validación de sesiones por AMQP queda para P2b y el cierre de conexiones
WSS para P5. Perfil de posesión WSS, payloads, correlación, timeouts, ACL,
propagación de logout y política ante fallos requieren propuesta y aprobación;
no se derivan de la topología de laboratorio de P1.

## Evidencia y límites

Dos corridas del arnés `services/identity/tests/run_sessions_e2e.py`
terminaron con exit 0. La final acredita PostgreSQL Python **11/11** y
CTest **5/5**, ambos sin skips, HTTPS Python **14/14** y Flutter headless
**4/4**. La suite Python sin base registró **27/27**.
Persisten revocación individual, otra sesión activa y filas/migraciones
idénticas tras reiniciar identidad y PostgreSQL; DB detenida devuelve 503.
Hay negativos TLS cliente→gateway, gateway→identidad (suplementario tras la
segunda corrida, restaurado) y DB.

La expiración usa claims vencidos firmados por el fixture: **no** se esperaron
12 horas. Flutter usa **MemoryStorage simulada**, no UI Linux visible,
Android, dispositivo físico ni keystore nativo. El escaneo de logs busca
secretos concretos, no demuestra ausencia universal de filtraciones.

La revisión independiente previa `ctx_02a88699a123` detectó problemas:
FK enmascarada por un `sid` colisionado, cotejo de tiempos de fila y limpieza
silenciosa. El autor corrigió los hallazgos; la revisión final independiente
`ctx_9ec90d32752d` aprobó FK, cotejo temporal, cleanup, contrato e interleaving
por inspección y evidencia, sin bloqueos críticos, altos ni medios.
El autor añadió después tres casos deterministas de interleaving (JWT/DPoP
reales, reloj/repositorios fake, sin hilos ni sleeps). Build
`prometeo-identity-interleaving-93e7e0ff22a7` exit 0: cinco grupos CTest
aprobados, incluido `identity_session_interleaving`, y `identity_postgres`
omitido sin opt-in. No confundirlo con la aceptación real previa 5/5 sin skips.
Logs: `/tmp/opencode/identity-interleaving-iu9exnif/{build.log,result.json}`.
Prueba solicitudes solapadas, logout simultáneos y que el replay sigue
rechazándose; no es una prueba de concurrencia de PostgreSQL con hilos.
El coordinador comunicó regresión actual aprobada: typecheck npm, npm13/13,
analyze ambos sin issues, tests admin47/47 y operativo39/39. Este worker no
las reejecutó; revisión final independiente `ctx_9ec90d32752d` aprobada.

## Recursos y continuación

Conservar sin detener, reutilizar ni limpiar:

| Manifiesto | Proyecto / origen |
|---|---|
| `/tmp/opencode/identity-sessions-m4u9irfe/manifest.json` | `identity-sessions-3771941d0fa8`, `https://localhost:34651` |
| `/tmp/opencode/identity-sessions-jb01st76/manifest.json` | `identity-sessions-f2533e96b1ea`, `https://localhost:44469` |

Cada manifiesto enumera PostgreSQL, identidad, gateway y CTest, cuatro imágenes,
redes API/DB y volumen propios. `commands.json`, `results.json` y logs retienen
la evidencia; certificados, claves, envfiles y copias Flutter son privados,
fuera de Git. El estado en ejecución lo registra la bitácora, no se inspeccionó
Docker desde este cierre documental. Los recursos históricos de P1/catálogo
también se conservan.

El coordinador debe confirmar los commits pendientes de P2a, ya revisado:
esquema+tests DB; servicio+tests C++/HTTP; arnés/E2E+evidencia/contrato;
documentación objetivo. Consultar hashes con
`git log --all -- database/postgres/migrations/identity services/identity scripts/tests/test_identity_e2e.py`
y `git log --all -- docs/arquitectura/decisiones/0006_sesiones_persistentes_identidad_p2a.md`;
no insertar el hash del commit que contiene este archivo.
Tras confirmar esos commits, retomar proponiendo **P2b**, sin volver a pedir
la revisión final de P2a ya aprobada, con archivos, contratos AMQP/WSS de posesión
pendientes, aceptación y commits antes de implementar. P3–P6 siguen pendientes.
