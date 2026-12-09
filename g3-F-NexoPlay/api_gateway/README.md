# API Gateway: validación del escenario de disponibilidad

El Gateway aplica un filtro HTTP por IP antes de verificar JWT o reenviar solicitudes. Corresponde al escenario 1 del taller: limitar tráfico excesivo de un origen y conservar al menos el 95 % de éxito del tráfico legítimo. El alcance es una réplica, expuesta directamente, con contadores en memoria. HTTPS pertenece al escenario 2 y no se modifica aquí.

## Comportamiento

- Ventana fija por IP, con bloqueo temporal al exceder la cuota. Los bloqueos responden `429` y `Retry-After` en segundos; las solicitudes bloqueadas no se reenvían.
- La identidad se toma de la conexión TCP. `X-Forwarded-For`, `X-Real-IP` y otras cabeceras no cambian el contador. IPv4 y su representación IPv6 mapeada comparten cuota.
- Las solicitudes `OPTIONS` también pasan por el filtro; las respuestas conservan las cabeceras CORS.
- La tabla de clientes tiene capacidad máxima y limpieza periódica de entradas vencidas. Si está llena, nuevos orígenes reciben `503` y `Retry-After`; los clientes existentes siguen teniendo su cuota. Se emite una alerta de capacidad, con frecuencia máxima de una por segundo.
- Una configuración inválida detiene el arranque antes de abrir el puerto. Ventana, cuota, bloqueo y capacidad deben ser enteros positivos; los presupuestos y umbrales también se validan.
- El reinicio elimina contadores y bloqueos. Varias réplicas o un proxy de entrada requieren diseñar, respectivamente, estado coordinado o confianza explícita en el intermediario. No se confía en cabeceras arbitrarias para simular esos despliegues.

## Parámetros

Se configuran mediante entorno. `.env.example` documenta los valores y Compose los transmite al Gateway.

| Variable | Predeterminado | Significado |
| --- | --- | --- |
| `RATE_LIMIT_WINDOW_MS` | 10000 | Duración de la ventana por IP |
| `RATE_LIMIT_MAX_REQUESTS` | 30 | Solicitudes admitidas en la ventana |
| `RATE_LIMIT_BLOCK_MS` | 10000 | Duración del bloqueo desde la detección |
| `RATE_LIMIT_MAX_CLIENTS` | 10000 | Capacidad máxima de la tabla de IP |
| `WAF_SAMPLE_INTERVAL_MS` | 1000 | Intervalo de medición de recursos; mínimo 100 ms |
| `WAF_CPU_CORES` | 1 | Presupuesto de CPU; permite fracciones |
| `WAF_CPU_WARNING_PERCENT` | 75 | Umbral de advertencia de CPU |
| `WAF_CPU_CRITICAL_PERCENT` | 95 | Umbral crítico de CPU |
| `WAF_MEMORY_BUDGET_MB` | 512 | Presupuesto de memoria en MiB |
| `WAF_MEMORY_WARNING_PERCENT` | 75 | Umbral de advertencia de memoria |
| `WAF_MEMORY_CRITICAL_PERCENT` | 90 | Umbral crítico de memoria |

Compose aplica `cpus` y `mem_limit` usando los mismos presupuestos. Fuera de Docker, estos valores son referencias de medición: no establecen límites del sistema operativo.

El porcentaje de CPU se calcula con la diferencia de tiempo de CPU entre muestras, dividida por el tiempo real transcurrido y el presupuesto de núcleos. No es CPU acumulada ni porcentaje de toda la máquina. La memoria medida es RSS del proceso Node.js, relativa al presupuesto; no incluye otros procesos, cachés del contenedor ni servicios internos. Los umbrales deben calibrarse para el hardware y la carga objetivo.

## Métricas y registros

`GET /health` conserva `status: "ok"` como indicador de vida y añade:

- `waf`: permitidas, bloqueadas, detecciones, rechazos de capacidad, clientes registrados, última detección y configuración efectiva.
- `resources`: última muestra, número de muestras, muestras críticas, momentos críticos y máximos acumulados desde el arranque.
- `requests`: completadas, exitosas HTTP 2xx/3xx, errores, abortadas, bloqueadas, solicitudes en curso y tiempos de respuesta agregados. Este contador HTTP no sustituye la validación de una operación de negocio.

Los registros JSON incluyen `WAF_ALERT`, `WAF_CAPACITY_ALERT`, `WAF_RESOURCE_SAMPLE`, `WAF_RESOURCE_ALERT`, `WAF_RESOURCE_RECOVERED`, `REQUEST_COMPLETED` y `REQUEST_ABORTED`. Las alertas de recursos se emiten al cambiar de nivel normal/advertencia/crítico; las muestras continúan aunque el nivel no cambie. Las URL se registran sin parámetros de consulta; no se registran contraseñas, cabeceras Authorization ni cuerpos. `WAF_ALERT` incorpora la última muestra de recursos disponible.

## Comprobaciones automatizadas

Requiere Node.js 24 y npm. Desde `api_gateway`:

```powershell
npm ci
npm test
npm run validate:waf
```

El ensayo predeterminado dura unos 20 segundos y ejecuta:

1. Una línea base de 10 segundos, con 2 solicitudes legítimas por segundo.
2. Otros 10 segundos con las mismas solicitudes legítimas y 100 solicitudes de ataque por segundo, concurrentes.

Utiliza conexiones TCP reales desde `127.0.0.1` y `127.0.0.2`, no direcciones fingidas en cabeceras. El Gateway corre en un proceso hijo separado: su CPU no incluye el generador ni el servicio de catálogo controlado. Se utiliza el mismo módulo de aplicación del Gateway que en producción, con un catálogo de prueba que devuelve JSON con `items`.

El éxito legítimo exige HTTP `200`, un cuerpo JSON con un array `items` y respuesta dentro de 1000 ms. Errores de conexión, `429`, `5xx`, cuerpos inválidos y respuestas tardías cuentan como fallos. También se comprueba que los `429` tengan `Retry-After`, coincidan con el contador del Gateway, respeten una cota de admisión derivada de la cuota y las ventanas, que haya detecciones y muestras de recursos, que no se alcancen umbrales críticos ni capacidad máxima y que las solicitudes bloqueadas no lleguen al catálogo controlado.

El proceso termina con código 1 si falla cualquier condición. Guarda en `artifacts/waf/`, desde la raíz del repositorio:

- `report.json`: configuración, perfil, línea base, resultados durante ataque, latencias, recursos, verificaciones y alcance del ensayo.
- `gateway.jsonl`: registros del Gateway, incluidos detección y muestras temporales.

Los resultados se sobrescriben en cada ejecución y `artifacts/` está excluido de Git. Puede conservarse cada ejecución con `--output`.

Para aumentar la duración y repetir el ensayo en varias ventanas:

```powershell
npm run validate:waf -- --duration-ms 30000 --attack-rps 500 --output ../artifacts/waf-long
```

El generador comprueba que el tráfico normal use como máximo el 90 % de la cuota teórica y que el ataque exceda el límite. Esta comprobación deja margen para variación temporal; no sustituye medir el uso real del frontend. Los límites deben ajustarse con una línea base representativa, conservando tráfico legítimo simultáneo durante la validación.

## Ensayo contra el despliegue completo

Con los servicios ya iniciados en un entorno aislado de pruebas:

```powershell
npm run validate:waf -- --target http://127.0.0.1:6767 --output ../artifacts/waf-deployment
```

Se consulta `/api/recommendations`, que debe responder el catálogo con `items`, y `/health` para obtener métricas del Gateway. Este modo no levanta ni sustituye servicios. Puede utilizar `WAF_VALIDATION_TOKEN` si se quiere consultar con identidad; el token no se incluye en el informe.

Antes de ejecutar, comprobar que el Gateway observa tres IP distintas para generador legítimo, atacante y control. Se pueden proporcionar `--legitimate-address`, `--attack-address` y `--control-address`, usando direcciones locales realmente disponibles y enrutables hacia el destino. Docker Desktop, NAT o un proxy pueden agrupar conexiones bajo una sola IP: en ese caso hay que ejecutar el generador en una topología que conserve los orígenes. Cambiar `X-Forwarded-For` no resuelve esa condición.

Los registros de recursos y detecciones del despliegue deben conservarse también mediante los logs del Gateway. En este modo `gateway.jsonl` contiene snapshots iniciales y finales de cada fase; los contadores de muestras críticas permiten detectar eventos ocurridos entre consultas. La prueba mide el proceso del Gateway; para evaluar agotamiento de PostgreSQL, Qdrant u otros servicios se necesitan además sus métricas.

## Criterio de cierre

Un informe aprobado acredita el perfil y entorno registrados. El ensayo con catálogo controlado valida la integración HTTP del WAF y su instrumentación; no acredita rendimiento de PostgreSQL, recomendaciones reales o el sistema completo. La aceptación del despliegue requiere ejecutar el modo `--target` con el perfil acordado y conservar su informe y registros. El escenario no implica resistencia ilimitada frente a ataques distribuidos, saturación del enlace de red ni protección general contra todas las vulnerabilidades web.
