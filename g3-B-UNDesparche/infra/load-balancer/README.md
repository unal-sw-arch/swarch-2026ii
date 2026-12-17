# Events Load Balancer

`events-lb` is the internal HAProxy 3.2 frontend for the two Events HTTP
instances. The API Gateway sends its existing Events proxy requests to
`https://events-lb:8080` using mTLS; HAProxy validates each Events server
certificate and presents its own client certificate upstream. Client URLs and
Gateway authentication, caching, and subscription throttling remain unchanged.

## Runtime behavior

- `balance roundrobin` gives the equal-capacity instances equal weight.
- Each server is checked with `GET /health/ready/` every two seconds. Three
  consecutive failures mark it down; two successes bring it back.
- Both servers start `fully-down`. HAProxy starts independently and resolves
  the Compose DNS names at runtime, so container recreation can change an IP
  without requiring an HAProxy restart.
- HAProxy returns JSON `503` while both servers are down. A server response
  timeout is bounded at 25 seconds and returns HAProxy's `504` response.
- Retries are disabled so HAProxy cannot replay a request after a failure.
- Logs go to stdout in HTTP format and include the selected backend server for
  distribution checks.
- HAProxy listens with mTLS on port `8080` on the internal `backend` and
  `events_backend` networks. Its health endpoint is bound to the container
  loopback on port `8404`. Compose publishes no host port for HAProxy or Events.

## Network path

`gateway` is attached to `backend` but not `events_backend`. HAProxy is attached
to both `backend` and the internal `events_backend`; the two Events instances
are attached to `events_backend`, `data`, `messaging`, and `egress_events`.
This makes HAProxy the only path from the Gateway to Events while preserving
Events' database, notification, and external-storage connections.

## Image and configuration

Compose pins the official `haproxy:3.2-alpine` multi-platform manifest by
digest. The configuration is mounted read-only from `haproxy.cfg`. HAProxy uses
the `events-lb` server PEM and the `events-lb-client` PEM for mutual TLS. These
certificates are generated automatically: the `certs-init` service creates any
missing material in `certs/` before the services start, so **no manual step is
required**. Just run:

```powershell
docker compose up
```

(If you prefer to generate them by hand, `bash certs/generate_certs.sh` also
produces both PEMs, but it is optional.) To record the resolved image for a run:

```powershell
docker image inspect haproxy:3.2-alpine@sha256:7c37838c41c055e5105217cd118c26274a698c00d4a68c0b26271277f25c6b61 `
  --format '{{.Id}} {{json .RepoDigests}}'
```

The digest is an immutable manifest reference. Update it only when deliberately
upgrading the HAProxy image and record the new digest with the test evidence.

## Useful checks

```powershell
docker compose ps events events-replica events-lb
docker compose logs --since 10m events-lb
docker compose exec events-lb haproxy -c -f /usr/local/etc/haproxy/haproxy.cfg
```

Health checks and backend status are internal. No HAProxy stats or Events
health endpoint is routed through the public Gateway.
