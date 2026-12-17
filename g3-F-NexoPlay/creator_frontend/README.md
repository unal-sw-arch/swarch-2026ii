# NexoPlay Studio

Segundo componente de presentación de NexoPlay, desplegable independientemente.
Gestiona los videos del usuario autenticado: listado paginado, búsqueda por título,
filtro por estado, carga con progreso de transferencia, seguimiento del procesamiento,
edición de metadatos y eliminación con confirmación.

## Con Docker Compose

Desde la raíz del repositorio, preparar `.env` como indica el README principal.
Docker descarga e incorpora el modelo de Embeddings al construir su imagen.
Con Docker Engine y Compose iniciados:

```text
docker compose up -d --build
```

- NexoPlay: http://localhost:8080
- Studio: http://localhost:8083
- Gateway: http://localhost:6767

`STUDIO_HOST_PORT` permite cambiar el puerto de Studio. Compose lo aplica al enlace
desde NexoPlay y a CORS en el Gateway. Las URLs de los frontends son parámetros de
compilación: reconstruir sus imágenes después de cambiar los puertos.

Para actualizar un despliegue existente, después de completar los requisitos del
README principal:

```text
docker compose up -d --build auth-service processing-service api-gateway frontend creator-frontend
```

## Desarrollo local

Requiere Node.js 24. Desde `creator_frontend`, copiar `.env.example` a `.env.local`
con el editor o gestor de archivos y ejecutar:

```text
npm ci
npm run dev
```

El backend debe estar disponible por separado. `.env.local` admite:

| Variable | Valor local predeterminado |
| --- | --- |
| `VITE_API_URL` | `http://localhost:6767` |
| `VITE_STREAMING_URL` | `http://localhost:8082` |
| `VITE_FRONTEND_URL` | `http://localhost:8080` |

En el frontend de espectadores se puede definir `VITE_STUDIO_URL` para cambiar el
destino del enlace a Studio. El Gateway admite los orígenes explícitos de
`FRONTEND_ORIGIN` y `STUDIO_ORIGIN`, también como listas separadas por comas. Si se
restringe `CORS_ORIGIN` de Streaming, usar un origen común mediante proxy o permitir
el origen de Studio; Streaming permite lecturas públicas desde cualquier origen
de forma predeterminada.

## Acceso y recorrido

Se usa la misma cuenta de NexoPlay, con correo y contraseña o mediante
**Continuar con Google** (OAuth 2.0). Studio conserva una sesión propia por origen.
La expiración del token o un `401` autenticado devuelve al acceso.

El botón de Google abre `/auth/google?client=studio` en el Gateway. Auth Service
conserva el cliente y un estado aleatorio en una cookie firmada, HttpOnly y con
vigencia de diez minutos. Google vuelve al callback existente del backend; después
de verificar el estado y la identidad, Auth Service devuelve al frontend que inició
el flujo. Solo admite los destinos `FRONTEND_URL` y `STUDIO_URL`, configurados en el
servidor. Las cancelaciones y errores vuelven al acceso de esa aplicación.

Studio recibe el JWT de la aplicación en el fragmento de `/oauth/callback`, lo retira
del historial, crea la sesión y abre la pantalla solicitada antes del acceso. El
destino se conserva en sessionStorage y se limita a rutas internas de Studio. El
callback requiere un acceso iniciado en esa pestaña; no se comparten sesiones
automáticamente al pasar entre los frontends.

### Configurar Google

Completar `GOOGLE_CLIENT_ID` y `GOOGLE_CLIENT_SECRET` en el entorno privado del
proyecto. Ambas aplicaciones usan el mismo cliente de Google y el mismo callback:

```text
http://localhost:6767/auth/google/callback
```

Este URI debe estar registrado en Google Cloud y coincidir exactamente con
`GOOGLE_REDIRECT_URI`, incluido esquema, host y puerto, como indica la
[documentación de Google](https://developers.google.com/identity/protocols/oauth2/web-server).
No hace falta registrar `/oauth/callback` de Studio en Google: Google redirige al
backend y el backend devuelve a Studio. Si cambia `API_GATEWAY_HOST_PORT`, actualizar
el URI registrado. Compose configura `STUDIO_URL` con `STUDIO_HOST_PORT`.
Para ejecutar Auth Service fuera de Docker, configurar también `FRONTEND_URL`,
`STUDIO_URL`, `GOOGLE_REDIRECT_URI` y `JWT_SECRET` en su entorno.

1. Abrir Studio e iniciar sesión.
2. En **Subir video**, elegir MP4, AVI o MOV y completar sus datos.
3. Esperar la recepción del archivo; Studio abre el detalle y consulta su estado.
4. Al estar disponible, abrirlo en NexoPlay mediante **Ver en NexoPlay**.
5. Guardar cambios de título, descripción o categoría desde el detalle.
6. Eliminar un video propio mediante el diálogo de confirmación.

Al terminar el procesamiento, el video queda público, igual que en el flujo original.
El porcentaje corresponde a la transferencia del archivo; el procesamiento muestra
los estados reales, sin estimar un porcentaje. Los estados activos se consultan cada
5 segundos en detalle y cada 8 segundos en el listado; una consulta fallida requiere
usar **Reintentar** o **Actualizar**. Mantener la página abierta durante la carga.

## API de gestión

Todas estas operaciones pasan por el Gateway y requieren `Authorization: Bearer <JWT>`.

| Método | Ruta pública | Uso |
| --- | --- | --- |
| `GET` | `/api/videos?limit=20&cursor=...&status=FAILED&q=título` | Inventario privado |
| `POST` | `/api/videos` | Carga multipart |
| `GET` | `/api/videos/{id}` | Metadatos y estado propios |
| `PUT` | `/api/videos/{id}/metadata` | Editar título, descripción y categoría |
| `DELETE` | `/api/videos/{id}` | Eliminar video propio |

El listado nuevo vive en Processing Service, bajo `GET /videos`. El propietario
proviene del JWT verificado por el servicio. Devuelve `{ items, nextCursor }`, con
orden descendente por fecha e ID, límite de 1 a 100 y búsqueda literal por título
sin distinguir mayúsculas. Solo incluye videos del propietario, en cualquier estado.
Para cambiar de búsqueda o estado se inicia una nueva paginación. No usa el catálogo
público de Streaming, que solo incluye videos completados.

## Verificación

```text
# En creator_frontend
npm run lint
npm test
npm run build

# Desde la raíz, con requirements-dev.txt instalado
python -m pytest processing_service/checks/test_creator_videos.py -q

# En api_gateway
npm test

# En auth_service
npm ci
npm test
```

Las pruebas del inventario usan SQLite y un JWT de prueba; no leen datos del despliegue
ni necesitan Docker, MinIO, RabbitMQ o el modelo. Verifican aislamiento por propietario,
JWT, estados, búsqueda literal, límites y paginación con fechas iguales y nuevas cargas.
Las pruebas HTTP del Gateway comprueban CORS, rechazo de acceso anónimo y enrutamiento.
Las pruebas de interfaz usan un DOM de prueba y respuestas HTTP controladas para
comprobar acceso, filtros, paginación, edición, confirmación de eliminación, carga
multipart con progreso, recuperación de errores y seguimiento del procesamiento.
Las pruebas OAuth de Auth Service verifican los retornos a ambas aplicaciones,
cancelaciones, cookies firmadas, expiración, validación de estado, cuentas nuevas y
existentes y errores de Google. Las pruebas de interfaz cubren además el callback,
la limpieza del fragmento y la recuperación de la ruta anterior. Usan respuestas
controladas de Google; la autorización real requiere credenciales configuradas y
la interacción del usuario con Google.
No sustituyen la demostración integrada de transcodificación y reproducción con Docker.
