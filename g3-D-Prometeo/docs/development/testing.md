# Verificación

## Estado y alcance

La [arquitectura objetivo](../arquitectura/README.md) está aprobada. Identidad y
login y catálogo administrativo tienen aceptación registrada, incluido E2E de
transporte Flutter headless contra stack real. Operación, reportes,
realtime, eventos y copias siguen pendientes.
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

Las pruebas de [identidad](../../services/identity/README.md),
[catálogo](../../services/catalog/README.md), [PostgreSQL](../../database/postgres/README.md),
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

## Resultado del incremento de catálogo

Evidencia consultada el 2026-11-25: bitácoras de workers y artefactos de aceptación
conjunta indicados abajo. No se volvió a ejecutar producto desde la tarea
documental; el E2E de transporte se registra aprobado por evidencia explícita,
no por silencio de otros workers.

| Evidencia registrada | Resultado y alcance |
|---|---|
| `database/postgres/WORK_LOG.md`, ampliación de precios | 27 unitarias y 10 integraciones PostgreSQL reales aprobadas; BIGINT, límites 0..9007199254740991, migración 0003 acumulativa, checksum y reejecución; no D1 ni importación |
| `services/catalog/WORK_LOG.md`, compilación C++ | Build test/runtime aprobado; CTest 5 suites aprobadas, 2 integraciones omitidas en build por opt-in ausente |
| Misma bitácora, PostgreSQL aislado | Suite `catalog_postgres` ejecutada aparte y aprobada sobre DB sintética TLS verify-full: mutaciones, rollback, orden, concurrencia y replay persistente |
| Misma bitácora, runtime HTTPS | `catalog_network_tests` aprobado contra listener/router Drogon y libpq reales, UID 10001; no pasa por gateway ni Flutter |
| `scripts/local/CATALOG_WORK_LOG.md`, infraestructura/transporte | 33 pruebas locales, nginx -t y 8 pruebas HTTPS de gateway aprobadas; upstreams de prueba no acreditan stack real |
| Misma bitácora, paquete `device_auth` | 28 pruebas aprobadas, 4 integraciones identidad omitidas por opt-in; 2 pruebas TLS reales efímeras incluidas; análisis sin incidencias |
| Misma bitácora, carga parcial salones | 7 widgets nuevos aprobados; administrativo 47 tests, operativo 39; analyze ambos sin incidencias, cloud:typecheck y npm 13 tests aprobados |
| `services/catalog/tests/run_flutter_e2e.py` y `flutter_catalog_e2e_test.dart` | E2E de transporte real aprobado en dos ejecuciones Flutter independientes: initial (1 test) y restored (1 test), sin sumarlas a suites anteriores |

Las cifras pertenecen a las ejecuciones citadas, no se suman como una única
suite conjunta. Las pruebas de widgets usan dependencias inyectadas; el nuevo
E2E usa sockets reales con el plugin de almacenamiento seguro simulado.
Ninguno prueba almacenamiento físico, renderizado web ni dispositivo LAN.
Los resultados de identidad de la sección anterior son históricos y no
sustituyen regresión conjunta del incremento actual.

### Aceptación conjunta de transporte Flutter y reinicio

Arnés `services/catalog/tests/run_flutter_e2e.py`; fixture
`services/catalog/tests/flutter_catalog_e2e_test.dart`, copiada con los clientes
y `device_auth` a un workspace temporal. Manifiesto:
`/tmp/opencode/catalog-flutter-e2e-6ms5fffj/manifest.json`; resultado:
`/tmp/opencode/catalog-flutter-e2e-6ms5fffj/result.json` (`outcome=passed`).
Los logs `flutter-initial.log` y `flutter-restored.log` registran cada uno
`All tests passed!`, con origen `https://localhost:46013`.

- Fase initial: login admin real y restauración por identidad, transporte
  administrativo/device_auth → NGINX → identidad/catálogo Drogon → PostgreSQL
  reales, CA nueva verificada y rechazo de CA no confiable; health, CRUD,
  snapshot, ordenación, baja lógica y asignación a salón externo.
- Pesos BIGINT exactos hasta 9007199254740991 y rechazo de límites inválidos;
  Bearer, replay y proof usado en otra ruta devuelven 401, mesero recibe 401
  en catálogo y 403 al intentar login administrativo.
- Reinicio real de PostgreSQL sobre el mismo volumen y después catálogo:
  fase restored comprueba sesión, precio exacto y baja lógica persistentes.
  Un proof ya consumido aún fresco se rechaza (no por caducidad) y uno nuevo
  funciona; versiones/checksums/applied_at de migraciones permanecen idénticos.
- Cuatro logs de contenedores pasan búsqueda de las contraseñas del arnés,
  token/proof guardados y marcador de clave privada; junto con los dos logs
  Flutter hay seis logs de evidencia sin esos secretos detectados. La búsqueda
  es concreta, no una garantía universal de ausencia de filtraciones.

`result.json` declara explícitamente `storage_plugin=mocked` y
`ui_rendering=not tested`: ejecución headless con plugin secure storage
simulado, instalación persistida mediante fixture privada, sin UI/navegador
ni keystore físico. No se infiere esa cobertura del uso de Flutter.
Los recursos sintéticos se conservan según manifiesto, no se limpiaron desde
esta tarea documental.

Pendiente: verificación física, renderizado UI/web, carga/rendimiento y fallos
durante COMMIT. Reinicio no es recuperación desde copias: eventos/RabbitMQ,
operación, sincronizador y pruebas de copias/restauración siguen fuera del
incremento, pendientes y no aprobadas.

### Registro de actualización documental

- Cargada `ub-mode` y revisados reglas, contrato y bitácoras antes de editar.
- Alineados README/índices, RF-010..012, RNF-011, trazabilidad, mapa de datos
  y decisión nueva 0003 para separar aprobación, implementación y evidencia.
- Conservados contrato de catálogo, contrato de identidad, decisiones previas
  y código sin cambios desde esta tarea; sin commits, push ni operaciones Docker.
- Validación documental ejecutada: enlaces locales de README y docs correctos,
  `git diff --check -- README.md docs` sin errores; no son pruebas de producto.
- No se repitieron npm/Flutter en esta tarea documental: se citan las ejecuciones
  de los workers y los artefactos E2E posteriores revisados; no se crean commits.
- Actualizados estados y trazabilidad tras revisar manifest/result y ambos logs
  Flutter del E2E real; separados reinicio, widgets y almacenamiento simulado
  de copias/restauración y dispositivos físicos.
