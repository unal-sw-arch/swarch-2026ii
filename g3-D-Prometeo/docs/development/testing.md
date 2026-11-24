# Verificación

## Estado y alcance

La [arquitectura objetivo](../arquitectura/README.md) está aprobada, pero los nuevos servicios todavía están pendientes de implementación.
Esta reorganización documental no demuestra disponibilidad, consistencia o recuperación.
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

Los comandos para C++/Drogon, CMake, PostgreSQL, MongoDB y RabbitMQ se acordarán cuando se defina la estructura y el entorno.
No se documentan ejecutables, servicios, fixtures o pipelines futuros como si ya existieran.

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
