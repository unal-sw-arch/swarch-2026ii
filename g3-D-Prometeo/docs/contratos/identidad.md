# Identidad local: autenticación y sesiones persistidas

## Alcance aprobado

- Flutter → NGINX → identidad C++/Drogon → PostgreSQL.
- Un servidor PostgreSQL y tres bases separadas; identidad es propietaria de usuarios, replay DPoP y sesiones autorizadas.
- Base nueva, sin importar ni borrar datos anteriores.
- Roles técnicos conservados: `admin` y `waiter`; clientes `admin` y `operational`, respectivamente.
- Cada rol solo puede iniciar y restaurar sesión en su cliente correspondiente.
- JWT RS256, duración fija de 43200 segundos desde el login, sin refresh token.
- Varios dispositivos simultáneos por cuenta.
- Cada login registra una sesión independiente de 12 horas en PostgreSQL y liga su `sid` al JWT.
- Clave por instalación y prueba de posesión DPoP, no vinculación por IP ni por identificador declarativo.
- Se retira el flujo de registro inicial; no hay endpoint de registro.
- Gateway en `api_gateway/`, fuera de `services/`.
- HTTPS para la red local, dirección configurada explícitamente; descubrimiento automático fuera del incremento.

## Perfil de implementación DPoP

Se aplica el mecanismo de prueba de posesión de RFC 9449 a estas rutas JSON;
no se anuncia un servidor OAuth completo.

- JWT de acceso: firma `RS256`, `typ: JWT`, `kid` configurado.
- Prueba DPoP: JWS `ES256`, clave pública EC P-256 en `jwk`, `typ: dpop+jwt`.
- La clave privada de instalación nunca se envía al servidor.
- Cada prueba lleva `jti` aleatorio nuevo, `iat`, `htm` y `htu`.
- `htu` es la URL HTTPS externa de la solicitud, sin query ni fragmento.
- Para recursos autenticados, también lleva `ath`: SHA-256 del JWT de acceso, codificado base64url sin padding.
- La huella de clave sigue RFC 7638: JSON canónico de `crv,kty,x,y`, SHA-256 y base64url sin padding.
- El JWT de acceso contiene `cnf.jkt` con esa huella.
- No se admite rebajar un token ligado a DPoP al esquema Bearer.
- Se verifican algoritmo permitido, firma, tipo, clave pública válida, campos, método, URL, antigüedad, hash y correspondencia de clave.
- Se rechazan JWK con clave privada, firmas alteradas, pruebas repetidas y tokens expirados.
- La ventana técnica de frescura se configura con `DPOP_MAX_AGE_SECONDS` (valor de desarrollo: 60 segundos; no es un SLO).
- La repetición se detecta persistentemente por `(jkt, jti)` en identidad, incluso entre reinicios y procesos.
- No se requiere nonce del servidor en este primer perfil; no se afirma protección contra un dispositivo comprometido que pueda usar o copiar la clave privada.

La firma RS256 y la de prueba ES256 tienen funciones distintas: la primera acredita
al emisor del acceso; la segunda acredita posesión de la clave de la instalación.

## POST /api/v1/auth/login

Cabecera `Content-Type: application/json` y una única cabecera `DPoP` con una prueba
para este POST, sin `ath`.

```json
{"username":"admin","password":"admin","client":"admin"}
```

Respuesta 200, `Cache-Control: no-store`:

```json
{
  "token": "<JWT RS256>",
  "token_type": "DPoP",
  "expiresAt": "<fecha UTC ISO 8601>",
  "user": {
    "id": 1,
    "fullName": "admin",
    "username": "admin",
    "role": "admin"
  }
}
```

Claims mínimos: `iss`, `sub` como identificador textual, `aud` igual al cliente,
`iat`, `exp`, `sid`, `role`, `username`, `fullName` y `cnf.jkt`.
`exp - iat = 43200`. El emisor y la clave pública son configurados, no seleccionados
por URLs o rutas de archivo proporcionadas por el token.

`sid` contiene 32 bytes generados con CSPRNG (`RAND_bytes`), codificados
base64url canónico sin padding (43 caracteres). Es obligatorio para autenticar
`/session` y `/logout`; un pase sin `sid` o con formato inválido se rechaza.
Cada login persiste `sid`, `user_id=sub`, `client=aud`, `jkt=cnf.jkt`,
`issued_at=iat`, `expires_at=iat+43200` y `revoked_at` inicialmente nulo en
`public.sessions`. Dos logins de la misma cuenta generan filas independientes.
Los choques de `sid` se reintentan de forma acotada, nunca reutilizando otra
fila. Si falla PostgreSQL se devuelve 503 `DATABASE_UNAVAILABLE`, sin entregar
un pase. Restaurar no crea otra sesión ni extiende la existente.

`username` se normaliza con trim y minúsculas; no se altera la contraseña.
Se conserva el formato scrypt del origen para los hashes, no contraseñas en claro.

## GET /api/v1/auth/session

Cabeceras:

```text
Authorization: DPoP <JWT>
DPoP: <prueba nueva para este GET, con ath>
X-Prometeo-Client: admin
```

`X-Prometeo-Client` debe ser `admin` u `operational` y concordar con `aud` y el rol
firmados. Es una selección de cliente, no una fuente de permisos.

Respuesta 200: `{"expiresAt":"<fecha UTC>","user":{...}}`, mismo usuario que login.
La verificación criptográfica es local; no llama a otro servicio de identidad.
La base local se usa para replay DPoP y para exigir una sesión persistida
activa: existe el `sid`, no está revocada, `now < expires_at`, `issued_at <= now`
y coinciden usuario, cliente, `jkt` y tiempos emitidos/firmados. Una fila
ausente, revocada, expirada o que no coincide devuelve 401 `INVALID_SESSION`;
un fallo de PostgreSQL devuelve 503 `DATABASE_UNAVAILABLE`.

## POST /api/v1/auth/logout

Mismas cabeceras que session y prueba nueva para este POST, incluida la
exigencia de sesión persistida activa.
Una solicitud autenticada correctamente revoca únicamente ese `sid` y devuelve
204 sin cuerpo. La escritura de `revoked_at` es atómica e idempotente por fila
(conserva la primera revocación); no revoca otros dispositivos de la cuenta.
Una nueva solicitud secuencial con ese pase, sea `/session` o `/logout`,
devuelve 401 `INVALID_SESSION`.
El cliente elimina su token y su clave DPoP al cerrar sesión, incluso ante fallo de red.

### Solicitudes solapadas

Para identidad, el punto de autorización respecto a la revocación es la
**lectura exitosa de la sesión activa**. Una solicitud que leyó y validó esa
fila antes de la revocación puede terminar aunque logout complete antes.
La lectura no omite ni sustituye la verificación JWT, DPoP o replay:
esas comprobaciones también deben aprobarse antes de completar la solicitud.
No se cancelan peticiones ya autorizadas ni se mantiene un lock global durante
su procesamiento. Dos logout solapados que leyeron la fila activa pueden
devolver ambos 204; un logout nuevo después de completada la revocación devuelve
401. No se promete que logout espere a que terminen las solicitudes solapadas.

### Compatibilidad y límite interservicio

Los pases emitidos antes de este cambio no tienen `sid` y quedan inválidos para
`/session` y `/logout`. En desarrollo hay que volver a iniciar sesión; no hay
periodo de gracia ni migración de pases.

La revocación de P2a se comprueba **en identidad**, no es revocación global.
Catálogo conserva su validación criptográfica local y **no consulta `sessions`**:
allí un JWT revocado en identidad o un pase anterior sin `sid` puede seguir
aceptándose hasta `exp` si supera el perfil de autenticación de catálogo.
No se implementan aquí validación AMQP, propagación de logout ni cierre WSS.
DPoP impide usar solamente una copia del token, no una copia de token y clave
privada. La gestión global de credenciales, permisos y revocación queda fuera
de este alcance.

## Errores

Cuerpo `{"error":"CODIGO"}`, sin detalles internos ni credenciales.

| Estado | Código | Condición |
|---|---|---|
| 400 | `INVALID_JSON` | JSON inválido |
| 422 | `VALIDATION_ERROR` | Estructura o cliente de login inválidos |
| 401 | `INVALID_CREDENTIALS` | Usuario o contraseña incorrectos |
| 403 | `CLIENT_NOT_ALLOWED` | Rol y cliente no coinciden |
| 401 | `INVALID_SESSION` | Token inválido, expirado, destinatario incorrecto o `sid` ausente/inválido; sesión persistida ausente, revocada, expirada o no coincidente |
| 401 | `INVALID_DPOP_PROOF` | Prueba ausente o inválida |
| 401 | `DPOP_REPLAY` | Prueba ya utilizada |
| 503 | `DATABASE_UNAVAILABLE` | No se puede completar la operación dependiente de PostgreSQL |

Los errores autenticados incluyen desafío `WWW-Authenticate: DPoP` apropiado.
Ni el gateway ni el servicio registran contraseñas, tokens o pruebas DPoP completas.
Las respuestas de autenticación son `no-store`.

## Rutas auxiliares

- `GET /health`: 200 con estado y comprobación de PostgreSQL; 503 si falla.
- `GET /.well-known/jwks.json`: solo clave pública RSA del emisor, nunca claves privadas.
- `/api/v1/auth/register` no está disponible.

## Interfaz de ejecución entre componentes

Identidad escucha TLS en `0.0.0.0:8080`, sin publicar ese puerto al host.
NGINX verifica su certificado y encamina las rutas sin reescribirlas.
El gateway se publica por defecto en HTTPS 8443, configurable.

| Variable de identidad | Función |
|---|---|
| `IDENTITY_DATABASE_URL` | Conninfo libpq para `prometeo_identity`, usuario de identidad y TLS `verify-full` |
| `IDENTITY_TLS_CERT_FILE`, `IDENTITY_TLS_KEY_FILE` | Certificado y clave TLS del servicio |
| `JWT_PRIVATE_KEY_FILE` | Clave privada RSA; pública derivada de ella |
| `JWT_KEY_ID` | Identificador de clave esperado |
| `JWT_ISSUER` | Emisor esperado |
| `PUBLIC_API_ORIGIN` | Origen HTTPS externo, sin path ni barra final; no se confía en forwarded headers del cliente |
| `DPOP_MAX_AGE_SECONDS` | Ventana técnica de prueba; valor de desarrollo 60 |

La infraestructura usa una CA de desarrollo, certificados distintos con SAN para
gateway, identidad (`identity`) y PostgreSQL (`postgres`), y secretos generados fuera
de Git. La confianza de la CA en dispositivos es manual, no se cambia automáticamente.
En Flutter nativo puede proporcionarse explícitamente la CA de desarrollo mediante
`--dart-define=PROMETEO_CA_CERT_BASE64=...`; en web se confía mediante el navegador/SO.
No se permiten callbacks que acepten cualquier certificado.

El origen cliente sigue configurándose con `RESTAURANT_API_URL`; debe coincidir con
`PUBLIC_API_ORIGIN`. El valor local seguro por defecto es `https://localhost:8443`.

## Pruebas de aceptación

- Login de cada fixture únicamente en su cliente; contraseñas incorrectas rechazadas.
- Firma RS256, emisor, destinatario y expiración fija de 12 horas verificados.
- Token copiado sin clave o con clave de otra instalación rechazado.
- Prueba repetida, antigua, alterada o de otra ruta/método rechazada.
- Dos instalaciones con la misma cuenta conservan accesos independientes.
- Cada login persiste una sesión con `sid` válido y `expires_at=issued_at+43200`.
- Logout invalida solo esa sesión en identidad; la otra permanece activa, también tras reiniciar identidad y PostgreSQL.
- Una solicitud autorizada antes de la revocación puede acabar después; solicitudes nuevas se rechazan, sin omitir JWT/DPoP/replay.
- Dos logout solapados pueden devolver 204; el posterior secuencial devuelve 401.
- Pases anteriores sin `sid` se rechazan por `/session` y `/logout`; no se exige introspección a catálogo.
- Restauración en la instalación original y borrado local de token/clave al salir.
- PostgreSQL tiene tres bases con permisos separados; fixtures solo con opt-in de desarrollo.
- HTTPS validado en los tres tramos y ausencia de endpoint de registro.
- Un fallo de red no borra una sesión persistida que podría seguir siendo válida.

Esta lista define aceptación; los resultados ejecutados se informarán con evidencia.
