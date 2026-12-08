# Reporte de Rendimiento y Escalabilidad (BUFF/T - k6)

## 1. Documentación del entorno
- **Fecha:** 2026-12-08T08:34:12
- **Sistema operativo / CPU / RAM:** Windows-11-10.0.26300-SP0 | 12 vCPUs | 15.21 GiB
- **Docker:** `Docker version 29.9.3, build 5457199`
- **k6:** `k6.EXE v2.4.0 (commit/dd9395906d, go1.26.11, windows/amd64)`
- **Red y réplicas:** Docker bridge local (red_publica, red_logica, red_almacenamiento) (1 réplica por servicio)
- **Warm-up previo:** 10 VUs durante 20s (descartado de métricas) + reset `docker compose down -v` y reabastecimiento entre corridas.

## 2. Tabla de resultados (promedio de repeticiones)

| Phase | Active users | Ramp-up / steady | Avg latency (ms) | p95 latency (ms) | Throughput (req/s) | Admitted (ord/s) | 429 (%) | Unexpected Error (%) | Confirm p95 (ms) | CPU Pedidos / Inv (%) | Audit OK |
| :--- | :---: | :---: | :---: | :---: | :---: | :---: | :---: | :---: | :---: | :---: | :---: |
| Before | 1 | 20s / 1m | 43.30 | 55.15 | 1.07 | 0.35 | 0.00% | 0.00% | 55.5 | 1.2% / 0.7% | Sí |
| Before | 50 | 20s / 1m | 64.88 | 138.00 | 43.82 | 14.43 | 0.00% | 0.00% | 137.9 | 41.4% / 9.3% | Sí |
| Before | 150 | 20s / 1m | 395.36 | 678.77 | 71.13 | 23.17 | 0.00% | 0.00% | 678.9 | 74.0% / 16.5% | Sí |
| Before | 250 | 20s / 1m | 414.00 | 632.64 | 73.22 | 23.51 | 0.00% | 0.00% | 632.7 | 66.5% / 16.6% | Sí |
| After | 1 | 20s / 1m | 40.83 | 50.48 | 1.05 | 0.35 | 0.00% | 0.00% | 50.9 | 1.3% / 0.7% | Sí |
| After | 50 | 20s / 1m | 57.71 | 110.32 | 44.10 | 14.52 | 0.00% | 0.00% | 110.3 | 38.2% / 9.2% | Sí |
| After | 150 | 20s / 1m | 78.83 | 281.73 | 102.33 | 18.88 | 64.69% | 0.00% | 5112.8 | 52.3% / 13.4% | Sí |
| After | 250 | 20s / 1m | 181.62 | 471.15 | 121.38 | 19.23 | 70.47% | 0.00% | 5561.0 | 52.0% / 15.4% | Sí |

## 3. Definición de métricas
- **Avg / p95 latency (ms):** latencia por petición hacia `POST /pedidos/crearOrden` (`order_req_duration`).
- **Confirm p95 (ms):** latencia extremo a extremo para confirmar una orden incluyendo los reintentos del portal (`order_confirm_duration`).
- **Throughput (req/s) vs. Admitted (ord/s):** `http_reqs` totales por segundo frente a órdenes realmente confirmadas con HTTP `201` (`orders_accepted`).
- **429 (%):** porcentaje de intentos de `/pedidos/crearOrden` rechazados por control de admisión (`throttled_429_rate`), reportado por separado.
- **Unexpected Error (%):** porcentaje de fallos reales del servidor (`5xx`, `400`, timeouts o fallos de login/menú; `server_error_rate`), excluyendo los `429`.

## 4. Análisis del punto de inflexión (Knee) y gráficas
- **Resultado del knee (Before):** p95 creció 4.9x (138.0→678.8 ms)

![Latencia vs VUs](./latency_vs_vus.svg)

![Throughput vs VUs](./throughput_vs_vus.svg)