# Laboratorio 4 — Seguridad: Web Application Firewall en el API Gateway de NexoPlay

**Curso:** Arquitectura de Software · 2026-II · Universidad Nacional de Colombia
**Pull Request:** https://github.com/unal-sw-arch/swarch-2026ii/pull/30

---

## 1. Información del equipo

| Campo | Valor |
| --- | --- |
| Equipo | **Grupo F — NexoPlay** |
| Proyecto | NexoPlay: plataforma de video bajo demanda con microservicios (`MICROSERVICES-ARQUISOFT-MVP1`) |
| Patrón seleccionado | **Opción D — Web Application Firewall (WAF)** |
| Táctica de seguridad | **Detectar** (detección de ataques por tasa anómala) y **resistir** (limitar el acceso: bloqueo temporal del origen) |

| Integrante (nombre completo) |
| --- |
| Cristian Steven Motta Ojeda |
| Juan Jose Martin |
| Camilo Andrés Medina Sánchez |
| Nicolas Andrés Bolaños Fernandez |

---

## 2. Vista arquitectónica (C&C actualizada)

![C&C View con el WAF integrado en el API Gateway](media/cc-waf-view.png)

Fuente editable: [`media/cc-waf-view.svg`](media/cc-waf-view.svg). La vista completa del sistema sigue en [`media/cyc.jpeg`](../media/cyc.jpeg); esta vista amplía el API Gateway y las zonas de confianza que afecta el patrón.

**Elementos reales y relaciones**

| Elemento | Zona (red Docker) | Papel en el patrón |
| --- | --- | --- |
| Usuario legítimo / Cliente abusivo | Red no confiable (host) | Originan tráfico HTTP hacia `:6767`. El abusivo es la **fuente** del escenario. |
| Frontend (`frontend`, :8080) | `public-zone` | Consume la API del Gateway desde el navegador. |
| **API Gateway (`api-gateway`, :6767)** | `public-zone` + `internal-app-zone` | Único punto de entrada HTTP a los servicios de negocio. **Aquí se integra el WAF.** |
| **WAF Rate Filter** (`rateLimiter.js`, `wafConfig.js`) — *nuevo* | dentro del Gateway | Inspecciona cada solicitud por IP de origen TCP y la admite, bloquea (`429`) o rechaza por capacidad (`503`) **antes** de la verificación JWT y del proxy. |
| **Resource Monitor** (`resourceMonitor.js`) — *nuevo* | dentro del Gateway | Mide CPU y memoria RSS del proceso cada segundo y emite alertas por nivel. |
| **Request Metrics** (`requestMetrics.js`) — *nuevo* | dentro del Gateway | Cuenta solicitudes completadas, exitosas, bloqueadas y latencias; se expone en `/health`. |
| Auth, Processing, Recommendation, Interactions | `internal-app-zone` (`internal: true`) | Servicios aguas abajo. Solo reciben tráfico **admitido** por el WAF. Recommendation es el **artefacto** probado. |
| Bases de datos (PostgreSQL, MinIO, Qdrant, MongoDB, Redis) | `restricted-data-zone` (`internal: true`) | Protegidas indirectamente: la carga abusiva bloqueada no genera consultas. |

**Cambios introducidos por el patrón**

1. El conector *cliente → Gateway* pasa por un filtro de inspección: el pipeline del Gateway es ahora `Request Metrics → CORS → WAF → JWT → Proxy`.
2. Nuevo conector de salida *WAF → cliente* con `429 Too Many Requests` + `Retry-After` (o `503` si la tabla de IP está llena).
3. Nuevo conector de observabilidad: registros JSON (`WAF_ALERT`, `WAF_RESOURCE_*`, `REQUEST_*`) y métricas en `GET /health`.
4. `compose.yaml` limita el contenedor del Gateway con `cpus` y `mem_limit` derivados de los mismos presupuestos que vigila el monitor.

---

## 3. Descripción del patrón y táctica

**Rol.** Un WAF inspecciona solicitudes HTTP en el punto de entrada y aplica reglas de seguridad explícitas antes de que lleguen a la lógica de negocio. En NexoPlay se implementó como **WAF embebido en el API Gateway** (middleware de Express), no como producto externo: el Gateway ya es el único punto por el que el navegador llega a Auth, Processing, Recommendation e Interactions, así que es el lugar natural para filtrar.

**Regla implementada.** Una regla de **tasa por origen**: ventana fija de 10 s con cuota de 30 solicitudes por IP. Al superarla, la IP queda bloqueada 10 s y cada solicitud recibe `429` con `Retry-After`. La regla se configura por variables de entorno y se valida al arrancar.

**Por qué este patrón para nuestro proyecto.** Las rutas públicas (`/api/recommendations` acepta usuarios anónimos, `/auth` es pública) desencadenan consultas a Qdrant y PostgreSQL. Un único cliente automatizado puede degradar el catálogo para todos los usuarios sin necesidad de credenciales. El WAF detecta ese patrón y lo corta en el borde. Un *Secure Channel* no lo resolvería (cifra pero no filtra) y la *Network Segmentation* ya existe (zonas `internal: true`) pero no limita el abuso de una ruta pública legítima.

**Beneficio esperado.** Las solicitudes en exceso de un origen no consumen recursos de los servicios internos ni de las bases de datos; los demás usuarios mantienen su tasa de éxito y su latencia; cada detección queda registrada con evidencia de recursos.

**Trade-offs arquitectónicos**

| Ventaja | Costo / riesgo |
| --- | --- |
| Sin componentes nuevos que desplegar: se reutiliza el Gateway. | El Gateway concentra más responsabilidad; sigue siendo **punto único de falla** (1 réplica). |
| Bloqueo antes de JWT y proxy: lo bloqueado nunca llega aguas abajo. | El estado (contadores) vive **en memoria**: se pierde al reiniciar y no se comparte entre réplicas. |
| Identidad por IP TCP: no se puede evadir con `X-Forwarded-For`. | Usuarios detrás del mismo NAT comparten cuota → **riesgo de falsos positivos**. |
| Configuración validada (*fail-closed*). | Umbrales calibrados para el perfil de laboratorio; deben ajustarse con tráfico real. |
| Ligero (≈12 % de 1 núcleo con 100 req/s de ataque). | No inspecciona contenido (SQLi, XSS): **no** es un WAF de firmas como ModSecurity/OWASP CRS. |

---

## 4. Escenario de calidad (seguridad)

| Elemento | Valor |
| --- | --- |
| **Fuente** | Un cliente externo no confiable (script o bot) desde **una sola dirección IP**, con o sin token. |
| **Estímulo** | Envía una ráfaga de solicitudes HTTP a la ruta pública `GET /api/recommendations` a **100 req/s durante 10 s**, muy por encima de la cuota legítima (30 solicitudes / 10 s). |
| **Artefacto** | **API Gateway** (`api-gateway`, puerto 6767) y, detrás de él, **Recommendation Service** (catálogo/recomendaciones). |
| **Entorno** | Operación normal: Gateway expuesto directamente, una réplica, configuración por defecto, y usuarios legítimos consultando el catálogo **al mismo tiempo** (2 req/s desde otra IP). |
| **Respuesta** | El WAF detecta la tasa excesiva, **registra `WAF_ALERT`** con la IP y una muestra de recursos, **bloquea la IP 10 s** respondiendo `429` + `Retry-After` sin reenviar al servicio interno, y **sigue atendiendo** al tráfico legítimo. |
| **Medida de respuesta** | (1) **≥ 95 %** de las solicitudes legítimas responden `200` con JSON válido en **≤ 1000 ms**, antes y durante el ataque. (2) Las solicitudes del atacante admitidas no superan la cota `cuota × (1 + ⌈duración/ventana⌉)` = **90**; el resto recibe `429`. (3) **100 %** de los `429` llevan `Retry-After` válido. (4) **0** solicitudes bloqueadas llegan al servicio interno. (5) Al menos **1** `WAF_ALERT` registrada. (6) CPU y memoria del Gateway **por debajo del umbral crítico** (95 % CPU / 90 % memoria del presupuesto). |

**Justificación.** El escenario ataca un recurso real y público del proyecto (el catálogo anónimo), la medida es binaria y automatizable (códigos HTTP, contadores del Gateway y del servicio interno) y la respuesta corresponde exactamente a la táctica del patrón WAF: *detectar* (alerta) y *resistir* (bloqueo selectivo sin afectar a los demás).

---

## 5. Pasos de implementación

### 5.1 Prerrequisitos

- Node.js 24 (probado también con Node.js 22) y npm.
- Docker Desktop con Compose v2 (solo para el despliegue completo).
- Linux: el rango `127.0.0.0/8` está disponible. **macOS**: crear el alias de loopback para simular una segunda IP: `sudo ifconfig lo0 alias 127.0.0.2` (y `127.0.0.3` para el modo `--target`).

### 5.2 Archivos modificados o creados

Desarrollados en el repositorio de trabajo del equipo (`CamiloMedina28/MICROSERVICES-ARQUISOFT-MVP1`: PR #4 `workshop/security` y commit `79feeb6` *"Complete WAF validation, resource alerts and concurrent load checks"*). **Este Pull Request los incorpora a `g3-F-NexoPlay/` en el repositorio del curso**; todas las rutas son relativas a esa carpeta:

| Archivo | Cambio |
| --- | --- |
| `api_gateway/src/wafConfig.js` | **Nuevo.** Lectura y validación de la configuración del WAF y del monitor. |
| `api_gateway/src/rateLimiter.js` | **Nuevo/reescrito.** Regla de tasa por IP, bloqueo, tabla acotada, alertas y contadores. |
| `api_gateway/src/resourceMonitor.js` | **Nuevo.** Muestreo de CPU/RSS y alertas por nivel. |
| `api_gateway/src/requestMetrics.js` | **Nuevo.** Métricas de solicitudes y latencias. |
| `api_gateway/src/app.js` | **Nuevo.** Fábrica `createGateway()`: inserta el WAF en el pipeline antes de JWT y del proxy; amplía `/health`. |
| `api_gateway/src/index.js` | Arranque y apagado ordenado usando `createGateway()`. |
| `api_gateway/src/*.test.js` | 14 pruebas automatizadas (unitarias e integración HTTP). |
| `api_gateway/scripts/validate-waf.js`, `scenario.js`, `http.js`, `validation-gateway.js` | Ensayo reproducible del escenario con conexiones TCP reales y generación de informe. |
| `compose.yaml` | Variables del WAF para `api-gateway`, `cpus` y `mem_limit`; redes `public-zone`, `internal-app-zone` y `restricted-data-zone` (refactor de redes del taller de seguridad). |
| `.env.example` | Valores por defecto documentados del WAF (sin secretos reales). |

Documentación y evidencia (también en este PR):

| Archivo | Contenido |
| --- | --- |
| `lab04_security/README.md` | Esta guía técnica. |
| `lab04_security/media/cc-waf-view.svg` / `.png` | Vista C&C actualizada. |
| `lab04_security/scripts/compare-before-after.mjs` | Comparación antes/después con la misma carga. |
| `lab04_security/evidence/*` | Informe, logs y trazas de las ejecuciones. |

### 5.3 Puesta en marcha

```bash
# 1. Clonar el repositorio del curso y usar la rama de este PR
git clone https://github.com/unal-sw-arch/swarch-2026ii.git
cd swarch-2026ii
git switch g3-F/lab04-waf
cd g3-F-NexoPlay

# 2. Entorno privado (no se versiona). Cambiar los valores de ejemplo.
cp .env.example .env
#    Variables del WAF (valores por defecto):
#    RATE_LIMIT_WINDOW_MS=10000  RATE_LIMIT_MAX_REQUESTS=30
#    RATE_LIMIT_BLOCK_MS=10000   RATE_LIMIT_MAX_CLIENTS=10000

# 3a. Pruebas y ensayo aislado del Gateway (no requiere Docker)
cd api_gateway
npm ci
npm test
npm run validate:waf            # informe en ../artifacts/waf/

# 3b. Despliegue completo (requiere descargar el modelo de embeddings; ver README raíz)
cd ..
docker compose up -d --build
curl -s http://localhost:6767/health
```

### 5.4 Decisiones de diseño reproducibles

1. **WAF embebido en lugar de proxy externo** (Nginx + ModSecurity): evita otro salto de red y otro contenedor en un despliegue de un solo host; el Gateway ya era el único punto de entrada.
2. **Identidad = IP del socket TCP.** No se confía en `X-Forwarded-For` porque no hay proxy de confianza delante. Si se añade uno, hay que configurar explícitamente la confianza en ese intermediario.
3. **Orden del pipeline:** métricas → CORS → **WAF** → descarte de `OPTIONS` → JWT → proxy. Así los *preflight* también cuentan y una ráfaga con tokens inválidos no obliga a verificar firmas.
4. **Ventana fija con bloqueo**, no *sliding window*: es simple, predecible y suficiente para el perfil. El bloqueo no se extiende con nuevas solicitudes, para que el cliente pueda recuperarse.
5. **Tabla de clientes acotada** (10 000 IP) con limpieza periódica: evita que un ataque con muchas IP agote la memoria del Gateway; si se llena, los orígenes nuevos reciben `503` y los conocidos conservan su cuota.
6. **Fail-closed:** valores no numéricos, vacíos o fuera de rango detienen el arranque antes de abrir el puerto.

---

## 6. Código y configuración relevantes

**Inserción del WAF en el pipeline** — `api_gateway/src/app.js`

```js
app.use(metrics.middleware);
// Preflights receive CORS headers, but cannot bypass inspection or logging.
app.use(cors({ origin: env.FRONTEND_ORIGIN, preflightContinue: true }));
app.use(limiter);                       // ← WAF: antes de JWT y del proxy
app.use((req, res, next) => req.method === "OPTIONS" ? res.sendStatus(204) : next());
```
El limitador se registra antes de `requireAuth` y de `createProxyMiddleware`; una solicitud bloqueada termina aquí y nunca se reenvía.

**Identidad del cliente** — `api_gateway/src/rateLimiter.js`

```js
// Only the TCP peer determines identity. Forwarded headers are untrusted in this
// deployment, which exposes the Gateway directly and runs a single replica.
export function clientIp(req) {
  const ip = req.socket?.remoteAddress || "unknown";
  return ip.startsWith("::ffff:") ? ip.slice(7) : ip;
}
```

**Regla de detección y bloqueo** — `api_gateway/src/rateLimiter.js`

```js
client.count += 1;
if (client.count > maxRequests) {
  client.blockedUntil = timestamp + blockMs;
  counters.blocked += 1;
  counters.detections += 1;
  onAlert({ event: "WAF_ALERT", severity: "warning", ip, reason: "excessive_request_rate",
            limit: maxRequests, windowMs, blockMs, resources: options.getResources?.() ?? null, /* … */ });
  return reject(req, res, "rate_limited", 429, blockMs);   // fija Retry-After en segundos
}
```

**Validación fail-closed** — `api_gateway/src/wafConfig.js`

```js
maxRequests: numberSetting("RATE_LIMIT_MAX_REQUESTS",
  options.maxRequests ?? env.RATE_LIMIT_MAX_REQUESTS ?? 30),
// numberSetting() lanza RangeError si el valor no es entero positivo → el Gateway no arranca
```

**Despliegue** — `compose.yaml` (servicio `api-gateway`)

```yaml
api-gateway:
  cpus: ${WAF_CPU_CORES:-1}
  mem_limit: ${WAF_MEMORY_BUDGET_MB:-512}m
  ports:
    - "${API_GATEWAY_HOST_PORT:-6767}:6767"
  environment:
    JWT_SECRET: ${JWT_SECRET}            # viene de .env, nunca del repositorio
    RATE_LIMIT_WINDOW_MS: ${RATE_LIMIT_WINDOW_MS:-10000}
    RATE_LIMIT_MAX_REQUESTS: ${RATE_LIMIT_MAX_REQUESTS:-30}
    RATE_LIMIT_BLOCK_MS: ${RATE_LIMIT_BLOCK_MS:-10000}
    RATE_LIMIT_MAX_CLIENTS: ${RATE_LIMIT_MAX_CLIENTS:-10000}
  networks: [public-zone, internal-app-zone]
```

Los secretos (`JWT_SECRET`, contraseñas de bases de datos, credenciales de Google) se leen de `.env`, que está excluido de Git. `.env.example` solo contiene valores de ejemplo.

---

## 7. Verificación y resultados

Todas las ejecuciones se hicieron en un entorno local controlado (Linux x64, Node.js 22.23.5), contra el propio código del proyecto y sin tocar sistemas públicos. La evidencia completa está en [`evidence/`](evidence/).

### 7.1 Línea base (antes del patrón)

Se ejecutó el Gateway **sin el WAF** (commit `62083a6` del repositorio del equipo, cuyo `api_gateway/src/index.js` es idéntico al que está hoy en `main` del repositorio del curso) con el mismo catálogo de prueba y **la misma carga** que después: 2 req/s legítimas desde `127.0.0.1` y 100 req/s desde `127.0.0.2` durante 10 s.

```bash
# Desde la raíz de swarch-2026ii: versión sin WAF (main) en una carpeta aparte
git worktree add ../pre-waf main && (cd ../pre-waf/g3-F-NexoPlay/api_gateway && npm ci)
cd g3-F-NexoPlay && (cd api_gateway && npm ci)
node lab04_security/scripts/compare-before-after.mjs ../../pre-waf/g3-F-NexoPlay/api_gateway "ANTES"
node lab04_security/scripts/compare-before-after.mjs api_gateway "DESPUÉS"
```

### 7.2 Comparación antes / después

| Métrica (10 s, misma carga) | **Antes** (`62083a6`) | **Después** (`79feeb6`) |
| --- | --- | --- |
| Solicitudes legítimas → `200` | 19 / 19 | 19 / 19 |
| Solicitudes del atacante → `200` | **981** / 981 | **30** / 981 |
| Solicitudes del atacante → `429` | 0 | **951** |
| Solicitudes del atacante que **llegaron al servicio interno** | **981** | **30** |
| `WAF_ALERT` registradas | 0 | 1 |

Fuente: [`evidence/baseline-before-62083a6.json`](evidence/baseline-before-62083a6.json) y [`evidence/after-79feeb6.json`](evidence/after-79feeb6.json).

**Interpretación:** sin el patrón, todo el tráfico abusivo atravesaba el Gateway y llegaba al Recommendation Service (exposición confirmada). Con el WAF, solo pasa la cuota (30); las 951 solicitudes restantes, es decir, todo el exceso (97 % del tráfico del atacante), se cortan en el borde, mientras el usuario legítimo no nota diferencia.

### 7.3 Prueba positiva y prueba de amenaza (traza manual)

Archivo: [`evidence/manual-curl-trace.txt`](evidence/manual-curl-trace.txt)

```text
# Positiva: un usuario legítimo consulta el catálogo
$ curl -s -o /dev/null -w "%{http_code}\n" --interface 127.0.0.1 http://127.0.0.1:6767/api/recommendations
200

# Amenaza: 35 solicitudes seguidas desde una sola IP
$ for i in $(seq 1 35); do curl -s -o /dev/null -w "%{http_code} " --interface 127.0.0.2 http://127.0.0.1:6767/api/recommendations; done
200 200 … (30 veces) … 200 429 429 429 429 429

$ curl -si --interface 127.0.0.2 http://127.0.0.1:6767/api/recommendations
HTTP/1.1 429 Too Many Requests
Retry-After: 10
Content-Type: application/json; charset=utf-8
{"error":"Too many requests"}

# Evasión: falsificar X-Forwarded-For no cambia la identidad
$ curl -s -o /dev/null -w "%{http_code}\n" --interface 127.0.0.2 -H "X-Forwarded-For: 10.9.9.9" http://127.0.0.1:6767/api/recommendations
429

# El usuario legítimo sigue siendo atendido durante el bloqueo
$ curl -s -o /dev/null -w "%{http_code}\n" --interface 127.0.0.1 http://127.0.0.1:6767/api/recommendations
200
```

Registro emitido por el Gateway en la detección:

```json
{
  "event": "WAF_ALERT", "severity": "warning", "ip": "127.0.0.2",
  "firstSeenAt": "2026-11-30T04:05:15.050Z",
  "detectedAt":  "2026-11-30T04:05:15.245Z",
  "reason": "excessive_request_rate", "limit": 30, "windowMs": 10000, "blockMs": 10000,
  "resources": { "cpuPercent": 0.28, "rssBytes": 76316672, "memoryPercent": 14.2, "severity": "normal" }
}
```

### 7.4 Ensayo automatizado del escenario (`npm run validate:waf`)

El script levanta el Gateway real (`createGateway()`) en un proceso hijo con un catálogo de prueba, genera tráfico TCP real desde dos IP y evalúa las seis medidas del escenario. Termina con código 1 si alguna falla.

| Medida | Esperado | Observado | ¿Cumple? |
| --- | --- | --- | --- |
| Éxito legítimo en línea base (200 + JSON + ≤ 1000 ms) | ≥ 95 % | **100 %** (20/20), p95 = 10,7 ms | ✅ |
| Éxito legítimo **durante el ataque** | ≥ 95 % | **100 %** (20/20), p95 = 9,4 ms | ✅ |
| Solicitudes del atacante admitidas | ≤ 90 | **30** de 1000 | ✅ |
| Solicitudes del atacante con `429` | resto | **970** | ✅ |
| `429` con `Retry-After` válido | 100 % | **970 / 970** | ✅ |
| Bloqueadas que llegaron al servicio interno | 0 | **0** (servicio recibió 30 del atacante = las admitidas) | ✅ |
| `WAF_ALERT` registradas | ≥ 1 | **1**, 299 ms después del primer paquete de la ráfaga | ✅ |
| CPU / memoria del Gateway | < 95 % / < 90 % | pico **12,4 %** CPU, **≈ 90 MiB** RSS (17,5 % de 512 MiB), 0 muestras críticas | ✅ |

```text
$ npm run validate:waf
{ "passed": true, "scope": "real-gateway-with-controlled-catalog-fixture",
  "baselineSuccessRate": 1, "attackSuccessRate": 1, "attackBlocked": 970,
  "checks": { "baselineSuccessAtLeast95Percent": true, "legitimateSuccessDuringAttackAtLeast95Percent": true,
              "excessTrafficRejected": true, "admissionBoundRespected": true, "clientBlocksMatchGateway": true,
              "validRetryAfterOnEveryBlock": true, "detectionRecorded": true, "resourceSamplesCollected": true,
              "resourcesBelowCriticalThresholds": true, "clientTableNotExhausted": true,
              "blockedTrafficNeverReachedUpstream": true, "detectionLogCollected": true } }
```

Informe completo: [`evidence/waf-report.json`](evidence/waf-report.json) · Registros del Gateway (1061 líneas JSON): [`evidence/waf-gateway.jsonl`](evidence/waf-gateway.jsonl)

### 7.5 Pruebas automatizadas

`npm test` → **14/14 pruebas aprobadas** ([`evidence/npm-test.txt`](evidence/npm-test.txt)). Cubren, entre otras: el filtrado ocurre antes del proxy y mantiene JWT/CORS; `X-Forwarded-For` no evade un bloqueo; IPv4 e IPv4 mapeada en IPv6 comparten cuota; el bloqueo dura completo aunque la ventana se reinicie; la tabla de clientes está acotada; una configuración inválida impide el arranque.

### 7.6 Limitaciones

- **Alcance de la evidencia.** El ensayo usa el código real del Gateway con un **catálogo de prueba** en lugar del Recommendation Service con PostgreSQL y Qdrant. Valida la integración HTTP del WAF, no el rendimiento del sistema completo. Para acreditar el despliegue completo hay que ejecutar `npm run validate:waf -- --target http://127.0.0.1:6767` con Compose levantado y conservar ese informe.
- **Docker Desktop y NAT.** En Docker Desktop (macOS/Windows) todas las conexiones del host pueden llegar al contenedor con la **misma IP**; entonces todos los clientes comparten cuota y el escenario no se puede diferenciar. El modo `--target` debe ejecutarse en una topología que conserve las IP de origen.
- **Una sola réplica y estado en memoria.** Reiniciar el Gateway borra contadores y bloqueos; con varias réplicas cada una contaría por separado (haría falta Redis u otro almacén compartido).
- **Ataques distribuidos.** Muchas IP con poco tráfico cada una no superan la cuota individual; la protección contra DDoS volumétrico (saturación del enlace) está fuera del alcance.
- **Falsos positivos.** Usuarios detrás de un mismo NAT institucional (p. ej., la red de la universidad) comparten IP y podrían ser bloqueados juntos. La cuota de 30/10 s debe calibrarse con el uso real del frontend.
- **Una sola regla.** El WAF no inspecciona cuerpos ni parámetros, así que no detecta inyección SQL, XSS ni *path traversal*. Que esta regla funcione **no** significa que el sistema esté protegido contra todos los ataques web.
- **Fuera del WAF.** `streaming-service` (:8082) también está publicado al host y no pasa por el Gateway, por lo que no tiene esta protección.

---

## 8. Recomendaciones

1. **Si su arquitectura tiene un proxy o balanceador delante (Nginx, Traefik, Kubernetes Ingress, Cloudflare), no identifiquen por la IP del socket.** Todo el tráfico llegaría desde la IP del proxy y un solo atacante bloquearía a todos. Configuren una lista de proxies de confianza (`app.set("trust proxy", ...)` en Express, `ProxyFix` en Flask, `ForwardedHeaderMiddleware` en ASP.NET) y lean `X-Forwarded-For` **solo** si viene de ellos. Mejor aún: apliquen la regla en el propio proxy (`limit_req_zone` en Nginx, middleware `RateLimit` en Traefik, anotaciones de rate limit en NGINX Ingress).
2. **Con más de una réplica o *autoscaling*, saquen el estado del proceso.** Contadores en memoria se multiplican por el número de réplicas. Usen un almacén compartido con operaciones atómicas (Redis con `INCR` + `EXPIRE`, o librerías como `rate-limiter-flexible`, `bucket4j` en Java o `django-ratelimit` con caché Redis).
3. **Combinen la regla de tasa con un WAF de firmas para cubrir contenido.** En Nginx/Apache usen **ModSecurity + OWASP Core Rule Set** empezando en modo *DetectionOnly*, revisen los falsos positivos durante unos días y solo después pasen a bloqueo. En la nube, AWS WAF / Azure WAF / Cloud Armor ofrecen reglas administradas equivalentes.
4. **Midan antes de fijar umbrales y prueben con tráfico legítimo simultáneo.** Obtengan la tasa real del frontend (p. ej., cuántas solicitudes genera cargar la página principal) y fijen la cuota con margen. Una prueba que solo dispara el ataque no demuestra que los usuarios normales sigan funcionando; la nuestra exige ≥ 95 % de éxito legítimo **durante** el ataque.
5. **Respondan de forma estándar y registren sin datos sensibles.** Usen `429` + `Retry-After` para que los clientes bien hechos se autorregulen, y registren eventos estructurados (JSON) con IP, motivo y momento, pero nunca cabeceras `Authorization`, contraseñas ni cuerpos.

---

## Anexo — Reproducir la evidencia

```bash
cd api_gateway && npm ci
npm test | tee ../lab04_security/evidence/npm-test.txt
npm run validate:waf -- --output ../lab04_security/evidence/run-$(date +%Y%m%d-%H%M)
```

En macOS, antes: `sudo ifconfig lo0 alias 127.0.0.2 && sudo ifconfig lo0 alias 127.0.0.3`.
