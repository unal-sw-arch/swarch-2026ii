# Evidencia - Laboratorio 6 - Parte A - Grupo H

Guardar aquí las salidas de la ejecución real. No registrar datos sensibles.

El resumen de la última ejecución completa, con sus salidas crudas, está en [`run-2026-12-14.md`](run-2026-12-14.md) y [`run-20261214-224546.txt`](run-20261214-224546.txt).

La evidencia de Parte B (Warm Spare) incluye el build y las 13 pruebas de Identity en [`identity-build-tests-20261214.txt`](identity-build-tests-20261214.txt), el registro del escenario y las comprobaciones funcionales en [`identity-warm-spare-20261214-231400.txt`](identity-warm-spare-20261214-231400.txt), y los logs temporales con timestamps Kubernetes en `../../k8s/identity-warm-spare/failover-20261214-231404.log`.

Resultados B: standby `Ready` antes de la falla y excluido del endpoint normal; detección en 2.30 s; promoción y endpoint Ready 0.19 s después; recuperación total en 2.62 s. Después de la promoción, `/auth/me` con JWT previo, login nuevo y refresh con token anterior devolvieron HTTP 200. Se restauró el activo y el Service al rol nominal. La inyección fue manual escalando el Deployment activo a cero. La corrida no incluyó carga concurrente; no mide solicitudes fallidas durante la ventana.

## Registro requerido

El script [`capture-lab6-evidence.ps1`](../../../scripts/capture-lab6-evidence.ps1) genera automáticamente un transcript completo. Si se recolecta evidencia manual, se recomienda conservar:

- `01-cluster.txt`: contexto, nodos y `kubectl cluster-info`.
- `02-initial-state.txt`: Deployment, ReplicaSet, Pods, Service y EndpointSlice iniciales.
- `03-routing.txt`: `/health`, `/ready` y prueba de port-forward.
- `04-self-healing.txt`: timestamp, Pod eliminado, Pod reemplazo y recuperación a 2/2 Ready.
- `05-continuity.txt`: respuestas OK/FAIL durante el reemplazo.
- `06-scaling.txt`: escalado a 4 replicas y retorno a 2.
- `07-screenshots/`: capturas opcionales legibles.

## Plantilla de tiempos

```text
Timestamp inicial observado:
Timestamp de eliminación:
Timestamp de detección / desaparición del Pod:
Timestamp de creación del Pod reemplazo:
Timestamp de Ready del reemplazo:
Tiempo hasta 2 replicas Ready:
Solicitudes OK:
Solicitudes FALLIDAS:
```
