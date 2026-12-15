# Parte B - Warm Spare (Identity Service)

Escenario de redundancia pasiva para `identity-service` (Panadería Express, Grupo H, rama `g3-h-Laboratorio6`).

## Despliegue

Desde `g3-H-PanTech`:

```bash
docker build -t pantech-identity-service:lab6 ./identity-service
# kind:    kind load docker-image pantech-identity-service:lab6 --name swarch-cluster
# minikube: minikube image load pantech-identity-service:lab6

kubectl apply -f k8s/redis-deployment.yaml
kubectl apply -f k8s/redis-service.yaml
kubectl apply -k k8s/identity-warm-spare

kubectl rollout status deployment/identity-postgres
kubectl rollout status deployment/identity-active
kubectl rollout status deployment/identity-standby
```

## Verificación previa (estado tibio)

```bash
kubectl get deploy,pods,svc,endpointslice -l app=identity -o wide
kubectl get pods -l app=identity --show-labels
```

Solo el Pod `role=active` debe aparecer como endpoint del Service `identity-service`.

## Failover

```powershell
# Windows
powershell -ExecutionPolicy Bypass -File k8s/identity-warm-spare/failover.ps1
```

```bash
# Linux/macOS
bash k8s/identity-warm-spare/failover.sh
```

El script escala `identity-active` a 0, espera la detección, cambia el selector del Service a `role=standby` y registra timestamps en `failover-*.log`.

## Prueba funcional

```bash
kubectl port-forward service/identity-service 18002:8002
curl -s -X POST http://localhost:18002/auth/login \
  -H "Content-Type: application/json" \
  -d '{"email":"admin@demo.com","password":"Demo1234!"}'
```

## Failback

```bash
kubectl scale deployment/identity-active --replicas=1
kubectl rollout status deployment/identity-active
kubectl patch service identity-service -p '{"spec":{"selector":{"app":"identity","role":"active"}}}'
```

La guía completa (escenario de calidad, evidencia, mediciones y trade-offs) está en `docs/lab06/parte-b-redundancia.md`.
