# Laboratorio 5: Performance & Scalability

![Prometeo](../diagrams/Prometeo_banner.png)

> **Estado del documento.** Las secciones 1 a 6 describen el patrón
> implementado y verificado en la rama `lab05-performance-and-scalability`. Las
> secciones 7 a 10 documentan el método acordado y las mediciones ejecutadas en
> el entorno de la sección 7; todos los valores de la sección 8 provienen de los
> `.jtl` de esa corrida.

---

# 1. Team information

**Equipo:** 3-D-Prometeo

**Integrantes:**

- Daniel Aguilar Castro
- Omar Chaparro Flechas
- Baruj Vladimir Ramirez Escalante
- David Alejandro Herrera Novoa
- Cristian Camilo Castillo Meneses

**Proyecto:** Prometeo, un sistema de operación y administración de restaurante
que corre en la red local del establecimiento. Un servidor levanta el backend con
Docker Compose: servicios C++/Drogon por dominio detrás de un gateway NGINX,
PostgreSQL por dominio, MongoDB para reportes y RabbitMQ para los eventos entre
servicios. Los meseros usan el cliente operativo Flutter y el administrador usa
el cliente administrativo.

**Patrón seleccionado:** Load Balancer sobre el servicio `operation`.

**Reparto del trabajo:**

| Rol | Integrante | Responsabilidad |
| :--- | :--- | :--- |
| P1 | David Alejandro Herrera Novoa | Implementación del patrón (Compose, NGINX, pruebas del gateway, decisión 0007) |
| P2 | Daniel Aguilar Castro | Plan JMeter con firma DPoP |
| P3 | Omar Chaparro Flechas | Servidor de pruebas, datos y monitoreo |
| P4 | Cristian Camilo Castillo Meneses | Ejecución de las pruebas, tabla, gráficos y análisis de la rodilla |
| P5 | Baruj Vladimir Ramirez Escalante | Diagrama, integración de este README, PDF y Pull Request |

---

# 2. Architectural view

El diagrama C&C completo del sistema está en el
[README principal](../README.md#component-and-connector-cc-structure). Este laboratorio solo
cambia el tramo que va del gateway al servicio `operation`.

## 2.1 Antes y después

**Antes:** el gateway envía todo `/api/v1/operation` a un único contenedor.

```mermaid
flowchart LR
    C[Clientes Flutter] -->|HTTPS :8443| G[api_gateway NGINX]
    G -->|HTTPS proxy_pass operation:8080| O[operation x1]
    O -->|TLS verify-full| P[(PostgreSQL prometeo_operation)]
    O -->|AMQP/TLS| R[RabbitMQ]
```

**Después:** el gateway reparte entre tres réplicas con `least_conn`.

```mermaid
flowchart LR
    C[Clientes Flutter] -->|HTTPS :8443| G[api_gateway NGINX]
    G --> U{{upstream operation_pool<br/>least_conn<br/>max_fails=2 fail_timeout=10s}}
    U -->|HTTPS| O1[operation-1]
    U -->|HTTPS| O2[operation-2]
    U -->|HTTPS| O3[operation-3]
    O1 & O2 & O3 -->|TLS verify-full| P[(PostgreSQL prometeo_operation)]
    O1 & O2 & O3 -->|AMQP/TLS| R[RabbitMQ]
    style U fill:#fde7c8,stroke:#d9822b
    style O2 fill:#fde7c8,stroke:#d9822b
    style O3 fill:#fde7c8,stroke:#d9822b
```

Los elementos en naranja son los nuevos. La implementación solo es un cambio
dentro del API Gateway.

## 2.2 Componentes afectados

| Componente | Antes | Después |
| :--- | :--- | :--- |
| `api_gateway` (NGINX 1.28) | `proxy_pass https://operation:8080` | `upstream operation_pool` con `least_conn`, descubrimiento por DNS de Docker y health check pasivo |
| `operation` (C++/Drogon) | 1 contenedor | 3 réplicas, configurables con `OPERATION_REPLICAS` |
| PostgreSQL `prometeo_operation` | 1 instancia | Sin cambios. Las tres réplicas comparten la misma base |
| RabbitMQ | 1 publicador de eventos de operación y 1 consumidor por cola | 3 publicadores. Las colas de catálogo y de permisos pasan a tener 3 consumidores que se reparten los mensajes |

No cambian rutas, contratos HTTP, eventos ni esquema de base de datos. Los
clientes siguen usando la misma URL.

---

# 3. Pattern description and tactic

**Patrón:** Load Balancer.
**Táctica asociada:** mantener varias copias de la computación.

## 3.1 Motivación

Todas las escrituras de pedidos pasan por `operation`, y hoy ese servicio es un
solo proceso. En `services/operation/main.cpp` tiene 2 hilos de Drogon, un
`WorkerPool(2, 32)` (2 hilos de trabajo y una cola de 32 tareas) y un máximo de
256 conexiones. Cuando la cola se llena, el servicio responde
`503 DATABASE_UNAVAILABLE` sin intentar la operación. En hora pico ese es el
primer límite que esperamos alcanzar.

## 3.2 Mecanismo esperado

Con 3 réplicas hay 6 hilos de trabajo, 96 lugares en cola y hasta 768 conexiones
para la misma demanda. El gateway sigue mostrando una sola ruta, así que los
clientes no se enteran del cambio. `least_conn` envía cada petición a la réplica
con menos peticiones en curso, lo que conviene porque un cobro tarda más que una
lectura.

Las réplicas no guardan estado propio entre peticiones. La protección contra la
reutilización de pruebas DPoP vive en la tabla `public.dpop_replays` de la base,
así que una prueba usada en una réplica también queda rechazada en las otras.

## 3.3 Limitaciones

El balanceo solo ayuda mientras el cuello de botella sea `operation`. Hay tres
recursos que pueden saturarse antes y limitar la mejora:

- **PostgreSQL** es una sola instancia, y `operation` abre una conexión TLS
  nueva en cada consulta (clase `Database` en `features/halls/postgres.cpp`).
- **La CPU del servidor** es la misma para las tres réplicas.
- **El bloqueo de la fila `hall`.** Toda escritura de pedidos bloquea primero la
  fila de su salón, así que las escrituras de un mismo salón se atienden de una
  en una, sin importar cuántas réplicas haya.

Si la medición muestra poca mejora, el monitoreo de la sección 7 debe decir cuál
de estos recursos se saturó.

La decisión completa, con sus consecuencias, está en
[0007](../docs/arquitectura/decisiones/0007_balanceo_operation_lab05.md).

---

# 4. Quality scenario

| Elemento | Descripción |
| :--- | :--- |
| **Fuente** | Clientes operativos Flutter de los meseros de todos los salones, simulados con JMeter. |
| **Estímulo** | 500 usuarios concurrentes repiten sin pausa el flujo de un pedido: crearlo, agregar 3 productos en lote y cobrarlo. |
| **Artefacto** | Peticiones de escritura de pedidos (`POST` de creación, `items/batch` y `close`) que atiende el servicio `operation`. |
| **Entorno** | Sobrecarga. Un restaurante lleno tiene unos 20 meseros; 500 usuarios es una prueba de capacidad sobre el servidor único con Docker Compose. |
| **Respuesta** | El sistema atiende la carga de pedidos que le llega sin rechazar ni perder peticiones. |
| **Medida de respuesta** | Durante la ventana estable de 2 minutos: p95 del tiempo de respuesta de 500 ms o menos, al menos 100 peticiones exitosas por segundo y menos de 1 % de errores. |

**Cómo se lee la medida:**

- El tiempo de respuesta es el que registra JMeter desde que envía la petición
  hasta que recibe el último byte de la respuesta.
- p95 = 500 ms significa que al menos 95 de cada 100 peticiones exitosas tardan
  500 ms o menos. Se calcula solo con peticiones exitosas.
- Un error es cualquier respuesta distinta de la esperada en cada paso (201, 200
  y 200) o una petición sin respuesta. Los errores se reportan aparte, por tipo.
- La cohorte estable incluye las peticiones que **comienzan** en los 120 segundos
  de la ventana; se conserva su resultado aunque terminen durante el drenaje.
  No se excluyen por tardar más ni por fallar después del límite. La tasa de
  éxitos de esa cohorte usa el denominador fijo de 120 segundos y debe distinguirse
  de un conteo de respuestas completadas estrictamente dentro de la ventana.
- Son metas de diseño. Se confirman o se descartan con los datos de la sección 8.

---

# 5. Implementation steps

## 5.1 Prerrequisitos

- Linux con Docker Engine y Docker Compose v2, sin ejecutar como root.
- Python 3 y OpenSSL, que usa `scripts/local/prepare_dev.py` para generar TLS,
  claves JWT y credenciales.
- Para JMeter: Java 17 o superior y Apache JMeter 5.6.3.

## 5.2 Secuencia de cambios

| Paso | Archivo | Cambio |
| :--- | :--- | :--- |
| 1 | `docker-compose.yml` | `deploy.replicas: ${OPERATION_REPLICAS:-3}` en el servicio `operation` |
| 2 | `api_gateway/default.conf.template` | `resolver` de Docker, `upstream operation_pool` y `proxy_pass https://operation_pool` en las dos `location` de operación |
| 3 | `api_gateway/nginx.conf` | Campo `upstream` (`$upstream_addr`) en el log `safe`, para ver qué réplica atendió cada petición |
| 4 | `api_gateway/tests/test_gateway.py` | Prueba `test_operation_pool_balances_replicas` y comprobación del nuevo campo del log |
| 5 | `api_gateway/Dockerfile` | La etapa `config-test` ya no falla cuando BuildKit monta `/etc/hosts` en solo lectura |
| 6 | `laboratory_05/smoke_load_balancer.py` | Prueba de humo del flujo que luego mide JMeter |

Durante la verificación apareció un error que ya existía en el cliente admin: usaba
un parámetro `cameraLeading` que el paquete compartido `hall_layout_editor` no
tenía, y `flutter analyze` fallaba. Se agregó el parámetro al paquete, con su
prueba.

## 5.3 Comandos

Línea base, antes del patrón. Se mide con el commit `df3cf1e`, previo a este
cambio:

```bash
git checkout df3cf1e
bash scripts/local/start_stack.sh --prepare --host prometeo --host DIRECCION_LAN \
  --enable-development-fixtures
```

Con el patrón (3 réplicas por defecto):

```bash
git checkout lab05-performance-and-scalability
bash scripts/local/start_stack.sh
docker compose --env-file .local/dev.env ps operation        # 3 contenedores
```

Cambiar el número de réplicas sin tocar archivos:

```bash
OPERATION_REPLICAS=1 docker compose --env-file .local/dev.env \
  --profile realtime up -d --no-build --wait operation
```

Pruebas del gateway (el build ejecuta `nginx -t` y las 16 pruebas):

```bash
docker build --target config-test \
  --add-host identity=127.0.0.1 --add-host catalog=127.0.0.1 \
  --add-host reports=127.0.0.1 \
  --tag prometeologin-gateway:config-test api_gateway
```

Prueba de humo y reparto entre réplicas. Necesita el stack preparado con
`--enable-development-fixtures`, porque usa los usuarios `admin` y `daguilastro`:

```bash
python3 -B laboratory_05/smoke_load_balancer.py \
  --origin https://localhost:8443 --ca .local/ca/ca.crt --cycles 30 --workers 6
docker compose --env-file .local/dev.env logs gateway \
  | grep -o '"upstream":"[^"]*"' | sort | uniq -c
```

El script inicia sesión como admin y como mesero, crea un salón con el mesero
asignado, un menú, una categoría y un producto, y espera a que el producto
llegue a `operation` por RabbitMQ. Después ejecuta ciclos concurrentes de pedido
externo, lote de 3 productos y cobro en efectivo. Termina con código 1 si alguna
respuesta no es la esperada. `--origin` debe coincidir con `PUBLIC_API_ORIGIN`
de `.local/dev.env`, porque las pruebas DPoP se validan contra esa URL.

**Docker Desktop en Windows o macOS.** Los scripts del stack exigen Linux sin
root, así que hay que ejecutarlos dentro de un contenedor auxiliar con acceso al
socket de Docker. La copia del repositorio debe estar en un volumen Docker: el
`/tmp` de la VM se monta con `noexec` y RabbitMQ no arranca. Si un script
`provision_*` falla justo después de que RabbitMQ aparece `healthy`, basta con
repetir `start_stack.sh`; el broker todavía estaba cargando sus definiciones.

El paso a paso del servidor de mediciones (stack, datos de carga, respaldo,
monitoreo, prueba WSS y máquina de JMeter) está en
[`environment/README.md`](environment/README.md). `environment/lab05-docker.sh`
envuelve `start_stack.sh` y los scripts de P3 dentro de un contenedor de
herramientas, para que en el servidor solo hagan falta Docker y git.

## 5.4 Verificación funcional

Hecha el 8 de diciembre de 2026 en Docker Desktop (8 CPU, 9 GB para la VM), con
el stack completo y los usuarios de desarrollo.

| Comprobación | Resultado |
| :--- | :--- |
| Build `config-test` del gateway | `nginx -t` correcto y 16/16 pruebas |
| `docker compose config` | 3 réplicas por defecto y 1 con `OPERATION_REPLICAS=1` |
| `start_stack.sh` | Todos los servicios `healthy`, incluidas `operation-1`, `-2` y `-3`. La imagen de `operation` ejecuta `ctest` al construirse |
| Prueba de humo con 3 réplicas | 30/30 ciclos. El log del gateway muestra 31, 31 y 31 peticiones en las IP de las tres réplicas |
| Una réplica detenida con `docker stop` | 20/20 ciclos sin errores y ninguna petición hacia la réplica caída |
| La réplica vuelve a arrancar | Recibe tráfico otra vez sin reiniciar el gateway |
| `OPERATION_REPLICAS=1` y vuelta a 3 | Con 1 réplica, 20/20 ciclos a una sola IP. Con 3, 30/30 ciclos repartidos |
| RabbitMQ | Las colas `prometeo.operation.catalog.q` y `prometeo.operation.permissions.request.q` tienen 3 consumidores, y el producto nuevo llega a la proyección |
| Clientes Flutter | Admin: `flutter analyze` sin problemas, 292 pruebas pasan y 3 se omiten. Operativo: sin problemas, 185 pruebas pasan. `hall_layout_editor`: 76 pruebas pasan |
| `scripts/local/test_compose.py` | 31 de 33. Las 2 que fallan revisan que un script tenga permisos `0755`; en la copia de prueba quedó con `0775`. No es un fallo del cambio |
| Plan JMeter P2: smoke temporal aislado, 1 réplica | 20 logins secuenciales y 60 s con 1 usuario: 343 ciclos completos (201/200/200), 1029 peticiones, 0 errores, p95 66 ms. En base: 343 pedidos cerrados, 1029 líneas y 343 pagos. Evidencia sanitizada en [`tests/performance/results/`](../tests/performance/results/) |
| Plan JMeter P2: negativas TLS reales en loopback | Acepta CA confiada con SAN de IP; rechaza CA ajena y hostname incorrecto como `CLIENT_TLS_ERROR` sin alcanzar el handler |
| Plan JMeter P2: humo en el entorno de medición | Con 1 réplica, 5/5 y 10/10 ciclos (201/200/200). Con 3 réplicas, 30/30 ciclos repartidos entre las tres IP |
| Plan JMeter P3: WSS con 3 réplicas | 30/30 pedidos con `order.created`, `order.item_added` y `order.closed`; reparto 29/32/29 entre las tres réplicas |
| Plan JMeter P4: matriz de carga | Ocho corridas válidas (4 niveles × 2 fases); resultados en la sección 8 |

Falta ejecutar la comprobación WSS con la app Flutter real en tablets contra
este stack; el script ya la automatiza y el procedimiento está en
[`environment/README.md`](environment/README.md).

---

# 6. Relevant code/configuration

## 6.1 Réplicas en Compose

`docker-compose.yml`:

```yaml
operation:
  build:
    context: ./services/operation
  deploy:
    replicas: ${OPERATION_REPLICAS:-3}
```

## 6.2 Balanceador en el gateway

`api_gateway/default.conf.template`:

```nginx
resolver 127.0.0.11 valid=10s ipv6=off;
resolver_timeout 2s;

upstream operation_pool {
    zone operation_pool 64k;
    least_conn;
    server operation:8080 resolve max_fails=2 fail_timeout=10s;
}

location ~ ^/api/v1/operation(?:/|$) {
    # Las validaciones de CORS y de cabeceras DPoP no cambian.
    proxy_ssl_name operation;
    proxy_pass https://operation_pool;
}
```

`127.0.0.11` es el DNS interno de Docker. Para el nombre `operation` devuelve una
IP por réplica, y con `resolve` NGINX lo vuelve a consultar cada 10 segundos.
`zone` es obligatorio para usar `resolve`.

## 6.3 Log para comprobar el reparto

`api_gateway/nginx.conf`:

```nginx
log_format safe escape=json
    '{"remote":"$remote_addr","method":"$request_method","path":"$uri",'
    '"status":$status,"upstream_status":"$upstream_status",'
    '"upstream":"$upstream_addr"}';
```

El log sigue sin guardar la query, el token ni la prueba DPoP.

## 6.4 Decisiones y alternativas

| Parámetro | Elección | Motivo | Alternativas descartadas |
| :--- | :--- | :--- | :--- |
| Algoritmo | `least_conn` | Las peticiones duran distinto (un cobro bloquea filas más tiempo que una lectura). Se envía cada una a la réplica con menos trabajo en curso | Round-robin reparte por turno sin mirar cuánto trabajo tiene cada réplica. `ip_hash` concentraría la carga, porque JMeter y las tablets detrás de un punto de acceso salen por pocas IP |
| Descubrimiento | `resolve` con el DNS de Docker cada 10 s | Una réplica recreada o nueva entra al pool sin reiniciar el gateway | Lista fija de servidores: obliga a nombrar cada contenedor y a reiniciar NGINX al escalar |
| Health check | Pasivo: `max_fails=2 fail_timeout=10s` | Es el que trae NGINX open source. Tras 2 fallos de conexión, la réplica queda fuera 10 segundos | Health check activo: requiere NGINX Plus u otro proxy |
| Reintentos | `proxy_next_upstream` por defecto | NGINX no reenvía a otra réplica un POST que ya envió, así que un fallo no duplica pedidos ni pagos | `non_idempotent`: podría crear dos veces el mismo pedido o cobro |
| TLS | `proxy_ssl_name operation` sin cambios | Las réplicas usan el mismo certificado, con SAN `operation`, y se mantiene la verificación | Un certificado por réplica: más material que generar sin ganar nada |
| `keepalive` | No se activa | Entre la medición de antes y la de después solo debe cambiar el número de réplicas | Activarlo bajaría la latencia, pero mezclaría dos efectos en la comparación |

## 6.5 Efectos laterales revisados

- **Eventos de pedidos en desorden.** Dos réplicas pueden publicar eventos del
  mismo salón en distinto orden. El cliente operativo ya lo maneja en
  `apps/operational_client/lib/features/operation_reads/parts/orders_controller.dart`:
  ignora un evento con versión antigua y recarga el snapshot por HTTPS si detecta
  un salto de versión. El efecto es alguna recarga extra, no datos incorrectos.
- **Proyección de catálogo.** Las 3 réplicas se reparten la cola de catálogo y la
  proyección no compara versiones. Dos cambios seguidos al mismo producto podrían
  aplicarse en desorden. En la prueba no ocurre porque nadie edita el catálogo.
  Corregirlo exige cambiar código C++ y queda como limitación conocida.
- **Permisos por RabbitMQ.** Cualquier réplica puede responder una consulta de
  permisos, porque todas leen la misma base.

---

# 7. Load-testing method

> **A cargo de P2 y P3.** Esta sección fija el método acordado. Lo que está entre
> corchetes se completa con los datos reales del entorno.

## 7.1 Funcionalidad probada

Cada usuario virtual de JMeter repite este ciclo:

1. `POST /api/v1/operation/halls/{hallId}/orders` con `{"external":true}`.
   Espera 201 y extrae el id del pedido.
2. `POST /api/v1/operation/orders/{id}/items/batch` con 3 productos. Espera 200.
3. `POST /api/v1/operation/orders/{id}/close` con `{"paymentMethod":"cash"}`.
   Espera 200.

Se usan pedidos externos (de mostrador o para llevar) porque no ocupan mesa.
Cada vuelta crea un pedido nuevo. Con pedidos de mesa, una mesa ocupada
devolvería el pedido ya abierto en lugar de crear otro, y eso no es una escritura.

Si falla creación, extracción del identificador o lote, se registra el fallo
y se omiten los pasos restantes de ese ciclo. No se reutiliza el identificador
anterior ni se reintentan automáticamente los POST. Los pedidos parciales pueden
quedar abiertos; el plan no compensa, borra ni prepara datos.

## 7.2 Autenticación

- Un `setUp Thread Group` inicia sesión con 20 meseros, uno por uno. El login usa
  scrypt, que consume mucha CPU y memoria, y no debe mezclarse con la medición.
- Los usuarios virtuales se reparten esas 20 sesiones: el usuario *i* usa la
  sesión *i mod 20*.
- Cada petición lleva `Authorization: DPoP <token>`, `X-Prometeo-Client:
  operational` y una prueba `DPoP` nueva. La prueba se firma en un JSR223
  PreProcessor con Groovy, usando ES256 con `SHA256withECDSAinP1363Format`, y su
  `htu` debe usar la URL de `PUBLIC_API_ORIGIN`.
- Las credenciales van en un CSV fuera del repositorio. En el repositorio solo
  queda una [plantilla sin cuentas ni contraseñas](../tests/performance/credentials.template.csv).

La implementación y los comandos seguros están en
[`tests/performance/README.md`](../tests/performance/README.md).
Las claves privadas y sesiones se mantienen en memoria; cada petición genera su
propia firma, incluso cuando varios usuarios comparten una sesión. El transporte
usa un contexto TLS privado y comprobación HTTPS del nombre del servidor, no el
sampler HTTP permisivo por defecto. La configuración y las pruebas offline no
sustituyen las negativas TLS ni el smoke contra el entorno autorizado de P3.

## 7.3 Entorno

| Dato | Valor |
| :--- | :--- |
| Servidor (CPU, RAM, SO, versión de Docker) | AMD Ryzen 9 6900HS, 12 CPU lógicas, 14.8 GiB, Arch Linux (kernel 7.3.6), Docker 29.10.1 / Compose 5.8.1 |
| Commit medido antes / después | `df3cf1e` / `fb39e58` |
| Máquina de JMeter | La misma máquina del servidor: AMD Ryzen 9 6900HS, 12 CPU lógicas, 14.8 GiB, Arch Linux, Java 21.0.10 y JMeter 5.6.3 |
| Red | Loopback local (`https://127.0.0.1:8443`); generador y servidor comparten máquina |
| Datos | 4 salones (`Lab5 Salon 1` a `Lab5 Salon 4`), 20 meseros intercalados y 5 productos activos |

Las filas de la tabla se obtienen con
`lab05 collect --json results/environment/server-before.json` (y
`server-after.json` en la fase *después*), según
[`environment/README.md`](environment/README.md).

Si JMeter corre en el mismo servidor, hay que declararlo como limitación y
reservarle núcleos limitando la CPU de los contenedores con `cpus:` en Compose.
En esta entrega JMeter se ejecutó en la misma máquina que el stack local,
porque no hubo un servidor de mediciones separado. No se reservaron núcleos: el
generador compitió con los servicios, aunque las dos fases sufrieron la misma
condición. La CPU del generador se muestrea por proceso y las corridas que
superan el 70 % se descartan.

## 7.4 Plan y niveles de carga

- Plan: [`tests/performance/order_flow.jmx`](../tests/performance/order_flow.jmx),
  con los parámetros `-Jusers`, `-Jrampup`, `-Jduration` y `-Jwarmup`.
  Ejecutarlo mediante `run_jmeter.py`, que aplica el perfil seguro y valida las
  entradas; no usar el `.jmx` aislado con listeners o propiedades desconocidos.
- Niveles: 1, 10, 25, 50, 100, 200 y 500 usuarios. Son los de la guía (1, 50,
  200, 500) más intermedios para ubicar la rodilla en un intervalo estrecho.
- En esta entrega se miden 1, 50, 200 y 500 usuarios, los cuatro niveles de la
  guía, para completar la matriz antes y después en el tiempo disponible. Los
  intermedios se agregan solo si la rodilla queda en un hueco.
- Cada nivel: 30 s de calentamiento con **1 usuario**, 30 s de subida hasta la
  carga elegida y 2 minutos estables. `duration=180` es el total **nominal**.
  El login queda fuera; se termina el ciclo de calentamiento antes de iniciar la
  subida y se drenan los ciclos finales sin cortar peticiones. Por ello el
  proceso puede durar más de 180 s, pero nunca se recortan los 120 s estables.
- La ventana empieza 30 s después del arranque **real** de la fase de carga,
  registrado en los metadatos privados. P4 selecciona solo `load.*` cuyo inicio
  cumple `stable_start_ms <= timeStamp < end_ms`, conservando los resultados
  tardíos tras el drenaje. Debe verificar la integridad de evidencia y la carga
  alcanzada; la duración configurada no demuestra por sí sola concurrencia real.
- Se corren en el mismo orden antes y después.
- Repeticiones: una por nivel y fase en esta entrega. La guía recomienda 3;
  con una sola no se estima la variabilidad y queda declarado como limitación
  en la sección 9.

El CSV de P3 (`.local/lab05/waiters.csv`, con encabezado
`username,password,user_id,hall_id,product_id_1…product_id_5`) se acepta tal
cual en `run_jmeter.py`: el ejecutor usa `hall_id` y los tres primeros productos,
y exige 20 meseros distintos. El CSV canónico de P2 sigue siendo válido.

Preflight por nivel, desde `g3-D-Prometeo/`, sin tráfico ni creación de salidas.
Requiere el CSV y truststore privados preparados por P3; la contraseña del
truststore se proporciona mediante `PROMETEO_PERF_TRUSTSTORE_PASSWORD`, nunca
como argumento:

```bash
python3 -B tests/performance/run_jmeter.py \
  --jmeter /ruta/apache-jmeter-5.6.3/bin/jmeter --java-home /ruta/jdk \
  --mode load \
  -Jorigin=https://host-autorizado:8443 \
  -Jusers=50 -Jwarmup=30 -Jrampup=30 -Jduration=180 \
  --credentials-csv /ruta/privada/meseros.csv \
  --truststore /ruta/privada/truststore.p12 \
  --jtl /ruta/privada/resultados/before-50.jtl \
  --phase-metadata /ruta/privada/resultados/before-50-phases.csv
```

Solo agregar `--execute` con autorización para esa corrida y el baseline
protegido. El smoke de P2 usa `users=1,warmup=0,rampup=0,duration=60`;
se omite `--mode load` (o se usa `--mode smoke`) y también requiere los 20 logins
previos. La muestra real y sanitizada de un smoke temporal ya está en
[`tests/performance/results/sample-smoke.jtl`](../tests/performance/results/sample-smoke.jtl),
con sus fases en el CSV vecino. Proviene de un entorno aislado de una réplica,
no de P3, y no acredita capacidad ni sirve como línea base. Las pruebas offline
con transporte falso tampoco cuentan como smoke ni medición.

## 7.5 Control del estado y monitoreo

- Antes de cada fase se restaura el mismo respaldo de `prometeo_operation`
  (`pg_dump` tomado con los datos de prueba ya cargados).
- Cada 5 segundos se guarda `docker stats --no-stream` y el conteo de
  conexiones de `pg_stat_activity`.
- Se registra la CPU de la máquina de JMeter. Una corrida en la que JMeter supere
  70 % de CPU no es válida.
- Los `.jtl` no guardan cabeceras (`jmeter.save.saveservice.requestHeaders=false`
  y `responseHeaders=false`), cuerpos, datos del sampler ni variables sensibles,
  para no dejar contraseñas o tokens en los resultados. El
  [perfil primario seguro](../tests/performance/safe_results.properties)
  se aplica mediante el ejecutor de P2; desactivar solo las cabeceras no basta.
- El respaldo se restaura antes de cada fase y al terminar la medición se
  devuelve el entorno a ese estado. Los pedidos, pagos y eventos generados por
  la carga no se borran a mano: se descartan al descartar el stack temporal
  (`docker compose down -v`) después de guardar la evidencia privada.

[`environment/monitor.py`](environment/monitor.py) produce `host.csv`,
`containers.csv`, `postgres.csv` y `meta.json` por corrida; en la máquina de
JMeter se usa `monitor --host-only` para registrar la CPU del generador.

---

# 8. Results

**Estado de la medición.** Las ocho corridas de la matriz (cuatro niveles por fase)
se ejecutaron el 9 de diciembre de 2026 en el entorno de la sección 7. Todas
las corridas son válidas según el validador de P2: fases coherentes, cohorte no
vacía y CPU del proceso generador por debajo del 70 %. Los valores de esta
sección salen de esos `.jtl` y coinciden con una verificación independiente que
recalcula las métricas sin usar el analizador.

| Fase | Usuarios activos | Subida / ventana estable | Latencia promedio (ms) | p95 (ms) | Throughput (req/s) | Errores (%) |
| :--- | ---: | :--- | ---: | ---: | ---: | ---: |
| Antes | 1 | 30 s / 2 min | 56,3 | 65 | 17,5 | 0,00 |
| Antes | 50 | 30 s / 2 min | 1.009,5 | 1.136 | 33,7 | 91,59 |
| Antes | 200 | 30 s / 2 min | 1.759,7 | 1.891 | 19,8 | 98,99 |
| Antes | 500 | 30 s / 2 min | 1.874,8 | 2.132 | 20,1 | 99,03 |
| Después | 1 | 30 s / 2 min | 53,8 | 62 | 18,3 | 0,00 |
| Después | 50 | 30 s / 2 min | 677,4 | 835 | 73,7 | 0,00 |
| Después | 200 | 30 s / 2 min | 3.312,8 | 3.791 | 30,7 | 98,18 |
| Después | 500 | 30 s / 2 min | 5.667,7 | 6.209 | 18,2 | 99,16 |

El promedio y el p95 usan solo peticiones exitosas y el throughput cuenta
éxitos por segundo de ventana estable. Todos los errores medidos son HTTP 503;
no aparecieron timeouts, errores TLS ni rechazos de conexión.

**Gráficos**, con las series antes y después en la misma escala:

- [`p95.svg`](../tests/performance/results/p4/p95.svg): p95 contra usuarios activos.
- [`throughput.svg`](../tests/performance/results/p4/throughput.svg): throughput contra usuarios activos.
- [`errores.svg`](../tests/performance/results/p4/errores.svg): porcentaje de errores contra usuarios activos.

Los archivos completos de esta corrida están en
[`tests/performance/results/p4/`](../tests/performance/results/p4/):
`resultados.csv`, `errores.csv`, `resumen.md` y los tres gráficos. Los `.jtl`
crudos, el monitoreo y el respaldo se conservan como evidencia privada fuera
del repositorio, porque pesan decenas de MB y describen el equipo de medición.

La tabla y los gráficos de esta sección se generan con
[`tests/performance/analyze.py`](../tests/performance/analyze.py) a partir de su
manifiesto `corridas.csv` (sección 8.1).

## 8.1 Generar tabla y gráficos

Desde `g3-D-Prometeo`, ejecuta el analizador con Python 3.9 o posterior. El
archivo `corridas.csv` usa este encabezado y lleva una fila por repetición.
Las rutas relativas se resuelven desde el directorio del CSV.

```csv
phase,users,jtl,phase_metadata,peak_generator_cpu_pct
```

- `phase` es `before` para `df3cf1e` y `after` para el commit con tres réplicas.
- `users` es el nivel de concurrencia programado. Indica las dos salidas de
  `run_jmeter.py` en `jtl` y `phase_metadata`.
- `peak_generator_cpu_pct` es la CPU pico de la máquina generadora durante la
  corrida, en escala de 0 a 100. Se excluyen las corridas que superen 70 %.

El analizador valida el formato, la participación de los usuarios y la ventana
estable con el mismo validador que usa el ejecutor de P2. Admite corridas de
180 s nominales, con 30 s de calentamiento, 30 s de subida y 120 s estables.
La muestra de humo de 60 s queda fuera de la tabla comparativa.

```bash
python3 tests/performance/analyze.py results/corridas.csv --output results/p4
```

La salida de esta entrega está en
[`tests/performance/results/p4/`](../tests/performance/results/p4/), junto a
los resultados de P2.

El analizador escribe `resultados.csv`, `errores.csv`, `resumen.md` y tres
gráficos SVG (`p95.svg`, `throughput.svg`, `errores.svg`). El resumen incluye
las cargas sin evidencia válida, las corridas excluidas, los intervalos de
rodilla y el cumplimiento del escenario de 500 usuarios.

## 8.2 Cálculo e interpretación

Se cuentan las peticiones de creación, lote y cobro que empiezan dentro de la
ventana estable. Son exitosas si JMeter marca `success=true` y su código es
201, 200 o 200, respectivamente. El promedio y el p95 por rango más cercano
usan las muestras exitosas de las repeticiones válidas acumuladas. El
throughput divide el total de éxitos por los segundos acumulados en ventana
estable. La tasa de error divide los fallos por todas las peticiones medidas.

Los HTTP 503 se reportan por código. Tanto la cola llena de `operation` como
un fallo de PostgreSQL pueden producir `503 DATABASE_UNAVAILABLE`. La causa
se debe investigar con los registros de operación, gateway y PostgreSQL. El
desglose conserva las categorías seguras de P2, entre ellas los errores de
conexión, TLS y timeout.

La rodilla es el primer nivel donde el throughput crece menos de 10 % y el p95
sube más de 50 % frente al nivel inmediatamente anterior, o donde los errores
superan 1 %. Se informa el intervalo entre las dos cargas. Si faltan niveles
o el criterio se cumple en la primera carga, se indica que el intervalo queda
por verificar. Cuando se requiera acotarlo, añade niveles intermedios y
repítelos en las dos fases.

---

# 9. Discussion

**Qué mejoró.** Con tres réplicas desaparecieron los 503 en 50 usuarios: la
tasa de error pasó de 91,59 % a 0,00 % y el throughput de 33,7 a 73,7
peticiones exitosas por segundo, unas 2,2 veces más. En 200 usuarios el
throughput subió de 19,8 a 30,7 req/s. En 1 usuario no hubo diferencia
apreciable (17,5 frente a 18,3 req/s); el balanceo no aporta cuando no hay
contención.

**Qué empeoró o no cambió.** Por encima de la rodilla el sistema sigue
saturado: en 200 y 500 usuarios la tasa de error ronda el 99 % en ambas
fases. El p95 de las peticiones exitosas empeora en la fase después (3.313 ms
frente a 1.760 ms en 200 usuarios; 5.668 ms frente a 1.875 ms en 500). Es un
efecto de composición: al haber muchas más peticiones en vuelo, las pocas que
terminan bien esperan más, y antes la mayoría se descartaba de inmediato con un
503.

**La rodilla.** Antes está **entre 1 y 50 usuarios**: en 50 ya se supera el 1 %
de errores. Después se mueve a **entre 50 y 200**. El intervalo se acota con
los cuatro niveles de la guía; agregar 25 y 100 lo estrecharía.

**Qué recurso se saturó** (monitoreo cada 5 s, mismo intervalo que cada `.jtl`):

| Fase, usuarios | CPU host (media/máx) | CPU `operation` (media/máx) | CPU PostgreSQL (media/máx) |
| :--- | ---: | ---: | ---: |
| Antes, 1 | 31,6 / 41,2 % | 41,9 / 45,6 % | 63,9 / 75,2 % |
| Antes, 50 | 45,2 / 53,8 % | 102,0 / 125,5 % | 116,3 / 142,1 % |
| Antes, 200 | 75,2 / 91,9 % | 167,4 / 228,8 % | 95,0 / 132,1 % |
| Antes, 500 | 76,9 / 96,5 % | 169,9 / 227,9 % | 93,4 / 130,8 % |
| Después, 1 | 24,1 / 36,1 % | 13,8 / 16,5 % | 61,1 / 65,5 % |
| Después, 50 | 73,5 / 91,9 % | 73,8 / 104,3 % | 260,5 / 349,8 % |
| Después, 200 | 83,3 / 99,8 % | 72,8 / 99,7 % | 164,6 / 344,0 % |
| Después, 500 | 85,7 / 100,0 % | 67,1 / 97,0 % | 109,1 / 346,7 % |

La CPU de `docker stats` está en porcentaje de un núcleo, por eso supera 100 %.

**Observación.** Antes de la rodilla se saturó la CPU de `operation`: con una
réplica y dos hilos de trabajo, el contenedor ya usaba más de un núcleo en 50
usuarios y devolvía 503. Después, la CPU de `operation` se reparte entre tres
contenedores y el recurso que domina pasa a ser PostgreSQL, con medias de 2,6
núcleos en 50 usuarios. En 200 y 500 el techo es la CPU total del host, que
roza el 100 %.

**Inferencia.** Que la rodilla se mueva de "antes de 50" a "entre 50 y 200" es
consistente con que el cuello estuviera en `operation` y se haya repartido. Que
no llegue a triplicarse se explica porque PostgreSQL es único, cada petición
abre su propia conexión TLS y las escrituras se serializan por la fila `hall`
(`SELECT ... FOR UPDATE`). El límite de conexiones (100) no se alcanzó: el
monitoreo registró como máximo 3 sesiones activas, muy por debajo.

**Limitaciones del experimento.**

- Una sola repetición por nivel y fase; no se estima variabilidad. La guía
  recomienda tres.
- JMeter corrió en la misma máquina que el servidor, en loopback. La CPU del
  proceso generador no pasó del 32,4 %, pero la CPU del host superó el 70 % en
  los niveles de 200 y 500, así que esas filas describen una máquina
  compartida y no un generador dedicado.
- Cuatro niveles (1, 50, 200, 500) en vez de siete; la rodilla queda como
  intervalo.
- 20 sesiones reales para hasta 500 usuarios virtuales, con los meseros
  intercalados entre 4 salones.
- El flujo usa pedidos externos. Los pedidos de mesa compiten por bloqueos de
  la fila `hall` y requieren una medición específica.
- El respaldo se restauró antes de cada fase, no antes de cada nivel.

---

# 10. Recommendations

Estas recomendaciones se derivan de los resultados de la sección 8 y del
monitoreo de la sección 9:

1. **Pool de conexiones a PostgreSQL en `operation`.** Es la acción con más
   respaldo: en la fase después PostgreSQL promedió 2,6 núcleos en 50 usuarios
   mientras `operation` quedó en 0,7 núcleos por contenedor, y cada petición
   abre su propia conexión TLS. Reutilizar conexiones debería reducir ese
   costo, y la prueba debe repetir la misma carga con el mismo número de
   réplicas para aislar el efecto.
2. **Medir `keepalive` entre NGINX y `operation`.** El tramo
   gateway-servicio hace un handshake TLS por petición; medirlo por separado
   con la misma carga y las mismas réplicas dice cuánto de la latencia del
   nivel 1 (unos 54 ms) es ese handshake. Debe conservarse la política de no
   reintentar POST.
3. **Medir carga concentrada en un solo salón.** Las escrituras se serializan
   por la fila `hall`; con los 20 meseros repartidos en 4 salones la
   contención está repartida. Una corrida con todos los usuarios en un solo
   salón estimaría el costo real de esa serialización, que hoy no se midió.
4. **Repetir con tres repeticiones y con JMeter en una máquina separada.**
   Con una sola repetición y el generador compartiendo host no se estima
   variabilidad ni se descarta del todo la interferencia del generador en 200
   y 500 usuarios.

No se recomienda agregar más réplicas de `operation` como primera medida: en
50 usuarios el cuello ya se había movido a PostgreSQL, y en 200 y 500 el techo
es la CPU del host. Más réplicas no atacarían ninguno de esos dos límites.

---

## Referencias

- [README principal del proyecto](../README.md)
- [Decisión 0007: balanceo de carga de operación](../docs/arquitectura/decisiones/0007_balanceo_operation_lab05.md)
- [Gateway NGINX](../api_gateway/README.md)
- [Contrato de pedidos](../docs/contratos/pedidos.md)
- [Contrato de identidad y DPoP](../docs/contratos/identidad.md)
