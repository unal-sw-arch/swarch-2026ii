# Verificación

## Estado y alcance

La [arquitectura objetivo](../arquitectura/README.md) está aprobada. Identidad y el recorrido de login tienen implementación y evidencia específica; los demás servicios siguen pendientes.
Las pruebas del login no demuestran disponibilidad, consistencia o recuperación de los dominios futuros.
El resultado de las comprobaciones ejecutadas se informa al entregar el incremento, no se presupone en este documento.

Las comprobaciones del código aún presente se mantienen mientras ese código exista.
Esto no implica preservar un backend anterior ejecutable, definir una transición progresiva ni usar sus pruebas como contrato de los nuevos servicios.

## Comprobaciones del código existente

Desde la raíz del proyecto `g3-D-Prometeo/`:

```bash
npm run typecheck
npm run cloud:typecheck
npm test
```

En cada cliente, `apps/operational_client/` y `apps/admin_client/`:

```bash
flutter analyze
flutter test
```

Su ejecución debe informarse con resultado y alcance; no se presupone que hayan pasado.
Las pruebas que reflejen requisitos sustituidos deben revisarse contra la aprobación nueva, no convertir el comportamiento de origen en norma.

Las pruebas de [identidad](../../services/identity/README.md), [PostgreSQL](../../database/postgres/README.md),
[gateway](../../api_gateway/README.md), [preparación](../../scripts/local/README.md)
y [autenticación Flutter](../../apps/packages/device_auth/README.md) tienen comandos propios.
MongoDB y RabbitMQ siguen fuera de este incremento; no se anuncian pipelines inexistentes.

## Pruebas propuestas, no ejecutadas

| Área | Evidencia a diseñar cuando se apruebe el comportamiento |
|---|---|
| Contratos HTTP y clientes | Compatibilidad de nombres públicos, respuestas, errores y consumidores; identificar cambios aprobados |
| Roles y acceso | Solo mesero/admin; acceso a operaciones y suscripciones según permisos acordados |
| Cobros | Pagos mixtos tarjeta/efectivo/transferencia en cualquier orden, división por productos y propina porcentual; detalle de cálculo pendiente |
| Migración de datos | Preservación de usuarios, relaciones, importes, snapshots e historial; validación del reparto por dominio sin pérdida de datos |
| Catálogo por eventos | Datos recibidos por operación mediante RabbitMQ, sin llamada directa catálogo-operación |
| Tiempo real | Autenticación WSS, audiencias y suscripciones; contratos y reconexión por definir |
| Caché | Invalidación y alcance por recurso conforme a la política que se acuerde |
| Copias cloud | Copia lógica PostgreSQL → D1 y MongoDB → JSON KV; periodicidad horaria y avance desde actualización confirmada |
| Consistencia y fallos | Casos de duplicados, retrasos, desconexiones, ejecuciones incompletas y reintentos, sin fijar todavía la respuesta esperada |
| Recuperación | Integridad de copias, sesiones restauradas, retención, RPO/RTO y procedimiento de restore una vez aprobados |

La lista identifica pruebas por diseñar; no establece idempotencia, outbox, checkpoints conjuntos, failover ni umbrales.
Consistencia y fallos están aplazados y no deben darse por resueltos por la existencia de esta lista.
Una copia programada cada hora no demuestra RPO de una hora ante caídas.

## Comprobaciones documentales

- Enlaces relativos e índice de requisitos, arquitectura y decisiones coherentes.
- Diagrama en `diagrams/Components-and-connectors-view.png` y cinco servicios con responsabilidades consistentes.
- Distinción entre objetivo aprobado, implementación pendiente y propuestas sin aprobar.
- Ausencia de una segunda arquitectura normativa en `docs/architecture/`.
- Ninguna afirmación de pruebas ejecutadas, migraciones realizadas o nuevos servicios disponibles sin evidencia.

## Resultado del incremento documental

Se intentaron las comprobaciones obligatorias sin instalar dependencias ni modificar producto:

| Comando y ubicación | Resultado observado |
|---|---|
| `npm run cloud:typecheck`, raíz del proyecto | Error de ejecución: `tsc: command not found`, salida 127; typecheck bloqueado |
| `npm test`, raíz del proyecto | Error de ejecución: `tsx: command not found`, salida 127; suite bloqueada |
| `flutter analyze --no-pub`, cliente operativo | Salida 1, 4027 incidencias; paquetes sin resolver, incluido `package:flutter/material.dart`; análisis no aprobado |
| `flutter test --no-pub`, cliente operativo | Salida 1 antes de ejecutar casos: no resuelve `package:flutter_test`/`package:test` |
| `flutter analyze --no-pub`, cliente administrativo | Salida 1, 3890 incidencias; paquetes sin resolver, incluido `package:flutter/material.dart`; análisis no aprobado |
| `flutter test --no-pub`, cliente administrativo | Salida 1 antes de ejecutar casos: no resuelve `package:flutter_test`/`package:test` |

Ambos `pubspec.yaml` ya declaran `flutter_test`: no se concluye que falte esa declaración ni que cada diagnóstico del análisis represente un defecto independiente.
Se usó `--no-pub` para evitar resolución e instalación automática de dependencias en este incremento.
Preparar dependencias y repetir las comprobaciones queda pendiente; los resultados anteriores no validan ni los clientes ni el backend existente.

## Resultado del incremento funcional de login

El coordinador resolvió dependencias locales con `npm ci` y los clientes con
`flutter pub get` durante el trabajo del worker. No se instalaron herramientas
globales de clean code ni se desactivó verificación TLS.

| Verificación | Resultado |
|---|---|
| `npm run cloud:typecheck` | Aprobada |
| `npm test` | 13/13 aprobadas |
| `flutter analyze --no-pub`, ambos clientes y paquete `device_auth` | Sin incidencias en los tres |
| `flutter test --no-pub`, operativo | 39/39 aprobadas |
| `flutter test --no-pub`, administrativo | 39/39 aprobadas |
| Suite normal de `device_auth` | 22 aprobadas, 4 integraciones omitidas sin opt-in |
| Integración Flutter opt-in contra HTTPS real | 4/4 aprobadas; almacenamiento en memoria, no dispositivo físico |
| `python3 -B -m unittest discover -s scripts/local -p 'test_*.py' -v` | 19/19 aprobadas, incluye validación X.509 estricta |
| Unitarias PostgreSQL | 25/25 aprobadas |
| Integración PostgreSQL aislada, worker Orca | 7/7 antes y después de reinicio, TLS/ACL/migraciones/replays |
| CTest identidad en Docker | Seguridad, configuración y HTTP aprobados; integración DB separada se omite sin opt-in |
| Build runtime identidad | Aprobado; arranque sin root y UID alternativo comprobados |
| Pruebas de gateway en build aislado, worker Orca | 5/5 HTTPS/CORS/rutas/cabeceras/logs, `nginx -t` aprobado |
| E2E independiente `scripts/tests/test_identity_e2e.py` | 12/12 aprobadas contra NGINX, Drogon y PostgreSQL reales |
| Compilación web release de ambos clientes, worker Orca | Aprobada |

La integración real se ejecutó con origen `https://localhost:18443`, certificado
confiado explícitamente y un proyecto Compose de validación independiente,
publicando solo loopback. No se probaron dispositivos físicos, almacenes de claves
de Android/iOS, acceso LAN desde otra máquina, rendimiento, rotación o revocación global.

### Fallos reproducidos y corregidos al integrar

1. El generador omitía `Authority Key Identifier`; Python/OpenSSL estricto
   rechazó el certificado. Nueva prueba roja y luego verde al generar SKI/AKI;
   no se relajó TLS.
2. El registro de rutas pasaba una lambda local como lvalue; Drogon conservaba
   una referencia que quedaba colgante. GDB reprodujo SIGSEGV en
   `WorkerPool::submit`. Se registran handlers propietarios temporales; E2E real
   y pruebas Flutter pasan después de la corrección.

Los workers de PostgreSQL, infraestructura y clientes entregaron evidencia.
El worker de identidad y el encargo Flutter adicional se interrumpieron por
límite de uso; el coordinador terminó, revisó y verificó ese trabajo directamente,
sin marcar sus dispatches fallidos como exitosos ni iniciar sustitutos.
