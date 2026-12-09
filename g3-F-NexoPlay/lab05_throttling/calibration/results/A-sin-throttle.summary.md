
# A-sin-throttle

| target req/s | offered | 200/s | errors % | 200 p50 | 200 p95 | 200 p99 | 429 | timeouts | Streaming probe p95 |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| 100 | 100 | 100 | 0 | 4 ms | 11 ms | 289 ms | 0 | 0 | 3 ms |
| 600 | 598.9 | 112.2 | 81.3 | 8618 ms | 12805 ms | 12896 ms | 0 | 43754 | 9555 ms |
| 100 | 101.6 | 94.7 | 6.8 | 5 ms | 7424 ms | 9522 ms | 0 | 415 | 687 ms |

per 5 s window: 200/s (of which answered in <= 1 s)
0s 99.8(99.8)  5s 100(100)  10s 100(100)  15s 100(100)  20s 100(100)  25s 100(100)  30s 599.8(71.6)  35s 586.4(0)  40s 0(0)  45s 0(0)  50s 0(0)  55s 0(0)  60s 0(0)  65s 0(0)  70s 0(0)  75s 0(0)  80s 80.2(0)  85s 141.8(0)  90s 91.6(0)  95s 175.8(0)  100s 63.4(0)  105s 76.6(0)  110s 64(0)  115s 139.4(0)  120s 36.6(0)  125s 99.4(0)  130s 100.6(0)  135s 100(63.2)  140s 100(100)  145s 100(100)  150s 100(100)  155s 100(100)  160s 100(100)  165s 100(100)  170s 100(100)  175s 100(100)

recovery after the load drops at t=120s: 20 s (first all-fast 5 s window)

peak CPU % (100 = one core) and PostgreSQL connections:
  api-gateway-1: 102.19
  recommendation-service: 103.55
  qdrant: 76.66
  metadataba-db: 14.97
  streaming-service-1: 16.74
  pg_connections: 26
