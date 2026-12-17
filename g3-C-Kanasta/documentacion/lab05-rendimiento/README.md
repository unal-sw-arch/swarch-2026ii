# Laboratorio 5: Rendimiento y escalabilidad — Balanceador de carga en Kanasta

Guía técnica de la integración del patrón **Balanceador de carga** (*Load Balancer*) en el Catalog Service de Kanasta, el sistema de ventas a domicilio para tiendas de barrio del equipo 3-C, y de su medición con Apache JMeter antes y después del cambio.

---

## 1. Información del equipo

| | |
|---|---|
| **Equipo** | 3-C |
| **Proyecto** | Kanasta |
| **Patrón elegido** | Balanceador de carga (*Load Balancer*) |
| **Pull Request** | [https://github.com/unal-sw-arch/swarch-2026ii/pull/39](https://github.com/unal-sw-arch/swarch-2026ii/pull/39) |

| Integrantes |
|---|
| Rene Alejandro Barrero Gonzalez |
| Cristian Alejandro Sanabria Pinzon |
| Juan Mateo Rozo Torres |
| Daniel Esteban López Guaca |

---

## 2. Vista arquitectónica

### Antes: una sola instancia del Catalog Service

![Vista de despliegue antes del balanceador](vista-despliegue-antes.png)

El API Gateway, el Orders Service y el Notifications Service llaman directamente a `catalog-service`, un solo contenedor con un solo proceso de Python (Uvicorn). La vista C&C de esta configuración está en [vista-cc-antes.png](vista-cc-antes.png).

### Después: balanceador y tres réplicas

![Vista de despliegue con el balanceador del catálogo](../arquitectura/vista-despliegue.png)

![Vista C&C con el balanceador del catálogo](../arquitectura/vista-cc.png)

| Elemento | Antes | Después |
|---|---|---|
| Catalog Service | 1 contenedor (`catalog-service`) | 3 réplicas idénticas y sin estado (`catalog-service-1`, `-2`, `-3`) |
| Balanceador | — | **Nuevo**: `catalog-lb` (Nginx 1.27, `least_conn`), componente `<<Load Balancer>>` en la vista C&C |
| Conector C5 (API Gateway → catálogo) | directo a `catalog-service` | a `catalog-lb`, que reparte entre las réplicas |
| Conector C10 (Orders y Notifications → catálogo) | directo a `catalog-service` | a `catalog-lb` |
| Conector nuevo | — | `<<HTTP balanceado>>` de `catalog-lb` a cada réplica |
| Redes | `catalog-service` en `services` y `data-catalog` | `catalog-lb` en `services` y en la red nueva `catalog-pool`; las réplicas en `catalog-pool` y `data-catalog`. Nadie más llega a una réplica directamente (se mantiene la segmentación del Laboratorio 4). |
| Catalog DB | igual en las dos fases: `max_connections=200` | igual |
| Contenedores | 13 | 16 |

---

## 3. Descripción del patrón y táctica

**Balanceador de carga:** un componente intermedio recibe todas las peticiones dirigidas a un servicio y las reparte entre varias copias idénticas de ese servicio. Los clientes solo conocen la dirección del balanceador.

- **Táctica asociada:** *mantener múltiples copias de los cómputos* (*maintain multiple copies of computations*) y *administrar recursos* (*manage resources*).
- **Motivación (cuello de botella documentado):** el Catalog Service es el servicio más consultado. Cada visita a la tienda, a un producto, al carrito o a un pedido pasa por él, y sus consultas son las más costosas (`JOIN` con opiniones, `AVG` y `GROUP BY`). Corre en **un solo proceso de Python**, así que usa como máximo un núcleo de CPU. En la línea base ese contenedor se mantiene en 110–115 % de CPU (un núcleo, más los hilos del pool de conexiones) desde 10 usuarios, mientras PostgreSQL y el gateway quedan por debajo de 25 % (ver sección 8).
- **Mecanismo esperado:** Nginx envía cada petición a la réplica con **menos conexiones activas** (`least_conn`). Con tres réplicas, el catálogo puede usar hasta tres núcleos. Si una réplica falla tres veces seguidas, Nginx la saca de la rotación durante 10 s y reintenta la petición en otra (`proxy_next_upstream`).
- **Qué no hace:** no agrega caché, no cambia la lógica de negocio y no quita los límites de la única base de datos ni del único API Gateway.

### Por qué este patrón y no otro

| Patrón | En Kanasta | ¿Ataca el cuello medido? |
|---|---|---|
| **Balanceador de carga** | Un contenedor Nginx y dos réplicas más del catálogo. Sin cambios en el gateway ni en los otros servicios: solo cambia la variable `CATALOG_URL`. | **Sí**: suma capacidad de CPU al servicio saturado. |
| Limitación (*throttling*) | Limitar las peticiones en el gateway y responder `429` al exceso. | No: protege al servicio, pero no aumenta lo que puede atender; con más clientes rechaza más. |
| Malla de servicios | Un *sidecar* por contenedor (por ejemplo, Envoy) y un plano de control. | No por sí sola: agrega saltos y CPU; solo serviría si además se replicara el servicio. |

### Ventajas y desventajas (*trade-offs*)

- ➕ Más peticiones por segundo y menos latencia cuando hay concurrencia, sin tocar el código del gateway ni de los otros servicios.
- ➕ Tolerancia a fallos: si una réplica cae, el catálogo sigue respondiendo con las otras dos.
- ➖ Más recursos: dos procesos de Python y un Nginx adicionales, y hasta 60 conexiones a PostgreSQL (20 por réplica).
- ➖ Un salto de red más en cada petición del catálogo. Con un solo usuario no hay nada que repartir y ese salto solo suma.
- ➖ El balanceador es un punto único de falla nuevo, y la base de datos sigue siendo única: si ella satura, más réplicas no ayudan.
- ➖ Las réplicas deben ser **sin estado**. El Catalog Service lo es: todo su estado está en `catalog-db`.

---

## 4. Escenario de calidad

| Parte | Descripción |
|---|---|
| **Fuente** | Clientes de la tienda que navegan el catálogo desde Kanasta Web o desde cualquier cliente de la API. |
| **Estímulo** | 100 usuarios activos al mismo tiempo, cada uno pidiendo la lista de productos y el detalle de un producto sin pausa entre peticiones. |
| **Artefacto** | Catalog Service, al que se llega por el API Gateway (`GET /api/catalog/products` y `GET /api/catalog/products/{id}`). |
| **Entorno** | Operación normal en hora pico, en un solo servidor con 6 hilos de CPU para la aplicación, después de un calentamiento y con los datos de ejemplo. |
| **Respuesta** | El sistema atiende todas las peticiones; el balanceador las reparte entre tres réplicas del Catalog Service y, si una réplica falla, las otras siguen atendiendo. |
| **Medida de respuesta** | Con 100 usuarios: **p95 ≤ 400 ms**, **error < 1 %** y **throughput ≥ 1,5 veces** el de la línea base con la misma carga. Con una réplica detenida: **0 peticiones fallidas** vistas por el cliente. |

**Resultado frente a la medida** (detalle en la sección 8):

| Medida | Antes (1 réplica) | Después (balanceador + 3 réplicas) | ¿Se cumple? |
|---|---:|---:|:---:|
| p95 con 100 usuarios ≤ 400 ms | 479 ms | 309 ms | ✅ |
| Error con 100 usuarios < 1 % | 0,00 % | 0,00 % | ✅ |
| Throughput con 100 usuarios ≥ 1,5 × línea base (≥ 398 req/s) | 265,6 req/s | 457,0 req/s (1,72 ×) | ✅ |
| Peticiones fallidas con una réplica detenida | — (con una sola réplica, el catálogo se cae) | 0 de 30 | ✅ |

Con la misma meta de p95 ≤ 400 ms, la línea base la cumple hasta 50 usuarios y el sistema con balanceador hasta 100. Con 200 usuarios ninguna de las dos fases la cumple (901 ms y 546 ms).

---

## 5. Pasos de implementación

### Requisitos

- Docker Engine 24 o superior con Docker Compose v2 (probado con Docker 26.1.5 y Compose 2.26.1 en Debian 13).
- Para las pruebas de carga: la imagen `alpine/jmeter:5.6.3` (Apache JMeter 5.6.3). No hace falta instalar Java ni JMeter en el equipo.
- Python 3 para resumir los resultados (sin librerías externas).

### Secuencia de cambios

| # | Archivo | Cambio | Fase |
|---|---|---|---|
| 1 | `codigo/catalog-service/app/database.py`, `requirements.txt` | Pool de conexiones (`psycopg_pool`, máximo 20 por proceso) en lugar de abrir una conexión por petición. | Antes y después |
| 2 | `codigo/docker-compose.base.yml`, `docker-compose.yml` | `catalog-db` con `max_connections=200`. | Antes y después |
| 3 | `codigo/catalog-lb/nginx.conf` | **Nuevo** balanceador: grupo de 3 réplicas, `least_conn`, `max_fails`, reintentos y encabezado `X-Catalog-Upstream`. | Después |
| 4 | `codigo/docker-compose.yml` | `catalog-service-1/2/3` con revisión de salud, servicio `catalog-lb`, red `catalog-pool` y `CATALOG_URL` del gateway, Orders y Notifications apuntando a `catalog-lb`. | Después |
| 5 | `codigo/seguridad/verificar-segmentacion.sh` | Pruebas de red actualizadas: el balanceador alcanza las réplicas; el gateway y los demás servicios no. | Después |
| 6 | `codigo/rendimiento/` | Plan de JMeter (`catalogo.jmx`), script de medición (`medir.sh`), resumen y gráficas (`resumir.py`) y prueba de falla de una réplica (`probar-failover.sh`). | Pruebas |

Los cambios 1 y 2 son **prerrequisitos** y se aplicaron a las **dos** fases. En una primera medición del equipo, con tres réplicas y una conexión nueva a PostgreSQL por petición, la base respondió `FATAL: sorry, too many clients already` y hubo hasta 27 % de errores con 200 y 500 usuarios: tres réplicas triplicaban las conexiones y agotaban las 100 que trae PostgreSQL por defecto. Con el pool en las dos fases, la única diferencia entre el antes y el después es el balanceador con sus réplicas.

Además, el Catalog Service, el Orders Service y el Accounts Service separan ahora la entrada de la API, las reglas (`services/`) y el acceso a datos (`repositories/`). Este cambio interno no altera las rutas, las respuestas ni las consultas SQL, y también está en las dos fases.

### Comandos

```bash
cd codigo

# Antes: una sola instancia del catálogo
docker compose -f docker-compose.base.yml up -d --build
./rendimiento/medir.sh antes
docker compose -f docker-compose.base.yml down

# Después: balanceador y tres réplicas
docker compose up -d --build
./seguridad/verificar-flujo.sh            # la compra completa sigue funcionando
./seguridad/verificar-segmentacion.sh     # la segmentación sigue completa
./rendimiento/medir.sh despues
./rendimiento/probar-failover.sh

# Tabla y gráficas
python3 rendimiento/resumir.py
```

Para ver el reparto entre réplicas (cada respuesta trae la IP de la réplica que la atendió):

```bash
for i in $(seq 1 6); do curl -s -D - -o /dev/null http://localhost:8000/api/catalog/products | grep -i x-catalog-upstream; done
```

---

## 6. Código y configuración relevante

### Balanceador — `codigo/catalog-lb/nginx.conf`

```nginx
upstream catalog_backend {
    least_conn;
    server catalog-service-1:8001 max_fails=3 fail_timeout=10s;
    server catalog-service-2:8001 max_fails=3 fail_timeout=10s;
    server catalog-service-3:8001 max_fails=3 fail_timeout=10s;
    keepalive 32;
}

location / {
    proxy_pass http://catalog_backend;
    add_header X-Catalog-Upstream $upstream_addr always;
    proxy_http_version 1.1;
    proxy_set_header Connection "";
    proxy_connect_timeout 2s;
    proxy_read_timeout 30s;
    proxy_next_upstream error timeout http_502 http_503 http_504;
}
```

- **`least_conn` en lugar de *round robin*:** las peticiones del catálogo no duran lo mismo (la lista completa cuesta más que un producto). `least_conn` evita mandar trabajo a una réplica que todavía está ocupada. *Round robin* también serviría, porque las réplicas son idénticas.
- **`max_fails=3 fail_timeout=10s`:** revisión de salud pasiva. Nginx (versión libre) no hace revisiones activas; Docker sí revisa `/health` de cada réplica y el balanceador arranca solo cuando las tres están sanas.
- **`keepalive 32` y `Connection ""`:** reutiliza las conexiones hacia las réplicas en lugar de abrir una por petición.
- **`proxy_next_upstream`:** si una réplica no responde o devuelve 502/503/504, la misma petición se reintenta en otra. El cliente no ve el error.
- **`X-Catalog-Upstream`:** muestra qué réplica atendió. Sirve para comprobar el reparto y la prueba de falla.

### Réplicas, balanceador y red — `codigo/docker-compose.yml`

```yaml
  catalog-service-1: &catalog-service
    build: ./catalog-service
    environment:
      DATABASE_URL: postgresql://kanasta:kanasta@catalog-db:5432/catalog
      DB_POOL_MAX: "20"
    networks: [catalog-pool, data-catalog]
    healthcheck:
      test: ["CMD", "python", "-c", "import urllib.request; urllib.request.urlopen('http://127.0.0.1:8001/health')"]

  catalog-service-2:
    <<: *catalog-service

  catalog-service-3:
    <<: *catalog-service

  catalog-lb:
    image: nginx:1.27-alpine
    volumes:
      - ./catalog-lb/nginx.conf:/etc/nginx/nginx.conf:ro
    networks: [services, catalog-pool]
    depends_on:
      catalog-service-1: { condition: service_healthy }
      catalog-service-2: { condition: service_healthy }
      catalog-service-3: { condition: service_healthy }

  api-gateway:
    environment:
      CATALOG_URL: http://catalog-lb:8001
```

- El ancla `&catalog-service` hace que las tres réplicas sean **la misma definición**. Cambiar una es cambiar las tres.
- Se usan tres servicios con nombre en lugar de `deploy.replicas: 3` para que Nginx tenga nombres fijos en su configuración y para poder detener una réplica concreta en la prueba de falla.
- **Tres réplicas:** el equipo de pruebas reserva 6 hilos de CPU para la aplicación. Con 3 réplicas quedan hilos para el gateway, PostgreSQL y Nginx. Con más réplicas que CPU libre, la ganancia sería menor.
- El API Gateway, el Orders Service y el Notifications Service **no cambiaron su código**: solo la variable `CATALOG_URL`.

### Pool de conexiones — `codigo/catalog-service/app/database.py`

```python
pool = ConnectionPool(
    conninfo=DATABASE_URL,
    min_size=2,
    max_size=int(os.getenv("DB_POOL_MAX", "20")),
    kwargs={"row_factory": dict_row},
    open=True,
)


def get_connection():
    return pool.connection()
```

Tres réplicas por 20 conexiones son 60 conexiones como máximo, por debajo de `max_connections=200` de `catalog-db`. El resto del código sigue usando `with get_connection() as conn:` igual que antes.

### Línea base — `codigo/docker-compose.base.yml`

Es el `docker-compose.yml` del Laboratorio 4 con el mismo pool y el mismo `max_connections`. Un solo `catalog-service` en las redes `services` y `data-catalog`, y `CATALOG_URL: http://catalog-service:8001`.

---

## 7. Método de pruebas de carga

### Funcionalidad medida

Un cliente de la tienda **navegando el catálogo**: pide la lista de productos y luego el detalle de un producto. Es lo primero que hace cualquier cliente y lo que más se repite, y es justamente lo que usa Kanasta Web para armar sus páginas.

| Petición | Recorrido | Efecto en la base |
|---|---|---|
| `GET /api/catalog/products` | JMeter → API Gateway → (`catalog-lb`) → Catalog Service → Catalog DB | Lectura: 61 productos con su categoría y su calificación (`JOIN` + `AVG` + `GROUP BY`). |
| `GET /api/catalog/products/1` | igual | Lectura: un producto con su calificación. |

- **Autenticación:** el catálogo es público, así que las peticiones no llevan sesión. El API Gateway igual las recibe, revisa la ruta y las reenvía.
- **Por qué no por Kanasta Web:** en el recorrido completo (`GET /` de la tienda), Kanasta Web arma el HTML en el servidor y hace varias llamadas al gateway por página. Medir por ahí mezcla el costo del SSR con el del catálogo. Se mide el API Gateway, que es la puerta que usan los dos front-ends, para aislar el artefacto del escenario. La justificación está en la sección 9.
- **Validación de cada respuesta:** aserción de código `200` y aserción de contenido. La lista debe traer productos (`"category":`) y el detalle debe ser el producto 1 (`{"id":1,`). Una respuesta que no cumpla cuenta como error.

### Plan de JMeter — `codigo/rendimiento/catalogo.jmx`

| Elemento | Configuración |
|---|---|
| HTTP Request Defaults | `localhost:8000` (parámetros `-Jhost`, `-Jport`), *timeout* de conexión 10 s y de respuesta 30 s |
| HTTP Header Manager | `Accept: application/json`, `User-Agent: Kanasta-JMeter/5.6.3` |
| Thread Group | `-Jusers` hilos, rampa `-Jramp` = 30 s, duración `-Jduration` = 90 s, ciclo infinito, *keep-alive* |
| Samplers | Las dos peticiones de la tabla anterior, en orden |
| Aserciones | Código 200 y contenido esperado en cada sampler |
| Temporizadores | Ninguno: cada hilo pide en cuanto recibe la respuesta (modelo cerrado, carga máxima por usuario). Así la curva muestra la capacidad del sistema. |
| Listeners | Ninguno en el plan; los resultados se guardan con `-l` en un `.jtl` (CSV) |

Antes de las corridas se probó con 5 usuarios durante 8 s: 0 % de errores y las dos aserciones de contenido se cumplen.

### Entorno

| | |
|---|---|
| Equipo | Un solo computador portátil: Intel Core i5-8350U (4 núcleos físicos, 8 hilos, 1,7–3,6 GHz), 15 GiB de RAM, Linux 6.12 (Debian 13), Docker 26.1.5 |
| Aplicación | Los 13 (antes) o 16 (después) contenedores fijados a los **hilos de CPU 0 a 5** con `docker update --cpuset-cpus 0-5`. Sin límites de memoria. |
| JMeter | Contenedor `alpine/jmeter:5.6.3` fijado a los **hilos 6 y 7**, con 1 GiB de memoria para Java, en la red del equipo (`--network host`) contra `localhost:8000` |
| Red | Local (*loopback*) del mismo equipo: sin latencia de red real |
| Datos | Los mismos en las dos fases (tienda de ejemplo: 61 productos). Las pruebas solo leen, así que no hay que limpiar datos entre corridas. |
| Fecha | 8 de diciembre de 2026: antes de 20:56 a 21:31, después de 21:33 a 22:09 (hora de Colombia). Detalle en `evidencias/<fase>/entorno.txt`. |

**Independencia de la prueba:** no hubo un segundo equipo disponible, así que **JMeter corre en el mismo computador** que el sistema. Para que no compitan por CPU, cada uno tiene sus propios hilos. Aun así no están totalmente aislados: los hilos 6 y 7 de JMeter son los gemelos (*hyper-threading*) de los núcleos físicos 2 y 3 que también usa la aplicación, y comparten memoria, caché del procesador y disco. La red es local, así que las latencias absolutas son menores que las de una red real. La comparación antes/después es justa porque las dos fases usan exactamente el mismo montaje.

### Niveles, rampa y repeticiones

| Parámetro | Valor | Por qué |
|---|---|---|
| Usuarios activos | **1, 10, 25, 50, 100, 200 y 500** | Los niveles de referencia (1, 50, 200, 500) más 10, 25 y 100 para ubicar la rodilla de la curva entre ellos. |
| Rampa | 30 s | Subida gradual en lugar de 1 s, para no medir un pico artificial de conexiones. |
| Ventana estable | 60 s después de la rampa | **Solo se analizan las muestras de esta ventana**; las de la rampa se descartan. |
| Calentamiento | 10 usuarios durante 30 s al inicio de cada fase | No se analiza. |
| Repeticiones | **3 corridas** por nivel y por fase | La tabla muestra la mediana de las 3 y el rango (mínimo–máximo). |
| Pausa entre corridas | 5 s | |

500 usuarios es seguro en este montaje porque es una prueba local, autorizada, de solo lectura y sobre una copia propia del sistema.

### Cómo se calculan las métricas (`codigo/rendimiento/resumir.py`)

- **Latencia promedio, p95 y p99:** tiempo total de cada respuesta (`elapsed` del `.jtl`) de las muestras de la ventana estable. El p95 es el valor por debajo del cual está el 95 % de las respuestas.
- **Throughput:** respuestas **exitosas** de la ventana estable divididas por la duración de la ventana (60 s).
- **Error (%):** respuestas fallidas (código distinto de 200, aserción incumplida o *timeout*) sobre el total de la ventana. Este patrón no rechaza peticiones a propósito (no hay `429`), así que todo error es una falla real.
- **Rodilla:** primer nivel en el que el throughput crece **menos de 10 %** respecto al nivel anterior: desde ahí más usuarios ya no se traducen en más trabajo atendido, solo en más espera.

---

## 8. Resultados

Todas las cifras salen de los `.jtl` de `evidencias/` con `python3 rendimiento/resumir.py`, que también genera `resultados.csv` y `resultados.md`. Cada fila es la **mediana de 3 corridas**, calculada solo con las muestras de la ventana estable de 60 s.

### Tabla de resultados

| Fase | Usuarios | Rampa / ventana estable | Muestras | Prom. (ms) | p95 (ms) | p99 (ms) | Throughput (req/s) | Error (%) |
|---|---:|---|---:|---:|---:|---:|---:|---:|
| Antes | 1 | 30 s / 60 s | 13,533 | 4.3 | 8 | 10 | 226.2 | 0.00 |
| Antes | 10 | 30 s / 60 s | 16,475 | 36.2 | 60 | 72 | 275.1 | 0.00 |
| Antes | 25 | 30 s / 60 s | 16,266 | 91.9 | 140 | 166 | 271.3 | 0.00 |
| Antes | 50 | 30 s / 60 s | 16,373 | 182.8 | 255 | 290 | 272.5 | 0.00 |
| Antes | 100 | 30 s / 60 s | 16,000 | 374.2 | 479 | 538 | 265.6 | 0.00 |
| Antes | 200 | 30 s / 60 s | 15,919 | 751.4 | 901 | 968 | 263.0 | 0.00 |
| Antes | 500 | 30 s / 60 s | 15,842 | 1,892.0 | 2,182 | 2,252 | 256.3 | 0.00 |
| Después | 1 | 30 s / 60 s | 11,950 | 4.9 | 9 | 11 | 199.6 | 0.00 |
| Después | 10 | 30 s / 60 s | 27,989 | 21.2 | 38 | 48 | 467.5 | 0.00 |
| Después | 25 | 30 s / 60 s | 27,524 | 54.2 | 90 | 107 | 459.3 | 0.00 |
| Después | 50 | 30 s / 60 s | 27,633 | 108.2 | 168 | 196 | 460.8 | 0.00 |
| Después | 100 | 30 s / 60 s | 27,452 | 217.8 | 309 | 354 | 457.0 | 0.00 |
| Después | 200 | 30 s / 60 s | 27,255 | 438.9 | 546 | 607 | 452.3 | 0.00 |
| Después | 500 | 30 s / 60 s | 27,041 | 1,112.0 | 1,330 | 1,494 | 441.4 | 0.00 |

**Comparación antes / después:**

| Usuarios | p95 antes | p95 después | Cambio p95 | Throughput antes | Throughput después | Cambio throughput |
|---:|---:|---:|---:|---:|---:|---:|
| 1 | 8 ms | 9 ms | +12 % | 226.2 | 199.6 | -12 % |
| 10 | 60 ms | 38 ms | -37 % | 275.1 | 467.5 | +70 % |
| 25 | 140 ms | 90 ms | -36 % | 271.3 | 459.3 | +69 % |
| 50 | 255 ms | 168 ms | -34 % | 272.5 | 460.8 | +69 % |
| 100 | 479 ms | 309 ms | -35 % | 265.6 | 457.0 | +72 % |
| 200 | 901 ms | 546 ms | -39 % | 263.0 | 452.3 | +72 % |
| 500 | 2,182 ms | 1,330 ms | -39 % | 256.3 | 441.4 | +72 % |

**Rango entre corridas** (mínimo–máximo de las 3):

| Fase | Usuarios | p95 (ms) | Throughput (req/s) |
|---|---:|---|---|
| Antes | 1 | 8–9 | 207.1–227.3 |
| Antes | 10 | 59–61 | 271.1–277.1 |
| Antes | 25 | 140–143 | 269.2–277.2 |
| Antes | 50 | 248–256 | 266.6–273.9 |
| Antes | 100 | 471–487 | 265.5–270.5 |
| Antes | 200 | 889–934 | 260.5–266.9 |
| Antes | 500 | 2,172–2,184 | 252.6–256.4 |
| Después | 1 | 9–9 | 192.7–200.4 |
| Después | 10 | 38–39 | 465.6–471.3 |
| Después | 25 | 89–91 | 453.9–462.5 |
| Después | 50 | 167–174 | 449.1–461.3 |
| Después | 100 | 308–311 | 451.7–457.7 |
| Después | 200 | 542–548 | 448.0–452.4 |
| Después | 500 | 1,289–1,350 | 441.2–441.9 |

**Rodilla** (primer nivel donde el throughput crece menos de 10 %):

- Antes (1 réplica): entre 10 y 25 usuarios
- Después (balanceador + 3 réplicas): entre 10 y 25 usuarios

La variación entre corridas es pequeña: el p95 cambia como máximo 5 % y el throughput 3 % entre las 3 corridas de un mismo nivel, excepto con 1 usuario (hasta 10 %, con 207–227 req/s en la línea base). Por eso las diferencias entre fases, de 35–39 % en p95 y 69–72 % en throughput, no se explican por ruido de la medición.

### Gráficas

![Latencia p95 vs usuarios activos](graficas/latencia-p95.svg)

![Throughput vs usuarios activos](graficas/throughput.svg)

![Tasa de error vs usuarios activos](graficas/errores.svg)

El eje X no es lineal: cada nivel de usuarios ocupa el mismo espacio. La franja gris marca el intervalo de la rodilla, que es el mismo en las dos fases. En la gráfica de errores las dos líneas están en 0 y se superponen.

### Errores

**0 errores en las 42 corridas** (más de 850,000 respuestas en las ventanas estables): ninguna respuesta con código distinto de 200, ninguna aserción incumplida y ningún *timeout*, incluso con 500 usuarios. Con el pool de conexiones en las dos fases ya no aparece el `too many clients` de la primera medición del equipo. Con más usuarios, el sistema no rechaza peticiones: las hace esperar más (sube la latencia y el throughput se mantiene).

### Rodilla de la curva

- **Antes:** el throughput sube de 226 req/s (1 usuario) a 275 req/s (10 usuarios) y desde ahí se queda plano o baja un poco. La rodilla queda **entre 10 y 25 usuarios**; con 25 la latencia ya crece casi en proporción a los usuarios (p95 de 60 a 140 ms).
- **Después:** el throughput sube de 200 a 468 req/s entre 1 y 10 usuarios y se queda plano desde ahí. La rodilla también queda **entre 10 y 25 usuarios**, pero en un nivel de trabajo 1,7 veces mayor.
- Con 10 usuarios el sistema ya está saturado porque los hilos de JMeter no tienen pausa: cada hilo pide de nuevo en cuanto recibe la respuesta. 10 hilos así equivalen a muchos más clientes reales, que leen la página antes de hacer otra petición. La rodilla en usuarios reales no se acotó (ver sección 9).
- Desde la rodilla, la latencia crece casi en línea recta con los usuarios: con el doble de usuarios, el doble de espera. Es lo esperado cuando el throughput no puede subir más (ley de Little: usuarios ≈ throughput × tiempo de respuesta; por ejemplo, 500 / 441 req/s ≈ 1,13 s, igual al promedio medido de 1,112 ms).

### Uso de recursos (`docker stats`, segunda corrida de cada nivel)

Tomado a la mitad de la ventana estable. CPU en porcentaje de un hilo de CPU (100 % = un hilo completo). Todos los archivos están en `evidencias/<fase>/<usuarios>u-corrida<n>-recursos.txt`.

| Contenedor | Antes, 1 usuario | Antes, 100 | Antes, 500 | Después, 1 usuario | Después, 100 | Después, 500 |
|---|---:|---:|---:|---:|---:|---:|
| Catalog Service (cada réplica) | 72 % | 112 % | 114 % | 23–25 % | 106–108 % | 88–92 % |
| Catalog Load Balancer (Nginx) | — | — | — | 5 % | 15 % | 15 % |
| API Gateway | 11 % | 16 % | 13 % | 9 % | 31 % | 33 % |
| Catalog DB (PostgreSQL) | 15 % | 21 % | 20 % | 12 % | 57 % | 51 % |

| Memoria | Antes | Después |
|---|---:|---:|
| Catalog Service | 53–57 MiB | 46–59 MiB por réplica (≈ 150 MiB las tres) |
| Catalog Load Balancer | — | 7–18 MiB |
| Catalog DB | ≈ 67 MiB | ≈ 154 MiB (más conexiones abiertas) |

- **Antes:** el único Catalog Service se queda en 110–115 % desde 10 usuarios (en las 18 tomas de 10 a 500 usuarios, entre 108 % y 117 %), mientras el gateway y la base usan poco. El cuello de botella es ese proceso.
- **Después:** las tres réplicas trabajan casi por igual (106–108 % cada una con 100 usuarios). El trabajo de la base y del gateway sube porque ahora atienden 1,7 veces más peticiones, pero ninguno llega a un hilo completo.

### Reparto y prueba de falla de una réplica

`./rendimiento/probar-failover.sh`, salida completa en `evidencias/failover.txt`:

| Paso | Respuestas 200 | Reparto (encabezado `X-Catalog-Upstream`) |
|---|---:|---|
| 1. Tres réplicas activas | 30 de 30 | 10 / 10 / 10 |
| 2. Se detiene `catalog-service-2` | **30 de 30** | 13 en la réplica 1 y 14 en la réplica 3; 3 peticiones fueron primero a la réplica 2 y Nginx las **reintentó** en otra |
| 3. Se vuelve a iniciar `catalog-service-2` | 30 de 30 | 10 / 10 / 10 |

En el paso 2 el encabezado de esas 3 peticiones muestra dos direcciones (por ejemplo `192.168.176.4:8001,192.168.176.2:8001`): la réplica caída y la que respondió. Es `proxy_next_upstream` en acción. Después de 3 fallas Nginx deja de enviarle peticiones (`max_fails=3`), y cuando vuelve a arrancar la incluye de nuevo sin cambiar nada.

### El resto del sistema sigue igual

| Verificación | Resultado | Evidencia |
|---|---|---|
| Compra completa (`seguridad/verificar-flujo.sh`): tienda, catálogo, registro, carrito, pedido y correos asíncronos | Todo correcto (200, 200, 201, pedido `PENDING`, eventos `ORDER_PLACED` y `ACCOUNT_CREATED` procesados) | `evidencias/verificar-flujo.txt` |
| Segmentación de red (`seguridad/verificar-segmentacion.sh`) | **40 pruebas como se esperaba, 0 con diferencias** | `evidencias/verificar-segmentacion.txt` |
| Cambio de estado de un pedido por el administrador (GraphQL `updateOrderStatus`) | `SHIPPED` aplicado | (prueba manual) |

En el equipo de pruebas el puerto 8080 estaba ocupado por otra aplicación, así que durante esta verificación Kanasta Web se publicó en 18080 (por eso aparece `localhost:18080` en `verificar-flujo.txt`). En el proyecto el puerto sigue siendo 8080. Las pruebas de carga no usan Kanasta Web.

### Medición preliminar del equipo

Antes de estas corridas, el equipo midió el mismo cambio en otro computador (Windows, una corrida por nivel, sin fijar núcleos). Esa medición dio la misma tendencia con cifras distintas: +49 % a +51 % de throughput y −22 % a −29 % de p95 entre 50 y 500 usuarios, y casi sin cambio con 1 usuario. Solo se usa como apoyo; las cifras oficiales son las de esta sección.

---

## 9. Discusión

### Lo que se observó

- Con 10 usuarios o más, el balanceador con tres réplicas **atiende entre 69 % y 72 % más peticiones por segundo** y **baja el p95 entre 34 % y 39 %**, con 0 errores en las dos fases.
- Con **1 usuario** pasa lo contrario: el throughput baja 12 % (226 → 200 req/s) y el p95 sube 1 ms (8 → 9 ms). Con un solo usuario no hay trabajo para repartir y cada petición pasa por un salto más (Nginx).
- La rodilla queda entre 10 y 25 usuarios en las dos fases; lo que cambia es la altura de la meseta: 256–275 req/s antes y 441–468 req/s después.
- Antes, el Catalog Service está en 110–115 % de CPU y el resto del sistema tiene CPU libre. Después, las tres réplicas están cada una cerca de 105 %, y la base y el gateway suben pero no se saturan.
- Al detener una réplica, el cliente no vio ningún error.

### Lo que se infiere

- **El cuello de botella era el proceso único del Catalog Service** y el balanceador lo resolvió: el trabajo se repartió en partes iguales y la capacidad subió. Es lo que predice la táctica de mantener varias copias del cómputo.
- **¿Por qué 1,7 veces y no 3 veces?** Cada réplica usa casi un hilo completo, igual que antes, pero atiende unas 152 peticiones por segundo en lugar de 266. Cada petición cuesta más CPU. La explicación más probable está en el equipo de pruebas: los 6 hilos de la aplicación son en realidad 4 núcleos físicos con *hyper-threading* (dos hilos de un núcleo no rinden el doble), JMeter comparte dos de esos núcleos, y un procesador de portátil baja su frecuencia cuando todos los núcleos trabajan. A eso se suman Nginx (15 %) y más trabajo en el gateway y la base, en los mismos núcleos. No se midió la frecuencia ni el reparto por núcleo físico, así que esta explicación no está comprobada.
- **El siguiente cuello de botella probable es la CPU del propio servidor**, no la base de datos: PostgreSQL llega a 57 % de un hilo con 1,7 veces más carga. Con réplicas en otros servidores, la base sería el siguiente límite.
- **Con pocos usuarios, el balanceador no conviene por rendimiento**, solo por disponibilidad. Su valor aparece cuando hay concurrencia.
- **Con 500 usuarios la latencia sigue siendo mala** (p95 de 1,3 s): el balanceador sube la meseta pero no la elimina. Por encima de la capacidad, las peticiones simplemente esperan.

### Límites de esta medición

- **Un solo computador** para el sistema y JMeter, con núcleos separados pero no totalmente aislados (ver sección 7). Las réplicas comparten los mismos núcleos: en producción, cada réplica en su propio servidor daría más ganancia, y eso aquí no se puede demostrar.
- **Red local (*loopback*):** las latencias absolutas no incluyen la red real. Además, el tráfico pasa por el proxy de Docker del puerto 8000, que no está fijado a los núcleos 0–5.
- **Sin pausas entre peticiones (modelo cerrado):** muestra la capacidad máxima, pero no permite decir cuántos clientes reales soporta Kanasta. La rodilla en usuarios reales no se acotó.
- **Solo lectura del catálogo:** no se midieron carrito ni pedidos, que escriben en la base y pasan por el Orders Service.
- **Una sola base de datos y un solo API Gateway** en las dos fases: el resultado vale para el catálogo, no para todo el sistema.
- **3 corridas por nivel:** suficientes para ver que la diferencia es mucho mayor que el ruido (rango menor a 5 %), pero no para un intervalo de confianza formal.
- **Por qué se midió por el API Gateway y no por Kanasta Web:** la página de la tienda arma el HTML en el servidor y hace varias llamadas por visita, así que mezcla el costo de Kanasta Web con el del catálogo. El gateway es la puerta común de los dos front-ends y el balanceador está detrás de él, así que toda la diferencia medida es del cambio.

---

## 10. Recomendaciones

1. **Varios procesos por réplica antes que más contenedores.** Uvicorn puede correr varios procesos en un mismo contenedor (`--workers`). Es otra forma de usar varios núcleos con menos memoria y sin otro salto de red; se puede combinar con el balanceador para mantener la tolerancia a fallos. Conviene medirlo con el mismo plan de JMeter.
2. **Caché para las lecturas del catálogo.** La lista de productos cambia poco y es lo más pedido. Una caché corta (por ejemplo, `proxy_cache` de 5 a 10 s en `catalog-lb`, o Redis en el Catalog Service) evitaría repetir el `JOIN` con `AVG` en cada petición y bajaría la carga de las réplicas y de la base.
3. **Repartir las réplicas en varios servidores y medir desde otro equipo.** Para comprobar si la ganancia se acerca a 3 veces, cada réplica debería tener núcleos propios (por ejemplo, con Docker Swarm o Kubernetes) y JMeter debería correr en otro computador, con pausas entre peticiones para estimar cuántos clientes reales soporta Kanasta.
4. **Sumar limitación en el gateway.** Con 500 usuarios no hay errores, pero el p95 pasa de 1 s. Un límite de peticiones por cliente (patrón *Throttling*, respuesta `429`) protegería al sistema ante picos mayores, en lugar de dejar que todos esperen.
5. **Quitar el punto único de falla del balanceador.** Una segunda instancia de Nginx (o el balanceador del proveedor de nube en producción) y revisiones de salud activas evitarían que la caída de `catalog-lb` apague todo el catálogo.
