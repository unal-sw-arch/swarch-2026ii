
# B-con-throttle

| target req/s | offered | 200/s | errors % | 200 p50 | 200 p95 | 200 p99 | 429 | timeouts | Streaming probe p95 |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| 100 | 100 | 100 | 0 | 4 ms | 15 ms | 324 ms | 0 | 0 | 4 ms |
| 600 | 600 | 299.4 | 50.1 | 5 ms | 177 ms | 276 ms | 27050 | 0 | 3 ms |
| 100 | 100 | 100 | 0 | 4 ms | 10 ms | 38 ms | 0 | 0 | 3 ms |

429 responses: 27050, p95 2 ms, Retry-After 2

per 5 s window: 200/s (of which answered in <= 1 s)
0s 99.8(99.8)  5s 100(100)  10s 100(100)  15s 100(100)  20s 100(100)  25s 100(100)  30s 295.2(295.2)  35s 300.2(300.2)  40s 299.8(299.8)  45s 300(300)  50s 300.2(300.2)  55s 300(300)  60s 300(300)  65s 300(300)  70s 291.6(291.6)  75s 302.6(302.6)  80s 300(300)  85s 300.4(300.4)  90s 299.6(299.6)  95s 300(300)  100s 300.2(300.2)  105s 300(300)  110s 300.2(300.2)  115s 299.8(299.8)  120s 100.2(100.2)  125s 100(100)  130s 100(100)  135s 100(100)  140s 100(100)  145s 100(100)  150s 100(100)  155s 100(100)  160s 100(100)  165s 100(100)  170s 100(100)  175s 100(100)

recovery after the load drops at t=120s: 0 s (first all-fast 5 s window)

peak CPU % (100 = one core) and PostgreSQL connections:
  api-gateway-1: 29.95
  recommendation-service: 99.18
  qdrant: 60.21
  metadataba-db: 13.81
  streaming-service-1: 13.25
  pg_connections: 17
