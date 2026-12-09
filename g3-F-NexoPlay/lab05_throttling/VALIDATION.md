# Validación del laboratorio 5, escenario 2 (throttling)

Fecha local: 2026-12-07, America/Bogota (UTC-5). Los JTL, manifiestos y logs de
JMeter usan UTC.

## Referencias de código

- Before: `main` `c4a912d48f05ee4ad9e0e95e9663f9c5065e74f4` (`baseline.json`),
  desplegado desde un worktree en `artifacts/worktrees/lab05-before-main`
  (ignorado por Git) con `compose.baseline-resources.yaml`. Su `/health` no
  tiene el campo `throttle`.
- After: `feature/lab05-recommendations-throttling` (commit del throttle
  `4342b31`), con `RECO_THROTTLE_ENABLED=true`, 300 req/s, ráfaga 50, 64 en
  curso.
- Cada `run.json` guarda la fase, el estado del throttle leído del Gateway
  desplegado, los IDs de imagen y la CPU efectiva de Gateway y Recommendation,
  los commits y los SHA-256 del plan. `run-load-test.sh` se niega a ejecutar si
  la fase no coincide con el Gateway desplegado.

## Entorno (igual en ambas fases)

- Host: Apple M3, 8 núcleos, 8 GiB, macOS 27.0.1, **con batería** en las dos
  fases (`pmset`).
- Docker Desktop, Engine 29.8.2, VM con 8 CPU y 4 GiB.
- Stack completo de `compose.yaml`, una réplica por servicio.
- Recommendation Service: 1 CPU. API Gateway: 1 CPU y 512 MiB.
- `RATE_LIMIT_MAX_REQUESTS=1000000` en las dos fases: toda la carga sale de la
  IP del contenedor JMeter.
- Generador: JMeter 5.6.3 (`nexoplay-lab05-jmeter:local`, `jmeter/Dockerfile`;
  el `.tgz` se verificó con SHA-512 al construir), contenedor con 2 CPU y 2 GiB
  en `metadataba_public_zone`, contra `api-gateway:6767`. Comparte el host con el
  sistema medido.
- Datos: `prepare.sh` sobre una base sin videos. 200 videos `COMPLETED`
  sintéticos con vectores aleatorios normalizados, 300 perfiles `READY`, un JWT
  por usuario. Los mismos datos en ambas fases (no se borraron entre fases).

## Tests

- `node --test src/throttle.test.js src/rateLimiter.test.js src/resourceMonitor.test.js`:
  16 de 16 correctos (7 del throttle).
- `src/app.test.js`: los tests 1 y 3 fallan en macOS **también en `main`**, sin
  estos cambios. Usan `localAddress: "127.0.0.2"`, dirección que macOS no
  configura por defecto. No están relacionados con el throttle.

## Comprobaciones funcionales

En `performance_lab05_throttling/evidence/`; no cuentan como medición:

| Comprobación | Resultado |
| --- | --- |
| `functional-before-1user` (main) | 20 de 20 `200 PERSONALIZED`, ~1 req/s |
| `functional-after-1user` (rama) | 20 de 20 `200 PERSONALIZED`, ~1 req/s |
| `functional-after-429`: 50 usuarios sin pausa durante 5 s | 1 441 `200` y 11 498 `429`, todos con `Retry-After` y aceptados por la aserción; 0 errores |

## Ejecuciones medidas

12 ejecuciones (1, 50, 200, 300, 400 y 500 usuarios × before/after), 30 s de
rampa, 120 s estables y 30 s de pausa entre niveles. Se ejecutaron con
`run-series.sh`, que mantiene el equipo despierto con `caffeinate`.

- Todas tienen muestreo de recursos continuo: el hueco máximo entre muestras es
  de 3 s.
- El generador alcanzó la demanda prevista en todos los niveles de after
  (respuestas totales = usuarios × 1 req/s). En before, con 400 y 500 usuarios,
  llegaron 364 y 360 req/s: los *threads* esperan respuestas lentas (modelo
  cerrado). Que no sea una limitación del generador se infiere porque con
  500 usuarios en after sí generó 500 req/s. La CPU del contenedor JMeter no se
  muestreó (`stats.sh` no lo incluye).
- 0 errores inesperados en las 12 ejecuciones.
- Contadores del throttle en el Gateway (diferencia entre `gateway-after.json` y
  `gateway-before.json`, incluye la rampa):

  | Usuarios | Rechazos por tasa | Rechazos en curso | Máximo en curso observado |
  | --- | --- | --- | --- |
  | 300 | 0 | 20 | 64 |
  | 400 | 12 294 | 96 | 64 |
  | 500 | 25 278 | 0 | 64 |

Resultados, tabla y curvas: `lab05_throttling/README.md` §8 y
`performance_lab05_throttling/results/`.

## Ejecución descartada

`evidence/discarded/before-200-r1-20261207T144222Z/`: durante esa corrida el
equipo entró en reposo por inactividad (`Idle Sleep`, con batería) de 09:42:53 a
09:48:18 (`pmset -g log`). El muestreo de recursos se detuvo entre t=32 s y
t=360 s y JMeter solo registró 822 muestras en 5,5 min (p95 7 s, 9 req/s). No es
un comportamiento del sistema. Se repitió como `before-200-r1-20261207T145913Z`
(p95 22 ms, 200 req/s) y a partir de ahí se usó `caffeinate`.

## Calibración previa (modelo abierto)

En `calibration/`, con un generador propio (`loadgen.mjs`) que lanza peticiones
a tasa de llegada fija, dentro de la red de Docker y con Recommendation a
1 CPU:

- Escalones: la rodilla está entre 300 y 500 req/s.
- A/B a 600 req/s:
  - **sin throttle:** 112 respuestas `200` por segundo, p95 12,8 s, 43 754
    timeouts, y Streaming afectado;
  - **con throttle:** 299 respuestas `200` por segundo, p95 177 ms, 0 timeouts.

Fijó el límite de 300 req/s. Corridas anteriores con el generador en el host
(contra `localhost:6767`) se descartaron: Docker Desktop se degradó, dejó de
responder y hubo que reiniciarlo. No se versionan.

## Límites

- Una repetición por condición (el PDF recomienda 3).
- Generador y sistema en el mismo equipo, y con batería. La CPU del generador
  no se muestreó.
- Modelo cerrado (JMeter): subestima el colapso, que se documenta con la
  calibración de modelo abierto.
- Datos sintéticos (vectores aleatorios, 300 usuarios repetidos).
- No se midieron reintentos de clientes rechazados ni varias réplicas del Gateway.
