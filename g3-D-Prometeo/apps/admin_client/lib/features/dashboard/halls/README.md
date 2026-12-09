# Modelo de salones compartido

Solo queda `room_layout_models.dart` con `RoomSummary`, que consumen menús,
historial y empleados. El editor legacy `HallsPage`/`HallLayoutPage` y su
controlador se retiraron: la vista única de salones y layout es
`features/operation_reads/operation_halls_view.dart`.
