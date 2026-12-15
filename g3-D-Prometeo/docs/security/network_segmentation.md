# Segmentación de red en Prometeo

Prometeo usa redes Docker Bridge para separar las entradas HTTPS y WSS del
tráfico de API, bases de datos y eventos. Antes del cambio, Realtime compartía
dos redes con los servicios REST. Como estos escuchan en todas sus interfaces,
aislar solo la red `api` habría dejado un camino directo a REST por
`messaging`. Ahora Realtime comparte con RabbitMQ una red distinta.

## Vista de despliegue local

```mermaid
flowchart LR
    Client[Clientes Flutter] -->|HTTPS 8443 · https_edge| Gateway[Gateway NGINX]
    Client -->|WSS 9443 · wss_edge| WSS[Realtime]
    Gateway -->|HTTPS 8080 · private_api| REST[Identity, Catalog, Operation, Reports]
    REST -->|database · Identity, Catalog, Operation| PG[PostgreSQL]
    REST -->|analytics · Reports| Mongo[MongoDB]
    REST -->|AMQP/TLS 5671 · messaging| Broker[RabbitMQ]
    WSS -->|AMQP/TLS 5671 · wss_messaging| Broker
```

Consulta los [miembros de cada red en la guía del Lab 4](../../laboratory_04/README.md#24-zonas-de-red-segmentación-docker).
Discovery anuncia los orígenes por UDP `5354` en la red del host.

## Verificación en un laboratorio propio

Ejecuta desde la raíz de Prometeo en un entorno nuevo con Linux, Docker y
OpenSSL. Utiliza un host de laboratorio sin datos reales y restringe el
acceso desde otras máquinas con el firewall del entorno.

```bash
bash scripts/local/start_stack.sh --prepare --host localhost
mkdir -p /tmp/opencode
python3 -B -m unittest discover -s scripts/local -p 'test_compose.py' -v
docker pull python:3.12-bookworm
python3 -B scripts/local/verify_network_segmentation.py
```

`test_compose.py` comprueba las redes y puertos declarados. La sonda
comprueba los mapeos del host y las conexiones TCP entre servicios. Para
las rutas denegadas prueba el nombre y las IP de destino, excepto las
interfaces publicadas de Gateway y Realtime. Incluye Reports → PostgreSQL
y Realtime → las cuatro API REST. Cualquier incumplimiento da código de
salida distinto de cero.

Verifica también los cuatro servicios en la ruta habitual del cliente y
comprueba el upgrade WebSocket sobre TLS en el puerto publicado de Realtime.

```bash
for service in identity catalog operation reports; do
  printf '%s ' "$service"
  curl --silent --show-error --fail --cacert .local/ca/ca.crt \
    --output /dev/null --write-out 'HTTP %{http_code}\n' \
    "https://localhost:8443/api/v1/$service/health"
done

python3 - <<'WS'
from contextlib import closing
from http.client import HTTPSConnection
import ssl

tls = ssl.create_default_context(cafile=".local/ca/ca.crt")
with closing(HTTPSConnection("localhost", 9443, context=tls, timeout=5)) as connection:
    connection.request("GET", "/api/v1/realtime", headers={
        "Connection": "Upgrade",
        "Upgrade": "websocket",
        "Sec-WebSocket-Version": "13",
        "Sec-WebSocket-Key": "dGhlIHNhbXBsZSBub25jZQ==",
    })
    status = connection.getresponse().status
    print(f"Realtime WebSocket HTTP {status}")
    assert status == 101
WS
```

La meta es obtener `200` en las cuatro rutas y `101` en Realtime con la CA
validada en ambos casos. Al actualizar un entorno existente, el arranque
reconecta los servicios a `private_api` y conserva los volúmenes. El bridge
`api` anterior puede quedar vacío.

[Resultados observados y salidas del laboratorio](evidence/network_segmentation.md).

Referencia del curso: [Network Segmentation](https://github.com/unal-sw-arch/swarch-patterns/tree/main/security/network-segmentation).
