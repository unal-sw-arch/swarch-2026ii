# Identidad: contrato del primer recorrido

## Alcance aprobado

- Flutter → NGINX → identidad C++/Drogon → PostgreSQL.
- Un servidor PostgreSQL y tres bases separadas; solo identidad tiene esquema funcional en este incremento.
- Base nueva, sin importar ni borrar datos anteriores.
- Roles técnicos conservados: `admin` y `waiter`; clientes `admin` y `operational`, respectivamente.
- Cada rol solo puede iniciar y restaurar sesión en su cliente correspondiente.
- JWT RS256, duración fija de 43200 segundos desde el login, sin refresh token.
- Varios dispositivos simultáneos por cuenta.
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
`iat`, `exp`, `role`, `username`, `fullName` y `cnf.jkt`.
`exp - iat = 43200`. El emisor y la clave pública son configurados, no seleccionados
por URLs o rutas de archivo proporcionadas por el token.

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
La base local se usa para protección contra replay DPoP.

## POST /api/v1/auth/logout

Mismas cabeceras que session y prueba nueva para este POST.
Una solicitud autenticada correctamente devuelve 204.
El cliente elimina su token y su clave DPoP al cerrar sesión, incluso ante fallo de red.

Este primer recorrido no ofrece revocación global anticipada: la expiración sigue
siendo de 12 horas. DPoP impide usar solamente una copia del token, no una copia de
token y clave privada. La futura gestión de cuentas debe resolver cambios de
credenciales, revocación y permisos sin prometer efectos que aún no existen.

## Errores

Cuerpo `{"error":"CODIGO"}`, sin detalles internos ni credenciales.

| Estado | Código | Condición |
|---|---|---|
| 400 | `INVALID_JSON` | JSON inválido |
| 422 | `VALIDATION_ERROR` | Estructura o cliente de login inválidos |
| 401 | `INVALID_CREDENTIALS` | Usuario o contraseña incorrectos |
| 403 | `CLIENT_NOT_ALLOWED` | Rol y cliente no coinciden |
| 401 | `INVALID_SESSION` | Token inválido, expirado o destinatario incorrecto |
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
- Restauración en la instalación original y borrado local de token/clave al salir.
- PostgreSQL tiene tres bases con permisos separados; fixtures solo con opt-in de desarrollo.
- HTTPS validado en los tres tramos y ausencia de endpoint de registro.
- Un fallo de red no borra una sesión persistida que podría seguir siendo válida.

Esta lista define aceptación; los resultados ejecutados se informarán con evidencia.
