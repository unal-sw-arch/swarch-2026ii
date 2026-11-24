# Prometeo — operación y administración de restaurante

![Prometeo](diagrams/Prometeo_banner.png)

## Equipo

- Daniel Aguilar Castro
- Omar Chaparro Flechas
- Baruj Vladimir Ramirez Escalante
- David Alejandro Herrera Novoa
- Cristian Camilo Castillo Meneses

## Estado del proyecto

La arquitectura siguiente está **aprobada como objetivo final; su implementación está pendiente**.
Se reemplazará completamente el backend anterior, sin mantenerlo ejecutable ni diseñar una convivencia progresiva.
Este incremento documental no implementa servicios, retira código ni ejecuta migraciones.

El repositorio todavía contiene los clientes Flutter y el backend Cloudflare de origen.
Sus README describen el código existente, no una arquitectura alternativa aprobada.
La conservación de tablas y datos es un asunto distinto de conservar el backend anterior.

## Componentes y conectores

![Arquitectura objetivo de componentes y conectores](diagrams/Components-and-connectors-view.png)

- **Clientes Flutter:** cliente operativo para meseros y cliente administrativo.
- **API gateway NGINX:** reverse proxy HTTPS, sin reglas de negocio.
- **Servicios locales C++/Drogon:** identidad y acceso, catálogo, operación del restaurante, reportes y tiempo real.
- **PostgreSQL:** almacenamiento separado para identidad, catálogo y operación; este último incluye historial.
- **MongoDB:** proyecciones de reportes.
- **RabbitMQ:** publicación-suscripción AMQP 0-9-1/TLS. Operación recibe el catálogo por eventos, sin llamada directa al servicio de catálogo.
- **Tiempo real WSS:** conexiones autenticadas y suscripciones autorizadas.
- **Sincronizador local:** respaldo lógico unidireccional, sin negocio, hacia Cloudflare D1 y Workers KV.

Cloudflare será **exclusivamente respaldo**, actualizado cada hora desde la última actualización confirmada.
La frecuencia no define por sí sola garantías ante fallos, RPO, RTO, retención o restauración.
El diagrama es referencia arquitectónica, no una especificación completa de contratos y requisitos.

## Alcance confirmado

- Solo roles mesero y administrador.
- Pagos con tarjeta, efectivo, transferencia o una mezcla, en cualquier orden.
- División de cuenta mediante selección de productos.
- Botón para agregar propina porcentual.
- Conservación de tablas y estructura de datos cuando sea viable, separadas por servicio.

Los detalles no confirmados permanecen pendientes; no se deducen reglas de pagos, autenticación o consistencia del código anterior.

## Documentación y contribución

- [Índice documental](docs/README.md)
- [Requisitos y pendientes](docs/requisitos/README.md)
- [Arquitectura objetivo](docs/arquitectura/README.md)
- [Datos y copias](docs/arquitectura/datos.md)
- [Decisiones arquitectónicas](docs/arquitectura/decisiones/README.md)
- [Reglas de contribución](CONTRIBUTING.md)
- [Organización por funcionalidades](docs/development/adding-a-feature.md)
- [Verificación](docs/development/testing.md)

No hay todavía instrucciones de arranque del nuevo sistema.
Los comandos existentes de Worker, Flutter y Compose no levantan la arquitectura objetivo y no deben presentarse como si lo hicieran.

## Verificaciones del código presente

Mientras permanezca el código correspondiente:

```bash
npm run cloud:typecheck
npm test
```

En `apps/operational_client/` y `apps/admin_client/`:

```bash
flutter analyze
flutter test
```

Las herramientas y pruebas adicionales de los nuevos servicios se acordarán antes de implementarlos.
Cada incremento requiere aprobación propia, con alcance, criterios de aceptación y plan de commits.
