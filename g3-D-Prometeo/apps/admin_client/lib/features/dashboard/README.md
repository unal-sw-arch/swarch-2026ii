# Dashboard

Navegación principal y overview. Los componentes de navegación, métricas, gráfica y actividad reciente están separados en `parts`. La feature `reports/` monta la pantalla de reportes por salón y día UTC; `history/` conserva el historial de pedidos.

`AdminDashboard` escucha `AdminRealtimeService`: los eventos de pedido, salón y
empleado recargan la actividad reciente y la revisión del overview, mientras
`changesDashboard` incrementa la revisión que vuelve a leer las métricas. La
sección «Operación» conserva su propio `RealtimeClient` y su suscripción por
salón; el dashboard no la remonta ni añade otra escucha a esos eventos. El
realtime nuevo no reenvía catálogo, así que `changesCatalog` solo permanece por
compatibilidad y un cambio de catálogo debe repararse por HTTPS.
