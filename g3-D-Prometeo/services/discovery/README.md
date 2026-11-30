# Descubrimiento LAN

Servicio mínimo que permite a los clientes encontrar el servidor Prometeo en
cualquier red local sin IP fija ni DNS, usando UDP broadcast.

- Puerto `5354/udp` por defecto (`PROMETEO_DISCOVERY_PORT`).
- Petición: `{"protocol":"prometeo-discovery-v1","nonce":"<8..128>"}`.
- Respuesta: `{"protocol":"prometeo-discovery-v1","nonce":"...","host":"prometeo",
  "apiPort":8443,"wssPort":9443,"ip":"192.168.1.157"}`.
- La IP anunciada es la que el sistema usaría para responder a ese cliente
  (`connect()` UDP + `getsockname()`), no una IP configurada a mano.
- Solo responde a orígenes privados, link-local, loopback o CGNAT
  `100.64.0.0/10`; nunca a Internet.
- Compose lo ejecuta con `network_mode: host` para ver las interfaces reales.
  Es Linux-only, igual que el resto del stack de desarrollo.
- Si la red bloquea broadcast o tiene aislamiento de clientes, el
  descubrimiento no puede funcionar; es una limitación de la red.

Pruebas: `PYTHONPATH=services/discovery python3 -B -m unittest discover -s
services/discovery/tests`.
