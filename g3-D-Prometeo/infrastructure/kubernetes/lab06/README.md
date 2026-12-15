# Laboratorio 6 · Parte A: clúster Kubernetes `kind`

Manifiestos y procedimiento de la Parte A del
[Laboratorio 6](../../../laboratory_06/README.md). Despliega PostgreSQL y el
servicio `operation` con dos réplicas y un Service en un clúster `kind` local
de tres nodos: un `control-plane` y dos `worker`.

## Archivos

| Archivo | Contenido |
| :--- | :--- |
| `kind-config.yaml` | Clúster `prometeo-lab06` con nodo control-plane, dos workers y publicación `127.0.0.1:18080 -> 30080` para el NodePort de `operation` |
| `namespace.yaml` | Namespace `prometeo-lab06` |
| `postgres.yaml` | Deployment y Service `postgres` (ClusterIP `5432`) con TLS y migraciones del bootstrap |
| `operation.yaml` | Deployment `operation` (`replicas: 2`), probes HTTPS `/health`, recursos y Service NodePort `30080` |
| `create-secrets.sh` | Crea los Secrets a partir de `.local` sin imprimir valores |

Los Secrets no se versionan. `create-secrets.sh` los genera desde el material
local de `scripts/local/prepare_dev.py`:

- `postgres-credentials`: contraseña del administrador y credenciales de los
  tres dominios (`identity`, `catalog`, `operation`).
- `postgres-tls`: `postgres.crt`, `postgres.key` y `ca.crt` para validar TLS
  `verify-full` con hostname `postgres`.
- `operation-tls`: `operation.crt`, `operation.key` y `ca.crt`.
- `operation-jwt`: clave pública JWT (`public.pem`).
- `operation-credentials`: `OPERATION_DATABASE_URL`, `JWT_KEY_ID`,
  `JWT_ISSUER` y `PUBLIC_API_ORIGIN`.

## Procedimiento

Desde `g3-D-Prometeo`, como usuario no root con Docker:

```bash
# 1. Material TLS, JWT y credenciales locales (ignorado por Git)
python3 -B scripts/local/prepare_dev.py \
    --host prometeo --host 127.0.0.1 --enable-development-fixtures

# 2. Clúster kind de tres nodos
kind create cluster --name prometeo-lab06 \
    --config infrastructure/kubernetes/lab06/kind-config.yaml --wait 180s

# 3. Imágenes locales del proyecto cargadas en los tres nodos
docker build -t prometeo-operation:lab06 services/operation
docker build -t prometeo-postgres:lab06 -f database/postgres/Dockerfile .
kind load docker-image prometeo-operation:lab06 --name prometeo-lab06
kind load docker-image prometeo-postgres:lab06 --name prometeo-lab06

# 4. Namespace, Secrets y recursos
kubectl apply -f infrastructure/kubernetes/lab06/namespace.yaml
bash infrastructure/kubernetes/lab06/create-secrets.sh
kubectl apply -f infrastructure/kubernetes/lab06/postgres.yaml
kubectl apply -f infrastructure/kubernetes/lab06/operation.yaml
kubectl -n prometeo-lab06 rollout status deploy/postgres --timeout=120s
kubectl -n prometeo-lab06 rollout status deploy/operation --timeout=120s
```

En la corrida registrada se reutilizaron las imágenes locales de Compose,
etiquetadas como `prometeo-operation:lab06` y `prometeo-postgres:lab06`. Los
comandos de arriba permiten construirlas desde una copia limpia. Use un
`kubectl` de la misma versión menor que el servidor (Kubernetes 1.34 en la
corrida) o con una diferencia de hasta una versión menor.

## Verificación

```bash
kubectl -n prometeo-lab06 get nodes -o wide
kubectl -n prometeo-lab06 get deploy,svc,pods -o wide
kubectl -n prometeo-lab06 get endpointslice \
    -l kubernetes.io/service-name=operation -o wide

curl -sS --cacert .local/tls/operation/ca.crt \
    --resolve operation:18080:127.0.0.1 https://operation:18080/health
```

Para repetir el self-healing y el escalado, desde el contexto
`kind-prometeo-lab06`:

```bash
# Seleccione el nombre de uno de los dos Pods Ready de operation.
kubectl -n prometeo-lab06 get pods -l app.kubernetes.io/name=operation -o wide
date -u
kubectl -n prometeo-lab06 delete pod <pod-ready> --wait=false
kubectl -n prometeo-lab06 get pods -l app.kubernetes.io/name=operation --watch
# Al ver el reemplazo Ready, detenga el watch y registre el estado.
date -u
kubectl -n prometeo-lab06 get deploy operation
kubectl -n prometeo-lab06 scale deploy/operation --replicas=3
kubectl -n prometeo-lab06 rollout status deploy/operation --timeout=120s
kubectl -n prometeo-lab06 get deploy operation
kubectl -n prometeo-lab06 scale deploy/operation --replicas=2
kubectl -n prometeo-lab06 rollout status deploy/operation --timeout=120s
kubectl -n prometeo-lab06 get deploy operation
```

La evidencia cruda de la ejecución del 2026-12-15 está en
[`laboratory_06/evidence/part-a/`](../../../laboratory_06/evidence/part-a/).

## Límites del despliegue de laboratorio

- PostgreSQL usa un `emptyDir`: los datos y las migraciones se rehacen al
  recrear el Pod. No es almacenamiento persistente ni PostgreSQL en alta
  disponibilidad.
- `operation` corre sin RabbitMQ en el clúster (las variables AMQP no se
  configuran), así que los consumidores y publicadores de eventos quedan
  deshabilitados. `/health` valida el proceso, TLS y la conexión
  `verify-full` a PostgreSQL.
- El cliente de la evidencia entra por el NodePort publicado en
  `127.0.0.1:18080`; no se despliega el gateway en esta Parte A.
- El Service `operation` selecciona pods por
  `app.kubernetes.io/name=operation`; el Deployment mantiene dos réplicas y
  reemplaza automáticamente un Pod borrado.
