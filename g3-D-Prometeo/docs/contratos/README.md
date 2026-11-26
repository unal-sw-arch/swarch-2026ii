# Contratos de integración

- [Identidad y login](identidad.md): primer recorrido aprobado, JWT RS256 de 12 horas y prueba de posesión DPoP.
- [Catálogo administrativo](catalogo.md): lecturas y mutaciones solo admin, HTTPS, pública JWT montada y replay DPoP propio.
- [Pedidos de operación](pedidos.md): mesas ocupadas, líneas, entrega, traslado, pagos parciales, historial y eventos.
- [Reportes](reportes.md): lecturas admin, resumen/ventas y proyecciones MongoDB alimentadas por `order.closed`.
- [Descubrimiento LAN](descubrimiento_lan.md): UDP 5354, host lógico `prometeo` e IP anunciada según la ruta al cliente.

Las decisiones de alcance están en [requisitos](../requisitos/README.md) y
[arquitectura](../arquitectura/README.md). Los contratos no acreditan por sí solos
la aceptación conjunta ni implementan los demás servicios.
