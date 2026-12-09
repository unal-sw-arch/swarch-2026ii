# Laboratorio 5, escenario 2: throttling de recomendaciones

Implementación en `feature/lab05-recommendations-throttling`. Referencia inicial
de `main`: **c4a912d48f05ee4ad9e0e95e9663f9c5065e74f4** (también en
`baseline.json`). Before se mide con el código de `main` y after con esta rama,
con el mismo plan JMeter. El análisis está en
[`performance_lab05_throttling`](../performance_lab05_throttling/README.md) y la
evidencia funcional y sus límites en [VALIDATION.md](VALIDATION.md).

## 1. Equipo

| | |
| --- | --- |
| Equipo | Grupo F |
| Integrantes | Cristian Steven Motta Ojeda; Juan José Martin Vargas; Camilo Andrés Medina Sánchez; Nicolás Andrés Bolaños Fernández |
| Proyecto | NexoPlay, plataforma de video bajo demanda |
| Patrón seleccionado | **Throttling** (táctica: Manage Work Requests, con Bound Queue Sizes) |
| Pull Request | https://github.com/unal-sw-arch/swarch-2026ii/pull/36 |

## 2. Vista arquitectónica (C&C)

Funcionalidad real medida: un usuario autenticado abre el catálogo y el
frontend pide su fila personalizada "For you":

`Frontend → API Gateway (JWT) → Recommendation Service → Qdrant (perfil + similitud) → Metadata DB (PostgreSQL)`

No hay escrituras en base de datos: es una lectura autenticada. El catálogo
general se carga aparte desde Streaming y no forma parte de esta ruta.

Before, código real de `main`:

```mermaid
flowchart LR
    F[Frontend] -->|"HTTP GET /api/recommendations<br/>Bearer JWT"| G["API Gateway :6767<br/>rate limiter por IP"]
    G -->|"HTTP, todo lo que llega"| R[Recommendation Service :8088]
    R -->|"HTTP REST x2"| Q[(Qdrant<br/>user_embeddings<br/>video_embeddings)]
    R -->|"db connection, pool pg 10"| P[(Metadata DB<br/>PostgreSQL)]
    F -->|"HTTP catálogo general"| S[Streaming Service]
```

After, en esta rama:

```mermaid
flowchart LR
    F[Frontend] -->|"HTTP GET /api/recommendations<br/>Bearer JWT"| G["API Gateway :6767<br/>rate limiter por IP"]
    G --> T{{"THROTTLE (punto de control)<br/>token bucket 300 req/s, ráfaga 50<br/>máx. 64 en curso"}}
    T -->|"admitida"| R["Recommendation Service :8088<br/>(servicio controlado, 1 CPU)"]
    T -->|"exceso"| X["429 Too Many Requests<br/>Retry-After: 2"]
    R -->|"HTTP REST x2"| Q[(Qdrant)]
    R -->|"db connection"| P[(Metadata DB)]
    F -->|"HTTP catálogo general"| S[Streaming Service]
    X -.->|"el frontend muestra el catálogo general<br/>y 'Recommendations are temporarily unavailable'"| F
```

| Elemento | Before | After |
| --- | --- | --- |
| API Gateway | Proxy a Recommendation sin límite global | Throttle solo en `/api/recommendations`, después del JWT y antes del proxy |
| Recommendation Service | Sin límite de CPU en `compose.yaml` (en la medición, 1 CPU por overlay para igualar) | `cpus: 1` en `compose.yaml` |
| Conector Gateway → Recommendation | Recibe todo el tráfico | Recibe como máximo 300 req/s y 64 peticiones en curso |
| Infraestructura nueva | — | Ninguna: es un middleware en el proceso del Gateway, sin un salto de red adicional |

**Corrección del diagrama general.** El diagrama C&C del README principal muestra
Recommendation ↔ Processing por HTTP y no muestra Recommendation → Metadata DB.
En el código esa conexión HTTP no existe en ninguna dirección, y Recommendation
consulta PostgreSQL directamente (`recommendation_service/src/config/postgres.js`,
`repositories/video-metadata.repository.js`). Los diagramas de arriba reflejan el
código.

## 3. Patrón y táctica

**Motivación.** Cada petición personalizada hace dos consultas a Qdrant y una a
PostgreSQL, y Recommendation Service (Node.js, un hilo) no rechaza nada: si llega
más de lo que puede atender, las peticiones se acumulan, todos esperan, y el
Gateway mantiene abiertas las conexiones. La calibración (sección 8 y
`calibration/`) midió que, con 1 CPU, la rodilla está entre 300 y 500 req/s y
que Recommendation llega al 100 % de CPU: es el cuello de botella; PostgreSQL no
lo es.

**Mecanismo esperado.** El throttle tiene dos controles, y los dos se revisan
antes del proxy:

- *Manage Work Requests*: un token bucket admite en promedio 300 req/s, con
  ráfagas de hasta 50.
- *Bound Queue Sizes*: como máximo 64 peticiones admitidas pueden estar en curso.
  Este control actúa aunque la tasa esté dentro del límite, si el servicio se
  pone lento.

Si alguno no tiene cupo, la respuesta es inmediata: `429`, `Retry-After: 2` y
`{"error":"RECOMMENDATIONS_THROTTLED"}`. La petición nunca llega al servicio y
nunca espera en una cola. Recomendaciones es una función **degradable**: quien
recibe `429` sigue viendo el catálogo general.

**Diferencia con el rate limiter por IP** (taller de seguridad,
`rateLimiter.js`). Aquel cuenta peticiones **por IP** para frenar a un cliente
abusivo. Este cuenta las peticiones **de todos** hacia una ruta, porque describe
la capacidad del servicio. Con muchos usuarios legítimos el limitador por IP no
se activa: cada uno está muy por debajo de su cuota.

**Limitaciones.**

- No aumenta la capacidad; la conserva.
- Rechaza a usuarios legítimos durante la ráfaga.
- El límite depende del presupuesto de CPU, el hardware y las réplicas, y hay
  que recalibrarlo si cambian.
- Los contadores viven en memoria de un Gateway: con varias réplicas del Gateway
  habría que repartir el límite o compartir estado (p. ej. Redis).
- El Gateway sigue siendo un punto único de falla.
- Reintentos inmediatos de los clientes pueden agravar la ráfaga; `Retry-After`
  lo mitiga.

## 4. Escenario de calidad

| Elemento | Contenido |
| --- | --- |
| Fuente | Usuarios autenticados que abren el catálogo al mismo tiempo (p. ej. tras compartirse un video popular). |
| Estímulo | Cada usuario activo pide su fila "For you" una vez por segundo (`GET /api/recommendations?limit=20`). Se mide con 1, 50, 200, 300, 400 y 500 usuarios activos. 500 usuarios ≈ 500 req/s, por encima de la capacidad medida. |
| Artefacto | API Gateway (punto de throttle) y Recommendation Service, con Qdrant y Metadata DB. |
| Entorno | Docker Compose local, una réplica por servicio, Recommendation con 1 CPU y Gateway con 1 CPU y 512 MiB. Carga normal hasta 200 usuarios; sobrecarga a partir de la capacidad (~300 req/s). |
| Respuesta | Hasta la capacidad, todas las peticiones se atienden. Por encima, el Gateway admite ~300 req/s y rechaza el exceso de inmediato con `429` + `Retry-After`; el frontend degrada a catálogo general. |
| Medida de respuesta | En cada nivel, durante la ventana estable de 120 s: p95 de las admitidas ≤ 800 ms; throughput admitido ≥ 90 % de min(demanda, 300 req/s); errores inesperados (5xx, timeouts, conexión) < 1 %; los `429` llevan `Retry-After` y se reportan aparte. |

## 5. Pasos de implementación

Requisitos: Docker Desktop (Compose v2), Node.js en el host, bash, `.env`
completo y el modelo de Embeddings preparado (ver README principal). JMeter no
se instala en el host: corre en la imagen `nexoplay-lab05-jmeter:local`.

| Paso | Archivo | Cambio |
| --- | --- | --- |
| 1 | `api_gateway/src/throttle.js` | Middleware nuevo: token bucket + límite de peticiones en curso, `429` + `Retry-After`, alerta `THROTTLE_ALERT` como máximo una vez por segundo, configuración validada al arrancar |
| 2 | `api_gateway/src/app.js` | Montaje en `/api/recommendations`, después de la validación del JWT y antes del proxy; contadores en `GET /health` → `throttle` |
| 3 | `api_gateway/src/requestMetrics.js` | Cuenta los `429` del throttle aparte de los del rate limiter por IP |
| 4 | `api_gateway/src/throttle.test.js` | 7 tests unitarios |
| 5 | `compose.yaml`, `.env.example` | Variables `RECO_THROTTLE_*` y `cpus` de Recommendation |
| 6 | `lab05_throttling/` | Plan JMeter, scripts, calibración y esta guía |
| 7 | `performance_lab05_throttling/` | Datos crudos, análisis, tablas y curvas |

No se cambió código de Recommendation Service ni del frontend.

```bash
git checkout feature/lab05-recommendations-throttling
(cd api_gateway && npm ci && node --test src/throttle.test.js)
docker compose up -d --build
```

## 6. Configuración y código

`compose.yaml` (servicio `api-gateway`):

```yaml
RECO_THROTTLE_ENABLED: ${RECO_THROTTLE_ENABLED:-true}
RECO_THROTTLE_RPS: ${RECO_THROTTLE_RPS:-300}
RECO_THROTTLE_BURST: ${RECO_THROTTLE_BURST:-50}
RECO_THROTTLE_MAX_IN_FLIGHT: ${RECO_THROTTLE_MAX_IN_FLIGHT:-64}
RECO_THROTTLE_RETRY_AFTER_S: ${RECO_THROTTLE_RETRY_AFTER_S:-2}
```

y en `recommendation-service`: `cpus: ${RECOMMENDATION_CPU_CORES:-1}`.

`api_gateway/src/throttle.js`, núcleo de la decisión:

```js
const middleware = (req, res, next) => {
  if (!config.enabled || req.method === "OPTIONS") return next();
  const timestamp = now();
  // The in-flight gate is checked first so that a slow service does not
  // also consume tokens for requests that would be rejected anyway.
  if (counters.inFlight >= config.maxInFlight) return reject(req, res, "in_flight", timestamp);
  refill(timestamp);
  if (tokens < 1) return reject(req, res, "rate", timestamp);
  tokens -= 1;
  counters.inFlight += 1;
  // ... the slot is released once, on response "finish" or "close" (client abort)
  next();
};
```

Rechazo (`reject`): `Retry-After: 2` y
`429 {"error":"RECOMMENDATIONS_THROTTLED","retryAfterSeconds":2}`.

`api_gateway/src/app.js`:

```js
app.use("/api/recommendations", (req, res, next) => {
  if (req.headers.authorization) return requireAuth(req, res, next);
  next();
});
// Capacity throttle: after authentication, so invalid tokens are rejected
// without consuming capacity, and before the proxy, so excess never reaches
// the Recommendation Service.
app.use("/api/recommendations", recommendationsThrottle);
```

| Decisión | Alternativa descartada y motivo |
| --- | --- |
| Token bucket + límite en curso | Solo ventana fija: deja pasar ráfagas en el borde de la ventana. Solo tasa: no reacciona si el servicio se pone lento. |
| Rechazar (`429`), no encolar | Encolar en el Gateway reproduce la fila que causa el colapso; el PDF admite ambas, pero aquí la función es degradable. |
| Límite global, no por usuario | Por usuario no acota la carga total con muchos usuarios (y ya existe el limitador por IP). |
| Throttle en el Gateway | En Recommendation Service, el rechazo ya consumió el salto de red y el event loop del servicio saturado. |
| 300 req/s, ráfaga 50, 64 en curso | 300 ≈ 80 % de la rodilla calibrada; 64 cubre la concurrencia esperada a 300 req/s (ley de Little: 300 req/s × ~0,2 s). |
| `Retry-After: 2` | Indica al cliente cuándo reintentar y reduce reintentos inmediatos. |

## 7. Método de prueba de carga

| Aspecto | Valor |
| --- | --- |
| Funcionalidad | `GET /api/recommendations?limit=20` con `Authorization: Bearer <JWT>`; respuesta esperada `200 {"mode":"PERSONALIZED","items":[...]}` |
| Plan | `jmeter/recommendations.jmx`, propiedades `jmeter/lab05.properties` (CSV, sin cuerpos de respuesta) |
| JMeter | 5.6.3 en `jmeter/Dockerfile` (misma imagen que el escenario 1; mirror como `ARG`, SHA-512 verificado), modo CLI, sin listeners visuales |
| Datos de entrada | `scripts/prepare.sh`: 200 videos `COMPLETED` sintéticos con vector, 300 usuarios con perfil `READY`, un JWT por usuario firmado dentro del Gateway (`work/tokens.csv`, ignorado por Git) |
| Concurrencia | 1, 50, 200, 300, 400 y 500 usuarios activos. 300 y 400 son intermedios justificados: la calibración ubicó la rodilla entre 300 y 500 req/s |
| Ritmo | Constant Throughput Timer: 60 peticiones/min por usuario (≈ 1 req/s), así la demanda ofrecida es ≈ N req/s |
| Rampa / ventana | 30 s de rampa gradual (calentamiento, excluido) y 120 s de ventana estable medida; 30 s de pausa entre niveles |
| Aserción | `200` con `mode: PERSONALIZED` y lista no vacía, o `429` con `Retry-After`; todo lo demás es error |
| Timeouts | Conexión 5 s, respuesta 10 s |
| Generador | Contenedor JMeter con 2 CPU y 2 GiB en la red `metadataba_public_zone`, contra `api-gateway:6767`, en el mismo host que el stack (ver limitaciones) |
| Repeticiones | 1 por nivel y fase (igual que el escenario 1); ver limitaciones |
| Recursos | `scripts/stats.sh`: CPU/memoria de Gateway, Recommendation, Qdrant, PostgreSQL y Streaming, y conexiones de PostgreSQL |
| Limpieza | `scripts/cleanup.sh` borra solo los datos sintéticos etiquetados |

**Montaje before** (código de `main`, sin throttle, mismos recursos):

```bash
git worktree add artifacts/worktrees/lab05-before-main main
W=artifacts/worktrees/lab05-before-main
RATE_LIMIT_MAX_REQUESTS=1000000 docker compose -p microservices-arquisoft-mvp1 \
  --project-directory $W --env-file .env -f $W/compose.yaml \
  -f lab05_throttling/compose.baseline-resources.yaml \
  up -d --build --no-deps api-gateway recommendation-service
lab05_throttling/scripts/prepare.sh
lab05_throttling/scripts/run-series.sh before
```

**Montaje after** (esta rama):

```bash
RATE_LIMIT_MAX_REQUESTS=1000000 docker compose up -d --build --no-deps api-gateway recommendation-service
lab05_throttling/scripts/run-series.sh after
```

**Análisis y limpieza:**

```bash
python performance_lab05_throttling/analysis.py
docker compose up -d --no-deps api-gateway     # vuelve el límite por IP normal
lab05_throttling/scripts/cleanup.sh
```

`RATE_LIMIT_MAX_REQUESTS=1000000` se usa en **las dos fases**: toda la carga sale
de una IP (el contenedor JMeter) y, si no, se mediría el rate limiter de
seguridad en vez de la capacidad. `run-load-test.sh` comprueba que el Gateway
desplegado corresponde a la fase (before sin throttle, after con throttle) y
guarda en `run.json` las imágenes y límites efectivos de cada corrida.

## 8. Resultados

Datos: 12 ejecuciones JMeter (6 niveles × 2 fases, 1 repetición), JTL crudos
en `performance_lab05_throttling/data/raw/`. Tablas y curvas generadas por
`performance_lab05_throttling/analysis.py`; resumen completo en
[`results/resumen.md`](../performance_lab05_throttling/results/resumen.md).

**Cómo se calcula.** Solo cuentan las peticiones que empiezan en la ventana
estable de 120 s. *Latencia* y *throughput* son de las peticiones **admitidas**
(`200` con cuerpo `PERSONALIZED`). *Error rate* son los errores **inesperados**
(5xx, timeouts, conexión, aserción fallida). Los `429` con `Retry-After` son el
control de admisión y se reportan **aparte**, como pide el enunciado.

| Phase | Active users | Ramp-up / steady | Avg latency (ms) | p95 latency (ms) | Throughput (req/s) | Error rate (%) | 429 (%) | Respuestas totales (req/s) |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| Before | 1 | 30 s / 120 s | 23,0 | 39 | 1,0 | 0 | 0 | 1,0 |
| Before | 50 | 30 s / 120 s | 30,0 | 43 | 50,0 | 0 | 0 | 50,0 |
| Before | 200 | 30 s / 120 s | 15,2 | 22 | 199,9 | 0 | 0 | 199,9 |
| Before | 300 | 30 s / 120 s | 50,8 | 81 | 299,8 | 0,03 | 0 | 299,9 |
| Before | 400 | 30 s / 120 s | **1 093,3** | **1 321** | 364,2 | 0 | 0 | 364,2 |
| Before | 500 | 30 s / 120 s | **1 386,5** | **1 604** | 359,8 | 0 | 0 | 359,8 |
| After | 1 | 30 s / 120 s | 17,4 | 26 | 1,0 | 0 | 0 | 1,0 |
| After | 50 | 30 s / 120 s | 31,4 | 44 | 50,0 | 0 | 0 | 50,0 |
| After | 200 | 30 s / 120 s | 15,0 | 23 | 200,0 | 0 | 0 | 200,0 |
| After | 300 | 30 s / 120 s | 42,4 | 64 | 299,9 | 0 | 0,04 | 300,0 |
| After | 400 | 30 s / 120 s | 19,2 | 73 | 300,0 | 0 | **25,0** | 399,9 |
| After | 500 | 30 s / 120 s | 13,7 | 36 | 300,0 | 0 | **40,0** | 500,0 |

Curvas (misma escala y unidades para before y after; la franja marca el codo):

![Latencia p95 de las admitidas](../performance_lab05_throttling/figures/curva_latencia_p95.png)

![Throughput frente a usuarios](../performance_lab05_throttling/figures/curva_throughput.png)

También: [`curva_latencia_media.png`](../performance_lab05_throttling/figures/curva_latencia_media.png)
y [`curva_errores_429.png`](../performance_lab05_throttling/figures/curva_errores_429.png).

**Codo.** **Before: entre 300 y 400 usuarios activos.** De 300 a 400 usuarios,
el p95 pasa de 81 ms a 1 321 ms (×16) y el throughput deja de seguir a la
demanda: 364 req/s para 400 usuarios y 360 req/s para 500. Recommendation
Service está en ~100 % de su CPU desde 300 usuarios (`results/recursos.csv`);
PostgreSQL no pasa de 14 % de CPU ni de 16 conexiones. La capacidad máxima
observada es ~360 req/s. **After:** el throughput admitido se aplana en 300 req/s
a partir de 300 usuarios, pero **por diseño**: es el límite del throttle. La
latencia de las admitidas no tiene codo (p95 ≤ 73 ms en todos los niveles).

**Errores.** En after hubo 0 errores inesperados; en before hubo 9 respuestas `504` (0,03 %) con 300 usuarios y ninguno en los demás niveles. En after, los `429`
son exactamente el exceso sobre el límite: 25 % con 400 usuarios (100 de
400 req/s) y 40 % con 500 (200 de 500 req/s), con p95 de 1 ms. Con 300
usuarios hubo 20 `429` (0,04 %, p95 5 ms), todos del límite de 64 peticiones
en curso y ninguno de la tasa (contadores del Gateway en `gateway-after.json`):
picos momentáneos de latencia en el límite de la capacidad llenaron los cupos.

**Evidencia de soporte.**

- Contadores del throttle en `gateway-after.json` de cada ejecución after.
- Comprobaciones funcionales en `performance_lab05_throttling/evidence/`: 1 usuario
  en cada fase, y una ráfaga forzada con 11 498 `429` aceptados con `Retry-After`
  y 0 errores.
- Calibración de modelo abierto en `calibration/`. Generador propio a tasa de
  llegada fija, 600 req/s durante 90 s:
  - **sin throttle:** 112 respuestas `200` por segundo, p95 12,8 s, 43 754
    timeouts, y el catálogo de Streaming afectado (p95 9,6 s);
  - **con throttle:** 299 respuestas `200` por segundo, p95 177 ms, 0 timeouts.

## 9. Discusión

**Observaciones (medidas):**

- **Hasta 300 usuarios no hay diferencia.** Las dos fases atienden toda la
  demanda con p95 ≤ 81 ms. El throttle no agrega un costo visible: el p95 after
  es igual o menor.
- **Por encima de la capacidad, el throttle conserva la latencia y renuncia a
  throughput.**
  - Before atiende ~360 req/s, pero con p95 de 1,3–1,6 s: ninguna respuesta
    cumple la meta de 800 ms.
  - After atiende 300 req/s con p95 de 36–73 ms y rechaza el resto en
    milisegundos.
  - After entrega un **17 % menos de respuestas correctas por segundo** que
    before (300 contra 360), pero todas dentro de la meta.
- **Before no muestra errores con JMeter.** El colapso con timeouts aparece en
  la calibración de modelo abierto, no en estas corridas.

**Inferencias (no medidas directamente):**

- **Por qué before no falla con JMeter.** Un *thread* de JMeter espera su
  respuesta antes de pedir la siguiente (modelo cerrado). Cuando el servicio se
  pone lento, cada usuario pide menos: con 400 usuarios llegaron 364 req/s y no
  400. JMeter se autolimita y la sobrecarga se convierte en latencia, no en
  errores. Los usuarios reales que recargan la página o llegan nuevos no esperan
  así: el modelo abierto de la calibración muestra lo que pasa entonces (timeouts
  masivos, el Gateway saturado y Streaming afectado).
- **El límite de 300 req/s es conservador.** La capacidad observada sin throttle
  fue ~360 req/s, y el límite está en ~83 % de ella. Entre 300 y 364 req/s no hay
  mediciones intermedias, así que no se sabe hasta dónde se cumple la meta de
  p95 ≤ 800 ms.

**Trade-offs.**

- Gana rendimiento percibido: latencia estable para los admitidos.
- Gana disponibilidad: degradación gradual, sin arrastrar a otros servicios.
- Pierde throughput bruto (−17 % a 400–500 usuarios).
- Rechaza a usuarios legítimos: 25–40 % de las peticiones en sobrecarga reciben
  `429` y ven el catálogo general. El límite en curso también rechaza algunas
  peticiones justo en la capacidad (0,04 % con 300 usuarios).
- Exige recalibrar el límite si cambian la CPU, el hardware o las réplicas.

**Limitaciones del experimento.**

- **Repeticiones:** 1 por condición (el PDF recomienda 3).
- **Generador:** JMeter corre en el mismo equipo que el sistema (contenedor
  aparte con 2 CPU y 2 GiB, dentro de la red de Docker).
- **Equipo:** portátil con batería en ambas fases.
- **Datos sintéticos:** vectores aleatorios y 300 usuarios repetidos.
- **Throttle:** un solo Gateway, con contadores en memoria.
- **Ejecución descartada:** una corrida before de 200 usuarios se descartó porque
  el equipo entró en reposo durante la prueba, y se repitió (ver
  [VALIDATION.md](VALIDATION.md)).

## 10. Recomendaciones

1. **Calibrar el límite con escalones finos y por SLO, no por intuición.**
   Medir entre 300 y 400 req/s (p. ej. 320, 340, 360) y fijar el límite en el
   mayor nivel que cumple p95 ≤ 800 ms. Hoy se renuncia a hasta ~60 req/s.
   Repetir la calibración cuando cambien `RECOMMENDATION_CPU_CORES`, el
   hardware o el número de réplicas. Es transferible a cualquier throttle: el
   límite es un dato medido de un entorno concreto.
2. **Medir la sobrecarga también con un modelo abierto.** Con *threads* que
   esperan su respuesta, la sobrecarga parece "latencia alta sin errores", y se
   subestima el riesgo real. Complementar JMeter con un generador de tasa de
   llegada fija (p. ej. Arrivals/Free-Form Arrivals Thread Group, o el de
   `calibration/`) antes de decidir si hace falta un throttle.
3. **Combinar el throttle con un cliente que respete `Retry-After`.** Hoy el
   frontend muestra el catálogo general pero no reintenta solo. Un reintento
   único después de `Retry-After` con jitter aleatorio recupera la
   personalización sin provocar una ráfaga de reintentos sincronizados.
4. **Throttle y Load Balancer se complementan.** El escenario 1 sube la
   capacidad con réplicas y este protege la que haya. Con varias réplicas de
   Recommendation, el límite debe escalar con ellas (p. ej. 300 req/s × réplicas)
   y, con varios Gateways, compartirse (Redis) o repartirse.
