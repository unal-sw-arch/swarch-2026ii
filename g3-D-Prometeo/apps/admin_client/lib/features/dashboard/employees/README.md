# Empleados

Listado y administración de cuentas del personal: nombre, usuario, rol y salones
asignados. Solo existen los roles `waiter` (mesero) y `admin` (administrador).

## Pantalla

- `employees_page.dart` carga las cuentas con `getEmployees` y monta la tabla y
  el diálogo. Acepta `loadEmployees` y `loadHalls` inyectables para pruebas; por
  defecto usa la API real.
- `parts/employee_table.dart` muestra un chip `Activo`/`Inactivo` por empleado.
  Los inactivos quedan visibles pero no abren el editor ni se pueden desactivar
  de nuevo.
- `parts/employee_dialog.dart` crea o edita la cuenta. Los salones se cargan con
  `getEmployeeRooms` (`OperationApi.halls()`), no con la ruta heredada
  `/api/v1/halls`.
- La acción «Desactivar» hace una baja lógica mediante `deleteEmployee`; la
  cuenta se conserva, deja de poder iniciar sesión y se le quitan las
  asignaciones de salón. No hay borrado físico en la interfaz.
- Claves estables para pruebas: `add-employee`, `employee-name`,
  `employee-username`, `employee-password`, `employee-role`,
  `close-employee-dialog`, `save-employee`, `deactivate-employee`,
  `deactivate-employee-hint`, `employee-room-<id>`, `employee-status-<id>` y
  `employee-row-<id>`. Se conserva `delete-employee` como alias de la acción de
  baja lógica.

## Errores legibles

`USERNAME_EXISTS`, `SELF_DEACTIVATION`, `LAST_ADMIN`, `EMPLOYEE_NOT_FOUND` y
`EMPLOYEE_ASSIGNMENT_FAILED` se traducen a mensajes de la interfaz. Una
asignación fallida no revierte la cuenta creada o actualizada; el mensaje pide
revisar las asignaciones.

## Límites

- El backend de identidad y operación se implementa en paralelo; esta pantalla
  consume sus rutas acordadas y no las modifica.
- `getEmployees` y la asignación requieren sesión administrativa DPoP. Las
  pruebas inyectan `IdentityClient` y no acreditan un recorrido con servicios
  reales.
