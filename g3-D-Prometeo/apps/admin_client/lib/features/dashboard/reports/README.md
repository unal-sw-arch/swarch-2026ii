# Reportes

Pantalla administrativa de solo lectura con el resumen de un día UTC por salón
y sus ventas cerradas recientes. Consume exclusivamente `ReportsApi`
(`/api/v1/reports/summary` y `/api/v1/reports/sales`) y la lista de salones de
`OperationApi`.

## Puntos de entrada

- `ReportsPage`: página con selector de salón, selector de fecha UTC, refresco y
  estados de carga, error y vacío. Los loaders y el selector de fecha son
  inyectables para pruebas.
- `parts/summary_panel.dart`: tarjetas del resumen, desglose por método de pago
  y productos top.
- `parts/sales_panel.dart`: lista de ventas cerradas con identificación, hora
  local, total, cobrado y pagos.

Las sumas se muestran con `formatPesos`. La fecha que se envía al transporte es
el día UTC visible (`YYYY-MM-DD`) y las ventas solo se consultan para el salón
seleccionado; no hay acciones de escritura.
