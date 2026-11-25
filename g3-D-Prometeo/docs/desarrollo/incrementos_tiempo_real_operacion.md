# Reanudación: tiempo real y operación mínima

## Punto de entrada para el siguiente agente

**Base observada: HEAD `6e3115d`. Esta tarea entrega solo documentación.**
Leer primero `AGENTS.md`, `CONTRIBUTING.md`, cargar `ub-mode` y revisar
`git status` sin revertir cambios ajenos. La
[decisión 0004](../arquitectura/decisiones/0004_eventos_sesiones_y_operacion_minima.md)
centraliza lo aprobado; [tiempo real](../arquitectura/tiempo_real.md) resume canales.
No interpretar este plan como autorización general para implementar.

### Hecho y evidencia que debe conservarse

| Estado existente | Referencia |
|---|---|
| Identidad local JWT RS256 12 h, DPoP ES256 y replay persistente; logout local, no registro nuevo de sesiones autorizadas | [0002](../arquitectura/decisiones/0002_login_local_y_dispositivos.md), [contrato identidad](../contratos/identidad.md) |
| Esquema PostgreSQL catálogo | `c69860e` |
| Servicio catálogo Drogon, pública JWT montada y replay propio | `185f3c4`, [contrato catálogo](../contratos/catalogo.md) |
| Flutter administrativo con transporte DPoP; catálogo independiente de salones | `6e3115d`, [0003](../arquitectura/decisiones/0003_catalogo_administrativo_local.md) |
| Pruebas previas por componente y E2E transporte headless, no renderizado ni keystore físico | [testing](../development/testing.md), bitácoras abajo |
| RabbitMQ, realtime, operación mínima y sesiones autorizadas de 0004 | **Pendientes, no implementados** |

Leer [bitácora PostgreSQL](../../database/postgres/WORK_LOG.md),
[bitácora catálogo](../../services/catalog/WORK_LOG.md) y
[bitácora infraestructura/Flutter](../../scripts/local/CATALOG_WORK_LOG.md).
Los fallos históricos de carga de salones quedaron corregidos; no tratarlos como
bloqueo actual del catálogo. `/api/v1/halls` no está implementado en el objetivo.

Manifiesto de recursos conservados:
`/tmp/opencode/catalog-flutter-e2e-6ms5fffj/manifest.json`.
No tocar sus contenedores, redes, volúmenes, secretos ni datos; no limpiar.
Cualquier futura prueba autorizada que requiera servicios utilizará recursos
**nuevos y aislados**, con nombres/puertos/volúmenes propios y manifiesto.
No ejecutar servicios, instalaciones ni migraciones desde esta tarea documental;
esto no prohíbe verificaciones locales sin servicios.

### Inspección de origen, no especificación

Revisados [D1 inicial](../../database/d1/migrations/0001_initial_schema.sql),
el [mapa de datos](../arquitectura/datos.md), modelos administrativos
`apps/admin_client/lib/features/dashboard/halls/room_layout_models.dart`,
operativos `apps/operational_client/lib/models/client_room.dart` y transporte
`apps/operational_client/lib/services/client_rooms_api.dart`.
Hay geometría, grupos y asignaciones; no copiar cascadas D1, estados de pedidos,
Bearer antiguo, PUT de layout completo ni Idempotency-Key como contrato aprobado.
La propiedad de asignaciones queda concretada en operación por 0004, aunque el
mapa anterior aún la describa como pendiente. Esquema físico sigue abierto.

## Puerta obligatoria para cada parte

1. Comprobar base y evidencia; identificar dependencias realmente implementadas.
2. Proponer alcance mínimo y **lista exacta de archivos**, contratos y pendientes.
   Las rutas de la tabla siguiente son candidatas, no permiso de escritura.
3. Presentar aceptación y división en commits pequeños de un propósito.
4. Obtener aprobación antes de código/servicios/datos. Si falta una decisión,
   preguntar, no completar por inferencia. Subdividir antes que ampliar a ciegas.
5. Implementar y probar comportamiento (rojo/verde cuando sea practicable),
   registrar comandos, resultados, omitidos y límites.
6. Revisión y commits locales solo según autorización; sin push ni limpieza.
   Actualizar checklist, hashes y siguiente punto de entrada.

## Partes futuras, dependencias y aceptación propuesta

Todo lo siguiente está **pendiente de plan detallado y aprobación de ejecución**.
Las pruebas son aceptación prevista, no resultados ejecutados.

| Parte | Dependencias y archivos candidatos para el plan | Contratos por cerrar y aceptación prevista | División propuesta de commits |
|---|---|---|---|
| P1 Broker aislado | Base actual; `docker-compose.yml`, `scripts/local/`, futura infraestructura RabbitMQ y documentación de contratos | Aprobar imagen/versión, TLS sin mTLS, credenciales/ACL, topología y límites. Probar AMQP 0-9-1 TLS real, rechazo plaintext/CA ajena/credenciales/ACL y petición/respuesta aislada; no productores de catálogo | Infraestructura/configuración; pruebas y guía reproducible si son separables |
| P2 Sesiones en identidad | P1; `services/identity/`, migración nueva en `database/postgres/migrations/identity/`, `docs/contratos/identidad.md` | Aprobar identificador, esquema, mensajes request/reply, correlación, timeout y logout. Probar registro 12 h, validación, expiración, persistencia/reinicio, sesión revocada y otra instalación intacta; no guardar sockets. Mantener RS256/ES256/roles/pública y regresión HTTPS | Migración/invariantes; servicio y contrato; integración RabbitMQ, subdividiendo si excede revisión pequeña |
| P3 Operación: esquema y CRUD acotado | P2 para seguridad acordada; `database/postgres/migrations/operation/`, futuro `services/operation/`, gateway y contrato HTTP por proponer | Aprobar esquema y matriz CRUD, ocultación y referencias a identidad sin DB compartida. Probar admin todos/mesero asignados, varios meseros por salón, ocultación de contenido sin borrado, geometría/enlaces y persistencia. No pedidos | Esquema; lecturas/CRUD mínimo; permisos/asignaciones con pruebas cercanas |
| P4 Comandos layout, versiones, eventos y permisos | P1+P3; operación, migraciones nuevas necesarias, contratos HTTP/eventos, pruebas | Cerrar propiedades/comandos parciales, eventos y snapshot sin rollback. Probar cambio+versión atómicos, serialización concurrente por salón, versión cliente vieja aceptada, misma propiedad último procesado y distintas conservadas; permisos con versión separada; pérdida publicación reparable sin outbox | Comandos/versiones; eventos/permisos y sincronización, subdivididos si necesario |
| P5 Realtime | P1+P2+P4; futuro `services/realtime/`, configuración TLS y contratos WSS/AMQP | Cerrar posesión ligada a WSS sin token URL, suscripciones, logout y fallos. Probar WSS real, JWT copiado sin clave rechazado, petición/reply identidad, expiración, logout de una sesión y otra intacta; permisos arranque/reconexión/salto/30 s, suspensión al detectar desincronización y revocación al aplicar. No prometer máximo 30 s | Autenticación/sockets; permisos/suscripciones; eventos/recuperación |
| P6 Ambos Flutter y E2E | P2–P5; `apps/packages/device_auth/`, features salones y transportes de ambos clientes, arnés nuevo aislado | Adaptar comandos HTTPS y WSS con contrato cerrado. Probar dos clientes Linux reales, admin todos/mesero asignados, edición también por mesero, concurrencia parcial, duplicados/huecos y snapshot sin rollback, reapertura/reconexión/30 s visible, logout/expiración; diferenciar UI real, transporte y mocks | P6a transporte/modelos; P6b UI admin; P6c UI operativo; P6d E2E Linux, o subdivisión aprobada menor |

P3 puede preparar propuesta de esquema sin ejecutar P2, pero no inventar la
seguridad para saltar dependencias. P4 y P5 necesitan acordar juntos mensajes de
sincronización; ninguna dependencia habilita HTTP interservicio. Cada parte
debe dejarse verificable por separado antes de integrar la siguiente.

### Matriz mínima de fallos para concretar en los contratos

- P1/P2: broker caído, respuesta tardía/perdida, expiración y reinicio; no deducir
  política de autorización disponible durante partición.
- P4: publicación perdida tras commit, escritores simultáneos, evento duplicado,
  antiguo o con hueco; snapshot que llega después de evento más reciente.
- P5: copia de permisos obsoleta, salto de versión, reconexión y pérdida de
  revocación/logout. Distinguir detectar desincronización de no haberla detectado.
- P6: desconexión pierde eventos, recuperación HTTPS, comandos antiguos
  concurrentes y no reemplazo global; sin replay ni exactamente una vez.

## Pendientes que no se deben convertir en norma

Topología/ACL/imagen/límites RabbitMQ; formatos HTTP/eventos/WSS y evolución;
correlación, errores, timeouts y confirmaciones; perfil de posesión WSS; ID y
registro de sesión; mecanismo/latencia logout; CRUD exacto y permisos restantes;
snapshot consistente sin rollback; política detallada ante indisponibilidad.
Los anteriores 16 conexiones/16 KiB y demás límites no están confirmados.
30 s es periodicidad aprobada de comprobación de permisos/layout, no garantía
de revocación máxima. Outbox solo es mejora posible, no implementación aprobada.

No productores catálogo, reportes, pagos, backup ni negocio pedidos en P1–P6.
Guardar como requisito futuro sin ejecutar: pedido sobre mesa libre la ocupa,
no segundo hasta liberar y validación+ocupación atómicas.
Android es objetivo posterior; aceptación ahora **admin Linux + operativo Linux**,
sin emulador. No confundir E2E de transporte histórico con UI Linux real.

## Checklist durable

- [x] Base y hashes previos identificados; contratos y bitácoras leídos.
- [x] Decisiones nuevas separadas de implementación y pendientes en 0004.
- [x] Plan de partes con dependencias y aceptación futura, sin ejecución global.
- [x] Revisión del coordinador y revisión independiente del incremento documental.
- [x] Entrega documental revisada y preparada para el commit local; obtener su hash con el comando indicado al final.
- [ ] Segundo incremento documental: alinear generador y diagrama.
- [ ] P1: plan aprobado / implementado / pruebas / revisión / hash.
- [ ] P2: plan aprobado / implementado / pruebas / revisión / hash.
- [ ] P3: plan aprobado / implementado / pruebas / revisión / hash.
- [ ] P4: plan aprobado / implementado / pruebas / revisión / hash.
- [ ] P5: plan aprobado / implementado / pruebas / revisión / hash.
- [ ] P6a–d: planes aprobados / implementación / pruebas / revisión / hashes.

**Siguiente acción tras confirmar el commit en Git:** proponer el
segundo incremento documental del diagrama/generador y las alineaciones menores
indicadas abajo, sujeto a aprobación, no arrancar P1 por defecto.
`diagrams/prometeo-cc-final.py` es UNTRACKED preexistente: inspeccionado, no editado,
ejecutado ni añadido. El PNG fue inspeccionado, no modificado. La discrepancia
HTTPS realtime-identidad queda explícita en 0004 hasta ese incremento.

## Bitácora de esta tarea documental — 2026-11-25

Task `task_56b71f9f9411`: cargadas `ub-mode` y `orchestration`, leídos
`AGENTS.md`/`CONTRIBUTING.md`, requisitos/trazabilidad, decisiones, contratos,
testing y tres bitácoras anteriores para no atribuir cobertura inexistente.
Inspeccionados D1, modelos/transporte Flutter, diagrama y generador solo en lectura.
Escritos únicamente ADR 0004, índice de decisiones, resumen tiempo real y este plan:
motivo, preservar las aprobaciones de la conversación y un punto seguro de reanudación.

Comprobaciones de entrega: revisión de diff, whitespace y enlaces relativos locales
de estos cuatro documentos; resultados concretos en el informe del worker.
Los workers documentales no ejecutaron pruebas funcionales ni las suites
npm/Flutter; sus comprobaciones no sustituyen las del coordinador registradas
abajo. No se atribuyen como propias las pruebas históricas ni las del coordinador.
Sin commits, staging, push, modificaciones de datos ni limpieza de recursos.

### Verificación del coordinador — 2026-11-25

Resultados comunicados por el coordinador en la tarea de ajuste
`task_1e77925789d5`; no son ejecuciones de este worker. Todos los comandos
terminaron con **exit 0**:

| Comando / ubicación | Resultado |
|---|---|
| `npm run cloud:typecheck` en la raíz del proyecto | Aprobado |
| `npm test` en la raíz del proyecto | 13/13 aprobadas |
| `flutter analyze` en `apps/admin_client` | Sin incidencias |
| `flutter analyze` en `apps/operational_client` | Sin incidencias |
| `flutter test` en `apps/admin_client` | 47/47 aprobadas |
| `flutter test` en `apps/operational_client` | 39/39 aprobadas |

El operativo imprime una excepción offline esperada del caso de prueba; no es
un fallo de la suite. Estas regresiones verifican el código existente, no
implementan ni acreditan RabbitMQ, sesiones autorizadas nuevas, operación o WSS.
La revisión del coordinador y la revisión independiente `ctx_a81fd96075f7`
aprobaron integrar sin bloqueos altos ni medios, según confirmación del
coordinador en `task_bf8c1181c493`. La revisión posterior detectó una dependencia
circular en la prioridad de RF-015; el autor la corrigió y el coordinador comprobó
su alineación con P1–P6 antes de integrar. Las pruebas por sí solas no completan
revisión ni commit.

### Observaciones bajas para un incremento posterior

El revisor identificó alineaciones menores que se propone incluir con el segundo
incremento documental de diagrama/generador, **sujeto a aprobación**:

- `CONTRIBUTING.md:8`: la afirmación genérica de servicios pendientes no distingue
  identidad y catálogo ya implementados.
- `docs/arquitectura/datos.md:61`: la propiedad de `employee_halls` aún figura
  pendiente, aunque ADR 0004 la concreta en operación.
- `docs/arquitectura/README.md:47-48,86-87`: pendientes genéricos sin enlace a las
  concreciones de ADR 0004.

Estas rutas no se editaron desde este worker; las líneas son referencias de
revisión, no posiciones estables. El autor de requisitos completó los ajustes
de prioridad de RF-015 y snapshot de RF-018; el coordinador revisó esas correcciones.

Esta actualización registra la revisión sin crear commits. Para obtener el hash
del commit documental que contendrá este mismo archivo, consultar después
`git log --all -- docs/desarrollo/incrementos_tiempo_real_operacion.md`;
no se inserta un hash del propio commit en su contenido para evitar una referencia
circular.
