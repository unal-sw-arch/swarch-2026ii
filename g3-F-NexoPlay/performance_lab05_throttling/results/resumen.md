# Resumen: throttling de recomendaciones (Lab 5, escenario 2)

Generado por `analysis.py` a partir de los JTL de `data/raw/`. No editar a mano.

## Tabla del enunciado

Latencias y throughput de las peticiones **admitidas** (200 PERSONALIZED). `Error rate` = errores inesperados (5xx, timeouts, conexión, aserción fallida); los `429` con `Retry-After` se reportan aparte porque son el control de admisión funcionando.

| Phase | Active users | Ramp-up / steady duration | Avg latency (ms) | p95 latency (ms) | Throughput (req/s) | Error rate (%) | 429 (%) | Total responses (req/s) | p95 all responses (ms) | Repeats |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| Before | 1 | 30 s / 120 s | 23.0 | 39.0 | 1.0 | 0.0 | 0.0 | 1.0 | 39.0 | 1 |
| Before | 50 | 30 s / 120 s | 30.0 | 43.0 | 50.0 | 0.0 | 0.0 | 50.0 | 43.0 | 1 |
| Before | 200 | 30 s / 120 s | 15.2 | 22.0 | 199.9 | 0.0 | 0.0 | 199.9 | 22.0 | 1 |
| Before | 300 | 30 s / 120 s | 50.8 | 81.0 | 299.8 | 0.03 | 0.0 | 299.9 | 81.0 | 1 |
| Before | 400 | 30 s / 120 s | 1093.3 | 1321.0 | 364.2 | 0.0 | 0.0 | 364.2 | 1321.0 | 1 |
| Before | 500 | 30 s / 120 s | 1386.5 | 1604.0 | 359.8 | 0.0 | 0.0 | 359.8 | 1604.0 | 1 |
| After | 1 | 30 s / 120 s | 17.4 | 26.0 | 1.0 | 0.0 | 0.0 | 1.0 | 26.0 | 1 |
| After | 50 | 30 s / 120 s | 31.4 | 44.0 | 50.0 | 0.0 | 0.0 | 50.0 | 44.0 | 1 |
| After | 200 | 30 s / 120 s | 15.0 | 23.0 | 200.0 | 0.0 | 0.0 | 200.0 | 23.0 | 1 |
| After | 300 | 30 s / 120 s | 42.4 | 64.0 | 299.9 | 0.0 | 0.04 | 300.0 | 64.0 | 1 |
| After | 400 | 30 s / 120 s | 19.2 | 73.0 | 300.0 | 0.0 | 24.99 | 399.9 | 50.0 | 1 |
| After | 500 | 30 s / 120 s | 13.7 | 36.0 | 300.0 | 0.0 | 40.0 | 500.0 | 21.0 | 1 |

## Codo

- **Before:** entre 300 y 400 usuarios (latencia p95 > 2x y > 500 ms).
- **After:** entre 300 y 400 usuarios (throughput admitido crece < 50 % de lo que crecen los usuarios).

Señales por nivel (`codo.csv`):

| phase | users | from_users | signals |
| --- | --- | --- | --- |
| after | 1 |  | - |
| after | 50 | 1.0 | - |
| after | 200 | 50.0 | - |
| after | 300 | 200.0 | - |
| after | 400 | 300.0 | throughput admitido crece < 50 % de lo que crecen los usuarios |
| after | 500 | 400.0 | throughput admitido crece < 50 % de lo que crecen los usuarios |
| before | 1 |  | - |
| before | 50 | 1.0 | - |
| before | 200 | 50.0 | - |
| before | 300 | 200.0 | - |
| before | 400 | 300.0 | latencia p95 > 2x y > 500 ms |
| before | 500 | 400.0 | throughput admitido crece < 50 % de lo que crecen los usuarios |

## CPU máxima por contenedor (% de un núcleo)

| phase | users | metadataba-db | api-gateway-1 | streaming-service-1 | pg_connections | qdrant | recommendation-service |
| --- | --- | --- | --- | --- | --- | --- | --- |
| after | 1 | 3.0 | 1.1 | 10.4 | 16.0 | 1.5 | 4.7 |
| after | 50 | 4.0 | 13.5 | 9.2 | 15.0 | 18.1 | 32.9 |
| after | 200 | 7.4 | 14.9 | 9.3 | 15.0 | 39.8 | 74.8 |
| after | 300 | 10.1 | 16.4 | 10.2 | 16.0 | 56.1 | 90.6 |
| after | 400 | 12.6 | 21.5 | 24.7 | 16.0 | 63.6 | 99.6 |
| after | 500 | 11.4 | 20.0 | 11.9 | 16.0 | 62.4 | 95.1 |
| before | 1 | 3.1 | 2.2 | 9.6 | 7.0 | 2.4 | 8.7 |
| before | 50 | 3.7 | 6.7 | 8.3 | 15.0 | 18.5 | 35.9 |
| before | 200 | 8.5 | 13.3 | 7.8 | 15.0 | 41.1 | 71.8 |
| before | 300 | 12.0 | 18.4 | 11.4 | 16.0 | 61.7 | 98.1 |
| before | 400 | 13.2 | 22.2 | 12.5 | 16.0 | 65.0 | 102.3 |
| before | 500 | 14.0 | 26.5 | 11.4 | 16.0 | 65.8 | 102.3 |

## Ejecuciones incluidas

| run_id | phase | users | max_threads_observed | requests | error_kinds |
| --- | --- | --- | --- | --- | --- |
| after-1-r1-20261207T150248Z | after | 1 | 1 | 119 |  |
| after-200-r1-20261207T150854Z | after | 200 | 200 | 23996 |  |
| after-300-r1-20261207T151157Z | after | 300 | 300 | 35999 |  |
| after-400-r1-20261207T151501Z | after | 400 | 400 | 47993 |  |
| after-50-r1-20261207T150550Z | after | 50 | 50 | 5997 |  |
| after-500-r1-20261207T151805Z | after | 500 | 500 | 59996 |  |
| before-1-r1-20261207T143616Z | before | 1 | 1 | 119 |  |
| before-200-r1-20261207T145913Z | before | 200 | 200 | 23993 |  |
| before-300-r1-20261207T144901Z | before | 300 | 300 | 35985 | 504: 9 |
| before-400-r1-20261207T145205Z | before | 400 | 400 | 43701 |  |
| before-50-r1-20261207T143918Z | before | 50 | 50 | 5997 |  |
| before-500-r1-20261207T145510Z | before | 500 | 500 | 43178 |  |

## Definiciones

* Only samples that START inside the steady window are counted: from
    test start + ramp_seconds to test start + ramp_seconds + steady_seconds.
    The ramp is the warm-up and is excluded.
  * Admitted = HTTP 200 with a PERSONALIZED body (JMeter assertion passed).
  * Throttled = HTTP 429 with Retry-After: deliberate admission control,
    reported separately, never counted as an error.
  * Unexpected error = anything else: 5xx, other codes, client timeouts,
    connection errors or a failed assertion.
  * Avg/p95 latency in the PDF table = admitted requests (what a served user
    experiences). Latency of all responses and of 429s is reported apart.
  * Throughput in the PDF table = admitted requests per second.

Figuras: `figures/curva_latencia_p95.png`, `figures/curva_latencia_media.png`, `figures/curva_throughput.png`, `figures/curva_errores_429.png`
