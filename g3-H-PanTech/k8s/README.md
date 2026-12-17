# Laboratorio 6 - Parte A - Grupo H

## Componente desplegado

PanTech despliega el componente real `api-gateway` de Panadería Express. Las replicas son identicas y el Kubernetes Service distribuye las solicitudes entre ellas.

- Imágenes:
  - Gateway: `pantech-api-gateway:lab6`
  - Redis: `redis:7-alpine`
- Deployment normal: 2 replicas.
- Service: `ClusterIP pantech-api-gateway`, puerto 80 hacia el puerto 8080.
- Health:
  - Liveness: `GET /health`
  - Readiness: `GET /ready`
- Dependencia adicional: Redis en el Service interno `redis:6379`.

## Patrón Cluster y tipo

La arquitectura implementada es **Active/Active**. Todas las replicas reciben trafico mediante el mismo Service y no tienen roles activo/pasivo. Kubernetes reemplaza Pods perdidos y modifica el numero de replicas.

Esta implementacion no afirma que el reemplazo de un Pod se trate como el patron redundante de la Parte B. Solo demuestra el patron Cluster de Kubernetes.

## Prerequisitos

Instalar uno de los siguientes clusters locales:

- Docker Desktop con Kubernetes habilitado.
- Minikube.
- kind.
- kubectl con acceso a otro Kubernetes documentado.

No ejecutar Docker Desktop junto con otro cluster si el contexto actual apunta al servidor incorrecto.

## Construccion de la imagen

Desde `g3-H-PanTech`:

```powershell
docker build -t pantech-api-gateway:lab6 ./api-gateway
```

Para kind:

```powershell
kind create cluster --name swarch-cluster
kind load docker-image pantech-api-gateway:lab6 --name swarch-cluster
```

Para Minikube:

```powershell
minikube start
minikube image load pantech-api-gateway:lab6
```

Para Docker Desktop Kubernetes, la imagen local de Docker puede verse en el runtime del cluster si Kubernetes esta habilitado.

## Despliegue

Desde `g3-H-PanTech`:

```powershell
kubectl config current-context
kubectl apply -k k8s

kubectl rollout status deployment/pantech-api-gateway
kubectl rollout status deployment/pantech-redis

kubectl get nodes
kubectl cluster-info
kubectl get deployment,replicaset,pods,services,endpointslices -o wide
kubectl get pods -l app=pantech-api-gateway -o wide
kubectl get endpointslice -l kubernetes.io/service-name=pantech-api-gateway
```

El despliegue normal debe mostrar 2 replicas disponibles para `pantech-api-gateway`.

## Prueba de routing

En una terminal:

```powershell
kubectl port-forward service/pantech-api-gateway 8080:80
```

En otra terminal:

```powershell
curl.exe --fail --show-error http://localhost:8080/health
curl.exe --fail --show-error http://localhost:8080/ready
```

Salidas esperadas:

```text
{"status":"ok"}
{"status":"ready"}
```

Si `/ready` responde 503, verificar primero que el Deployment `pantech-redis` tenga un Pod Ready y que el Service `redis` tenga endpoints.

## Prueba de auto-recuperacion

Guardar un timestamp antes de eliminar:

```powershell
Get-Date -Format o
kubectl get pods -l app=pantech-api-gateway -o wide
$pod = kubectl get pods -l app=pantech-api-gateway -o jsonpath='{.items[0].metadata.name}'
kubectl delete pod $pod
kubectl get pods -l app=pantech-api-gateway --watch
```

Detener el watch despues de observar 2 Pods Ready. Reforzar con:

```powershell
kubectl get deployment pantech-api-gateway
kubectl get replicaset -l app=pantech-api-gateway
kubectl get pods -l app=pantech-api-gateway -o wide
Get-Date -Format o
```

La evidencia valida debe mostrar:

1. El nombre del Pod eliminado.
2. El nuevo nombre del Pod reemplazo.
3. El cambio temporal a menos replicas segun el timing observado.
4. El retorno a `2/2` replicas disponibles y Ready.
5. El tiempo transcurrido hasta el retorno.

## Prueba de escalado

```powershell
kubectl scale deployment/pantech-api-gateway --replicas=4
kubectl rollout status deployment/pantech-api-gateway
kubectl get pods -l app=pantech-api-gateway -o wide

kubectl scale deployment/pantech-api-gateway --replicas=2
kubectl rollout status deployment/pantech-api-gateway
kubectl get pods -l app=pantech-api-gateway -o wide
```

El estado final obligatorio es 2 replicas.

Para repetir la prueba y conservar automáticamente las salidas crudas, el borrado del Pod, la muestra de solicitudes por Endpoint y el escalado, ejecuta desde `g3-H-PanTech`:

```powershell
powershell -ExecutionPolicy Bypass -File scripts/capture-lab6-evidence.ps1
```

El script verifica `/health` y `/ready` vía el Service desde un cliente dentro del cluster, confirma en los logs que ambas réplicas reciben solicitudes, mide solicitudes exitosas/fallidas durante la eliminación y escribe un transcript nuevo en `docs/lab6-reliability/evidence/`. Al finalizar restaura las 2 réplicas y espera a que se eliminen los Pods sobrantes del escalado. Para la prueba externa manual, usa `kubectl port-forward service/pantech-api-gateway 8080:80` en una terminal independiente.

## Evidencia de continuidad

Durante el flujo de recuperacion ejecutar simultaneamente:

```powershell
for ($i = 1; $i -le 30; $i++) {
  $stamp = Get-Date -Format o
  try {
    $response = curl.exe --fail --silent --show-error http://localhost:8080/health
    "$stamp OK $response"
  } catch {
    "$stamp FAIL $($_.Exception.Message)"
  }
  Start-Sleep -Milliseconds 500
}
```

Registrar el numero de respuestas exitosas y fallidas. Pod Ready no equivale por si solo a continuidad completa: una solicitud ya aceptada puede haberse enviado al Pod eliminado y una prueba posterior puede omitir temporalmente un Endpoint.

## Evidencia a entregar

Conservar en `docs/lab6-reliability/evidence/`:

- salida de `kubectl get nodes`;
- salida de `kubectl cluster-info`;
- salida inicial de Deployment, ReplicaSet, Pods, Service y EndpointSlice;
- captura o archivo de la prueba de `/health` y `/ready`;
- timestamps y nombres del Pod eliminado/reemplazo;
- elapsed time hasta 2 replicas Ready;
- salida de escalado a 4 y retorno a 2;
- resultados de continuidad de solicitudes;
- diagrama `cluster-view.puml`.

## Limitaciones observadas

- Un cluster local como Minikube o un cluster kind de un solo nodo no demuestra tolerancia ante fallos de multiples hosts.
- Redis se ejecuta con una sola replica en esta Parte A; no constituye un diseño de redundancia de datos.
- Las rutas autenticadas pueden requerir Identity, y el laboratorio debe reportar que ese servicio upstream no forma parte de las replicas del Gateway.
- Kubernetes reemplaza Pod por Pod; no garantiza zero failed requests durante cada reemplazo.
- El equipo no implementa la Parte B en este conjunto de cambios.
