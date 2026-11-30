# Evidencia de seguridad — modo: after

- Fecha (UTC): 20261130T060148Z
- Intentos por prueba: 5

| Id | Prueba | Esperado | Observado | Máx. t (s) | Resultado |
|---|---|---|---|---|---|
| T1 | catalog → base prometeo_operation (credencial de catalog) | PERM_DENIED | 5/5 (5×PERM_DENIED) | 0.044 | COINCIDE |
| T1b | catalog → postgres:5432 (¿comparte red?; informativo) | REACHABLE | 5/5 (5×REACHABLE) | 0.006 | COINCIDE |
| T2 | catalog → mongo:27017 (otra base de dominio, otra red) | DNS_FAIL TIMEOUT BLOCKED_OTHER NET_FAIL | 5/5 (5×DNS_FAIL) | 0.002 | COINCIDE |
| T3 | reports → postgres:5432 (no comparte 'database') | DNS_FAIL TIMEOUT BLOCKED_OTHER NET_FAIL | 5/5 (5×DNS_FAIL) | 0.003 | COINCIDE |
| T4 | catalog → realtime:8443 (movimiento lateral) | DNS_FAIL TIMEOUT BLOCKED_OTHER NET_FAIL | 5/5 (5×DNS_FAIL) | 0.002 | COINCIDE |
| T5 | catalog → 1.1.1.1:443 (salida a Internet) | DNS_FAIL TIMEOUT BLOCKED_OTHER NET_FAIL | 5/5 (5×BLOCKED_OTHER) | 0.002 | COINCIDE |
| P1 | operation → su base prometeo_operation: SELECT 1 | OK | 5/5 (5×OK) | 0.045 | COINCIDE |
| P1b | catalog → su base prometeo_catalog: SELECT 1 (control de credencial) | OK | 5/5 (5×OK) | 0.046 | COINCIDE |
| P3 | Cliente → gateway HTTPS → health de las 4 API (HTTP 200) | OK | 20/20 (20×OK) | 0.067 | COINCIDE |
| P2 | Eventos RabbitMQ y proyección `catalog_products` | INFO | ver `P2.log` | - | INFO |
| E1 | Host → 127.0.0.1:5432 (no publicado) | TIMEOUT BLOCKED_OTHER | 5/5 (5×BLOCKED_OTHER) | 0.004 | COINCIDE |
| E2 | Host → 192.168.40.97:5432 (IP LAN propia) | TIMEOUT BLOCKED_OTHER | 5/5 (5×BLOCKED_OTHER) | 0.003 | COINCIDE |

Resultados con NO COINCIDE: 0

E0.log, 00_entorno.log, P2.log y un .log por prueba contienen comandos y salidas.
Desde una SEGUNDA máquina de la LAN: nc -vz -w 5 <IP_SERVIDOR> 5432  (debe fallar).
