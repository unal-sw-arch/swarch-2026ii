# Requisitos funcionales

Todos los requisitos de esta sección provienen de decisiones expresas del usuario. Comparten las convenciones y [pendientes](README.md#decisiones-pendientes) del índice; ningún requisito se marca implementado por la existencia de código anterior.

## RF-001 Roles del sistema

- **Descripción:** el sistema objetivo tendrá únicamente los roles **mesero** y **administrador**.
- **Prioridad:** pendiente de priorización.
- **Estado:** aprobado — pendiente de implementación.
- **Criterios de aceptación:**
  - El modelo de roles y las interfaces del sistema objetivo contemplan únicamente mesero y administrador.
  - La configuración del sistema objetivo no ofrece kitchen, cashier o manager como roles adicionales.
- **Pendientes:** permisos concretos, sesiones y tratamiento de usuarios con roles anteriores: PEN-01 y PEN-06; este requisito no autoriza transformar ni borrar esos usuarios.

## RF-002 Medios de pago combinables

- **Descripción:** se podrá pagar con tarjeta, efectivo, transferencia o una mezcla de los tres, en cualquier orden.
- **Prioridad:** pendiente de priorización.
- **Estado:** aprobado — pendiente de implementación.
- **Criterios de aceptación:**
  - Se demuestra un pago con cada medio por separado.
  - Se demuestra la combinación de cada par y de los tres medios; ninguna de las permutaciones del orden de los medios seleccionados es rechazada por ese orden.
  - Una combinación no se sustituye por un único medio al presentar el pago registrado.
- **Pendientes:** importes parciales, saldo, sobrepago, cierre y aplicación a cuentas divididas: PEN-02; fallos, duplicados y confirmación del pago: PEN-05.

## RF-003 Cuenta por productos seleccionados

- **Descripción:** la división de cuenta se hará seleccionando los productos que se van a pagar.
- **Prioridad:** pendiente de priorización.
- **Estado:** aprobado — pendiente de implementación.
- **Criterios de aceptación:**
  - Dado un pedido con productos distintos, se puede seleccionar un subconjunto para conformar la cuenta a pagar.
  - Antes de pagar se distinguen los productos seleccionados de los no seleccionados.
  - La cuenta presentada para ese pago corresponde a los productos seleccionados, sin incorporar automáticamente los demás.
- **Pendientes:** selección por línea/unidad/cantidad, fracciones o medias unidades, productos repetidos y pago mixto de esa cuenta: PEN-02 y PEN-03; no se aprueba el modelo de medias unidades del código existente.

## RF-004 Propina porcentual

- **Descripción:** la interfaz ofrecerá un botón para agregar propina porcentual.
- **Prioridad:** pendiente de priorización.
- **Estado:** aprobado — pendiente de implementación.
- **Criterios de aceptación:**
  - El flujo de pago expone un botón identificable para propina porcentual.
  - Al activarlo se presenta el porcentaje y el importe resultante según la base y el redondeo que se acuerden.
- **Pendientes:** porcentaje, base, redondeo y aplicación por cuenta o pedido: PEN-04; la aceptación del cálculo queda abierta hasta resolverlos, sin adoptar los valores del código anterior.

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
  - No se anuncia revocación global anticipada que no esté implementada; PEN-01 conserva esa decisión pendiente.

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

## Inventario existente NO aprobado como alcance del reemplazo

Estos comportamientos se observaron en el código anterior, pero no se incorporan automáticamente como requisitos nuevos ni como condiciones obligatorias de compatibilidad:

| Inventario | Evidencia existente | Confirmación pendiente |
| --- | --- | --- |
| Salones asignados, mesas, paredes y agrupaciones; edición de layout | `apps/cloud_api/features/halls/routes.ts:13-141`; `features/admin/routes.ts:360-434` dentro de cloud_api | Flujos administrativos/operativos y restricciones por rol |
| Pedidos de mesa/externos, edición, traslado, entrega/deshacer y estados waiting/eating/closed | `apps/cloud_api/features/orders/routes.ts:133-364,548-678` | Ciclo de vida y reglas de entrega/cobro |
| Empleados, asignaciones, registro inicial y sesiones de doce horas | `apps/cloud_api/features/admin/routes.ts:278-357`; `features/auth/routes.ts:8-119` dentro de cloud_api | Permisos, identidad y tratamiento de roles anteriores |
| Historial, actividad, borrado de pedidos y métricas de ventas | `apps/cloud_api/features/admin/routes.ts:26-258` | Consultas/reportes, historial, borrados y retención |
| Cuentas en medias unidades, límites y reglas particulares de propina | `apps/cloud_api/features/orders/routes.ts:367-545`; `features/orders/helpers.ts:245-279` dentro de cloud_api | Detalle de RF-002, RF-003 y RF-004 |

Estas son fuentes de análisis para PEN-01 a PEN-11, no funcionalidades aprobadas ni propuestas de restaurar el backend anterior. El catálogo administrativo está ahora delimitado por RF-010 a RF-012, no por adopción automática de todas las rutas cloud. La pantalla existente de «Varios medios de pago» está vacía (`apps/operational_client/lib/features/rooms/multiple_payment_placeholder_page.dart:3-18`), por lo que tampoco demuestra RF-002.
