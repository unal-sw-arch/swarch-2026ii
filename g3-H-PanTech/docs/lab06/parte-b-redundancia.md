# Laboratorio 6 - Parte B - Redundancia (Warm Spare)

## 1. Equipo y contexto

- Equipo: Grupo H - PanTech.
- Rama de trabajo: `g3-h-Laboratorio6` (PR hacia `main`).
- Proyecto: Panadería Express (prototipo 2).
- Componente seleccionado: `identity-service` (Kotlin/Spring Boot), responsable de registro, login, refresh, emisión de JWT y autorización.
- Patrón seleccionado: **Passive Redundancy (Warm Spare)**.
- Relación con la Parte A: la Parte A demuestra el patrón Cluster sobre `api-gateway` con dos réplicas activas detrás de un Service. Esta Parte B no reutiliza esa evidencia como redundancia: define un activo y un standby con roles explícitos, una ruta de promoción y una prueba de failover del flujo de autenticación.

## 2. Por qué Identity Service

La falla de Identity afecta un flujo real y transversal: sin login no se emiten JWT y el resto de operaciones protegidas (pedidos, cocina, reservas, reportes, backoffice) quedan bloqueadas. El componente es adecuado para warm spare porque su estado crítico no vive en memoria del proceso:

- Usuarios, roles, permisos, refresh tokens y auditoría están en PostgreSQL (`auth.*`).
- Las claves RSA para firmar JWT se montan en un volumen compartido (`/run/secrets/jwt_private.pem` y `jwt_public.pem`). `JwtConfig` serializa la inicialización con un lock del proceso y un file lock compartido; un par incompleto o ilegible detiene el arranque en vez de generar una clave distinta.
- Redis se usa solo como caché opcional de refresh tokens; si no está disponible, el servicio sigue funcionando con PostgreSQL.

Esto permite que un standby caliente tenga la misma configuración y el mismo acceso a estado persistido antes de la falla. Lo que no se replica dentro del proceso es la conexión HTTP activa del cliente ni requests en vuelo; ese límite se asume en el escenario.

## 3. Patrón y escenario de calidad (seis partes)

| Parte | Definición |
|---|---|
| Source | Acción controlada del operador para simular la indisponibilidad del componente activo. |
| Stimulus | `kubectl scale deployment/identity-active --replicas=0`; el Pod activo termina y su endpoint sale del Service durante el escenario de autenticación. No se afirma que esto sea un crash espontáneo del proceso. |
| Artifact | Deployment `identity-active` / Pod activo de `identity-service`. |
| Environment | Ejecución normal en Kubernetes local (Minikube/kind/Docker Desktop), con PostgreSQL listo, standby en estado `Ready`, y cliente autenticando contra `identity-service`. |
| Response | El operador/script detecta la ausencia del endpoint activo, promueve el standby cambiando el selector del Service `identity-service` de `role=active` a `role=standby`, y el tráfico nuevo se enruta al standby ya caliente. |
| Response measure | Detección <= 10 s desde la inyección de falla. Recuperación total (failover + endpoint listo para recibir tráfico) <= 30 s. La primera petición de login posterior al failover responde 200. El estado cubierto es el que permanece en PostgreSQL mientras la base de datos continúa disponible: se verifica un refresh token emitido antes de la falla y se confirma que el JWT previo sigue siendo verificable con el mismo par RSA. No se afirma recuperación ante falla/reinicio de PostgreSQL. |

Meta medida: los tiempos reales se obtienen con `k8s/identity-warm-spare/failover.ps1` (Windows) o `failover.sh` (Linux/macOS). El script guarda un log con marcas UTC y calcula `detection_seconds`, `promotion_to_ready_seconds` y `total_recovery_seconds`.

## 4. Por qué es Warm Spare y no "dos Pods"

| Criterio | Dos réplicas detrás de un Service | Esta implementación |
|---|---|---|
| Rol antes de la falla | Ambos activos. | Uno activo (`identity-active`), uno standby (`identity-standby`). |
| Recepción de tráfico | El Service balancea a ambos. | El Service selecciona solo `role=active`; el standby no recibe tráfico. |
| Estado antes de la falla | No hay noción de promoción. | El standby está desplegado, con probes en verde, conectado a PostgreSQL y con las mismas llaves RSA montadas. |
| Acción de failover | Reemplazo automático de Pod por el controller. | Cambio explícito del selector del Service hacia el standby (`promotion`). |
| Evidencia esperada | Pod nuevo creado por ReplicaSet. | Estado previo del standby, ausencia del activo, parche del Service, endpoint del standby y login exitoso después de la promoción. |

La recreación automática de Pods por parte de Kubernetes se usa como mecanismo de plataforma, pero no es la evidencia principal de la Parte B. La evidencia principal es la promoción controlada del standby y la continuidad del servicio de autenticación.

## 5. Vista arquitectónica (Parte B)

```mermaid
flowchart LR
    Client[Cliente / API Gateway] -->|HTTP /auth/login| SVC[Service identity-service\nselector: app=identity, role=active]

    subgraph K8s[Kubernetes namespace default]
        SVC -->|trafico normal| A[Deployment identity-active\n1 Pod, role=active\nJWT + /health + /ready]
        B[Deployment identity-standby\n1 Pod, role=standby\nJWT + /health + /ready\nsin trafico]

        A --> DB[(PostgreSQL\nauth.users / auth.refresh_tokens)]
        B --> DB

        A --- KEYS[(PVC identity-keys\njwt_private.pem\njwt_public.pem)]
        B --- KEYS

        MON[Operador / failover.ps1\nhealth check + kubectl patch] -. detecta falla .-> A
        MON -. promueve selector .-> SVC
    end

    SVC -. despues del failover .-> B
```

Lectura de la vista:
- El Service es el punto estable para clientes.
- El activo recibe tráfico; el standby permanece caliente.
- PostgreSQL y el PVC de llaves son el estado compartido necesario para continuar autenticación.
- El detector/promotor es externo al Pod (script de operación). La decisión de promoción queda trazada en el log.

## 6. Implementación

### 6.1 Archivos

| Archivo | Propósito |
|---|---|
| `k8s/identity-warm-spare/identity-configmap.yaml` | Configuración no sensible de Identity (DB, JWT issuer/audience, rutas de llaves). |
| `k8s/identity-warm-spare/identity-secret.yaml` | Secreto de laboratorio para la contraseña de PostgreSQL. |
| `k8s/identity-warm-spare/identity-keys-pvc.yaml` | PVC compartido para el par RSA. |
| `k8s/identity-warm-spare/postgres-deployment.yaml` | PostgreSQL de apoyo para la demo local. |
| `k8s/identity-warm-spare/postgres-service.yaml` | Service interno de PostgreSQL. |
| `k8s/identity-warm-spare/identity-active-deployment.yaml` | Deployment activo, `role=active`. |
| `k8s/identity-warm-spare/identity-standby-deployment.yaml` | Deployment standby, `role=standby`. |
| `k8s/identity-warm-spare/identity-service.yaml` | Service estable; selector inicial `role=active`. |
| `k8s/identity-warm-spare/failover.ps1` | Detección, promoción, medición y log (Windows). |
| `k8s/identity-warm-spare/failover.sh` | Equivalente para Linux/macOS. |
| `k8s/identity-warm-spare/kustomization.yaml` | Aplica los recursos del escenario. |

### 6.2 Preparación

Construir la imagen de Identity desde `g3-H-PanTech`:

```powershell
docker build -t pantech-identity-service:lab6 ./identity-service
```

Cargar la imagen según el clúster:

```powershell
# kind
kind load docker-image pantech-identity-service:lab6 --name swarch-cluster

# minikube
minikube image load pantech-identity-service:lab6
```

Desplegar dependencias y ambos roles:

```powershell
kubectl apply -f k8s/redis-deployment.yaml
kubectl apply -f k8s/redis-service.yaml
kubectl apply -k k8s/identity-warm-spare
kubectl rollout status deployment/identity-postgres
kubectl rollout status deployment/identity-active
kubectl rollout status deployment/identity-standby
```

Verificación del estado tibio antes de la falla:

```powershell
kubectl get deploy,pods,svc,endpointslice -l app=identity -o wide
kubectl get pods -l app=identity --show-labels
```

El resultado esperado es: dos Pods `Running/Ready` (`identity-active-*` y `identity-standby-*`), pero el `endpointslice` de `identity-service` solo con la IP del Pod activo.

### 6.3 Estado compartido y semántica

- **Base de datos**: PostgreSQL es la fuente de verdad durante la falla de Identity. El standby usa la misma base y el mismo esquema `auth`. Para esta demo, PostgreSQL usa `emptyDir`: si el Pod de base de datos se reemplaza, sus datos desaparecen; por eso el escenario no cubre la falla de PostgreSQL.
- **Llaves JWT**: ambos Pods montan el mismo PVC en `/run/secrets`. `JwtConfig` usa bloqueo entre procesos para generar el par una sola vez; la inicialización de una pareja incompleta falla explícitamente. El `kid` se deriva del thumbprint de la clave pública, por lo que los tokens emitidos antes del failover siguen siendo verificables solo si ambas instancias cargan el mismo par persistido.
- **Refresh tokens**: se guardan en `auth.refresh_tokens` (hash SHA-256). Un refresh token emitido por el activo puede canjearse después de la promoción porque el standby consulta la misma tabla.
- **Redis**: caché opcional. Su caída no invalida la sesión; degrada rendimiento/uso de caché.
- **Qué no se preserva**: requests HTTP en curso sobre la conexión al Pod activo en el instante exacto de la caída. La prueba de recuperación se hace con una nueva petición después de la promoción.

### 6.4 Prueba de continuidad (antes/durante/después)

Abrir un port-forward al Service estable:

```powershell
kubectl port-forward service/identity-service 18002:8002
```

En otra terminal, guardar evidencia antes de la falla:

```powershell
# Estado de pods/endpoints
kubectl get deploy,pods,svc,endpointslice -l app=identity -o wide

# Login contra el activo (guardar access_token y refresh_token)
curl.exe -s -X POST http://localhost:18002/auth/login `
  -H "Content-Type: application/json" `
  -d '{"email":"admin@demo.com","password":"Demo1234!"}'
```

Inyectar falla y promover:

```powershell
powershell -ExecutionPolicy Bypass -File k8s/identity-warm-spare/failover.ps1
```

El port-forward puede finalizar cuando el Pod activo al que estaba conectado se elimina. Si eso ocurre, vuelve a iniciarlo después de la promoción y antes de las pruebas funcionales:

```powershell
kubectl port-forward service/identity-service 18002:8002
```

Después de la promoción, repetir:

```powershell
# El Service debe apuntar al standby
kubectl get endpointslices -l kubernetes.io/service-name=identity-service -o wide
kubectl get pods -l app=identity --show-labels

# Login nuevo debe responder 200 a traves del standby promovido
curl.exe -s -o NUL -w "http=%{http_code} total=%{time_total}\n" `
  -X POST http://localhost:18002/auth/login `
  -H "Content-Type: application/json" `
  -d '{"email":"admin@demo.com","password":"Demo1234!"}'

# El refresh token emitido antes de la falla debe seguir siendo canjeable
curl.exe -s -X POST http://localhost:18002/auth/refresh `
  -H "Content-Type: application/json" `
  -d '{"refresh_token":"<REFRESH_TOKEN_ANTES_DE_LA_FALLA>"}'
```

La prueba de refresh con el token emitido antes de la falla es la evidencia de continuidad de estado: el standby no dependió de memoria local del activo.

## 7. Evidencia esperada y formato de resultados

**Ejecución real (2026-12-14):** la imagen se construyó y las 13 pruebas de Identity pasaron (0 fallos). Se verificó el Service apuntando solo al activo antes de la inyección, el standby Ready fuera del tráfico normal, y la promoción al standby. El usuario descartable se registró mediante el activo antes de la falla; el mismo usuario y refresh token fueron procesados por el standby después, porque ambas instancias consultan PostgreSQL compartido. Este almacenamiento común es el mecanismo de consistencia del estado de autenticación; no hay replicación/checkpoints independientes entre Pods. La detección tardó 2.30 s y el endpoint promovido estuvo listo 0.19 s después de aplicar el cambio (2.62 s total desde la falla). La primera respuesta funcional exitosa, `/auth/me` con JWT anterior, se completó 4.28 s después de inyectar la falla; un login nuevo respondió 200 y el refresh token anterior respondió 200. No se generaron requests durante la ventana sin endpoint, así que no se midieron fallos bajo carga. Después se hizo failback al activo. El build había sufrido un fallo DNS intermitente; la corrida exitosa quedó guardada y no contiene tokens ni contraseñas.

Registros de esta corrida:

- [`identity-build-tests-20261214.txt`](../lab6-reliability/evidence/identity-build-tests-20261214.txt): build y resultados de pruebas.
- [`identity-warm-spare-20261214-231400.txt`](../lab6-reliability/evidence/identity-warm-spare-20261214-231400.txt): estado previo, flujo funcional, promoción y restauración.
- [`failover-20261214-231404.log`](../../k8s/identity-warm-spare/failover-20261214-231404.log): timestamps UTC y estados/endpoints capturados por el script.

El script `failover.ps1`/`failover.sh` genera un log `failover-YYYYMMDD-HHMMSS.log` en la misma carpeta. La corrida debe conservar:

1. Salida de `kubectl get deploy,pods,svc,endpointslice -l app=identity -o wide` antes de la falla.
2. Identidad del Pod activo y del Pod standby.
3. Confirmación de `kubectl wait --for=condition=Ready pod/<standby>`.
4. Línea `FAULT_INJECTION` con timestamp UTC.
5. Línea `DETECTED` con endpoints/estado observado.
6. Línea `PROMOTION` con el `kubectl patch` aplicado.
7. Línea `RECOVERED` con endpoint final.
8. Resumen con tiempos.
9. Prueba funcional posterior (`/auth/login` 200 y refresh token previo aceptado).

Resultados observados:

| Medida | Objetivo | Resultado observado | Evidencia |
|---|---:|---:|---|
| Detección de falla | <= 10 s | 2.30 s | `failover-20261214-231404.log` |
| Promoción a endpoint listo | <= 30 s | 0.19 s desde promoción; 2.62 s total | `failover-20261214-231404.log` |
| Primera respuesta funcional exitosa | medir desde falla | 4.28 s; `/auth/me` HTTP 200 | `identity-warm-spare-20261214-231400.txt` |
| JWT emitido antes de la falla | válido tras promoción | HTTP 200 en `/auth/me` | `identity-warm-spare-20261214-231400.txt` |
| Login nuevo tras failover | HTTP 200 | HTTP 200 | `identity-warm-spare-20261214-231400.txt` |
| Refresh token emitido antes de la falla | HTTP 200 | HTTP 200 | `identity-warm-spare-20261214-231400.txt` |
| Estado persistido de la sesión de prueba | recuperable | Usuario y refresh token previo funcionaron mediante PostgreSQL compartido | registro funcional |
| Requests fallidos durante la transición | documentar si se miden | No medidos; no se enviaron requests durante la ventana sin endpoint | Sin carga concurrente |

Nota: no se declara "cero pérdida" en general; se delimita a estado persistido en PostgreSQL y a la continuidad de llaves JWT. Las solicitudes en tránsito durante la caída pueden fallar y deben reintentarse.

## 8. Restauración (failback)

La prueba deja el sistema con el standby promovido. Para volver al estado nominal:

```powershell
kubectl scale deployment/identity-active --replicas=1
kubectl rollout status deployment/identity-active
kubectl apply -f k8s/identity-warm-spare/identity-service.yaml
kubectl get deploy,pods,svc,endpointslice -l app=identity -o wide
```

No se implementó failback automático. La razón es operativa: después de una promoción conviene confirmar que el activo original volvió sano y que no hay una condición de falla intermitente antes de devolverle tráfico. Un failback automático mal calibrado puede provocar flapping.

## 9. Limitaciones y trade-offs

- **Detección manual/scriptada**: el script detecta por observación de Kubernetes (`kubectl`), no por un controlador de salud en producción con consenso. En un entorno real usaría readiness gates, health checks del balanceador o un operador.
- **RWO en el PVC**: `ReadWriteOnce` funciona en clúster local de un nodo. En multi-nodo se necesitaría `ReadWriteMany`, un secreto sincronizado o un mecanismo de distribución de llaves.
- **PostgreSQL único y efímero**: la base de datos queda como punto único de falla y usa `emptyDir`, sin durabilidad ante reemplazo de su Pod. El warm spare cubre la capa de aplicación Identity mientras PostgreSQL permanece disponible; no cubre su caída.
- **Redis no crítico pero degradado**: con Redis caído el servicio responde, pero `/ready` reporta `redis: down` y se pierde la caché de refresh tokens.
- **Flyway en arranque**: ambos deployments ejecutan migraciones; Flyway serializa con lock de base de datos. Conviene levantar primero el activo en la primera instalación para evitar arranques lentos simultáneos.
- **Costo**: el standby consume CPU/memoria aun sin recibir tráfico. Es más barato que un hot spare con doble capacidad activa, pero más caro que un cold spare.
- **Recursos reservados por instancia**: cada Pod de Identity (activo y standby) solicita 100m CPU y 256 MiB de memoria; sus límites son 500m CPU y 512 MiB. El standby Ready consume recursos aunque no atienda el Service.
- **Credencial de laboratorio**: `identity-secret.yaml` contiene una contraseña descartable para la demo local; no es una credencial de producción y debe sustituirse por un Secret aprovisionado fuera del repositorio en cualquier entorno compartido.
- **Ventana de recuperación**: depende del tiempo de detección y del parche del Service/endpoints. No se promete recuperación de milisegundos.

## 10. Recomendaciones para otros equipos

1. **Separar "réplicas" de "roles" desde el manifiesto**. Si el Service selecciona a todos los Pods por igual, están demostrando balanceo/cluster, no warm spare. Usen labels de rol (`role=active`, `role=standby`) y dejen el standby fuera del selector.
2. **Definan qué estado debe sobrevivir antes de tocar YAML**. En un servicio stateless basta con configuración y readiness; en uno con estado hay que decir dónde vive (DB, volumen, cola, checkpoint) y cómo el standby lo lee.
3. **Midán con timestamps reales y guarden la salida cruda**. Un "se recuperó rápido" no sirve como evidencia. Capturen hora de inyección, detección, promoción y primera respuesta exitosa.
4. **No prometan cero pérdida total**. Distingan pérdida de estado persistido, pérdida de requests en vuelo y pérdida de caché. Esa precisión evita conclusiones infladas.
5. **Prueben también el retorno al estado nominal**. El failover sin un procedimiento de failback/restore deja al sistema en una configuración que nadie recuerda.
