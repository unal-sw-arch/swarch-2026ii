# Evidencia - Laboratorio 6 - Parte A - Grupo H

Guardar aquí las salidas de la ejecución real. No registrar datos sensibles.

La ejecución validada el 2026-12-14, con tiempos medidos y salidas resumidas, está en [`run-2026-12-14.md`](run-2026-12-14.md).

## Registro requerido

Crear los siguientes archivos después de ejecutar el laboratorio:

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
