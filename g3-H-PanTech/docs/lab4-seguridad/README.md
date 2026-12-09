# Laboratorio 4 — Segmentación de red en Panadería Express

## 1. Información del equipo

| Campo | Valor |
| --- | --- |
| Curso | Arquitectura de Software — 2026-II |
| Equipo | G3-H — PanTech |
| Proyecto | Panadería Express (Prototipo 2) |
| Patrón seleccionado | **Network Segmentation** (segmentación de red por zonas) |
| Integrantes | Axel Gómez Moreno, Diego Fernando Waitoto Quintero, Jaime Darley Angulo Tenorio, Yeison Camilo Aparicio Aponte |

El cambio se integra sobre el despliegue real de `docker-compose.p2.yml`, no sobre una demo aislada.

## 2. Vista arquitectónica

La vista de despliegue actualizada está en:

- Diagrama fuente: [`segmentacion-red.puml`](segmentacion-red.puml)
- Imagen: [`segmentacion-red.png`](segmentacion-red.png)
- Vista de despliegue general del proyecto: [`../tiers_despliegue P2.puml`](../tiers_despliegue%20P2.puml)

![Segmentación de red de Panadería Express](segmentacion-red.png)

El diagrama muestra los flujos permitidos y denegados a nivel de zona; la tabla siguiente detalla qué contenedores pertenecen a cada red y la matriz completa servicio↔red está en [`evidencia/compose-networks.txt`](evidencia/compose-networks.txt).

### Zonas y contenedores

| Red | Tipo | Contenedores | Propósito |
| --- | --- | --- | --- |
| `edge-net` | Pública | `web-ssr`, `api-gateway` | Única zona con exposición al host y al navegador/KDS. |
| `app-net` | Privada | `api-gateway`, `identity-service`, `order-service`, `kitchen-service`, `reporting-service`, `worker` | Lógica de negocio y comunicación HTTP interna. |
| `data-net` | Privada | `postgres`, `mongodb`, `rustfs`, `identity-service`, `order-service`, `kitchen-service`, `reporting-service`, `worker`, `rustfs-init` | Persistencia relacional, documental y de objetos. Aislada de `edge-net`. |
| `cache-net` | Interna | `redis`, `api-gateway`, `identity-service`, `order-service`, `kitchen-service`, `worker` | Rate limiting, refresh tokens, idempotencia y colas de cocina. Sin salida a Internet. |
| `mq-net` | Privada | `rabbitmq`, `rabbitmq-init`, `order-service`, `kitchen-service`, `worker` | Eventos asíncronos. Aislada de `edge-net`. |

### Cambios en conectores y fronteras de confianza

- `web-ssr` deja de compartir red con la capa de datos. Solo puede resolver y conectar `api-gateway`.
- `api-gateway` conserva el acceso a los servicios de lógica y a Redis, pero **no** está en `data-net`.
- Las bases de datos, Redis y RabbitMQ quedan en redes privadas, separadas de `edge-net`. `cache-net` además es interna (`internal: true`), sin ruta por defecto a Internet.
- La única frontera pública sigue siendo `edge-net`; los puertos publicados al host no cambian.

## 3. Patrón y táctica

**Patrón:** Network Segmentation.
**Táctica principal:** *Limit access* (limitar el acceso) y *resist attacks* (resistir ataques laterales).
**Beneficio esperado:** si un contenedor de presentación o un actor externo compromete `web-ssr`, no obtiene un camino directo a PostgreSQL, MongoDB, Redis, RabbitMQ ni RustFS. El único punto de entrada a la lógica sigue siendo el API Gateway, que ya aplica autenticación JWT, permisos, rate limiting y CORS.

**Trade-offs:**

- Aumenta la complejidad operativa del Compose: hay que mantener la matriz servicio↔red.
- Un servicio nuevo debe declarar explícitamente sus redes; si se olvida, fallará al arrancar o no verá sus dependencias.
- La segmentación no reemplaza TLS, autenticación ni autorización: reduce el movimiento lateral, no cifra el tráfico.
- En Docker Compose la política vive en el host. Un atacante con privilegios de root en el host puede inspeccionar o alterar las redes; en producción se necesitaría un firewall/CNI o NetworkPolicy equivalente.

## 4. Escenario de calidad

| Elemento | Descripción |
| --- | --- |
| **Fuente** | Cliente externo no confiable o contenedor `web-ssr` comprometido. |
| **Estímulo** | Intenta una conexión TCP directa a `postgres:5432`, `mongodb:27017`, `redis:6379`, `rabbitmq:5672` o `rustfs:9000` desde la zona pública. |
| **Artefacto** | Capa de datos y mensajería de Panadería Express (`data-net`, `cache-net`, `mq-net`) y el contenedor `web-ssr`. |
| **Entorno** | Operación normal del stack de Prototipo 2 en Docker Compose, con `web-ssr` y `api-gateway` publicados. |
| **Respuesta** | La segmentación impide la resolución/conexión directa desde `web-ssr`; el tráfico legítimo sigue pasando por `api-gateway` y por los servicios autorizados. |
| **Medida de respuesta** | **0 de 5** intentos directos desde `web-ssr` a datos/mensajería tienen éxito (antes: **5 de 5**), y las rutas legítimas `web-ssr → api-gateway` y `api-gateway → servicios` siguen respondiendo con HTTP 200. |

**Justificación del patrón:** el riesgo medido es el acceso lateral desde la capa de presentación a activos de datos. La segmentación es la táctica que ataca directamente ese movimiento lateral, sin exigir reescribir la aplicación ni duplicar la autenticación que ya existe en el gateway. Un WAF o un canal TLS no impedirían que `web-ssr` alcanzara `postgres` si la red siguiera plana.

## 5. Pasos de implementación

### Prerrequisitos

- Docker Desktop con Docker Compose v2 o superior.
- Copiar `.env.p2.example` a `.env.p2` si se van a cambiar credenciales o puertos locales.
- Ejecutar desde `g3-H-PanTech/`.

### Archivos modificados

| Archivo | Cambio |
| --- | --- |
| `docker-compose.p2.yml` | Se reemplazó la red única `panaderia-net` por cinco redes por zona y se asignó cada servicio a las redes que realmente necesita. |
| `.env.p2.example` | Se eliminó `NETWORK_NAME`; las redes se derivan del nombre del proyecto Compose para evitar colisiones entre entornos. |
| `kitchen-service/tests/smoke/docker-compose.smoke.yml` | El override de smoke usa `cache-net`. |
| `kitchen-service/tests/smoke/run-smoke.ps1` | Ya no fija `NETWORK_NAME`. |
| `kitchen-service/tests/load/run-load.ps1` | Ya no fija `NETWORK_NAME`. |
| `scripts/lab4/verify-segmentation.ps1` | Script reproducible de verificación para los modos `baseline` y `segmented`. |
| `scripts/lab4/build-evidence-pdf.ps1` | Genera el PDF de evidencia desde los logs reales usando Edge o Chrome en modo headless. |
| `docs/lab4-seguridad/` | Diagrama, guía, PDF y evidencias de este laboratorio. |

### Levantar el stack segmentado

```bash
cd g3-H-PanTech
docker compose -p panaderia-p2 -f docker-compose.p2.yml --env-file .env.p2 up -d --build
```

### Ejecutar la verificación

```powershell
powershell -NoProfile -ExecutionPolicy Bypass `
  -File .\scripts\lab4\verify-segmentation.ps1 -Mode segmented
```

### Reproducir el baseline (red plana)

El baseline se toma con el Compose anterior a este cambio (`origin/main`), sin editar el repositorio:

```powershell
git show origin/main:g3-H-PanTech/docker-compose.p2.yml |
  Set-Content -Encoding utf8 "$env:TEMP\panaderia-lab4-baseline-compose.yml"

docker compose -p panaderia-lab4-baseline `
  --project-directory "F:\swarch-2026ii\g3-H-PanTech" `
  -f "$env:TEMP\panaderia-lab4-baseline-compose.yml" `
  --env-file .env.p2.example `
  up -d --no-deps postgres mongodb redis rabbitmq rustfs rustfs-perms web-ssr

powershell -NoProfile -ExecutionPolicy Bypass `
  -File .\scripts\lab4\verify-segmentation.ps1 -Mode baseline
```

> El baseline levanta los datos y `web-ssr` sobre la red plana `panaderia-net`. No requiere el gateway porque lo que se mide es la exposición desde presentación hacia datos.

## 6. Código y configuración relevante

### 6.1 Redes por zona (`docker-compose.p2.yml`)

```yaml
networks:
  edge-net:
    driver: bridge
  app-net:
    driver: bridge
  data-net:
    driver: bridge
  cache-net:
    driver: bridge
    internal: true
  mq-net:
    driver: bridge
```

`data-net` y `mq-net` no se marcan `internal: true` porque RustFS y la consola de RabbitMQ publican puertos al host; aun así están aisladas de `edge-net`.

### 6.2 Presentación aislada de datos

```yaml
  web-ssr:
    # ...
    networks:
      - edge-net
```

`web-ssr` no pertenece a `data-net`, `cache-net` ni `mq-net`, por lo que Docker DNS no resuelve esos nombres desde ese contenedor.

### 6.3 Borde sin acceso directo a datos

```yaml
  api-gateway:
    # ...
    networks:
      - edge-net
      - app-net
      - cache-net
```

El gateway puede hablar con los servicios y con Redis para el rate limiting, pero no con PostgreSQL, MongoDB, RabbitMQ ni RustFS.

### 6.4 Servicios con acceso mínimo

```yaml
  order-service:
    networks:
      - app-net
      - data-net
      - cache-net
      - mq-net

  reporting-service:
    networks:
      - app-net
      - data-net

  worker:
    networks:
      - app-net
      - data-net
      - cache-net
      - mq-net
```

### 6.5 Redes internas frente a redes privadas

`cache-net` usa `internal: true` porque Redis no necesita publicar puertos ni salir a Internet. `data-net` y `mq-net` **no** usan `internal: true` para no romper los puertos publicados de RustFS (`9000/9001`) y de la consola de RabbitMQ (`15672`). Aun así, `web-ssr` no pertenece a esas redes, por lo que la frontera que exige el escenario se mantiene: la presentación no puede alcanzar datos ni mensajería.

Matriz completa servicio↔red generada con `docker compose config`: [`evidencia/compose-networks.txt`](evidencia/compose-networks.txt).

## 7. Verificación y resultados

### 7.1 Baseline (red plana, antes del cambio)

Evidencia completa: [`evidencia/baseline.txt`](evidencia/baseline.txt).

| Prueba desde `web-ssr` | Resultado esperado | Resultado observado |
| --- | --- | --- |
| `postgres:5432` | Abierto | `OPEN` |
| `mongodb:27017` | Abierto | `OPEN` |
| `redis:6379` | Abierto | `OPEN` |
| `rabbitmq:5672` | Abierto | `OPEN` |
| `rustfs:9000` | Abierto | `OPEN` |

**Resultado:** 5 de 5 servicios de datos/mensajería alcanzables desde la capa de presentación. La red plana `panaderia-net` permitía movimiento lateral directo.

### 7.2 Después del cambio (segmentado)

Evidencia completa: [`evidencia/after.txt`](evidencia/after.txt).

| Prueba desde `web-ssr` | Resultado esperado | Resultado observado |
| --- | --- | --- |
| `postgres:5432` | Denegado | `TIMEOUT` (sin resolución/ruta) |
| `mongodb:27017` | Denegado | `TIMEOUT` (sin resolución/ruta) |
| `redis:6379` | Denegado | `TIMEOUT` (sin resolución/ruta) |
| `rabbitmq:5672` | Denegado | `TIMEOUT` (sin resolución/ruta) |
| `rustfs:9000` | Denegado | `TIMEOUT` (sin resolución/ruta) |

**Resultado:** **0 de 5** servicios de datos/mensajería alcanzables desde `web-ssr`. El contenedor quedó únicamente en `edge-net`; Docker DNS no resuelve los nombres de las otras zonas y las conexiones no se establecen.

### 7.3 Rutas legítimas

| Prueba | Resultado esperado | Resultado observado |
| --- | --- | --- |
| `web-ssr → api-gateway:8080/health` | HTTP 200 | `HTTP_OK` |
| `api-gateway → kitchen-service:8001/health` | HTTP 200 | `HTTP_OK` |
| `api-gateway → identity-service:8002/health` | HTTP 200 | No ejecutado en esta corrida (`SKIP`) |
| `api-gateway → order-service:8000/health` | HTTP 200 | No ejecutado en esta corrida (`SKIP`) |
| `api-gateway → reporting-service:8003/health` | HTTP 200 | No ejecutado en esta corrida (`SKIP`) |

El script comprueba automáticamente cada ruta si el servicio correspondiente está levantado. En esta corrida se validaron el borde (`web-ssr → gateway`) y una ruta representativa de lógica (`gateway → kitchen`), además de los cinco almacenes desde el lado de la denegación.

### 7.4 Comandos reproducibles

```powershell
# Inspección de redes reales de cada contenedor
docker inspect -f '{{json .NetworkSettings.Networks}}' panaderia-p2-web-ssr
docker inspect -f '{{json .NetworkSettings.Networks}}' panaderia-p2-api-gateway

# Prueba TCP directa desde web-ssr (Node está disponible en la imagen)
docker exec panaderia-p2-web-ssr node -e "const net=require('net');const s=net.connect({host:'postgres',port:5432});s.on('connect',()=>{console.log('OPEN');process.exit(0)});s.on('error',e=>{console.log('DENIED:'+e.code);process.exit(0)});"

# Ruta legítima de borde
docker exec panaderia-p2-web-ssr wget -qO- http://api-gateway:8080/health

# Regenerar el PDF de evidencia (requiere Edge o Chrome)
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\lab4\build-evidence-pdf.ps1
```

El paquete listo para Google Classroom está en [`evidencia/lab4-segmentacion-red.pdf`](evidencia/lab4-segmentacion-red.pdf). Incluye el diagrama, la matriz de redes, el baseline, la corrida segmentada y los comandos de reproducción.

### 7.5 Limitaciones observadas

- La segmentación es a nivel de Docker Compose; no sustituye un firewall perimetral ni TLS.
- `internal: true` bloquea la salida a Internet y también los puertos publicados al host. Por eso solo se aplicó a `cache-net`; `data-net` y `mq-net` quedan privadas respecto de `edge-net`, pero conservan el acceso al host que necesitan RustFS y la consola de RabbitMQ. Aislarlas también del exterior requeriría una red DMZ dedicada para los puertos publicados.
- Los contenedores con nombre fijo (`container_name`) no permiten ejecutar dos copias del stack a la vez; para el baseline se usó el mismo nombre y se bajó antes de levantar el stack segmentado.
- La imagen de `reporting-service` depende de `mcr.microsoft.com`. En la red de ejecución de esta evidencia ese registro no fue accesible, por lo que `reporting-service` no se levantó y las pruebas `gateway → reporting-service` se omiten automáticamente.
- En la corrida de evidencia se levantaron `web-ssr`, `api-gateway`, `kitchen-service`, PostgreSQL, MongoDB, Redis, RabbitMQ y RustFS. `identity-service`, `order-service` y `worker` no se levantaron en esa corrida; el script omite sus pruebas y las ejecutará cuando estén disponibles. La matriz de redes de los cuatro servicios sí quedó validada con `docker compose config`.
- El host sigue pudiendo inspeccionar las redes con privilegios de Docker; la protección es contra el movimiento lateral entre contenedores, no contra un host comprometido.

## 8. Recomendaciones

1. **Para un stack basado en Kubernetes:** no basta con separar namespaces. Definir `NetworkPolicy` por defecto en modo *deny-all* y abrir únicamente los flujos permitidos (por ejemplo, `web-ssr → api-gateway`, `api-gateway → servicios`, `servicios → postgres`). Verificar que el CNI realmente aplique las políticas; una NetworkPolicy sin plugin que la soporte da una falsa sensación de seguridad.
2. **Para un stack con TLS o service mesh:** combinar la segmentación con mTLS entre servicios (Istio, Linkerd o certificados propios). La segmentación limita *quién puede hablar con quién*; mTLS garantiza *quién es realmente el otro extremo* y cifra el tránsito. También conviene activar `COOKIE_SECURE=true` cuando el borde tenga HTTPS.
3. **Para cualquier equipo:** automatizar la verificación en CI. Un test que falle si `web-ssr` vuelve a quedar en `data-net` evita que una futura edición del Compose reintroduzca la red plana. El script `verify-segmentation.ps1` puede adaptarse a un job de CI con Docker.
