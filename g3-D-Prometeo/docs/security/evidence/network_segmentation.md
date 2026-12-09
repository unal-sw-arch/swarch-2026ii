# Evidencia de segmentación de red

Ejecución del 29 de noviembre de 2026 en un proyecto Docker desechable de
Prometeo. Se comparó la rama base `ec62ad8` con el nuevo Compose usando las
mismas imágenes y volúmenes. Docker Desktop ejecutó Docker Engine 29.8.1
(Linux ARM64) con Compose 5.5.1. Se publicaron HTTPS y WSS solo en loopback,
en los puertos 18443 y 19443 del equipo de prueba. Discovery LAN quedó
fuera de esta ejecución.

## Resultados observados

| Comprobación | Compose de la rama base | Compose con segmentación |
| --- | ---: | ---: |
| Conexiones TCP permitidas que se abrieron | 9/9 | 9/9 |
| Conexiones TCP privadas que quedaron bloqueadas | 15/31 | 31/31 |
| Servicios internos sin mapeo de puertos en el host | 7/7 | 7/7 |
| Total de verificaciones de la sonda TCP aprobadas | 31/47 | 47/47 |

En la topología anterior, Realtime alcanzó los cuatro servicios REST por DNS
y por sus IP de `api` y `messaging`. Gateway y Realtime compartían `api` y
podían alcanzar por esa red el puerto de entrada del otro. Tras actualizar
mediante `start_stack.sh --no-build`, todos los caminos privados evaluados
quedaron bloqueados y la red `api` anterior quedó vacía. En Docker Desktop
se observó también que los dos puertos publicados eran alcanzables por la IP
de borde. El alcance del control son las interfaces privadas. Los puertos
publicados se verificaron desde el host con la CA de desarrollo.

```text
identity HTTP 200
catalog HTTP 200
operation HTTP 200
reports HTTP 200
realtime HTTPS/TLS + Upgrade WebSocket: HTTP 101
```

| Suite | Resultado |
| --- | --- |
| Contrato Compose | 33 aprobadas |
| Scripts locales, incluye el contrato Compose | 151 aprobadas y 1 integración RabbitMQ omitida por configuración de la suite |
| Flutter operativo | Análisis sin incidencias. 185 pruebas aprobadas y 1 omitida |
| Flutter administrativo | Análisis y pruebas con fallo de compilación preexistente en `hall_canvas_panel.dart:111` por el parámetro `cameraLeading` |

El HTTP 101 acredita el upgrade WebSocket sobre TLS. Las pruebas de
autenticación y suscripciones WSS de los clientes tienen alcance propio.

## Repetición con el README integrado

El 29 de noviembre de 2026 se repitió la verificación con el README del
equipo integrado, en el mismo laboratorio Docker Desktop. Se repitieron las pruebas de Compose, la sonda
de red y las comprobaciones HTTPS y WSS con los mismos resultados.

| Comprobación adicional | Resultado observado |
| --- | --- |
| Reports → PostgreSQL por nombre y por IP | 5/5 intentos bloqueados. Los dos intentos de conexión de cada ronda tardaron menos de 0,04 s en total |
| Operation → su propia base | 5/5 consultas `SELECT 1` devolvieron `1` con TLS `verify-full`, desde el espacio de red de Operation |
| Catalog → su propia base | `SELECT 1` devolvió `1` con TLS `verify-full` |
| Catalog → base `prometeo_operation` | Se alcanzó el servidor PostgreSQL. El servidor rechazó el acceso a la base por permisos |
| Host de laboratorio → `127.0.0.1:5432` | Conexión rechazada |
| Integración de pedidos con dos clientes | 1/1. Verificó la proyección de catálogo en Operation tras un evento de RabbitMQ, las suscripciones WSS y el flujo de pedidos |

Queda pendiente ejecutar la prueba de PostgreSQL desde una segunda máquina de
la LAN. La prueba desde el host acredita el alcance local del laboratorio.

Para repetir la integración, prepara un laboratorio nuevo con
`bash scripts/local/start_stack.sh --prepare --host localhost --enable-development-fixtures`.
Con Flutter instalado, ejecuta desde la raíz de Prometeo:

```bash
ca_base64=$(python3 -c 'import base64, pathlib; print(base64.b64encode(pathlib.Path(".local/ca/ca.crt").read_bytes()).decode())')
(
  cd apps/admin_client
  flutter test --dart-define=ORDERS_E2E=true \
    --dart-define=RESTAURANT_API_URL=https://localhost:8443 \
    --dart-define=REALTIME_PUBLIC_ORIGIN=wss://localhost:9443 \
    --dart-define="PROMETEO_CA_CERT_BASE64=$ca_base64" \
    test/orders_e2e_test.dart
)
```

La prueba crea datos de ejemplo en el stack de desarrollo.

La sonda actual pasó **49/49 comprobaciones**. Confirmó 9 conexiones
permitidas, 33 bloqueos y 7 servicios sin mapeo de puertos. Los bloqueos
incluyen las pruebas de Reports hacia PostgreSQL por nombre y por IP.

## Salida de la comparación inicial

<details>
<summary>Topología anterior</summary>

```text
PASS identity: puertos publicados=no
PASS catalog: puertos publicados=no
PASS operation: puertos publicados=no
PASS reports: puertos publicados=no
PASS postgres: puertos publicados=no
PASS mongo: puertos publicados=no
PASS rabbitmq: puertos publicados=no
PASS gateway → identity (DNS):8080 esperado=alcanzable observado=alcanzable
PASS gateway → catalog (DNS):8080 esperado=alcanzable observado=alcanzable
PASS gateway → operation (DNS):8080 esperado=alcanzable observado=alcanzable
PASS gateway → reports (DNS):8080 esperado=alcanzable observado=alcanzable
PASS gateway → postgres (DNS):5432 esperado=bloqueado observado=bloqueado
PASS gateway → postgres (prometeo-segmentacion_database 172.18.0.2):5432 esperado=bloqueado observado=bloqueado
PASS gateway → mongo (DNS):27017 esperado=bloqueado observado=bloqueado
PASS gateway → mongo (prometeo-segmentacion_analytics 172.21.0.2):27017 esperado=bloqueado observado=bloqueado
PASS gateway → rabbitmq (DNS):5671 esperado=bloqueado observado=bloqueado
PASS gateway → rabbitmq (prometeo-segmentacion_messaging 172.19.0.2):5671 esperado=bloqueado observado=bloqueado
FAIL gateway → realtime (DNS):8443 esperado=bloqueado observado=alcanzable
FAIL gateway → realtime (prometeo-segmentacion_api 172.20.0.5):8443 esperado=bloqueado observado=alcanzable
PASS gateway → realtime (prometeo-segmentacion_messaging 172.19.0.6):8443 esperado=bloqueado observado=bloqueado
PASS identity → postgres (DNS):5432 esperado=alcanzable observado=alcanzable
PASS identity → rabbitmq (DNS):5671 esperado=alcanzable observado=alcanzable
PASS reports → mongo (DNS):27017 esperado=alcanzable observado=alcanzable
PASS reports → rabbitmq (DNS):5671 esperado=alcanzable observado=alcanzable
PASS realtime → rabbitmq (DNS):5671 esperado=alcanzable observado=alcanzable
FAIL realtime → identity (DNS):8080 esperado=bloqueado observado=alcanzable
FAIL realtime → identity (prometeo-segmentacion_api 172.20.0.3):8080 esperado=bloqueado observado=alcanzable
PASS realtime → identity (prometeo-segmentacion_database 172.18.0.4):8080 esperado=bloqueado observado=bloqueado
FAIL realtime → identity (prometeo-segmentacion_messaging 172.19.0.4):8080 esperado=bloqueado observado=alcanzable
FAIL realtime → catalog (DNS):8080 esperado=bloqueado observado=alcanzable
FAIL realtime → catalog (prometeo-segmentacion_api 172.20.0.2):8080 esperado=bloqueado observado=alcanzable
PASS realtime → catalog (prometeo-segmentacion_database 172.18.0.3):8080 esperado=bloqueado observado=bloqueado
FAIL realtime → catalog (prometeo-segmentacion_messaging 172.19.0.3):8080 esperado=bloqueado observado=alcanzable
FAIL realtime → operation (DNS):8080 esperado=bloqueado observado=alcanzable
FAIL realtime → operation (prometeo-segmentacion_api 172.20.0.4):8080 esperado=bloqueado observado=alcanzable
PASS realtime → operation (prometeo-segmentacion_database 172.18.0.5):8080 esperado=bloqueado observado=bloqueado
FAIL realtime → operation (prometeo-segmentacion_messaging 172.19.0.5):8080 esperado=bloqueado observado=alcanzable
FAIL realtime → reports (DNS):8080 esperado=bloqueado observado=alcanzable
PASS realtime → reports (prometeo-segmentacion_analytics 172.21.0.3):8080 esperado=bloqueado observado=bloqueado
FAIL realtime → reports (prometeo-segmentacion_api 172.20.0.6):8080 esperado=bloqueado observado=alcanzable
FAIL realtime → reports (prometeo-segmentacion_messaging 172.19.0.7):8080 esperado=bloqueado observado=alcanzable
PASS realtime → postgres (DNS):5432 esperado=bloqueado observado=bloqueado
PASS realtime → postgres (prometeo-segmentacion_database 172.18.0.2):5432 esperado=bloqueado observado=bloqueado
PASS realtime → mongo (DNS):27017 esperado=bloqueado observado=bloqueado
PASS realtime → mongo (prometeo-segmentacion_analytics 172.21.0.2):27017 esperado=bloqueado observado=bloqueado
FAIL realtime → gateway (DNS):443 esperado=bloqueado observado=alcanzable
FAIL realtime → gateway (prometeo-segmentacion_api 172.20.0.7):443 esperado=bloqueado observado=alcanzable
```

</details>

<details>
<summary>Topología actualizada</summary>

```text
PASS identity: puertos publicados=no
PASS catalog: puertos publicados=no
PASS operation: puertos publicados=no
PASS reports: puertos publicados=no
PASS postgres: puertos publicados=no
PASS mongo: puertos publicados=no
PASS rabbitmq: puertos publicados=no
PASS gateway → identity (DNS):8080 esperado=alcanzable observado=alcanzable
PASS gateway → catalog (DNS):8080 esperado=alcanzable observado=alcanzable
PASS gateway → operation (DNS):8080 esperado=alcanzable observado=alcanzable
PASS gateway → reports (DNS):8080 esperado=alcanzable observado=alcanzable
PASS gateway → postgres (DNS):5432 esperado=bloqueado observado=bloqueado
PASS gateway → postgres (prometeo-segmentacion_database 172.18.0.2):5432 esperado=bloqueado observado=bloqueado
PASS gateway → mongo (DNS):27017 esperado=bloqueado observado=bloqueado
PASS gateway → mongo (prometeo-segmentacion_analytics 172.21.0.2):27017 esperado=bloqueado observado=bloqueado
PASS gateway → rabbitmq (DNS):5671 esperado=bloqueado observado=bloqueado
PASS gateway → rabbitmq (prometeo-segmentacion_messaging 172.19.0.2):5671 esperado=bloqueado observado=bloqueado
PASS gateway → rabbitmq (prometeo-segmentacion_wss_messaging 172.24.0.2):5671 esperado=bloqueado observado=bloqueado
PASS gateway → realtime (DNS):8443 esperado=bloqueado observado=bloqueado
PASS gateway → realtime (prometeo-segmentacion_wss_messaging 172.24.0.3):8443 esperado=bloqueado observado=bloqueado
PASS identity → postgres (DNS):5432 esperado=alcanzable observado=alcanzable
PASS identity → rabbitmq (DNS):5671 esperado=alcanzable observado=alcanzable
PASS reports → mongo (DNS):27017 esperado=alcanzable observado=alcanzable
PASS reports → rabbitmq (DNS):5671 esperado=alcanzable observado=alcanzable
PASS realtime → rabbitmq (DNS):5671 esperado=alcanzable observado=alcanzable
PASS realtime → identity (DNS):8080 esperado=bloqueado observado=bloqueado
PASS realtime → identity (prometeo-segmentacion_database 172.18.0.4):8080 esperado=bloqueado observado=bloqueado
PASS realtime → identity (prometeo-segmentacion_messaging 172.19.0.4):8080 esperado=bloqueado observado=bloqueado
PASS realtime → identity (prometeo-segmentacion_private_api 172.25.0.3):8080 esperado=bloqueado observado=bloqueado
PASS realtime → catalog (DNS):8080 esperado=bloqueado observado=bloqueado
PASS realtime → catalog (prometeo-segmentacion_database 172.18.0.5):8080 esperado=bloqueado observado=bloqueado
PASS realtime → catalog (prometeo-segmentacion_messaging 172.19.0.5):8080 esperado=bloqueado observado=bloqueado
PASS realtime → catalog (prometeo-segmentacion_private_api 172.25.0.4):8080 esperado=bloqueado observado=bloqueado
PASS realtime → operation (DNS):8080 esperado=bloqueado observado=bloqueado
PASS realtime → operation (prometeo-segmentacion_database 172.18.0.3):8080 esperado=bloqueado observado=bloqueado
PASS realtime → operation (prometeo-segmentacion_messaging 172.19.0.3):8080 esperado=bloqueado observado=bloqueado
PASS realtime → operation (prometeo-segmentacion_private_api 172.25.0.2):8080 esperado=bloqueado observado=bloqueado
PASS realtime → reports (DNS):8080 esperado=bloqueado observado=bloqueado
PASS realtime → reports (prometeo-segmentacion_analytics 172.21.0.3):8080 esperado=bloqueado observado=bloqueado
PASS realtime → reports (prometeo-segmentacion_messaging 172.19.0.6):8080 esperado=bloqueado observado=bloqueado
PASS realtime → reports (prometeo-segmentacion_private_api 172.25.0.5):8080 esperado=bloqueado observado=bloqueado
PASS realtime → postgres (DNS):5432 esperado=bloqueado observado=bloqueado
PASS realtime → postgres (prometeo-segmentacion_database 172.18.0.2):5432 esperado=bloqueado observado=bloqueado
PASS realtime → mongo (DNS):27017 esperado=bloqueado observado=bloqueado
PASS realtime → mongo (prometeo-segmentacion_analytics 172.21.0.2):27017 esperado=bloqueado observado=bloqueado
PASS realtime → gateway (DNS):443 esperado=bloqueado observado=bloqueado
PASS realtime → gateway (prometeo-segmentacion_private_api 172.25.0.6):443 esperado=bloqueado observado=bloqueado
```

</details>
