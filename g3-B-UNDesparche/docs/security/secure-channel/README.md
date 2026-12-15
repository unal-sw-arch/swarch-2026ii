# Secure Channel (TLS/mTLS) en UNDesparche

Implementación del patrón arquitectónico de seguridad **Secure Channel** en el proyecto **UNDesparche** (`g3-B-UNDesparche`): cifrado y autenticación mutua (mTLS) entre el API Gateway, HAProxy y los servicios de negocio (Users, Events, Inventory).

El canal protege los encabezados de confianza `X-From-Gateway` / `X-User-*` y los datos sensibles en tránsito entre el Gateway y los servicios de dominio, complementando la [segmentación de red](../network-segmentation/README.md) con cifrado y autenticación criptográfica del origen.

---

## 1. Información del equipo y entrega

- **Equipo / Proyecto:** `g3-B` — **UNDesparche**
- **Integrantes:**
  - Deibyd Santiago Barragán Gaitán (`dbarragang@unal.edu.co`)
  - Jacobo Alzate Corredor (`jalzateco@unal.edu.co`)
  - Víctor Camilo Cañón Castellanos (`vcanonc@unal.edu.co`)
  - David Santiago Velásquez Gómez (`dvelasquezg@unal.edu.co`)
- **Patrón seleccionado:** Secure Channel
- **Táctica arquitectónica:** Mantener la confidencialidad de los datos (*Maintain data confidentiality*)
- **Spec de referencia:** [`.kiro/specs/secure-internal-channel`](../../../.kiro/specs/secure-internal-channel)

---

## 2. Escenario de atributo de calidad

| Elemento | Descripción |
|---|---|
| **Fuente** | Atacante o proceso malicioso en la red interna de contenedores o en el canal de comunicación. |
| **Estímulo** | Interceptación y captura de tráfico HTTP sin cifrar entre el API Gateway y los servicios internos, exponiendo tokens de sesión, credenciales `@unal.edu.co` y datos de reservas. |
| **Artefacto** | Canales de comunicación y puertos de red entre el API Gateway y los servicios de negocio. |
| **Entorno** | Sistema desplegado en contenedores Docker, en operación normal. |
| **Respuesta** | Cifrar extremo a extremo las comunicaciones internas mediante TLS/mTLS y rechazar toda conexión en texto plano. |
| **Medida de respuesta** | El 100% del tráfico interno capturado se observa cifrado y cualquier intento de conexión HTTP sin TLS es rechazado de inmediato. |

---

## 3. Arquitectura del canal

- **Servicios TLS/mTLS.** Users e Inventory usan Uvicorn; las dos instancias de Events usan Gunicorn. Cada servidor presenta su certificado y exige un certificado de cliente firmado por la CA.
- **Gateway como cliente mTLS.** El cliente HTTP del Gateway valida la CA y el hostname del endpoint y presenta `gateway-client.crt`.
- **HAProxy como cliente y servidor TLS.** Gateway se conecta a `events-lb:8080` con mTLS. HAProxy presenta su certificado de servidor y valida el certificado del Gateway. Hacia cada réplica de Events, HAProxy valida el certificado `events` y presenta `events-lb-client.crt`.
- **CA interna de un solo nivel.** Firma los certificados de Users, Events, Inventory y HAProxy, además de los certificados de cliente del Gateway y HAProxy.
- **Rechazo de texto plano por diseño.** Los puertos internos `8001`–`8003` y `8080` solo aceptan TLS; las conexiones HTTP fallan durante el handshake.

```
Gateway ── TLS/mTLS ──► Users :8001
   │                    Inventory :8003
   └── TLS/mTLS ──► HAProxy :8080 ── TLS/mTLS ──► Events 1 :8002
                                      └──────────► Events 2 :8002
```

**Alcance.** El canal seguro cubre `Gateway ↔ Users/Inventory` y `Gateway ↔ HAProxy ↔ Events`. El tráfico a PostgreSQL, RabbitMQ, Redis, el frontend y los proveedores SaaS de egreso queda fuera de este patrón y se apoya en la [segmentación de red](../network-segmentation/README.md).

---

## 4. Material criptográfico

### 4.1 Artefactos

Generados en el directorio `certs/` (ignorado por git salvo los scripts) por el
servicio `certs-init` ([`certs/ensure_certs.sh`](../../../certs/ensure_certs.sh)) o,
de forma manual, por [`certs/generate_certs.sh`](../../../certs/generate_certs.sh):

| Artefacto | Rol | SAN / CN |
|---|---|---|
| `ca.crt` / `ca.key` | CA interna (trust anchor) | `CN=UNDesparche Internal CA` |
| `users.crt` / `users.key` | Cert de servidor de Users | `SAN=DNS:users` |
| `events.crt` / `events.key` | Cert de servidor compartido por Events 1 y 2 | `SAN=DNS:events,DNS:events-replica` |
| `inventory.crt` / `inventory.key` | Cert de servidor de Inventory | `SAN=DNS:inventory` |
| `events-lb.crt` / `events-lb.key` | Cert de servidor de HAProxy | `SAN=DNS:events-lb` |
| `gateway-client.crt` / `gateway-client.key` | Cert de cliente del Gateway | `CN=gateway` |
| `events-lb-client.crt` / `events-lb-client.key` | Cert de cliente de HAProxy hacia Events | `CN=events-lb-client` |
| `events-lb.pem` / `events-lb-client.pem` | Bundles cert+clave requeridos por HAProxy | Material privado; no se versiona |

Las claves privadas **no se versionan** (`certs/.gitignore` excluye `*.key`, `*.pem`, `*.crt`, `*.csr`, `*.srl`).

### 4.2 Generación

**Automática (recomendada).** No se requiere ningún paso manual: al ejecutar
`docker compose up`, el servicio `certs-init` genera el material criptográfico en
`certs/` si falta y termina, antes de que arranquen los servicios. Es idempotente:
si los certificados ya existen, no regenera nada (no invalida un stack en marcha).
Para forzar una regeneración completa basta con borrar `certs/*.crt` y `certs/*.key`
y volver a levantar.

**Manual (opcional).** También puede generarse con el script, por ejemplo para
inspeccionar los certificados fuera de Docker:

```bash
# Linux / macOS, o Git Bash en Windows
bash certs/generate_certs.sh
```

En Windows sin openssl del sistema, puede usarse el de Git Bash; el script ya fija
`MSYS_NO_PATHCONV=1` para que `openssl` interprete correctamente los `-subj "/CN=..."`.
El contenedor `certs-init` usa su propio script `certs/ensure_certs.sh` (en `/bin/sh`
con el openssl de la imagen), que genera lo mismo solo cuando falta.

Verificación rápida de un certificado emitido:

```bash
openssl verify -CAfile certs/ca.crt certs/users.crt
openssl x509 -in certs/users.crt -noout -ext subjectAltName
```

### 4.3 Rotación

1. Borrar el material: `rm certs/*.crt certs/*.key` (conservando los scripts y `.gitignore`).
2. Volver a levantar los servicios TLS para que `certs-init` regenere CA, certificados de Events/HAProxy y bundles PEM; los servicios esperan a que termine y cargan el nuevo material al iniciar:
   `docker compose up -d --force-recreate certs-init users events events-replica events-lb inventory gateway`.
3. El parámetro `DAYS` de ambos scripts controla la validez (por defecto 825 días).

> **Nota de ámbito.** La CA es autofirmada y de laboratorio. Para un despliegue real conviene una CA gestionada (p. ej. de la plataforma Kubernetes/ECS) y rotación automatizada.

---

## 5. Configuración del despliegue

### 5.1 Variables del Gateway

| Variable | Valor en Compose | Descripción |
|---|---|---|
| `USERS_SERVICE_URL` | `https://users:8001` | Esquema HTTPS hacia los servicios |
| `EVENTS_SERVICE_URL` | `https://events-lb:8080` | Gateway verifica el certificado de HAProxy y envía su certificado de cliente |
| `INVENTORY_SERVICE_URL` | `https://inventory:8003` | |
| `INTERNAL_TLS_ENABLED` | `true` | Activa el canal seguro; `false` solo en pruebas unitarias |
| `INTERNAL_CA_PATH` | `/certs/ca.crt` | CA interna montada read-only |
| `GATEWAY_CLIENT_CERT_PATH` | `/certs/gateway-client.crt` | Cert de cliente mTLS |
| `GATEWAY_CLIENT_KEY_PATH` | `/certs/gateway-client.key` | Clave del cert de cliente |

`validate_config()` del gateway aborta el arranque con un mensaje claro si `INTERNAL_TLS_ENABLED=true` y falta alguno de esos archivos.

### 5.2 Arranque de un servicio (ejemplo Users)

```
uvicorn users_service.asgi:application --host 0.0.0.0 --port 8001 \
  --ssl-certfile /certs/users.crt --ssl-keyfile /certs/users.key \
  --ssl-ca-certs /certs/ca.crt --ssl-cert-reqs 2
```

El healthcheck de cada servicio realiza un handshake TLS real presentando el propio
certificado del servicio como cliente (firmado por la CA), de modo que un servicio
solo se reporta `healthy` si el canal mTLS está operativo.

---

## 6. Validación y evidencia

### 6.1 Verificador reproducible

[`tests/security/verify_secure_channel.py`](../../../tests/security/verify_secure_channel.py)
ejecuta todas las comprobaciones con el stack levantado y emite evidencia en
`docs/security/secure-channel/evidence/`. Las comprobaciones de red corren en
contenedores efímeros dentro de las redes `backend` y `events_backend`, por lo que
no requieren openssl, curl ni tcpdump en el host (solo Docker).

```bash
docker compose up -d
python tests/security/verify_secure_channel.py
```

### 6.2 Comprobaciones

| Grupo | Comprobación | Requisito | Cómo se evidencia |
|---|---|---|---|
| Canal mTLS activo | mTLS con cert adecuado responde en los 5 endpoints internos | 1.1, 3.1, 3.3 | `curl` con cert del Gateway o de HAProxy obtiene respuesta HTTP |
| Rechazo texto plano | HTTP plano rechazado en los 5 endpoints internos | 2.1, 2.2 | `curl` HTTP → `exit 52`, `http_code 000` |
| Rechazo sin cert | TLS sin cert de cliente rechazado en los 5 endpoints internos | 3.2 | `curl` sin `--cert` → `exit 56`, `http_code 000` |
| Regresión funcional | `/events/`, `/inventory/implements/`, `/users/me/`, multipart | 6.1, 6.2 | respuestas HTTP esperadas por el gateway |
| Captura de tráfico | pcaps de ambos saltos TLS sin datos en claro | 1.1, 1.3 | marcadores sensibles ausentes en Gateway→HAProxy y HAProxy→Events |

### 6.3 Captura de tráfico (medida de respuesta principal)

La captura usa `tcpdump` en los *network namespaces* del Gateway y HAProxy
(`docker run --network container:<servicio>`). Comprueba los saltos Gateway→HAProxy
y HAProxy→Events. Se verifica que en los bytes capturados no aparezcan en claro las cabeceras de confianza
(`X-From-Gateway`, `X-User-Email`, `X-User-Role`) ni el dominio institucional
(`unal.edu.co`).

Inspección manual del pcap (confirma segmentos TLS, no HTTP legible):

```bash
docker run --rm -v "$PWD/docs/security/secure-channel/evidence:/cap:ro" \
  --entrypoint sh nicolaka/netshoot:latest -c "tcpdump -r /cap/secure-channel-gateway.pcap -nn -c 12"
```

### 6.4 Resultado registrado

La evidencia `verification-20261214T235542Z` corresponde a la topología anterior con Events directo, antes de integrar HAProxy. La nueva verificación debe ejecutarse con Docker después de generar los certificados de HAProxy.

- El verificador actualizado comprueba cinco endpoints: Users, HAProxy, Inventory y las dos réplicas de Events.
- Captura ambos saltos TLS y revisa que no aparezcan marcadores sensibles en claro.
- La prueba de regresión funcional debe confirmar las rutas públicas a través del Gateway y HAProxy.

Archivos de evidencia:
- `evidence/secure-channel-gateway.pcap` y `evidence/secure-channel-events-backends.pcap` — capturas de ambos saltos TLS.
- `evidence/verification-<timestamp>.json` — resultado estructurado.
- `evidence/verification-<timestamp>.txt` — resumen legible.

---

## 7. Limitaciones conocidas

- La CA interna es autofirmada y de laboratorio; la rotación es manual (ver §4.3).
- El canal cubre `Gateway ↔ Users/Inventory` y `Gateway ↔ HAProxy ↔ Events`; el tráfico a PostgreSQL, RabbitMQ y Redis sigue sin cifrar dentro de sus redes `internal: true` (fuera de alcance de este patrón).
- La rotación de los certificados es manual; HAProxy debe recrearse después de regenerar sus bundles PEM.
