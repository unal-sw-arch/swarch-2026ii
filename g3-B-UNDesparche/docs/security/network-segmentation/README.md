# Network Segmentation en UNDesparche

Implementación del patrón arquitectónico de seguridad **Network Segmentation** en el proyecto **UNDesparche** (`g3-B-UNDesparche`), como entrega del Laboratorio 4 de Arquitectura de Software (2026-II).

> **Alcance de las evidencias:** las tablas, diagramas y verificaciones de las
> secciones 2–7 documentan la topología de siete redes comprobada para el Lab 4
> en noviembre de 2026. La rama de Load Balancer conserva esas redes y agrega
> `events_backend` como octava red interna. La topología desplegada actual se
> describe en la [guía de Load Balancer](../../performance/load-balancer.md);
> las evidencias históricas de este informe no verifican esa ampliación.

---

## 1. Información del equipo y entrega

- **Equipo / Proyecto:** `g3-B` — **UNDesparche**
- **Integrantes:**
  - Deibyd Santiago Barragán Gaitán (`dbarragang@unal.edu.co`)
  - Jacobo Alzate Corredor (`jalzateco@unal.edu.co`)
  - Víctor Camilo Cañón Castellanos (`vcanonc@unal.edu.co`)
  - David Santiago Velásquez Gómez (`dvelasquezg@unal.edu.co`)
- **Patrón seleccionado:** Network Segmentation
- **Táctica arquitectónica:** Limitar el acceso (*Limit access / resist attacks*)
- **Rama dedicada:** `g3-b/security-network-segmentation`

---

## 2. Vista arquitectónica de despliegue

### 2.1 Diagrama de despliegue del Lab 4

La vista de despliegue actualiza el diagrama de infraestructura del proyecto (`Client`, `Local Host Docker` y `Cloud SaaS`) incorporando las zonas DMZ (`public`), interna (`backend`), de mensajería (`messaging`), restringida de datos (`data`) y las interfaces de salida dedicadas (`egress_*`), junto con las políticas de publicación (`ports:` frente a `expose:`).

- Diagrama PNG: [`diagrams/deployment-network-segmentation.png`](diagrams/deployment-network-segmentation.png)

![Vista de Despliegue Segmentada de UNDesparche](diagrams/deployment-network-segmentation.png)

**Precisiones sobre el diagrama:**
- **Alcance de la comunicación intra-red:** las zonas representan el aislamiento entre planos Docker (`internal: true` en `backend`, `data` y `messaging`); los contenedores que comparten una misma red `bridge` pueden alcanzar los puertos expuestos por sus pares dentro de esa red.
- **Dirección de conexión AMQP:** a nivel de despliegue, `notifications_service` (`:8090`) inicia la conexión TCP/AMQP hacia `rabbitmq:5672` dentro de `messaging` para consumir eventos.
- **Interfaces `egress_*`:** `egress_events`, `egress_inventory` y `egress_notifications` son redes `bridge` de conectividad saliente directa hacia los proveedores SaaS, no proxies ni componentes intermediarios.
- **Publicaciones en el host:** las redes `internal: true` no tienen publicaciones propias de los servicios internos; el API Gateway pertenece tanto a `backend` como a `public`, y expone únicamente `:8000` hacia el exterior a través de `public`.
- **Controles de aplicación complementarios:** la validación de ID Tokens de Firebase, el rechazo HTTP `401` ante tokens inválidos/demo o cabeceras suplantadas (`X-From-Gateway`, `X-User-*`) y la persistencia en `postgres_data` / `rabbitmq_data` complementan la segmentación en capa de red.

### 2.2 Diferencias entre el despliegue inicial y el segmentado del Lab 4

| Aspecto | Despliegue inicial (`bc935d9`) | Despliegue segmentado (actual) |
|---|---|---|
| **Redes Docker** | Red única implícita `default` compartida por los 8 contenedores | **7 redes explícitas** (`public`, `backend`, `data`, `messaging`, `egress_events`, `egress_inventory`, `egress_notifications`), sin uso de `default` |
| **Aislamiento externo de planos internos** | Ninguno (`default` con salida e ingreso según puertos) | `backend`, `data` y `messaging` declaradas con **`internal: true`** |
| **Puertos publicados en el host** | 9 puertos: `5172`, `8000`, `8001`, `8002`, `8003`, `8090`, `5432`, `5672`, `15672` | Únicamente **2 puertos**: `5172` (`frontend`) y `8000` (`gateway`) |
| **Tokens de demostración (`demo_user_*`, `mock_*`)** | Siempre habilitados en `gateway/app/deps.py` | **Desactivados por defecto** (`ALLOW_DEMO_AUTH=false`); responden `401` salvo activación explícita con advertencia en arranque |
| **Acceso desde segundo equipo en LAN** | Frontend apuntaba a `127.0.0.1:8000` y CORS fijo en `localhost`/`127.0.0.1` | `client.ts` resuelve dinámicamente el host del navegador si la URL configurada es loopback y `gateway` incluye `CORS_ORIGIN_REGEX` para redes privadas en puertos `5172`/`3000` |

### 2.3 Redes, membresías y salidas externas del Lab 4

| Red | Política | Miembros |
|---|---|---|
| `public` | `bridge` (salida externa; publica `5172` y `8000`) | `frontend`, `gateway` |
| `backend` | `bridge`, `internal: true` (sin publicaciones propias de servicios internos; `gateway` publica `8000` vía `public`) | `gateway`, `users`, `events`, `inventory` |
| `data` | `bridge`, `internal: true` (sin publicaciones propias de servicios internos) | `users`, `events`, `inventory`, `db` |
| `messaging` | `bridge`, `internal: true` (sin publicaciones propias de servicios internos) | `events`, `inventory`, `rabbitmq`, `notifications_service` |
| `egress_events` | `bridge` (interfaz de salida dedicada, sin puertos publicados) | `events` |
| `egress_inventory` | `bridge` (interfaz de salida dedicada, sin puertos publicados) | `inventory` |
| `egress_notifications` | `bridge` (interfaz de salida dedicada, sin puertos publicados) | `notifications_service` |

| Servicio | Destino externo (HTTPS) | Red utilizada como interfaz de salida |
|---|---|---|
| `gateway` | Firebase Auth | `public` |
| `events` / `inventory` | Firebase Storage | `egress_events` / `egress_inventory` |
| `notifications_service` | Brevo API / SMTP | `egress_notifications` |

> **Nota sobre contenedores multi-red e `internal: true`:** En Docker Compose, `internal: true` bloquea la conectividad externa sobre esa red, pero un contenedor conectado además a una red no interna (`gateway` en `public`; `events`, `inventory` y `notifications_service` en su respectiva `egress_*`) conserva salida saliente únicamente por esa segunda interfaz. Por su parte, `users`, `db` y `rabbitmq` quedan totalmente aislados de Internet y de la LAN.

**Matriz de conectividad permitida y bloqueada:**

| Origen | Destino permitido | Bloqueado por segmentación |
|---|---|---|
| Cliente externo / LAN | `frontend:5172`, `gateway:8000` | Acceso directo a `8001` (`users`), `8002` (`events`), `8003` (`inventory`), `8090` (`notifications_service`), `5432` (`db`), `5672`/`15672` (`rabbitmq`) |
| `frontend` (`public`) | `gateway:8000` | Comunicación directa hacia `users`, `events`, `inventory`, `notifications_service`, `db` y `rabbitmq` |
| `gateway` (`public`, `backend`) | `users:8001`, `events:8002`, `inventory:8003`, Firebase Auth (`public`) | Acceso directo a `db:5432`, `rabbitmq:5672`/`15672` y `notifications_service:8090` |
| `users` (`backend`, `data`) | `db:5432` (y pares en `backend`/`data`) | `rabbitmq:5672`, `notifications_service:8090` y salida a Internet |
| `events`, `inventory` | `db:5432`, `rabbitmq:5672`, Firebase Storage (`egress_*`) | Exposición entrante desde el host o desde `public` |
| `notifications_service` | `rabbitmq:5672`, Brevo (`egress_notifications`) | Acceso directo a `db:5432`, `users:8001` y publicación en host |
| `db` / `rabbitmq` | Pares en `data` / `messaging` | Salida a Internet y exposición de puertos en host |

---

## 3. Descripción del patrón, táctica y decisiones arquitectónicas

- **Táctica:** **Limitar el acceso** (*Limit access*) reduciendo la superficie de ataque expuesta al host y separando zonas de confianza en el plano de red.
- **Patrón:** **Network Segmentation**, adaptado del [ejemplo del curso (`swarch-patterns/security/network-segmentation`)](https://github.com/unal-sw-arch/swarch-patterns/tree/main/security/network-segmentation) a una arquitectura de 8 contenedores con Django REST, FastAPI, React/Vite, PostgreSQL y RabbitMQ.
- **Justificación:** En UNDesparche, `users`, `events` e `inventory` confían en las cabeceras internas `X-From-Gateway: true` y `X-User-*` inyectadas por el API Gateway tras validar los ID Tokens de Firebase. Si los puertos internos (`8001`–`8003`, `8090`, `5432`, `5672`, `15672`) o una red plana son alcanzables directamente, un atacante puede evadir al gateway y suplantar identidad o acceder a datos y colas. Adicionalmente, la desactivación por defecto de tokens demo (`ALLOW_DEMO_AUTH=false`) y el rechazo `401` ante suplantación en el gateway complementan —sin sustituir— el aislamiento de red.
- **Decisiones y compromiso (*trade-offs*):**
  1. `frontend` solo accede a las API a través de `gateway` (no comparte `backend`, `data`, `messaging` ni `egress_*`).
  2. `gateway` no pertenece a `data` ni a `messaging` (sin acceso directo a PostgreSQL ni RabbitMQ).
  3. Las comunicaciones entre pares que comparten una misma red (`backend`, `data` o `messaging`) permanecen permitidas en esta entrega (sin mTLS ni microsegmentación por servicio).
  4. Las redes `egress_*` y `public` permiten salida externa sin *allowlists* DNS/IP, mitigándose al mantener cardinalidad 1:1 en `egress_*` y sin puertos entrantes.
  5. Las direcciones IP se asignan dinámicamente por Docker IPAM y se descubren en tiempo de ejecución mediante inspección.
  6. El escenario excluye amenazas con control sobre el host, el daemon de Docker o un componente interno ya comprometido.

---

## 4. Escenario de seguridad formalizado

| Campo | Definición |
|---|---|
| **Fuente** | Humano, bot o programa no autorizado desde otro equipo de la LAN o desde un contenedor fuera de las redes autorizadas. |
| **Estímulo** | Intento de conexión directa a componentes internos, incluyendo solicitudes con cabeceras que intenten suplantar al gateway. |
| **Artefacto** | Users (`8001`), Events (`8002`), Inventory (`8003`), Notifications (`8090`), PostgreSQL (`5432`) y RabbitMQ (`5672`), incluida su consola administrativa (`15672`). |
| **Ambiente** | Sistema operativo en Docker Compose; únicamente `frontend` (`5172`) y API Gateway (`8000`) publican puertos. |
| **Respuesta** | Impedir conexiones directas desde orígenes no autorizados, conservando las comunicaciones legítimas. |
| **Medida** | Cero conexiones exitosas a los siete puertos internos (`8001`, `8002`, `8003`, `8090`, `5432`, `5672`, `15672`), con **3 intentos** por destino y origen y un **timeout de 5 s** por intento. Los controles positivos deben funcionar durante la misma ejecución. |

**Criterio de validez:** Tanto el rechazo inmediato (`ConnectionRefusedError`) como el agotamiento de conexión (`TimeoutError`) son resultados válidos de bloqueo. Una respuesta HTTP del componente interno —incluyendo `401` o `403`— demuestra que el tráfico alcanzó al componente y **no cuenta como aislamiento de red**. Del mismo modo, errores de permisos (`PermissionError`), resolución DNS (`gaierror`) o fallos de ejecución se clasifican como `ERROR` y tampoco cuentan como aislamiento.

---

## 5. Guía técnica reproducible

### 5.1 Requisitos previos, variables y credenciales

- **Sistema operativo probado:** Windows 11 Pro (`10.0.26300`, 64 bits), Docker `29.8.0`, Docker Compose `v5.5.1`.
- **Python 3.11+** (para ejecutar el verificador sin dependencias externas) y **Node.js 20+** (solo para validaciones locales de frontend).
- Copiar los archivos `.env.example` de cada servicio a `.env` (no versionar `.env` ni `firebase_credentials.json`):
  - `gateway/.env` (incluye `ALLOW_DEMO_AUTH=false` por defecto y opcional `CORS_ORIGIN_REGEX`).
  - `events_service/events_service/.env` e `inventory_service/inventory_service/.env` (`FIREBASE_STORAGE_BUCKET=undesparche.firebasestorage.app`).
  - `users_service/users_service/.env` y `frontend_web/.env`.
  - `notifications_service/.env` con `EMAIL_DRY_RUN=true` para pruebas seguras de mensajería sin envío real de correos.
  - Credenciales de servicio de Firebase en `gateway/firebase_credentials.json`, `events_service/firebase_credentials.json` e `inventory_service/firebase_credentials.json`.

### 5.2 Arranque, preparación de datos y validación local

Desde `g3-B-UNDesparche/`:

```bash
# 1. Construir y levantar la topología segmentada esperando healthchecks
docker compose up -d --build --wait

# 2. (Opcional si la BD está vacía) Sembrar datos iniciales vía docker compose exec
python seed_real_stack.py

# 3. Ejecutar pruebas unitarias del gateway (ALLOW_DEMO_AUTH y cabeceras)
docker compose exec -T gateway python -m unittest discover -s tests -v

# 4. Ejecutar pruebas unitarias del verificador
python -m unittest discover -s tests/security -p "test_*.py" -v

# 5. Ejecutar verificador completo en modo local (con --recreate y token Firebase sin eco)
python tests/security/verify_network_segmentation.py \
  --mode local \
  --target-host 127.0.0.1 \
  --recreate \
  --prompt-token \
  --evidence-dir docs/security/network-segmentation/evidence
```

> El verificador reporta `PASS` (`exit 0`) únicamente si todas las comprobaciones obligatorias ejecutadas aprueban y la validación está completa (incluido `/users/me/` con token real de Firebase); si falta un requisito obligatorio reporta `INCOMPLETE` (`exit 2`), y si falla una comprobación o ocurre un error de ejecución/permisos reporta `FAIL` (`exit 1`).
> Para pruebas controladas que requieran tokens `demo_user_*`/`mock_*` temporalmente, activar explícitamente `ALLOW_DEMO_AUTH=true` en el entorno al recrear `gateway`; el servidor emitirá una advertencia `SECURITY WARNING` en los logs al arrancar.

### 5.3 Procedimiento para el segundo equipo y configuración de LAN

1. Verificar la IP LAN del host donde corre Docker (p. ej., `ipconfig` → `192.168.0.7`).
2. En Windows Firewall del host, si los clientes LAN no alcanzan la web/API, habilitar **únicamente** los puertos públicos `5172` y `8000` en el perfil Privado (nunca los puertos internos):
   ```powershell
   New-NetFirewallRule -DisplayName "UNDesparche Public (5172,8000)" -Direction Inbound -Protocol TCP -LocalPort 5172,8000 -Action Allow -Profile Private
   ```
3. Copiar únicamente [`tests/security/verify_network_segmentation.py`](../../../tests/security/verify_network_segmentation.py) al segundo equipo de la misma red (solo requiere Python 3.11+, sin Docker ni paquetes `pip`).
4. Ejecutar desde el segundo equipo:
   ```bash
   python3 verify_network_segmentation.py \
     --mode remote \
     --target-host 192.168.0.7 \
     --source-label segundo-equipo-lan \
     --prompt-token \
     --evidence-dir ./evidence-remote
   ```
5. En el navegador del segundo equipo, abrir `http://192.168.0.7:5172` y verificar la carga de eventos e implementos contra `http://192.168.0.7:8000`.

### 5.4 Diagnóstico interno, solución de problemas y apagado seguro

- **Administración interna sin puertos publicados:**
  ```bash
  docker compose exec -T db psql -U undesparche -d undesparche_users -c "\l"
  docker compose exec -T rabbitmq rabbitmqctl list_queues
  docker compose logs -f gateway notifications_service
  ```
- **Puertos libres en el host antes de validar:** verificar en el equipo anfitrión que no existan servicios nativos previos ocupando los puertos del stack (`5432`, `5672`, `8001`–`8090`) para evitar falsos positivos al sondear `127.0.0.1`.
- **Apagado conservando volúmenes y datos:**
  ```bash
  docker compose down
  ```
  *(No usar `-v` para preservar `postgres_data` y `rabbitmq_data`.)*

---

## 6. Extractos relevantes de configuración y código

- **Redes y exposición en [`docker-compose.yml`](../../../docker-compose.yml):** solo `frontend` (`5172:5172`) y `gateway` (`8000:8000`) declaran `ports:`. La topología actual de ocho redes y el camino `gateway → events-lb → events/events-replica` se detallan en la [guía de Load Balancer](../../performance/load-balancer.md).
- **Interruptor `ALLOW_DEMO_AUTH` y CORS LAN en [`gateway/app/config.py`](../../../gateway/app/config.py) y [`gateway/app/deps.py`](../../../gateway/app/deps.py):**
  ```python
  ALLOW_DEMO_AUTH = os.getenv("ALLOW_DEMO_AUTH", "false").strip().lower() in {"1", "true", "yes", "on"}
  ...
  if id_token.startswith("demo_user_") or id_token.startswith("mock_"):
      if not config.ALLOW_DEMO_AUTH:
          raise _unauthorized("Demo authentication tokens are disabled.")
  ```
- **Advertencia al arrancar en [`gateway/app/main.py`](../../../gateway/app/main.py):** registra `logger.warning(...)` si `config.ALLOW_DEMO_AUTH` está activo y configura `CORSMiddleware` con `allow_origin_regex=CORS_ORIGIN_REGEX`.
- **Resolución dinámica del gateway en LAN en [`frontend_web/src/api/client.ts`](../../../frontend_web/src/api/client.ts):** `resolveGatewayUrl()` conserva `http://127.0.0.1:8000` en acceso local y sustituye el host por `window.location.hostname` cuando la aplicación se abre desde otra IP de la LAN.

## 7. Verificación, resultados observados y limitaciones

### 7.1 Resultados observados

El detalle completo y las evidencias se encuentran en [`evidence/verification-remote-20261130T024158Z.txt`](evidence/verification-remote-20261130T024158Z.txt), [`evidence/verification-local-20261130T024948Z.txt`](evidence/verification-local-20261130T024948Z.txt), [`evidence/docker-inspection.txt`](evidence/docker-inspection.txt), [`evidence/logs-selected.txt`](evidence/logs-selected.txt) y [`evidence/screenshots/`](evidence/screenshots/):

- **Pruebas unitarias:** `gateway/tests/test_security_auth.py` (**7/7 PASS** en `0.091 s`) y `tests/security/test_verifier_unit.py` (**6/6 PASS** en `3.064 s`).
- **Validación remota desde segundo equipo (`segundo-equipo-lan` → `192.168.0.7`, `20261130T024158Z`):** **`PASS` (`Validación=COMPLETA`, `19 PASS, 0 FAIL, 0 ERROR, 0 SKIPPED`)**:
  - Frontend (`:5172`), Gateway (`:8000`), `/events/`, `/inventory/implements/` y `/users/me/` con ID Token real de Firebase respondieron **`HTTP 200`** (verificado también en navegador con carga de eventos publicados).
  - Ausencia de token, token inválido, `demo_user_*`, `mock_*` y cabeceras suplantadas (`X-From-Gateway`/`X-User-*`) recibieron **`HTTP 401`**.
  - Los **7 puertos internos** (`8001`, `8002`, `8003`, `8090`, `5432`, `5672`, `15672`) registraron `0/3` conexiones (`TimeoutError`, ~15 s c/u; capturas en `:8001` y `:15672`).
- **Validación local con `--recreate` (`20261130T024948Z`):** **`66 PASS, 0 FAIL, 0 ERROR, 2 SKIPPED`** (`Ejecutadas=PASS`; `Validación=INCOMPLETA` únicamente por omitirse `--token` en dicha ejecución local, ya validado con **`HTTP 200`** en la corrida remota `20261130T024158Z`):
  - Salud 8/8 antes y después de sondas, configuración de 7 redes sin `default`, publicaciones exclusivas (`5172`, `8000`), controles positivos desde `frontend_web` (`http://gateway:8000/`) y contenedor ajeno (`http://host.docker.internal:8000/`), bloqueo `0/3` en **los 7 puertos internos** (`8001`, `8002`, `8003`, `8090`, `5432`, `5672`, `15672`), `0/3` por IP en las **15 interfaces internas**, restricción de `gateway` frente a `db`/`rabbitmq`, integración PostgreSQL y RabbitMQ → `notifications_service` (`[DRY-RUN]`), salidas externas (Firebase Auth, Storage, Brevo) y bloqueo de egreso en `users` (`Errno 101: Network is unreachable`).

### 7.2 Limitaciones

- La segmentación L2/L3 en Docker Compose no impide comunicación lateral entre microservicios que comparten la misma red (`backend`, `data` o `messaging`).
- Las cabeceras `X-From-Gateway` y `X-User-*` aún no están protegidas criptográficamente entre servicios (si un atacante comprometiera un contenedor dentro de `backend`, podría forjar cabeceras hacia sus pares).
- Las redes de salida `public` y `egress_*` no restringen destinos salientes por dominio o IP.

---

## 8. Recomendaciones

1. **Autenticación criptográfica entre servicios (mTLS o secreto/JWT firmado interno):** complementar el aislamiento de red con mTLS o firmas HMAC/JWT para `X-From-Gateway` y `X-User-*`, aplicable también a despliegues en Kubernetes, ECS o VMs independientes.
2. **Controles de egreso con *allowlists* (proxy HTTP/HTTPS o políticas DNS/L7):** restringir las redes de salida únicamente hacia los dominios estrictamente requeridos (`googleapis.com`, `firebasestorage.app`, `api.brevo.com`) mediante `NetworkPolicy`/Envoy/Squid.
3. **Principio de mínimo privilegio en PostgreSQL:** crear roles y credenciales separados para `users`, `events` e `inventory` limitados únicamente a su respectiva base de datos (`undesparche_users`, `undesparche_events`, `undesparche_inventory`), evitando compartir el superusuario `undesparche`.

---

## 9. Enlaces y referencias

- **Documentación del proyecto:** [`README.md` principal de UNDesparche](../../../README.md) · [`docker-compose.yml`](../../../docker-compose.yml)
- **Diagrama de despliegue:** [`deployment-network-segmentation.png`](diagrams/deployment-network-segmentation.png)
- **Evidencias:** [`latest-remote.json`](evidence/latest-remote.json) · [`verification-remote-20261130T024158Z.txt`](evidence/verification-remote-20261130T024158Z.txt) · [`latest-local.json`](evidence/latest-local.json) · [`verification-local-20261130T024948Z.txt`](evidence/verification-local-20261130T024948Z.txt) · [`docker-inspection.txt`](evidence/docker-inspection.txt) · [`logs-selected.txt`](evidence/logs-selected.txt) · [`screenshots/`](evidence/screenshots/)
- **PDF de entrega:** [`undesparche-network-segmentation.pdf`](../../../output/pdf/undesparche-network-segmentation.pdf)
- **Referencias externas:**
  - [Docker Compose Networking (`internal: true`)](https://docs.docker.com/reference/compose-file/networks/)
  - [UNAL Software Architecture Patterns — Network Segmentation](https://github.com/unal-sw-arch/swarch-patterns/tree/main/security/network-segmentation)

---

## 10. Topología actual tras Load Balancer

El despliegue conserva las siete redes del Lab 4 y añade `events_backend`
(`internal: true`). El Gateway solo puede llegar a Events a través de HAProxy;
las dos instancias HTTP conservan sus accesos a EventsDB, RabbitMQ y Firebase
Storage.

| Red | Política | Miembros actuales |
|---|---|---|
| `public` | `bridge`, salida al host | `frontend`, `gateway` |
| `backend` | `bridge`, `internal: true` | `gateway`, `users`, `inventory`, `events-lb` |
| `events_backend` | `bridge`, `internal: true` | `events-lb`, `events`, `events-replica` |
| `data` | `bridge`, `internal: true` | `users`, `events`, `events-replica`, `inventory`, `db`, `events-worker`, `events-migrate` |
| `messaging` | `bridge`, `internal: true` | `events`, `events-replica`, `inventory`, `rabbitmq`, `notifications_service`, `events-worker` |
| `egress_events` | `bridge`, salida externa dedicada | `events`, `events-replica` |
| `egress_inventory` | `bridge`, salida externa dedicada | `inventory` |
| `egress_notifications` | `bridge`, salida externa dedicada | `notifications_service` |

El Gateway no comparte `events_backend`, y Events no comparte `backend`. HAProxy
es el único componente que está conectado a ambas redes. El worker y el proceso
de migración tienen acceso a `data`; solo el worker comparte `messaging`.
Ninguno de estos servicios publica puertos al host.

El perfil ampliado se puede comprobar con:

```bash
python tests/security/verify_network_segmentation.py --mode local --profile load-balancer
```

La ejecución del 12 de diciembre de 2026 pasó las seis
comprobaciones: puertos, ocho redes, migración, acceso del Gateway al monitor de
HAProxy y bloqueo de Events por DNS e IP. El [resumen de evidencia](evidence/load-balancer-20261212T173736Z.json)
omite nombres del equipo e IP de sus interfaces.
