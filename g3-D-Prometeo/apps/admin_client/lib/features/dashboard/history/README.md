# Historial

Consulta de solo lectura de pedidos por salón y estado. La pantalla no elimina
pedidos: conserva selector de salón, resumen por estado, filtros y lista, y
muestra el aviso `history-readonly`.

Puntos de entrada: `OrderHistoryPage` con `getOperationRooms`,
`getOrderHistorySummary` y `getOrderHistoryEntries`; los tres se apoyan en
`OperationApi` y DPoP. El título es «Historial»/«History» y la lista se rotula
como «Pedidos recientes». Las pruebas de widget cubren carga, filtrado por
estado y ausencia de acciones de borrado.
