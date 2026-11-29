# Laboratory 4 - Security

**Course:** Software Architecture  
**Semester:** 2026-II

## 1. Team information

| Field | Response |
|---|---|
| Team / project | G - Pilosia / Pilosia |
| Members | Alirio Hernando Martinez Barreto; Alvaro Andres Romero Castro; Nicolas Pajaro Sanchez |
| Selected pattern | **Reverse Proxy**, implemented through the existing API Gateway |
| Applied security tactic | Throttling / limiting incoming work per client |

Pilosia is a distributed academic system with a frontend for students and teachers, an administrative dashboard, an API Gateway, and four logic services. The services publish or query data in PostgreSQL, MongoDB, Redis, and RabbitMQ. The complete project details are available in the [main README](../README.md).

## 2. Architectural view

The trust boundary is between the untrusted network (browsers and external clients) and Docker Compose's internal network. The API Gateway acts as the single public proxy for the services and applies the limiter before forwarding requests.

```mermaid
flowchart LR
    C[External client] -->|HTTP :8000| G[api-gateway\nGo]

    subgraph B[Docker internal network - private boundary]
        G -->|HTTP /api| CS[courses-service]
        G -->|HTTP /graphql| GS[grades-service]
        G -->|HTTP /notifications| NS[notifications-service]
        G -->|HTTP /stats| SS[stats-service]
        CS --> CDB[(courses-db)]
        GS --> GDB[(grades-db)]
        NS --> NDB[(notifications-db)]
        SS --> SDB[(stats-db)]
    end

    G --- LM[Middleware\nrateLimit by IP]
```

The introduced changes are:

- `api-gateway` remains the controlled intermediary between the client and every backend logic service.
- The `logging(rateLimit(mux))` middleware is incorporated before routing.
- Every proxy route passes through the same limiter; `/health` is excluded so it does not affect container health checks.
- The published port remains `8000:8080`, while the services and databases do not publish ports to the host in `docker-compose.yml`.

The previous architecture and its C&C, deployment, and layer views are in [docs](../docs/).

## 3. Pattern description and tactic

The **Reverse Proxy** pattern introduces an intermediary that receives external requests and directs them to the corresponding internal component. In Pilosia, the existing API Gateway assumes this responsibility and prevents the interfaces from directly contacting the logic services.

The limiter implements the **Throttling** tactic inside the proxy: it identifies the client by IP address, maintains a `rate.Limiter` for each client, and rejects excess requests with `429 Too Many Requests`.

Benefits:

- Centralizes traffic control at a single entry point.
- Hides internal endpoints and reduces the exposed host surface.
- Protects course, grade, notification, and statistics operations from excessive bursts.
- Returns immediate `429` responses without consuming backend service resources.

Trade-offs and limitations:

- The limiter is local to each gateway instance and does not share state across replicas.
- The IP key may group users behind a shared NAT or proxy.
- The proxy may become a single point of failure if no redundancy is provided.
- The prototype uses local HTTP without TLS; this laboratory does not replace authentication or authorization.

## 4. Quality scenario

| Element | Definition |
|---|---|
| Source | An external client authorized to make public requests that generates an accidental or malicious burst. |
| Stimulus | It sends more requests than the configured budget to the API Gateway. |
| Artifact | Routes published by `api-gateway`, especially `/api/students/{id}/enrollments`, and the `courses-service` resources. |
| Environment | Pilosia is operating normally with Docker Compose. Internal services remain in the private Docker network and the gateway publishes port `8000`. |
| Response | The middleware limits the client by IP: it allows 5 requests per second with an initial burst capacity of 5 and responds with `429` to additional requests. It includes `Retry-After: 1`. |
| Response measure | In a controlled test with 1000 requests and concurrency 20, at least one legitimate request receives `200`, at least one excess request receives `429`, and the number of accepted requests does not exceed the configured limit. |

The test uses a real project route and verifies both accepted traffic and blocked excess traffic. The threshold is measurable because `429` distinguishes rejected work from `200` or backend responses.

## 5. Implementation steps

### Prerequisites

- Docker Desktop with Docker Compose.
- Go 1.22 or later only if commands are run outside the container.
- `hey` to reproduce the load test.

```powershell
go install github.com/rakyll/hey@latest
docker compose up --build
```

### Modified or relevant files

- [`main.go`](main.go): creates the proxy, registers routes, and applies `logging(rateLimit(mux))`.
- [`Dockerfile`](Dockerfile): packages the Go binary into a container image with no additional tools.
- [`../docker-compose.yml`](../docker-compose.yml): publishes the gateway on `8000:8080` and keeps backends internal.
- [`go.mod`](go.mod): declares `golang.org/x/time/rate`.
- [`without-rl.png`](without-rl.png) and [`with-rl.png`](with-rl.png): evidence before and after the change.

### Limiter configuration

1. The IP is obtained from `r.RemoteAddr` using `net.SplitHostPort`.
2. `getLimiter` creates or reuses a limiter associated with that IP.
3. Each new limiter uses `rate.NewLimiter(5, 5)`:
   - rate: 5 requests per second;
   - burst: up to 5 immediate requests.
4. If `limiter.Allow()` returns false, the system responds with `429` and `Retry-After: 1`.
5. `/health` is excluded from the limiter.

The current configuration is defined in code. This implementation does not use private keys, tokens, or credentials.

## 6. Relevant code and configuration

Middleware registration and proxy routes:

```go
server := &http.Server{
    Addr:              ":" + env("PORT", "8080"),
    Handler:           logging(rateLimit(mux)),
    ReadHeaderTimeout: 10 * time.Second,
}

mux.Handle("/api", proxy(apiTarget))
mux.Handle("/api/", proxy(apiTarget))
```

Limiter creation and enforcement:

```go
limiter := rate.NewLimiter(5, 5)

if !limiter.Allow() {
    w.Header().Set("Retry-After", "1")
    http.Error(w, "Too Many Requests", http.StatusTooManyRequests)
    return
}
```

Gateway exposure in Docker Compose:

```yaml
api-gateway:
  build: ./api-gateway
  ports:
    - "8000:8080"
```

## 7. Verification and results

### Baseline: before the limiter

The following command sent 1000 requests with concurrency 20 to a real enrollment route:

```powershell
hey -n 1000 -c 20 http://localhost:8000/api/students/20231002/enrollments
```

Observed result:

- 1000 responses were accepted with `200`.
- Total time: `8.3990 s`.
- Requests per second: `120.3757`.

![Without limiting](without-rl.png)

This shows that the gateway accepted a burst without control and could consume `courses-service` resources.

### Positive test

```powershell
curl.exe -i http://localhost:8000/health
curl.exe -i http://localhost:8000/api/students/20231002/enrollments
```

Expected behavior:

- `/health` must return `200` and `{"status":"ok"}`.
- A first legitimate request to `/api/...` must be forwarded to the backend and return a valid response or `502` if the service is unavailable.

### Mitigation test

```powershell
1..20 | ForEach-Object {
    curl.exe -s -o $null -w "HTTP %{http_code}`n" http://localhost:8000/api/students/20231002/enrollments
}

hey -n 1000 -c 20 http://localhost:8000/api/students/20231002/enrollments
```

Observed result after implementing the limiter:

- The burst test produced approximately `7` `200` responses and `993` `429` responses.
- Total time: `0.5360 s`.
- Requests per second: `1865.5429`.
- `429` responses include `Retry-After: 1`.

![With limiting](with-rl.png)

The comparative results are:

| Test | 200 | 429 | Accepted load |
|---|---:|---:|---|
| Without limiter | 1000 | 0 | 100% |
| With limiter | 7 | 993 | 0.7% |

The test validates desired behavior under excess traffic and the positive behavior of the real route. It does not demonstrate per-user identification behind NAT or replace authentication testing.

## 8. Recommendations

1. For deployments with multiple replicas or Kubernetes, store counters in shared Redis or configure an Ingress-native limiter so every gateway instance applies the same budget.
2. In architectures based on another stack, use the reverse proxy's native mechanism (for example, Nginx `limit_req`) and assign a different value to expensive endpoints while retaining `429` and `Retry-After` observability.
3. Before production deployment, add TLS with a valid certificate, authentication, authorization, and rules based on identity rather than relying only on IP.
4. Export accepted and rejected request counters to Prometheus or an equivalent tool to alert on abuse trends.

## Changes
