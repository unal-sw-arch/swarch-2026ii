# Servicio de Usuarios — UNDesparche

Este servicio gestiona los **usuarios del sistema**: sus datos personales, rol, facultad, estado y vínculo con Firebase Authentication (`firebase_uid`).

Es el **único servicio que tiene tabla propia de usuarios**. Events e Inventory no almacenan usuarios; solo guardan el `firebase_uid` (`user_id`) para saber quién hace qué.

---

## Responsabilidades

- Crear usuarios al autenticarse por primera vez con Firebase (el gateway lo solicita).
- Consultar usuarios por `firebase_uid`, correo, rol, facultad o estado.
- Actualizar rol, estado y facultad de un usuario.
- Eliminar usuarios (excepto a otros `SYS_ADMIN`).
- Proveer el endpoint `GET /users/me/` (usado por el gateway como punto de login/registro).

---

## Transporte: uvicorn sobre TLS/mTLS

El servicio se sirve con **uvicorn** sobre su aplicación ASGI (`users_service.asgi:application`) y escucha **solo en TLS** en el puerto 8001. No existe un puerto de texto plano.

Cada conexión exige **mTLS**: uvicorn arranca con `--ssl-ca-certs` y `--ssl-cert-reqs 2`, de modo que el cliente debe presentar un certificado firmado por la CA interna (el del Gateway). En la práctica, esto significa:

- una conexión HTTP en claro al puerto 8001 se rechaza en el handshake;
- una conexión TLS sin certificado de cliente válido también se rechaza;
- solo el Gateway, con su certificado de cliente, completa el handshake.

Así, la pertenencia de un contenedor a la red `backend` ya no basta para hablar con el servicio: hace falta el certificado del Gateway. La generación de certificados y la evidencia están en [Secure Channel (TLS/mTLS)](../docs/security/secure-channel/README.md).

## Endpoints del servicio (vía API Gateway)

Este servicio **no se expone directamente al front**. Todas las peticiones pasan por el API Gateway en el puerto 8000.

El servicio escucha en el puerto 8001 sobre TLS; su CORS solo acepta peticiones originadas desde el Gateway (`http://localhost:8000`). La "ruta directa" de la tabla solo es alcanzable desde dentro de la red `backend` y únicamente por el Gateway autenticado con mTLS.

| Método | Ruta (vía Gateway) | Ruta directa (solo Gateway, mTLS) | Descripción | Autenticación |
|--------|-------------------|----------------------------|-------------|---------------|
| `GET` | `/users/` | `https://users:8001/users/` | Listar usuarios con filtros (`firebase_uid`, `role`, `faculty`, `status`, `search`) | mTLS + `X-From-Gateway: true` |
| `GET` | `/users/{pk}/` | `https://users:8001/users/{pk}/` | Obtener un usuario por ID | mTLS + `X-From-Gateway: true` |
| `POST` | `/users/` | `https://users:8001/users/` | Crear usuario (solo gateway) | mTLS + `X-From-Gateway: true` |
| `PATCH` | `/users/{pk}/` | `https://users:8001/users/{pk}/` | Actualizar usuario (rol, estado, facultad) | mTLS + `X-From-Gateway: true` |
| `DELETE` | `/users/{pk}/` | `https://users:8001/users/{pk}/` | Eliminar usuario (no se puede eliminar otro SYS_ADMIN) | mTLS + `X-From-Gateway: true` |

> **Nota:** Este servicio **no autentica con Firebase**. El transporte lo autentica por mTLS (certificado de cliente del Gateway) y la identidad del usuario llega en los headers que inyecta el Gateway (`X-From-Gateway: true` y `X-User-Id`). El front nunca debe llamar directamente a este servicio; todo pasa por el Gateway en el puerto 8000.

---

## Cabeceras que espera el servicio

| Cabecera | Valor ejemplo | Cuándo se envía |
|----------|--------------|-----------------|
| `X-From-Gateway` | `true` | Siempre en llamadas desde el gateway |
| `X-User-Id` | `firebase_uid_123` | Cuando el gateway identifica a un usuario |
| `X-User-Email` | `usuario@unal.edu.co` | Datos del usuario (informativos) |
| `X-User-Role` | `COMMUNITY` | Rol del usuario |
| `X-User-Faculty` | `ING` | Facultad del usuario |
| `X-User-Status` | `ACTIVE` | Estado del usuario |

**Importante:** el servicio **no acepta** `Authorization: Bearer <firebase_token>` directamente. Esa verificación la hace exclusivamente el gateway. Estas cabeceras solo llegan por el canal mTLS: el servicio no acepta conexiones en texto plano ni de clientes sin el certificado del Gateway, por lo que no pueden ser inyectadas por un tercero en la red.

**Modelo de CORS:** Este servicio solo acepta peticiones con origen `http://localhost:8000` (el API Gateway). Cualquier petición directa desde el front o cualquier otro origen será rechazada. El front **nunca** debe llamar directamente a este servicio; todo pasa por el Gateway en el puerto 8000.

---

## Cuerpo de creación (`POST /users/`)

El gateway envía solo la identidad. El servidor fija `role=COMMUNITY`, `status=ACTIVE`, `faculty=null`.

```json
{
  "firebase_uid": "abc123def456",
  "email": "juan.perez@unal.edu.co",
  "name": "Juan Pérez"
}
```

**Respuesta (201):**
```json
{
  "id": 1,
  "email": "juan.perez@unal.edu.co",
  "name": "Juan Pérez",
  "faculty": null,
  "status": "ACTIVE",
  "is_active": true,
  "role": "COMMUNITY",
  "date_joined": "2026-11-01T10:00:00Z",
  "firebase_uid": "abc123def456"
}
```

---

## Roles y estados

| Rol | Descripción |
|-----|-------------|
| `SYS_ADMIN` | Administrador del Sistema |
| `EVENT_ADMIN` | Administrador de Eventos |
| `IMPLEMENT_ADMIN` | Administrador de Implementos |
| `COMMUNITY` | Miembro de la Comunidad |

| Estado | Descripción |
|--------|-------------|
| `ACTIVE` | Usuario activo |
| `SANCTIONED` | Usuario sancionado (no puede reservar) |

## Cambiar el rol de una cuenta real para la sustentación

El profesor debe iniciar sesión primero con su cuenta Google institucional. El
Gateway valida el token de Firebase y crea su usuario como `COMMUNITY`, asociado
al UID real de Firebase. Después, desde la raíz del proyecto y con Docker Compose
local en ejecución, se puede cambiar el rol de esa cuenta con:

```powershell
docker compose exec users python manage.py set_demo_role
```

El comando solicita el correo, el rol y, para `IMPLEMENT_ADMIN`, el código de la
facultad. Muestra la cuenta y el UID antes de guardar, exige confirmación escrita,
rechaza cuentas inexistentes, inactivas, sancionadas o con UIDs conocidos de
prueba, y conserva el UID de Firebase. Solo cambia `role` y `faculty`; al elegir
cualquier rol distinto de `IMPLEMENT_ADMIN`, deja la facultad vacía.

El comando verifica que está conectado a la base local de Compose
(`DB_HOST=db`, `DB_NAME=undesparche_users`) y no crea usuarios ni tokens. Úsalo
solo en el entorno local de la sustentación: permite asignar también
`SYS_ADMIN`. No lo ejecutes contra una base compartida o de producción.

El Gateway cachea el perfil durante 60 segundos. Después de cambiar el rol,
espera un minuto y recarga la app, o reinicia el Gateway desde la raíz del
proyecto para que el cambio se refleje inmediatamente:

```powershell
docker compose restart gateway
```

`create_admin.py correo@unal.edu.co` sigue siendo una opción para promover una
cuenta real existente a `SYS_ADMIN`; ejecutar `create_admin.py` sin correo crea
el usuario local de pruebas `admin-uid` y no sirve para esta demostración.
