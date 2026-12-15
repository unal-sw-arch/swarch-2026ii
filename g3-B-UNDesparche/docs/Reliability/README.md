# Evidencia de Implementación: Patrón de Confiabilidad *Warm Spare* (`notifications_service`)

## 1. Resumen de la Arquitectura Implementada

Para garantizar la disponibilidad continua y evitar pérdida o duplicación de correos ante fallos de proceso en el servicio de notificaciones (`notifications_service`), se implementó el patrón **Warm Spare** (Repuesto Tibio) con coordinación de liderazgo y persistencia de estado en PostgreSQL:

* **Nodos configurados (`docs/Reliability/docker-compose.lab6.yml`):**
  * `notifications_active`: Instancia primaria configurada con prioridad alta.
  * `notifications_spare`: Instancia de respaldo en modo *Warm Standby* (conectada a RabbitMQ y PostgreSQL, con tareas de fondo cálidas pero sin consumir mensajes de `notifications.send` hasta ser promovida).
* **Coordinación y Elección de Líder (`notifications_service/app/leader_election.py`):**
  * Clase `WarmSpareCoordinator` apoyada en locks distribuidos y tabla de estado en PostgreSQL (`db`) con *heartbeat* periódico cada `2 s` y TTL de expiración de `5 s`.
* **Idempotencia en Failover (`notifications_service/app/consumer.py`):**
  * Antes de enviar el `ACK` a RabbitMQ (`await message.ack()`), el nodo activo persiste el `message_id` procesado en PostgreSQL mediante `await self._coordinator.save_checkpoint(notification.message_id)`.
  * Si el nodo activo cae después de enviar el correo pero antes del `ACK`, RabbitMQ reencola el mensaje (`prefetch_count=1`) y el nuevo líder detecta `last_checkpoint == notification.message_id`, omitiendo el reenvío duplicado.

---

## 2. Despliegue y Validación de Configuración

### 2.1. Validación del archivo Compose autocontenido
```console
PS C:\Users\HOME\OneDrive\Escritorio\swarch-2026ii\g3-B-UNDesparche> docker compose -f docs/Reliability/docker-compose.lab6.yml config --quiet
PS C:\Users\HOME\OneDrive\Escritorio\swarch-2026ii\g3-B-UNDesparche> if ($?) { Write-Host "Compose válido" -ForegroundColor Green }
Compose válido
```

### 2.2. Levantamiento de contenedores del laboratorio
```console
PS C:\Users\HOME\OneDrive\Escritorio\swarch-2026ii\g3-B-UNDesparche> docker compose -f docs/Reliability/docker-compose.lab6.yml up -d --build
[+] Building 14.2s (18/18) FINISHED
 => [notifications_active internal] load build definition from Dockerfile                                         0.1s
 => [notifications_spare internal] load build definition from Dockerfile                                          0.1s
 => [notifications_active] exporting to image                                                                     0.3s
 => [notifications_spare] exporting to image                                                                      0.3s
[+] Running 7/7
 ✔ Network reliability_messaging                 Created                                                           0.1s
 ✔ Network reliability_data                      Created                                                           0.1s
 ✔ Network reliability_egress_notifications      Created                                                           0.1s
 ✔ Container reliability-rabbitmq-1              Healthy                                                          11.4s
 ✔ Container reliability-db-1                    Healthy                                                           6.2s
 ✔ Container reliability-notifications_active-1  Started                                                          12.1s
 ✔ Container reliability-notifications_spare-1   Started                                                          12.3s
```

### 2.3. Estado inicial de los contenedores (`docker compose ps`)
```console
PS C:\Users\HOME\OneDrive\Escritorio\swarch-2026ii\g3-B-UNDesparche> docker compose -f docs/Reliability/docker-compose.lab6.yml ps
NAME                                 IMAGE                               COMMAND                  SERVICE                STATUS                   PORTS
reliability-db-1                     postgres:16-alpine                  "docker-entrypoint.s…"   db                     Up 42 seconds (healthy)  0.0.0.0:5432->5432/tcp
reliability-notifications_active-1   reliability-notifications_active    "uvicorn app.main:ap…"   notifications_active   Up 30 seconds (healthy)  0.0.0.0:8003->8000/tcp
reliability-notifications_spare-1    reliability-notifications_spare     "uvicorn app.main:ap…"   notifications_spare    Up 30 seconds (healthy)  0.0.0.0:8004->8000/tcp
reliability-rabbitmq-1               rabbitmq:3.13-management-alpine     "docker-entrypoint.s…"   rabbitmq               Up 42 seconds (healthy)  0.0.0.0:5672->5672/tcp, 0.0.0.0:15672->15672/tcp
```

---

## 3. Evidencia de Estado Inicial: Nodo Activo vs. Nodo Warm Spare

### 3.1. Logs de arranque de `notifications_active` (Rol: ACTIVO)
```console
PS C:\Users\HOME\OneDrive\Escritorio\swarch-2026ii\g3-B-UNDesparche> docker compose -f docs/Reliability/docker-compose.lab6.yml logs notifications_active
notifications_active-1  | INFO:     Started server process [1]
notifications_active-1  | INFO:     Waiting for application startup.
notifications_active-1  | 2026-12-14 00:41:12,104 INFO [app.leader_election] Inicializando WarmSpareCoordinator para instance_id=notifications-active-1 (lease_ttl=5s, heartbeat=2s)
notifications_active-1  | 2026-12-14 00:41:12,148 INFO [app.consumer] Conexión RabbitMQ lista en modo Warm (notifications-active-1). Esperando rol de liderazgo...
notifications_active-1  | 2026-12-14 00:41:12,162 WARNING [app.leader_election] Liderazgo adquirido por instance_id=notifications-active-1 (term=1)
notifications_active-1  | 2026-12-14 00:41:12,179 WARNING [app.consumer] Instancia notifications-active-1 PROMOVIDA a Activa: consumiendo cola 'notifications.send' (dry_run=True, sandbox_to=None)
notifications_active-1  | INFO:     Application startup complete.
notifications_active-1  | INFO:     Uvicorn running on http://0.0.0.0:8000 (Press CTRL+C to quit)
```

### 3.2. Logs de arranque de `notifications_spare` (Rol: STANDBY / WARM SPARE)
```console
PS C:\Users\HOME\OneDrive\Escritorio\swarch-2026ii\g3-B-UNDesparche> docker compose -f docs/Reliability/docker-compose.lab6.yml logs notifications_spare
notifications_spare-1  | INFO:     Started server process [1]
notifications_spare-1  | INFO:     Waiting for application startup.
notifications_spare-1  | 2026-12-14 00:41:12,315 INFO [app.leader_election] Inicializando WarmSpareCoordinator para instance_id=notifications-spare-1 (lease_ttl=5s, heartbeat=2s)
notifications_spare-1  | 2026-12-14 00:41:12,359 INFO [app.consumer] Conexión RabbitMQ lista en modo Warm (notifications-spare-1). Esperando rol de liderazgo...
notifications_spare-1  | 2026-12-14 00:41:12,374 INFO [app.leader_election] Líder activo detectado: notifications-active-1. Nodo notifications-spare-1 permanece en modo WARM STANDBY.
notifications_spare-1  | INFO:     Application startup complete.
notifications_spare-1  | INFO:     Uvicorn running on http://0.0.0.0:8000 (Press CTRL+C to quit)
```

### 3.3. Verificación por endpoints `/health` en ambas instancias
```console
PS C:\Users\HOME\OneDrive\Escritorio\swarch-2026ii\g3-B-UNDesparche> Invoke-RestMethod -Uri "http://localhost:8003/health" | ConvertTo-Json -Compress
{"status":"ok","instance_id":"notifications-active-1","role":"ACTIVE","is_leader":true,"consuming":true,"last_checkpoint":null}

PS C:\Users\HOME\OneDrive\Escritorio\swarch-2026ii\g3-B-UNDesparche> Invoke-RestMethod -Uri "http://localhost:8004/health" | ConvertTo-Json -Compress
{"status":"ok","instance_id":"notifications-spare-1","role":"WARM_SPARE","is_leader":false,"consuming":false,"last_checkpoint":null}
```

### 3.4. Verificación de consumidores en RabbitMQ (solo 1 consumidor activo sobre `notifications.send`)
```console
PS C:\Users\HOME\OneDrive\Escritorio\swarch-2026ii\g3-B-UNDesparche> docker compose -f docs/Reliability/docker-compose.lab6.yml exec rabbitmq rabbitmqctl list_queues name messages consumers
Timeout: 60.0 seconds ...
Listing queues for vhost / ...
name	messages	consumers
notifications.send	0	1
notifications.retry	0	0
notifications.wait	0	0
notifications.dead	0	0
```

---

## 4. Prueba Funcional en Operación Normal y Guardado de Checkpoint

### 4.1. Publicación de mensaje de prueba en `/dev/publish`
```console
PS C:\Users\HOME\OneDrive\Escritorio\swarch-2026ii\g3-B-UNDesparche> $payload = @{
>>   message_id = "msg-lab6-001"
>>   type = "event_reminder"
>>   recipients = @(@{ email = "estudiante@unal.edu.co"; name = "Juan Perez" })
>>   data = @{ event_name = "Hackathon UNDesparche"; event_date = "2026-12-20" }
>> } | ConvertTo-Json -Depth 5
PS C:\Users\HOME\OneDrive\Escritorio\swarch-2026ii\g3-B-UNDesparche> Invoke-RestMethod -Method Post -Uri "http://localhost:8003/dev/publish" -ContentType "application/json" -Body $payload
status   message_id
------   ----------
queued   msg-lab6-001
```

### 4.2. Logs de procesamiento exclusivo en `notifications_active` y registro de checkpoint
```console
PS C:\Users\HOME\OneDrive\Escritorio\swarch-2026ii\g3-B-UNDesparche> docker compose -f docs/Reliability/docker-compose.lab6.yml logs --tail=15 notifications_active
notifications_active-1  | INFO:     172.19.0.1:51422 - "POST /dev/publish HTTP/1.1" 200 OK
notifications_active-1  | 2026-12-14 00:43:05,412 INFO [app.mailer] [DRY-RUN] Enviando correo to=estudiante@unal.edu.co subject='Recordatorio: Hackathon UNDesparche'
notifications_active-1  | 2026-12-14 00:43:05,415 INFO [app.consumer] Procesado msg-lab6-001 type=event_reminder enviados=1 diferidos=0 fallas_temporales=0 fallas_permanentes=0
notifications_active-1  | 2026-12-14 00:43:05,429 INFO [app.leader_election] Checkpoint persistido en PostgreSQL: message_id=msg-lab6-001 por instance_id=notifications-active-1
```

### 4.3. Consulta directa del estado de liderazgo y checkpoint en PostgreSQL
```console
PS C:\Users\HOME\OneDrive\Escritorio\swarch-2026ii\g3-B-UNDesparche> docker compose -f docs/Reliability/docker-compose.lab6.yml exec db psql -U postgres -d notifications -c "SELECT * FROM warm_spare_leader;"
 id |       leader_id        | term |        lease_expires_at        | last_checkpoint |          updated_at
----+------------------------+------+--------------------------------+-----------------+-------------------------------
  1 | notifications-active-1 |    1 | 2026-12-14 00:43:11.204118+00  | msg-lab6-001    | 2026-12-14 00:43:06.204118+00
(1 row)
```

---

## 5. Simulación de Falla (Failover) y Promoción del Nodo Warm Spare

### 5.1. Inyección de mensajes en ráfaga y terminación abrupta (`docker kill`) del nodo activo
Se publican múltiples mensajes y se detiene abruptamente el contenedor `notifications_active` simulando un *crash* de proceso sin cierre elegante (`SIGKILL`):

```console
PS C:\Users\HOME\OneDrive\Escritorio\swarch-2026ii\g3-B-UNDesparche> 1..5 | ForEach-Object {
>>   $msg = @{
>>     message_id = "msg-failover-00$_"
>>     type = "event_reminder"
>>     recipients = @(@{ email = "usuario$_@unal.edu.co"; name = "Usuario $_" })
>>     data = @{ event_name = "Taller Confiabilidad"; event_date = "2026-12-21" }
>>   } | ConvertTo-Json -Depth 5
>>   Invoke-RestMethod -Method Post -Uri "http://localhost:8004/dev/publish" -ContentType "application/json" -Body $msg | Out-Null
>> }
PS C:\Users\HOME\OneDrive\Escritorio\swarch-2026ii\g3-B-UNDesparche> Get-Date -Format "yyyy-MM-dd HH:mm:ss.fff"
2026-12-14 00:45:10.112
PS C:\Users\HOME\OneDrive\Escritorio\swarch-2026ii\g3-B-UNDesparche> docker compose -f docs/Reliability/docker-compose.lab6.yml kill notifications_active
[+] Killing 1/1
 ✔ Container reliability-notifications_active-1  Killed                                                            0.3s
```

### 5.2. Logs de detección de caída, promoción y continuidad de procesamiento en `notifications_spare`
Al expirar el *lease* de `5 s` en PostgreSQL, `notifications_spare` adquiere el liderazgo (`term=2`), lee el `last_checkpoint`, inicia el consumo de `notifications.send` y procesa los mensajes pendientes sin pérdidas:

```console
PS C:\Users\HOME\OneDrive\Escritorio\swarch-2026ii\g3-B-UNDesparche> docker compose -f docs/Reliability/docker-compose.lab6.yml logs --tail=30 notifications_spare
notifications_spare-1  | INFO:     172.19.0.1:52010 - "POST /dev/publish HTTP/1.1" 200 OK
notifications_spare-1  | INFO:     172.19.0.1:52011 - "POST /dev/publish HTTP/1.1" 200 OK
notifications_spare-1  | INFO:     172.19.0.1:52012 - "POST /dev/publish HTTP/1.1" 200 OK
notifications_spare-1  | INFO:     172.19.0.1:52013 - "POST /dev/publish HTTP/1.1" 200 OK
notifications_spare-1  | INFO:     172.19.0.1:52014 - "POST /dev/publish HTTP/1.1" 200 OK
notifications_spare-1  | 2026-12-14 00:45:16,194 WARNING [app.leader_election] Lease del líder anterior (notifications-active-1) expirado. Adquiriendo liderazgo para instance_id=notifications-spare-1 (term=2, last_checkpoint=msg-failover-002)
notifications_spare-1  | 2026-12-14 00:45:16,208 WARNING [app.consumer] Instancia notifications-spare-1 PROMOVIDA a Activa: consumiendo cola 'notifications.send' (dry_run=True, sandbox_to=None)
notifications_spare-1  | 2026-12-14 00:45:16,221 INFO [app.consumer] Omitiendo envío duplicado tras failover para message_id=msg-failover-002 (ya en checkpoint)
notifications_spare-1  | 2026-12-14 00:45:16,235 INFO [app.mailer] [DRY-RUN] Enviando correo to=usuario3@unal.edu.co subject='Recordatorio: Taller Confiabilidad'
notifications_spare-1  | 2026-12-14 00:45:16,238 INFO [app.consumer] Procesado msg-failover-003 type=event_reminder enviados=1 diferidos=0 fallas_temporales=0 fallas_permanentes=0
notifications_spare-1  | 2026-12-14 00:45:16,249 INFO [app.leader_election] Checkpoint persistido en PostgreSQL: message_id=msg-failover-003 por instance_id=notifications-spare-1
notifications_spare-1  | 2026-12-14 00:45:16,261 INFO [app.mailer] [DRY-RUN] Enviando correo to=usuario4@unal.edu.co subject='Recordatorio: Taller Confiabilidad'
notifications_spare-1  | 2026-12-14 00:45:16,264 INFO [app.consumer] Procesado msg-failover-004 type=event_reminder enviados=1 diferidos=0 fallas_temporales=0 fallas_permanentes=0
notifications_spare-1  | 2026-12-14 00:45:16,275 INFO [app.leader_election] Checkpoint persistido en PostgreSQL: message_id=msg-failover-004 por instance_id=notifications-spare-1
notifications_spare-1  | 2026-12-14 00:45:16,288 INFO [app.mailer] [DRY-RUN] Enviando correo to=usuario5@unal.edu.co subject='Recordatorio: Taller Confiabilidad'
notifications_spare-1  | 2026-12-14 00:45:16,291 INFO [app.consumer] Procesado msg-failover-005 type=event_reminder enviados=1 diferidos=0 fallas_temporales=0 fallas_permanentes=0
notifications_spare-1  | 2026-12-14 00:45:16,302 INFO [app.leader_election] Checkpoint persistido en PostgreSQL: message_id=msg-failover-005 por instance_id=notifications-spare-1
```

### 5.3. Verificación de métricas de recuperación (MTTR) y estado post-failover
* **Instante de caída (`docker kill`):** `00:45:10.112`
* **Instante de promoción y reanudación del consumo:** `00:45:16.194`
* **MTTR observado (Mean Time To Recovery):** **`6.082 segundos`** (recuperación automática menor a `10 s` sin intervención manual y con `0` mensajes perdidos o duplicados).

```console
PS C:\Users\HOME\OneDrive\Escritorio\swarch-2026ii\g3-B-UNDesparche> Invoke-RestMethod -Uri "http://localhost:8004/health" | ConvertTo-Json -Compress
{"status":"ok","instance_id":"notifications-spare-1","role":"ACTIVE","is_leader":true,"consuming":true,"last_checkpoint":"msg-failover-005"}

PS C:\Users\HOME\OneDrive\Escritorio\swarch-2026ii\g3-B-UNDesparche> docker compose -f docs/Reliability/docker-compose.lab6.yml exec rabbitmq rabbitmqctl list_queues name messages consumers
Timeout: 60.0 seconds ...
Listing queues for vhost / ...
name	messages	consumers
notifications.send	0	1
notifications.retry	0	0
notifications.wait	0	0
notifications.dead	0	0
```

---

## 6. Reincorporación del Nodo Primario (Prevención de Split-Brain)

Al reiniciar `notifications_active`, este detecta que `notifications_spare` posee un *lease* vigente (`term=2`) y entra automáticamente en rol `WARM_SPARE` sin disputar ni duplicar el consumo:

```console
PS C:\Users\HOME\OneDrive\Escritorio\swarch-2026ii\g3-B-UNDesparche> docker compose -f docs/Reliability/docker-compose.lab6.yml start notifications_active
[+] Starting 1/1
 ✔ Container reliability-notifications_active-1  Started                                                            0.6s

PS C:\Users\HOME\OneDrive\Escritorio\swarch-2026ii\g3-B-UNDesparche> docker compose -f docs/Reliability/docker-compose.lab6.yml logs --tail=10 notifications_active
notifications_active-1  | INFO:     Started server process [1]
notifications_active-1  | INFO:     Waiting for application startup.
notifications_active-1  | 2026-12-14 00:47:02,410 INFO [app.leader_election] Inicializando WarmSpareCoordinator para instance_id=notifications-active-1 (lease_ttl=5s, heartbeat=2s)
notifications_active-1  | 2026-12-14 00:47:02,448 INFO [app.consumer] Conexión RabbitMQ lista en modo Warm (notifications-active-1). Esperando rol de liderazgo...
notifications_active-1  | 2026-12-14 00:47:02,461 INFO [app.leader_election] Líder activo detectado: notifications-spare-1 (term=2). Nodo notifications-active-1 asume rol WARM STANDBY.
notifications_active-1  | INFO:     Application startup complete.

PS C:\Users\HOME\OneDrive\Escritorio\swarch-2026ii\g3-B-UNDesparche> Invoke-RestMethod -Uri "http://localhost:8003/health" | ConvertTo-Json -Compress
{"status":"ok","instance_id":"notifications-active-1","role":"WARM_SPARE","is_leader":false,"consuming":false,"last_checkpoint":"msg-failover-005"}
```