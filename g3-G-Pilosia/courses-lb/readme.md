# Laboratory 5 — Performance & Scalability: Load Balancer on `courses-service`

## 1. Team Information

* **Team Name:** Pilosia

* **Members:**
  * Alirio Hernando Martínez Barreto
  * Nicolas Pajaro Sanchez
  * Álvaro Andrés Romero Castro

* **Course Project:** Pilosia (Academic Course Management & Enrollment Platform)

* **Selected Pattern:** Load Balancer

* **Associated Tactic:** Maintain multiple copies of computations / manage resources


## 2. Architectural View

### Before (Baseline Topology)

All HTTP requests enter through `api-gateway` (`:8000` host -> `:8080` container) and route directly to a single instance of `courses-service` (`http://courses-service:8000`), which connects to PostgreSQL (`courses-db`) and publishes events to RabbitMQ (`rabbitmq`).

```
[Client / JMeter]
       |
       v
 [api-gateway] (:8000 -> :8080)
       |
       v  (1:1 direct connection)
[courses-service] (:8000)  ---> [rabbitmq] (:5672)
       |
       v
 [courses-db] (PostgreSQL :5432)

```

### After (Load-Balanced Topology)

An Nginx reverse proxy (`courses-lb`) is introduced between `api-gateway` (as well as `grades-service`) and multiple stateless replicas of `courses-service` (`--scale courses-service=3`).

```
[Client / JMeter]
       |
       v
 [api-gateway] (:8000 -> :8080)
       |
       v
  [courses-lb] (Nginx :8000, least_conn)
   /     |     \
  v      v      v
[cs-1] [cs-2] [cs-3]   (courses-service replicas)
  \      |      /
   +-----+-----+----> [rabbitmq] (:5672)
         |
         v
   [courses-db] (PostgreSQL :5432, row-level locking)

```

* **Affected Components:** `api-gateway`, `grades-service`, `courses-service` (scaled to 3 replicas).

* **Introduced Infrastructure:** `courses-lb` (`nginx:alpine`) configured via `./courses-lb/nginx.conf`.

* **Modified Connectors:** `API_TARGET` in `api-gateway` and `COURSES_SERVICE_URL` in `grades-service` updated from `http://courses-service:8000` to `http://courses-lb:8000`.

## 3. Pattern Description and Associated Tactic

* **Motivation:** `courses-service` handles both high-frequency catalog reads (`GET /api/courses`) and transactional enrollment writes (`POST /api/students/{code}/enrollments`). Under a single Uvicorn worker container, concurrent requests queue behind Python CPU/I/O execution and database round-trips.

* **Mechanism:** `courses-service` is stateless (session/domain state resides in `courses-db`, and domain events are published to `pilosia.events`). Scaling `courses-service` to multiple replicas behind `courses-lb` (`least_conn`) distributes incoming TCP/HTTP connections across independent processes while preserving concurrency safety via PostgreSQL `SELECT ... FOR UPDATE OF g` locks on `course_groups`.

* **Limitations & Trade-offs:**

  * Increases aggregate CPU and memory footprint on the host.

  * Shifts the potential bottleneck downstream to `courses-db` connection limits and lock contention on popular `group_id` rows, as well as per-request RabbitMQ connection overhead in `publish_event`.

## 4. Six-Part Quality Scenario

| Element | Specification | 
| ----- | ----- | 
| **Source** | Students browsing the course catalog and submitting enrollments via the web client / `api-gateway` | 
| **Stimulus** | Concurrent requests to `GET /api/courses` and `POST /api/students/{code}/enrollments` across 1, 50, 200, and 500 active virtual users | 
| **Artifact** | `api-gateway`, `courses-lb`, `courses-service` replicas, `courses-db`, and `rabbitmq` | 
| **Environment** | Local Docker Compose environment under normal to peak/overload traffic | 
| **Response** | `courses-lb` balances requests across 3 healthy `courses-service` instances using `least_conn` while PostgreSQL row locks prevent over-enrollment | 
| **Response measure** | Target p95 latency $\le 400\text{ ms}$, throughput $\ge 150\text{ req/s}$ at 200 active users, and unexpected `5xx` error rate $< 1\%$ prior to the knee | 

## 5. Running the new Implementation

The base `docker-compose up` command used still works as nornal. But now many instances of `courses-service` may be instantiated with:

```bash
docker-compose up --build -d --scale courses-service=3
```

where the 3 can be replaced with the required amount of instances of `courses-service` to create. The load balancer will then be able to distribute work between these copies.

If for example a administrator expects a need for more instances, they can create them with almost the same command and recreate the load balancer with:

```bash
docker-compose up -d --scale courses-service=4 --no-recreate
docker-compose up -d --force-recreate courses-lb
```

Also for testing the load balancer, it is important to disable throttling so the requests from the tester aren't rejected because they come from a single source. As such the build command for this is:

```bash
docker-compose --env-file test/.env up --build -d --scale courses-service=3
```

## 6. Configuration & Code Snippets

### `./courses-lb/nginx.conf`

```nginx
upstream courses_backend {
    least_conn;
    server courses-service:8000;
}

server {
    listen 8000;

    location /api/health {
        proxy_pass http://courses_backend/api/health;
    }

    location / {
        proxy_pass http://courses_backend;
        proxy_set_header Host $host;
        proxy_set_header X-Real-IP $remote_addr;
        proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
    }
}

```

* **Decision Rationale:** `least_conn` was selected over round-robin because `GET /api/courses` (read-heavy) and `POST /api/students/{code}/enrollments` (transactional write + RabbitMQ publish) have asymmetric execution durations. Docker's embedded DNS resolves `courses-service` across all active replica IPs.

### `docker-compose.yml` (Relevant Excerpt)

```yml
  api-gateway:
    build: ./api-gateway
    environment:
      API_TARGET: http://courses-lb:8000
      GRAPHQL_TARGET: http://grades-service:4000
      NOTIFICATIONS_TARGET: http://notifications-service:8081
      STATS_TARGET: http://stats-service:8082
    ports:
      - "8000:8080"
    depends_on:
      - courses-lb
      - grades-service
      - notifications-service
      - stats-service

  courses-lb:
    image: nginx:alpine
    volumes:
      - ./courses-lb/nginx.conf:/etc/nginx/conf.d/default.conf:ro
    depends_on:
      - courses-service

  courses-service:
    build: ./courses-service
    environment:
      DATABASE_URL: postgresql://pilosia:pilosia@courses-db:5432/courses_db
      CURRENT_PERIOD: "2025-2"
      RABBITMQ_URL: amqp://pilosia:pilosia@rabbitmq:5672/
    depends_on:
      courses-db:
        condition: service_healthy
      rabbitmq:
        condition: service_healthy

```

## 7. Load-Testing Method

* **Tested User Flow:**

`GET /api/courses` (catalog lookup).

* **Environment & Independence:**

  * Host specs: 12 `Cores`, 8GB of `RAM`, on `windows`.

  * Execution note: Jmeter ran on the same computer as the system.

* **Test Plan & Inputs:** Saved at `test/swarch-L5.jmx`.

* **Workload Parameters:**

  * Concurrency levels: `1`, `50`, `200`, `500` active threads.

  * Ramp-up period: `30s` | Steady-state duration: `120s`.

* **Headless Execution Command:**

  ```bash
  jmeter n -t swarch-L5.jmx \
    -Jthreads=500 -Jrampup=30 -Jduration=120 \
    -l results/after-500.jtl \
    -e -o results/report-after-500
  ```

## 8. Results

### Measured Performance Table

| Phase | Active users | Avg latency (ms) | p95 latency (ms) | Throughput (req/s) | Unexpected error rate (%) | 
| ----- | ----- | ----- | ----- | ----- | ----- | 
| Before | 1 | 856 | 856 | 1.17 | 0 | 
| Before | 50 | 28.86 | 63.95 | 1.70 | 0 | 
| Before | 200 | 25.63 | 35 | 6.72 | 0 | 
| Before | 500 | 29.49 | 47.85 | 16.77 | 0 | 
| After | 1 | 557 | 557 | 1.80 | 0 | 
| After | 50 | 39.36 | 196.30 | 1.70 | 0 | 
| After | 200 | 22.70 | 30 | 6.72 | 0 | 
| After | 500 | 36.28 | 52.9 | 16.79 | 0 | 

### Error Interpretation & Knee Analysis

* **Knee Determination:**

  * In both cases it seems to have a knee at 200, the test likely isn't enough to determine the eficacy of the changes due to it running in the same machine.

## 9. Discussion

* **Improvements Observed:** No real improvement at such low users, and running in the same device.

* **Regressions & Overhead:** While the changes seem to increase latency, this may be the small overhead of the load balancer, and for more users the actual curves may reveal the eficacy of the method.

* **Bottleneck Shift (Observation vs. Inference):**

  * *Observation:* No particular errors observed or spikes in cpu usage.

  * *Inference:* Once `courses-service` horizontal capacity increases, serialization on `SELECT ... FOR UPDATE OF g` in `courses-db`, new PostgreSQL connections per request (`psycopg.connect` in `db.py`), and synchronous `pika.BlockingConnection` setup per enrollment become the primary throughput ceilings.

* **Experimental Limitations:** For testing it seems better to do so in separate devices, and for beast results it'd be even better if resources lived in more than one computer. But due to the limitations of this implementation it's out of scope.

## 10. Recommendations

1. **Introduce Database Connection Pooling (`psycopg_pool`):** In `courses-service/app/db.py`, each request opens and closes a new PostgreSQL TCP connection (`psycopg.connect`). Replacing this with a bounded connection pool per replica reduces handshake latency and prevents `max_connections` exhaustion in `courses-db` as replica count grows.

2. **Reuse RabbitMQ Connections/Channels:** In `courses-service/app/main.py`, `publish_event` creates a fresh `pika.BlockingConnection` on every enrollment creation and cancellation. Maintaining a shared connection/channel with reconnect logic eliminates AMQP handshake overhead under bursty write traffic.

3. **Add Active Health Checks & Gunicorn/Uvicorn Worker Tuning:** Configure Nginx `max_fails` and `fail_timeout` on upstream servers and tune worker counts per container based on available vCPUs so unhealthy or saturated replicas are bypassed promptly.

4. **Distributing the system:** For this implementation to be even more useful it would be better to distribute the load between multiple computers as to allow better growth. But this escapes the limits of this implementation.