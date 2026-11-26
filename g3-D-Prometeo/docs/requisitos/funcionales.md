# Requisitos funcionales

Todos los requisitos de esta sección provienen de decisiones expresas del usuario. Comparten las convenciones y [pendientes](README.md#decisiones-pendientes) del índice; ningún requisito se marca implementado por la existencia de código anterior.

## RF-001 Roles del sistema

- **Descripción:** el sistema objetivo tendrá únicamente los roles **mesero** y **administrador**.
- **Prioridad:** pendiente de priorización.
- **Estado:** implementado en identidad y en el alta/edición administrativa de empleados: solo `admin` y `waiter`; la baja es lógica y los roles legacy se rechazan. La matriz fina de permisos sigue pendiente.
- **Criterios de aceptación:**
  - El modelo de roles y las interfaces del sistema objetivo contemplan únicamente mesero y administrador.
  - La configuración del sistema objetivo no ofrece kitchen, cashier o manager como roles adicionales.
- **Pendientes:** permisos concretos y tratamiento de usuarios con roles anteriores: PEN-01 y PEN-06; este requisito no autoriza transformar ni borrar esos usuarios.

## RF-002 Medios de pago combinables

- **Descripción:** se podrá pagar con tarjeta, efectivo, transferencia o una mezcla de los tres, en cualquier orden.
- **Prioridad:** pendiente de priorización.
- **Estado:** backend v1.2 implementado: pagos parciales, cuentas por productos/importe, propina separada y cambio en efectivo; UI de cliente pendiente. Sin devoluciones.
- **Criterios cubiertos:** cada medio se registra por separado, se pueden combinar y una combinación conserva sus pagos individuales.
- **Pendientes:** UI de cuentas/propina/cambio en ambos clientes, devoluciones y confirmación/duplicados de pago: PEN-02/PEN-03/PEN-05.

## RF-003 Cuenta por productos seleccionados

- **Descripción:** la división de cuenta se hará seleccionando los productos que se van a pagar.
- **Prioridad:** pendiente de priorización.
- **Estado:** backend implementado: cuentas por productos con cantidad entera o por importe exacto, sin exceder el total y con cierre que exige cubrirlo. UI de cliente pendiente.
- **Criterios de aceptación:**
  - Dado un pedido con productos distintos, se puede seleccionar un subconjunto para conformar la cuenta a pagar.
  - Antes de pagar se distinguen los productos seleccionados de los no seleccionados.
  - La cuenta presentada para ese pago corresponde a los productos seleccionados, sin incorporar automáticamente los demás.
- **Pendientes:** UI de reparto y pago mixto de la cuenta; no se adoptan medias unidades. PEN-02/PEN-03.

## RF-004 Propina porcentual

- **Descripción:** la interfaz ofrecerá un botón para agregar propina porcentual.
- **Prioridad:** pendiente de priorización.
- **Estado:** decisión tomada: porcentaje libre por cobro o importe manual, aplicado por cuenta; backend v1.2 guarda `tip` separado de ventas y reportes lo agrega aparte. UI de cliente pendiente.
- **Criterios de aceptación:**
  - El flujo de pago expone un botón identificable para propina porcentual.
  - Al activarlo se presenta el porcentaje y el importe resultante según la base y el redondeo que se acuerden.
- **Pendientes:** UI de propina porcentual/manual y su presentación en reportes; PEN-04.

## RF-005 Respaldo horario incremental confirmado

- **Descripción:** un sincronizador local realizará el respaldo a Cloudflare con período de **una hora**, de forma incremental desde la última actualización confirmada; el checkpoint solo avanzará por una actualización confirmada.
- **Prioridad:** pendiente de priorización.
- **Estado:** aprobado — pendiente de implementación.
- **Criterios de aceptación:**
  - La planificación del sincronizador tiene un período de una hora, comprobable en configuración y en registros de ejecuciones de prueba.
  - Partiendo de un checkpoint confirmado y de cambios posteriores, se verifica que el siguiente respaldo usa ese punto de partida incremental.
  - Una actualización no confirmada no hace avanzar el checkpoint; su avance se puede relacionar con una actualización confirmada.
  - El respaldo tiene como destinos D1/KV y respeta el alcance exclusivo de Cloudflare establecido en RNF-005.
- **Pendientes:** reloj/anclaje horario, respaldo inicial, alcance multidominio y mecanismo de confirmación/snapshot/atomicidad: PEN-08; fallos: PEN-05; RPO/RTO, retención y restauración: PEN-09.

## RF-006 Login exclusivo por cliente

- **Descripción:** administrador solo inicia sesión en el cliente administrativo; mesero solo en el operativo. La identidad se comprueba en el servicio Drogon contra PostgreSQL.
- **Prioridad:** primer recorrido seleccionado por el usuario.
- **Estado:** implementado y verificado en el primer recorrido; prueba en dispositivo físico pendiente.
- **Criterios de aceptación:**
  - Cada fixture inicia sesión en su cliente y recibe rechazo al solicitar el otro.
  - Credenciales incorrectas no generan una sesión persistida.
  - El servidor comprueba rol y destinatario firmado; el cliente también rechaza una respuesta incompatible.
  - Las rutas y errores cumplen el [contrato](../contratos/identidad.md), sin rediseñar los logins.

## RF-007 Restauración por instalación y varios dispositivos

- **Descripción:** una instalación puede reabrir su sesión dentro de las 12 horas usando su token y clave DPoP; varios dispositivos pueden usar la misma cuenta simultáneamente.
- **Prioridad:** primer recorrido seleccionado por el usuario.
- **Estado:** implementado y verificado por integración HTTPS con instalaciones simuladas; almacenamiento físico pendiente.
- **Criterios de aceptación:**
  - La instalación original restaura una sesión válida; otra instalación no usa solamente una copia del token.
  - Dos instalaciones obtienen y usan accesos independientes para una cuenta.
  - Una sesión expirada no se renueva silenciosamente.
  - Un fallo temporal de red no elimina una sesión persistida que todavía podría ser válida.

## RF-008 Arranque de desarrollo sin registro inicial

- **Descripción:** se usa una base nueva con los usuarios de prueba solicitados; se descarta por ahora la pantalla de registro del primer administrador.
- **Prioridad:** primer recorrido seleccionado por el usuario.
- **Estado:** implementado y verificado en la base nueva de desarrollo.
- **Criterios de aceptación:**
  - Con opt-in de desarrollo se crean `admin`/`admin`, rol admin, y `daguilastro`/`1234567890@Bc`, rol waiter.
  - Sin opt-in no se crean fixtures; habilitarlas fuera de desarrollo se rechaza.
  - Las contraseñas se almacenan como hashes y no se sobrescriben cuentas al reejecutar semillas.
  - No se ofrece pantalla ni endpoint de registro inicial y no se importan o borran datos anteriores.

## RF-009 Logout de la instalación

- **Descripción:** cerrar sesión devuelve al login y elimina localmente token y clave de instalación, incluso si falla la comunicación.
- **Prioridad:** primer recorrido seleccionado por el usuario.
- **Estado:** implementado y verificado; no implica revocación global.
- **Criterios de aceptación:**
  - El servidor acepta logout autenticado conforme al contrato y el cliente borra sus credenciales locales.
  - Un fallo de red no impide la eliminación local.
  - No se anuncia revocación global. RF-014 y ADR 0006 añaden revocación individual en identidad en P2a, sin alterar la evidencia histórica de este recorrido ni endurecer catálogo.

## RF-010 Catálogo administrativo local

- **Descripción:** ofrecer lecturas de catálogo y comandos de ingredientes,
  categorías, menús, productos, asignaciones externas a salones y orden visual
  conforme al [contrato de catálogo](../contratos/catalogo.md), solo admin.
- **Prioridad:** incremento seleccionado por el usuario después del login.
- **Estado:** implementado y verificado por componentes y E2E de transporte Flutter headless contra stack real.
- **Criterios de aceptación:**
  - GET snapshot/menús y comandos `/api/v1/catalog/admin/...` conservan formas,
    estados y errores contratados; mesero y Bearer son rechazados.
  - Categorías heredan `isSpecial`; producto/categoría pertenecen al mismo menú;
    ingredientes existen y productos solo se asignan donde el menú es secundario.
  - Primario único por salón; reordenación exige permutación completa y una
    asignación inválida revierte íntegramente; DELETE es baja lógica, repetición 404.
  - `hall_id` positivo se acepta sin FK ni consulta operativa de existencia.
- **Límites:** no incluye eventos, operación ni ampliaciones del contrato; PEN-10/PEN-11.

## RF-011 Semilla mínima de catálogo

- **Descripción:** permitir catálogo mínimo opt-in de desarrollo, sin asignaciones a salones.
- **Prioridad:** incremento de catálogo seleccionado por el usuario.
- **Estado:** implementado y probado en PostgreSQL aislado; el E2E conjunto usa bootstrap real opt-in, sin sustituir las pruebas específicas de semilla.
- **Criterios de aceptación:**
  - Sin opt-in no se crean fixtures y fuera de desarrollo se rechazan.
  - Solo catálogo vacío recibe la semilla; reejecutar o encontrar catálogo parcial
    no sobrescribe ni completa datos de negocio.
  - IDs generados por PostgreSQL, sin IDs explícitos ni reajustes de secuencias;
    no se crean salones ni vínculos a ellos.

## RF-012 Carga administrativa independiente de salones

- **Descripción:** mantener catálogo disponible cuando salones espera o falla,
  sin presentar ausencia de respuesta como lista vacía confirmada ni perder asignaciones.
- **Prioridad:** corrección de UI expresamente aprobada para el incremento.
- **Estado:** implementado y probado con widgets/transporte inyectado; el transporte tiene E2E real separado, no prueba renderizado UI/web ni dispositivos físicos.
- **Criterios de aceptación:**
  - Espera/fallo de salones muestra aviso y reintento propio sin ocultar catálogo
    ni impedir sus comandos; reintentar/guardar catálogo no recarga salones.
  - Crear menú/producto sin salones permite asignaciones vacías explícitas.
  - Editar producto sin salones conserva todos sus `hallIds`, incluidos IDs no
    mostrados tras recuperar salones; no modifica asignaciones existentes de menús.
  - Se puede abrir catálogo desde dashboard aunque overview/actividad antiguos fallen.
- **Límites:** no implementa `/api/v1/halls`, dashboard completo ni operación.

## Ampliación aprobada: P2a parcial y aceptación futura restante

Los siguientes IDs no sustituyen los resultados históricos de RF-006 a RF-012.
P1 tiene broker aceptado y P2a registra/revoca sesiones en identidad con
aceptación real; AMQP de sesiones, realtime y operación siguen pendientes.
**APROBADO PENDIENTE** significa
decisión de objetivo, no permiso para implementar sin una nueva propuesta.

## RF-013 Registro y consulta de sesiones para realtime

- **Descripción:** identidad registrará en su PostgreSQL cada sesión de 12 horas y atenderá la validación solicitada por realtime mediante petición/respuesta por RabbitMQ.
- **Prioridad:** base del recorrido futuro de tiempo real, antes de operación.
- **Estado:** implementado y verificado: registro y consulta HTTPS de P2a, consulta AMQP de P2b y handshake WSS con DPoP de P5a; E2E real de realtime. Multi-instancia segura sigue pendiente.
- **Aceptación P2a registrada:** dos instalaciones con `sid` distintos, persistencia tras reinicios, 401 ante fila inválida y tokens sin `sid`, 503 con DB caída. La fila coincide con `sub/aud/jkt/iat/exp`; JWT RS256 de 12h y DPoP permanecen. Expiración mediante fixture vencido, no espera real de 12h.
- **Aceptación futura:** validación realtime → RabbitMQ → identidad → RabbitMQ → realtime y prueba técnica de posesión WSS, cuyo perfil requiere aprobación.
- **Límite:** [ADR 0006](../arquitectura/decisiones/0006_sesiones_persistentes_identidad_p2a.md) concreta P2a; no hay AMQP de sesiones ni WSS. Catálogo valida localmente, sin consultar sesiones.

## RF-014 Logout de una sesión y cierre WSS

- **Descripción:** logout invalidará únicamente la sesión que lo solicita y cerrará sus conexiones WSS; las sesiones de otros dispositivos seguirán válidas.
- **Prioridad:** junto con RF-013.
- **Estado:** implementado: revocación individual persistida en identidad, evento de sesión y cierre de solo sus WSS con 4401; E2E real. La revocación global JWT está fuera de alcance.
- **Aceptación P2a registrada:** revocada 401 y otra instalación 200 incluso tras reinicios; logout secuencial repetido 401. Una solicitud ya autorizada leyendo sesión activa puede terminar aunque logout complete primero; nuevas lecturas tras revocación reciben 401 y logout simultáneos pueden devolver 204. Semántica aprobada, sin locks nuevos; tres casos deterministas de interleaving verdes con AuthService/JWT/DPoP reales y repositorios fake, no concurrencia PostgreSQL con hilos.
- **Aceptación futura:** cerrar WSS de esa sesión sin afectar otras, con mecanismo/latencia ante fallos acordados. No revocación instantánea ni global: catálogo puede aceptar JWT revocados o anteriores sin `sid` hasta `exp`; conservar borrado local ante fallo de red.

## RF-015 Operación mínima y acceso a salones

- **Descripción:** operación será propietaria de salones, mesas, paredes, posición, tamaño, enlaces lógicos y asignaciones. Administrador accede a todos los salones; mesero solo a los asignados; un salón admite varios meseros. Ambos pueden modificar layout dentro de su acceso.
- **Prioridad:** primer recorrido futuro de operación, después del broker y la base de sesiones, antes de la distribución WSS.
- **Estado:** implementado parcialmente y verificado: admin ve todos los salones (ocultos incluidos), mesero solo asignados y visibles, edición de geometría por mesero, UI de ambos clientes y E2E de dos clientes. Quedan otros permisos CRUD y la aceptación formal completa.
- **Aceptación futura:** dos meseros asignados al mismo salón y rechazo de otro no asignado en el mismo escenario real; UI Linux renderizada.
- **Pendientes:** matriz detallada de otros permisos CRUD; no se deduce autorización para crear/borrar salones, mesas o asignaciones.

## RF-016 Bajas lógicas de operación

- **Descripción:** las bajas serán lógicas, no borrados físicos; dar de baja un salón oculta también su contenido y conserva la trazabilidad.
- **Prioridad:** junto con la persistencia operativa futura.
- **Estado:** implementado parcialmente: ocultación lógica de salón con contenido, sin borrado físico ni cascadas; E2E verifica que desaparece para el mesero y se conserva para el admin. El historial de pedidos es de solo lectura y filtrable; el historial de cambios y la retención siguen pendientes.
- **Aceptación futura:** historial de cambios y retención aprobada; aceptación formal completa.

## RF-017 Comandos parciales de layout

- **Descripción:** los comandos expresarán cambios parciales, no reemplazos completos de salón o mesa; cambios de propiedades distintas se conservan ambos, y para el mismo campo gana el último procesado.
- **Prioridad:** primer recorrido futuro de edición operativa.
- **Estado:** implementado y verificado con PATCH parciales, último procesado por campo, versión atómica por salón, versiones de permisos independientes y E2E de dos clientes. Queda la aceptación formal completa.
- **Aceptación futura:** UI Linux renderizada y ampliación de propiedades si se aprueba.
- **Pendientes:** representación de comandos y propiedades adicionales, validaciones y límites técnicos.

## RF-018 Recuperación de vistas Flutter

- **Descripción:** ambos Flutter aplicarán eventos consecutivos, ignorarán duplicados/antiguos y recargarán el estado por HTTPS si detectan un hueco; revisarán la versión al abrir, reconectar y cada 30 segundos mientras la vista sea visible.
- **Prioridad:** junto con la integración futura de operación y realtime.
- **Estado:** implementado y verificado en ambos clientes con snapshots versionados, eventos, polling de 30 s, reconexión y E2E real de pérdida de eventos y convergencia. Sin replay.
- **Aceptación futura:** UI Linux renderizada y aceptación formal completa.

## RF-019 Exclusión de pedidos por mesa ocupada

- **Descripción:** en un incremento posterior de pedidos, crear un pedido sobre una mesa libre la ocupará y bloqueará otro pedido hasta liberarla, con comprobación atómica.
- **Prioridad:** FUTURA; fuera de aceptación del incremento actual y del recorrido mínimo de layout.
- **Estado:** implementado parcialmente (pedidos v1.2 backend): ocupación de mesa libre, reutilización, traslado, pagos parciales, cuentas por productos/importe, propina separada, cambio en efectivo, cierre al cubrir el total e historial. Verificado con PostgreSQL y realtime; UI de cliente pendiente.
- **Aceptación futura:** UI de cuentas/propina/cambio, aceptación formal completa y sin devoluciones.
- **Pendientes:** detalles de UI y ciclo de vida; no se incorporan reglas anteriores por inferencia.

## Inventario existente NO aprobado como alcance del reemplazo

Estos comportamientos se observaron en el código anterior, pero no se incorporan automáticamente como requisitos nuevos ni como condiciones obligatorias de compatibilidad:

| Inventario | Evidencia existente | Confirmación pendiente |
| --- | --- | --- |
| Salones asignados, mesas, paredes y agrupaciones; edición de layout | `apps/cloud_api/features/halls/routes.ts:13-141`; `features/admin/routes.ts:360-434` dentro de cloud_api | RF-015 a RF-018 delimitan ahora el mínimo aprobado; otros flujos y permisos siguen pendientes |
| Pedidos de mesa/externos, edición, traslado, entrega/deshacer y estados waiting/eating/closed | `apps/cloud_api/features/orders/routes.ts:133-364,548-678` | Ciclo de vida y reglas de entrega/cobro |
| Empleados, asignaciones, registro inicial y sesiones de doce horas | `apps/cloud_api/features/admin/routes.ts:278-357`; `features/auth/routes.ts:8-119` dentro de cloud_api | Permisos, identidad y tratamiento de roles anteriores |
| Historial, actividad, borrado de pedidos y métricas de ventas | `apps/cloud_api/features/admin/routes.ts:26-258` | Consultas/reportes, historial, borrados y retención |
| Cuentas en medias unidades, límites y reglas particulares de propina | `apps/cloud_api/features/orders/routes.ts:367-545`; `features/orders/helpers.ts:245-279` dentro de cloud_api | Detalle de RF-002, RF-003 y RF-004 |

Estas son fuentes de análisis para PEN-01 a PEN-11, no funcionalidades aprobadas ni propuestas de restaurar el backend anterior. El catálogo administrativo está ahora delimitado por RF-010 a RF-012, no por adopción automática de todas las rutas cloud. La pantalla existente de «Varios medios de pago» está vacía (`apps/operational_client/lib/features/rooms/multiple_payment_placeholder_page.dart:3-18`), por lo que tampoco demuestra RF-002.
