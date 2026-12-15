# Servicio de Eventos — UNDesparche

Este servicio gestiona los **eventos recreativos** del campus: creación, publicación, consulta, suscripciones y desuscripciones.

No tiene tabla de usuarios propia. Identifica al usuario a través del `firebase_uid` que llega en los headers `X-User-Id` inyectados por el API Gateway.

---

## Responsabilidades

- Crear, consultar, actualizar y eliminar eventos.
- Publicar eventos (pasarlos de borrador a visible).
- Listar eventos publicados (público) y borradores del organizador (autenticado).
- Suscribirse y desuscribirse a eventos (usuarios registrados o externos con correo).
- Subir y eliminar imágenes de eventos en Firebase Storage.
- Avanzar automáticamente el estado de los eventos publicados (`PRO` → `ECU` → `FIN`) según sus fechas, mediante Redis.

---

## Transporte: uvicorn sobre TLS/mTLS

El servicio se sirve con **uvicorn** sobre su aplicación ASGI (`events_service.asgi:application`) y escucha **solo en TLS** en el puerto 8002. No existe un puerto de texto plano.

Cada conexión exige **mTLS**: uvicorn arranca con `--ssl-ca-certs` y `--ssl-cert-reqs 2`, de modo que solo el Gateway, que presenta su certificado de cliente firmado por la CA interna, completa el handshake. Una conexión HTTP en claro o una conexión TLS sin certificado de cliente válido se rechazan. El hilo de fondo que avanza los estados de los eventos (`ENABLE_BACKGROUND_TASKS`) sigue funcionando igual bajo uvicorn. Detalle en [Secure Channel (TLS/mTLS)](../docs/security/secure-channel/README.md).

## Endpoints del servicio (vía API Gateway)

Este servicio **no se expone directamente al front**. Todas las peticiones pasan por el API Gateway en el puerto 8000.

El servicio escucha en el puerto 8002 sobre TLS; su CORS solo acepta peticiones originadas desde el Gateway (`http://localhost:8000`). La "ruta directa" solo es alcanzable desde la red `backend` y únicamente por el Gateway autenticado con mTLS.

| Método | Ruta (vía Gateway) | Ruta directa (solo Gateway, mTLS) | Descripción | Autenticación |
|--------|-------------------|----------------------------|-------------|---------------|
| `GET` | `/events/` | `https://events:8002/events/` | Listar eventos (filtros: category, status, published, search, ordering) | Público (AllowAny) |
| `GET` | `/events/{pk}/` | `https://events:8002/events/{pk}/` | Obtener un evento por ID | Público (AllowAny) |
| `POST` | `/events/` | `https://events:8002/events/` | Crear evento (multipart: imagen opcional) | `X-From-Gateway` + `X-User-*` |
| `PATCH` | `/events/{pk}/` | `https://events:8002/events/{pk}/` | Actualizar evento (multipart: imagen opcional) | `X-From-Gateway` + `X-User-*` + dueño/admin |
| `DELETE` | `/events/{pk}/` | `https://events:8002/events/{pk}/` | Eliminar evento | `X-From-Gateway` + `X-User-*` + SYS_ADMIN o dueño |
| `POST` | `/events/{pk}/publish/` | `https://events:8002/events/{pk}/publish/` | Publicar evento | `X-From-Gateway` + `X-User-*` |
| `POST` | `/events/{pk}/subscribe/` | `https://events:8002/events/{pk}/subscribe/` | Suscribirse a un evento | Público o autenticado |
| `POST` | `/events/{pk}/unsubscribe/` | `https://events:8002/events/{pk}/unsubscribe/` | Desuscribirse de un evento | Público o autenticado |
| `POST` | `/events/unsubscribe/` | `https://events:8002/events/unsubscribe/` | Desuscripción pública mediante token (enlace de baja de correo) | Público (sin token) |

> Las rutas "públicas" lo son en el plano de aplicación (no requieren `X-User-*`), pero a nivel de transporte **toda** conexión al servicio pasa por mTLS: el público real llega por el Gateway, nunca directo al puerto 8002.

---

## Cabeceras que espera el servicio

| Cabecera | Valor ejemplo | Descripción |
|----------|--------------|-------------|
| `X-From-Gateway` | `true` | Marca que viene del gateway |
| `X-User-Id` | `firebase_uid_123` | UID de Firebase (se usa como `organizer_id`) |
| `X-User-Email` | `usuario@unal.edu.co` | Correo del usuario |
| `X-User-Role` | `EVENT_ADMIN` | Rol para permisos |
| `X-User-Faculty` | `ING` | Facultad (opcional) |
| `X-User-Status` | `ACTIVE` | Estado (opcional) |

Si no se envía `X-From-Gateway` ni `X-User-Id`, la petición se trata como **anónima**. Estas cabeceras solo llegan por el canal mTLS: al exigir el certificado de cliente del Gateway, el servicio impide que un tercero en la red las falsifique.

**Modelo de CORS:** Este servicio solo acepta peticiones con origen `http://localhost:8000` (el API Gateway). Cualquier petición directa desde el front o cualquier otro origen será rechazada. El front **nunca** debe llamar directamente a este servicio; todo pasa por el Gateway en el puerto 8000.

---

## Cuerpo de creación (`POST /events/`)

Soporta `application/json` o `multipart/form-data` (para subir imagen).

**Campos JSON/multipart:**
| Campo | Tipo | Requerido | Descripción |
|-------|------|-----------|-------------|
| `name` | string | Sí | Nombre del evento |
| `description` | string | Sí | Descripción |
| `place` | string | Sí | Lugar |
| `latitude` | decimal | Sí | Latitud |
| `longitude` | decimal | Sí | Longitud |
| `datetime_start` | string ISO 8601 | Sí | Fecha/hora de inicio |
| `datetime_end` | string ISO 8601 | Sí | Fecha/hora de fin |
| `category` | string | No | `ACA`, `CUL`, `DEP`, `ASA`, `PAR`, `OTR` |
| `image_file` | archivo | No | Imagen del evento |

**Ejemplo JSON:**
```json
{
  "name": "Charla de Ingeniería",
  "description": "Charla sobre arquitectura de software",
  "place": "Auditorio principal",
  "latitude": 4.6543210,
  "longitude": -74.1234567,
  "datetime_start": "2026-11-15T14:00:00Z",
  "datetime_end": "2026-11-15T16:00:00Z",
  "category": "ACA"
}
```

**Respuesta (201):**
```json
{
  "id": 1,
  "name": "Charla de Ingeniería",
  "description": "...",
  "published": false,
  "place": "Auditorio principal",
  "latitude": 4.6543210,
  "longitude": -74.1234567,
  "datetime_start": "2026-11-15T14:00:00Z",
  "datetime_end": "2026-11-15T16:00:00Z",
  "organizer": { "id": "firebase_uid_123", "email": "usuario@unal.edu.co" },
  "status": "PRO",
  "category": "ACA",
  "image": null,
  "is_subscribed": false
}
```

---

## Suscripción (`POST /events/{pk}/subscribe/`)

**Autenticación opcional (RF-7):** un usuario externo puede suscribirse con solo su correo.

**Body (JSON):**
```json
{
  "email": "externo@correo.com"
}
```

Si el usuario está autenticado, se usa su `firebase_uid` y correo del token.

---

## Desuscripción pública mediante token (`POST /events/unsubscribe/`)

Endpoint **público** (sin autenticación) que permite cancelar una suscripción a un evento usando el token firmado que se incluye en el enlace de baja de los correos de notificación.

**Autenticación:** No requerida (público).

**Body (JSON):**
```json
{
  "token": "abc123def456..."
}
```

El token se genera con `django.core.signing` usando `UNSUBSCRIBE_TOKEN_SALT` y contiene el `sid` (ID de la suscripción). El servicio valida la firma con `read_unsubscribe_token(token)`; si es inválida o expirada, responde **400 Bad Request**.

**Respuesta (200):**
```json
{
  "detail": "Te desuscribiste correctamente de este evento.",
  "event_name": "Charla de Ingeniería",
  "already": false
}
```

**Respuesta si la suscripción ya fue cancelada (200):**
```json
{
  "detail": "Esta suscripción ya había sido cancelada.",
  "event_name": null,
  "already": true
}
```

**Respuesta si el token es inválido (400):**
```json
{
  "detail": "El enlace de desuscripción no es válido o está incompleto."
}
```

---

## Estados y categorías

| Estado | Código | Descripción |
|--------|--------|-------------|
| Programado | `PRO` | Evento por realizarse |
| En Curso | `ECU` | Evento en ejecución |
| Finalizado | `FIN` | Evento terminado |
| Cancelado | `CAN` | Evento cancelado |

| Categoría | Código | Descripción |
|-----------|--------|-------------|
| Académico | `ACA` | Actividad académica |
| Cultural | `CUL` | Actividad cultural |
| Deportivo | `DEP` | Actividad deportiva |
| Asamblea | `ASA` | Asamblea |
| Parche | `PAR` | Recreativo |
| Otro | `OTR` | Otro |

---

## Cambios de estado automáticos

Las dos instancias HTTP programan en la base lógica Redis 0 el inicio y el fin de cada evento publicado. Por cada momento futuro escriben una clave cuyo tiempo de vida es el tiempo que falta para esa fecha. Un único proceso `events-worker` escucha el canal `__keyevent@0__:expired`, cambia el estado y notifica a los suscriptores mediante RabbitMQ.

| Clave | Expira en | Efecto al expirar |
|-------|-----------|-------------------|
| `evt:start:{id}` | `datetime_start` | `PRO` → `ECU` si el evento sigue publicado y no ha terminado. Notificación `event.started`. |
| `evt:end:{id}` | `datetime_end` | `PRO` o `ECU` → `FIN` si el evento sigue publicado. Notificación `event.finished`. |

Las claves se reemplazan de forma atómica después de crear, editar o publicar un evento. Para evitar que callbacks concurrentes de las dos réplicas apliquen fechas antiguas, el scheduler relee la fila con `SELECT FOR UPDATE` y actualiza Redis dentro de una transacción. Si el evento se cancela, se borra o deja de estar publicado, las claves se eliminan. Si al expirar una clave el evento ya no cumple la condición, no se aplica ningún cambio.

Al iniciar y cada vez que se reconecta, el worker actualiza los eventos cuyo inicio o fin ya pasó y reprograma las claves pendientes. También repite esa reconciliación cada 30 segundos para recuperar expiraciones perdidas. Si Redis no responde, el listener reintenta la conexión cada cinco segundos. Las instancias HTTP siguen atendiendo lecturas y registran los fallos de programación para que la reconciliación pueda reparar las claves.

`events-migrate` depende de PostgreSQL, pero no de Redis. Ambas instancias y el worker esperan a que finalicen las migraciones y a que Redis esté saludable. Las réplicas mantienen `ENABLE_BACKGROUND_TASKS=0`; el comando `run_event_state_worker` inicia explícitamente el listener en el único worker.

| Variable | Valor en Docker Compose | Descripción |
|----------|-------------------------|-------------|
| `REDIS_URL` | `redis://redis:6379/0` | Conexión a Redis. Events usa la base de datos lógica `0`. |
| `ENABLE_BACKGROUND_TASKS` | `0` | Desactiva hilos de fondo en las réplicas HTTP. El listener único lo inicia el comando del worker. |
