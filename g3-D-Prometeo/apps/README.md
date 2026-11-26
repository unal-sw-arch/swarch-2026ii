# Aplicaciones

- `operational_client`: aplicación Flutter usada para operar salones y pedidos.
- `admin_client`: aplicación Flutter de administración.
- `packages/device_auth`: paquete compartido de criptografía, transporte HTTPS y sesión de instalación, sin UI ni imports entre clientes.

Cada aplicación es desplegable y comprobable de forma independiente. Los artefactos generados no deben contener lógica de producto.
Los servicios nuevos viven en `services/`; NGINX está en `api_gateway/`.
