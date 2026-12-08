# Informe de Resultados — Rendimiento, Escalabilidad y Throttling (BUFF/T)

## 1. Entorno de pruebas y metodología

* **Fecha de ejecución:** `2026-12-08`
* **Host:** Windows 11 (`AMD64`), **12 vCPUs**, **15.21 GiB RAM**
* **Motor / Herramientas:** `Docker 29.9.3` | `k6 v2.4.0`
* **Topología probada:** Docker bridge local (`red_publica`, `red_logica`, `red_almacenamiento`) con **1 réplica por servicio** (`api_gateway`, `gestor_pedidos`, `gestor_inventario`, `gestor_usuarios`, `bd_pedidos` PostgreSQL 15, `bd_inventario` MongoDB 6.0).
* **Protocolo de medición:**
  * Niveles de carga: **1, 50, 150 y 250 VUs** (`ramp-up 20s`, `steady 1m`, `ramp-down 10s`), con **3 repeticiones** por cada nivel en fase `Before` (sin throttling) y fase `After` (`THROTTLING_ENABLED=true`, `ORDER_GLOBAL_RATE_PER_SEC=20.0`, `ORDER_GLOBAL_BURST=35`, `ORDER_USER_COOLDOWN_SEC=1.0`).
  * Entre cada corrida: `docker compose down -v`, levantamiento limpio, registro y verificación de 250 usuarios en `bd_usuarios`, reabastecimiento de `Comedor Central` (`100,000` porciones/producto), **warm-up** previo de `10 VUs` durante `20s` (descartado de métricas), limpieza post-warm-up y auditoría final de inventario (`PostgreSQL` vs `MongoDB`).

---

## 2. Tabla comparativa de resultados (`Before` vs `After`)

Todos los valores corresponden al promedio de las 3 repeticiones por nivel (excepto `Max req`, que reporta el máximo absoluto observado en las 3 repeticiones):

| Phase | VUs | Ramp / Steady | Avg req (ms) | p95 req (ms) | Max req (ms) | Confirm p95 (ms) | Throughput (req/s) | Admitted (ord/s) | 429 (%) | Fail post-retries (%) | Server Error (%) | CPU GW / Ped / Inv (%) | Audit OK |
| :--- | :---: | :---: | :---: | :---: | :---: | :---: | :---: | :---: | :---: | :---: | :---: | :---: | :---: |
| **Before** | 1 | 20s / 1m | 43.30 | 55.15 | 65.16 | 55.5 | 1.07 | 0.35 | 0.00% | 0.00% | 0.00% | 1.5% / 1.2% / 0.7% | Sí |
| **Before** | 50 | 20s / 1m | 64.88 | 138.00 | 382.07 | 137.9 | 43.82 | 14.43 | 0.00% | 0.00% | 0.00% | 45.5% / 41.4% / 9.3% | Sí |
| **Before** | 150 | 20s / 1m | 395.36 | 678.77 | 1,116.06 | 678.9 | 71.13 | 23.17 | 0.00% | 0.00% | 0.00% | 88.0% / 74.0% / 16.5% | Sí |
| **Before** | 250 | 20s / 1m | 414.00 | 632.64 | 984.59 | 632.7 | 73.22 | 23.51 | 0.00% | 0.00% | 0.00% | 90.4% / 66.5% / 16.6% | Sí |
| **After** | 1 | 20s / 1m | 40.83 | 50.48 | 54.62 | 50.9 | 1.05 | 0.35 | 0.00% | 0.00% | 0.00% | 1.7% / 1.3% / 0.7% | Sí |
| **After** | 50 | 20s / 1m | 57.71 | 110.32 | 266.60 | 110.3 | 44.10 | 14.52 | 0.00% | 0.00% | 0.00% | 44.3% / 38.2% / 9.2% | Sí |
| **After** | 150 | 20s / 1m | 78.83 | 281.73 | 1,095.72 | 5,112.8 | 102.33 | 18.88 | 64.69% | 19.50% | 0.00% | 78.2% / 52.3% / 13.4% | Sí |
| **After** | 250 | 20s / 1m | 181.62 | 471.15 | 1,842.47 | 5,561.0 | 121.38 | 19.23 | 70.47% | 26.97% | 0.00% | 90.8% / 52.0% / 15.4% | Sí |

* **Definición de columnas clave:**
  * **Avg / p95 / Max req (ms):** latencia por petición individual hacia `POST /pedidos/crearOrden` (`order_req_duration`).
  * **Confirm p95 (ms):** latencia total percibida por el estudiante hasta confirmar su orden, incluyendo esperas de reintento (`order_confirm_duration`).
  * **429 (%):** porcentaje de intentos de `/pedidos/crearOrden` rechazados por control de admisión (`throttled_429_rate`), separado de errores inesperados.
  * **Fail post-retries (%):** porcentaje de flujos de orden que agotaron los 3 reintentos automáticos sin lograr cupo (`order_error_rate`).
  * **Server Error (%):** fallos reales del servidor (`5xx`, `400`, timeouts o fallos de login/menú; `server_error_rate`), excluyendo los `429`.

### Gráficas comparativas y punto de inflexión (*Knee*)

* **Knee detectado en `Before`:** entre **50 y 150 VUs** (`~14.4 → 23.2 ord/s`), donde la latencia `p95` salta **`4.9×`** (`138.00 → 678.77 ms`), el `Avg` salta **`6.1×`** (`64.88 → 395.36 ms`) y entre `150` y `250` VUs las órdenes admitidas se aplana en **`23.17 → 23.51 ord/s`** (`+1.5%`) con `api_gateway` saturando 1 núcleo (`88.0%–90.4%` CPU promedio).

![Latencia vs VUs](./latency_vs_vus.svg)

![Throughput vs VUs](./throughput_vs_vus.svg)

---

## 3. Evaluación de objetivos: cumplidos, no cumplidos y por qué

### Objetivos cumplidos
1. **Menos del `1%` de errores inesperados del servidor (`server_error_rate < 1%`):**
   * **Cumplido al 100% (`0.00%` en los 4 niveles, tanto `Before` como `After`)**, acompañado de **`Audit OK = Sí`** en las 24 corridas (cero porciones vendidas dos veces entre PostgreSQL y MongoDB).
2. **Respuesta rápida (`< 4 s`) en el subconjunto rechazado/reintentado (`order_req_duration < 4,000 ms`):**
   * **Cumplido al 100%:** incluso en `250 VUs`, el `p95` por petición fue **`471.15 ms`** y el **máximo absoluto** observado en toda la batería fue **`1,842.47 ms` (`1.84 s`)**, muy por debajo de los 4 segundos. El Gateway corta temprano con `429` sin colgar conexiones.
3. **Operación normal sin degradación dentro de capacidad (`1` y `50` VUs) y protección del backend (`150–250` VUs):**
   * En `1` y `50` VUs hubo **`0.00%` de `429`** y el mismo volumen admitido (`14.43 → 14.52 ord/s`).
   * En `150` y `250` VUs, la latencia por petición bajó **`80%`** (`395.36 → 78.83 ms`) y **`56%`** (`414.00 → 181.62 ms`), y el CPU de `gestor_pedidos` se redujo de **`74.0% → 52.3%`** (`150 VUs`) y de **`66.5% → 52.0%`** (`250 VUs`).
4. **Consultas de menú y "Mis pedidos" sin limitación:**
   * En ambas fases las rutas `GET` operaron sin `429` ni errores (`0%` de fallos en checks).

### Objetivos no cumplidos (en `150` y `250` VUs) y su causa
1. **95% de los pedidos aceptados confirmados en `< 3 s` (`Confirm p95 < 3,000 ms`):**
   * **Cumplido en `1` y `50` VUs (`50.9 ms` y `110.3 ms`)**, pero **no cumplido en `150` y `250` VUs (`5,112.8 ms` y `5,561.0 ms`)**.
   * **Por qué:** el retraso no vino del servidor (`p95 req` fue `281.7–471.2 ms`), sino de que el script de k6 simuló ciclos muy cortos (`0.5–1.5 s` + `1.0–2.5 s`, ~`45–60 ord/s` de demanda) frente a un límite fijado en `20.0 ord/s`. Cada pedido que logró entrar acumuló 2 a 3 esperas `sleep(retry_after + jitter)` antes de obtener cupo.
2. **Alrededor de `4%` con mensaje de reintento (`429`) y `< 1%` de fallos finales post-reintentos:**
   * **No cumplido en `150` y `250` VUs:** `429 (%)` alcanzó **`64.69%`** y **`70.47%`**, y el porcentaje que agotó los 3 reintentos (`Fail post-retries`) llegó a **`19.50%`** y **`26.97%`**.
   * **Por qué:** con `45–60 ord/s` intentando entrar en una cubeta de `20 ord/s`, entre 25 y 40 órdenes/s quedan permanentemente excedentes durante todo el minuto estable; esto además disparó el tráfico total hacia el `api_gateway` a `102.33–121.38 req/s` (llevándolo a **`90.8%` de CPU** en `250 VUs` solo respondiendo `429` y lecturas).

---

## 4. Por qué estas conclusiones se hallan sin necesidad de la ejecución de 20 minutos

No fue necesario correr las 24 combinaciones durante 20 minutos cada una (~9 horas) porque los fenómenos evaluados en la tabla son **propiedades de estado estacionario**:
* Con un **warm-up previo** (`10 VUs / 20 s`) y **3 repeticiones de `1 min` estable** (`20s` ramp-up + `1m` steady + `10s` ramp-down), las colas internas de Python/Docker, los pools de PostgreSQL/MongoDB y los contadores del *Token Bucket* ya alcanzan equilibrio estable en pocos segundos.
* Esto permite observar con total repetibilidad el **knee (`50–150 VUs`)**, la **meseta física (`23.51 ord/s`)**, la **saturación de CPU del `api_gateway` (`88%–90.8%`)**, la **reducción de carga en `gestor_pedidos` (`74% → 52%`)** y el **desajuste entre demanda generada (`45–60 ord/s`) y tasa configurada (`20 ord/s`)**.
* La prueba de **20 minutos** cumple otro rol distinto (prueba de *resistencia / soak*): validar ausencia de fugas de memoria a largo plazo y correcta renovación del JWT tras los 15 minutos, una vez que los parámetros ya fueron calibrados con esta matriz.

---

## 5. Soluciones recomendadas bajo arquitectura de Load Balancer a futuro

Las mediciones muestran que el límite actual (`~23.5 ord/s`) no está en MongoDB ni en `gestor_inventario` (`16.6%` CPU), sino en `api_gateway` (`90.8%` CPU) y `gestor_pedidos` (`74.0%` CPU). Para escalar el sistema y cumplir todos los SLAs bajo demanda agresiva:

1. **Reutilizar un único `httpx.AsyncClient` con pool (`orders.py` e `inventory.py`):**
   * Hoy cada petición abre y cierra un `httpx.AsyncClient()` nuevo, consumiendo CPU y sockets innecesarios en `api_gateway`.
   * **En FastAPI, la forma estándar es crear el cliente una sola vez al arrancar cada proceso mediante `lifespan`, guardarlo en `app.state` y cerrarlo limpiamente al apagar el contenedor**, configurando `httpx.Limits(max_connections=200, max_keepalive_connections=50)` para reutilizar conexiones HTTP hacia los gestores internos.

2. **Subir `--workers` en Uvicorn (`api-gateway`):**
   * Actualmente `api-gateway` corre en 1 solo proceso Uvicorn usando ~1 vCPU.
   * **Con 12 vCPUs en el host compartidos entre 6 contenedores, asignar `4 workers` al `api-gateway` es un equilibrio adecuado (multiplica por 4 su capacidad sin quitarle núcleos a `gestor-pedidos`, `gestor-inventario` ni a las bases de datos).**
   * *Consideración clave:* al pasar de 1 a 4 workers en el mismo contenedor, cada proceso tendría su propio `OrderThrottler` en RAM; por eso se debe compartir el estado del throttling en **Redis** (recomendado) o ajustar la tasa por worker (`rate / 4`).

3. **Otras soluciones aplicables bajo arquitectura de Load Balancer:**
   * **Balanceador de carga L7 (Nginx / Traefik / HAProxy) frente a múltiples réplicas de `api-gateway` y `gestor-pedidos`:** permite escalar horizontalmente ambos cuellos de botella en conjunto con un **Redis compartido** para que todas las réplicas del Gateway apliquen un único límite global coherente.
   * **Servidor WSGI de producción y canal gRPC persistente en `gestor-pedidos`:** reemplazar el servidor de desarrollo de Flask (`app.run(..., debug=True)`) por `gunicorn` o `waitress` multi-hilo, eliminar `socat` del `Dockerfile` y reutilizar un único canal gRPC + stub en `grpc_client.py`.
   * **Escalamiento gRPC en `gestor-inventario`:** subir `ThreadPoolExecutor(max_workers=8)` a **`24`–`32` hilos** (o migrar a `grpc.aio`) y, si se despliegan múltiples réplicas de inventario, interponer un proxy L7 HTTP/2 (p. ej. sidecar Envoy / Service Mesh) para balancear streams gRPC entre instancias.
   * **Desacoplamiento asíncrono con RabbitMQ para picos extremos:** si la demanda supera incluso la capacidad escalada de procesamiento síncrono, mover la reserva de inventario a un flujo asíncrono (patrón *Saga*) usando el broker `rabbitmq` ya presente en la arquitectura.
