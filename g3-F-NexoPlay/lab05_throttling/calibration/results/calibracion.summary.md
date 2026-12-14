
# calibracion

| target req/s | offered | 200/s | errors % | 200 p50 | 200 p95 | 200 p99 | 429 | timeouts | Streaming probe p95 |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| 100 | 100 | 100 | 0 | 4 ms | 11 ms | 254 ms | 0 | 0 | 3 ms |
| 300 | 300 | 300 | 0 | 4 ms | 40 ms | 99 ms | 0 | 0 | 3 ms |
| 500 | 500 | 361 | 27.8 | 4743 ms | 9483 ms | 9873 ms | 0 | 4170 | 9 ms |
| 700 | 692.9 | 138.2 | 80.1 | 15493 ms | 25840 ms | 25855 ms | 0 | 16643 | 11113 ms |
| 1000 | 872.7 | 110 | 87.4 | 18671 ms | 22113 ms | 22114 ms | 0 | 14572 | - ms |

per 5 s window: 200/s (of which answered in <= 1 s)
0s 99.8(99.8)  5s 100(100)  10s 100(100)  15s 100(100)  20s 100(100)  25s 100(100)  30s 300(300)  35s 300(300)  40s 299.8(299.8)  45s 300.2(300.2)  50s 300(300)  55s 300(300)  60s 499.6(263)  65s 500(0)  70s 500.4(0)  75s 500(0)  80s 166(0)  85s 0(0)  90s 0(0)  95s 0(0)  100s 0(0)  105s 124.6(0)  110s 168.6(0)  115s 519.6(0)  120s 196.6(0)  125s 155.6(0)  130s 0(0)  145s 323.8(0)

recovery after the load drops at t=120s: not observed

peak CPU % (100 = one core) and PostgreSQL connections:
  api-gateway-1: 90.41
  recommendation-service: 102.49
  qdrant: 69.08
  metadataba-db: 13.9
  streaming-service-1: 17.54
  pg_connections: 26
