# Arquitectura objetivo

**Estado: objetivo aprobado; identidad y catálogo administrativo implementados y probados, incluido E2E de transporte Flutter headless contra stack real; broker RabbitMQ de laboratorio P1 implementado y aceptado; realtime, operación e integración por eventos pendientes.**

La decisión es un **reemplazo completo**, sin mantener un backend anterior ejecutable ni una transición progresiva.
La presencia de código anterior en el repositorio no significa que se haya implementado esta arquitectura.
Esta documentación no ordena retirarlo ni ejecutar una migración.

![Componentes y conectores de la arquitectura objetivo](../../diagrams/Components-and-connectors-view.png)

El diagrama describe componentes y conexiones, no contratos completos de API, eventos o recuperación.
Los puertos P/R expresan interfaces provistas/requeridas, no números TCP.

## Componentes y responsabilidades

| Componente objetivo | Responsabilidad | Persistencia o integración |
|---|---|---|
| Cliente operativo Flutter | Interfaz de operación para el rol mesero | HTTPS al gateway y WSS autenticado a tiempo real |
| Cliente administrativo Flutter | Interfaz administrativa para el rol admin | HTTPS al gateway y WSS autenticado a tiempo real |
| NGINX, API gateway | Reverse proxy y encaminamiento de solicitudes, sin lógica de negocio | Servicios REST locales mediante HTTPS/TLS |
| Identidad y acceso, C++/Drogon | Identidad, autenticación y autorización | PostgreSQL del dominio identidad; integración con RabbitMQ |
| Catálogo, C++/Drogon | Administración del catálogo | PostgreSQL del dominio catálogo; publicación de eventos |
| Operación del restaurante, C++/Drogon | Operación de salones, mesas, pedidos, cobros e historial | PostgreSQL del dominio operación; publicación y consumo de eventos |
| Reportes, C++/Drogon | Consulta y elaboración de proyecciones de reportes | MongoDB; integración por eventos |
| Tiempo real, C++/Drogon | Conexiones WSS autenticadas y distribución a suscriptores autorizados | Identidad y acceso; suscripción a RabbitMQ |
| RabbitMQ | Broker de publicación-suscripción | AMQP 0-9-1 sobre TLS |
| Sincronizador local | Copia lógica de datos, sin reglas de negocio | Lectura de PostgreSQL/MongoDB y escritura de copias D1/KV por HTTPS |

Son cinco servicios C++/Drogon: identidad, catálogo, operación, reportes y tiempo real.
Los tres dominios PostgreSQL y las proyecciones MongoDB son locales.
Operación incluye el historial; los reportes no lo sustituyen como fuente de los hechos operativos.
Estas etiquetas no fijan por sí solas nombres físicos: identidad y catálogo
ya concretan sus bases y esquemas en [datos](datos.md); operación no tiene
todavía esquema funcional.

## Recorridos aprobados

### Solicitudes de los clientes

Los clientes utilizan HTTPS para consultas y comandos a través del gateway hacia los servicios REST.
NGINX no calcula pedidos, precios, pagos, permisos de negocio ni reportes.
Servir un build web de Flutter con NGINX no equivale a implementar este gateway API.

Los clientes se conectan por WSS al servicio de tiempo real, que valida las
sesiones autorizadas con identidad mediante petición/respuesta RabbitMQ según la
[decisión 0004](decisiones/0004_eventos_sesiones_y_operacion_minima.md);
no existe HTTP interno realtime→identidad y ese conector sigue sin implementar.
El login del primer recorrido está concretado en el [contrato de identidad](../contratos/identidad.md).
El [contrato de catálogo](../contratos/catalogo.md) concreta lecturas y comandos
administrativos por gateway HTTPS, sin ampliar permisos a mesero.
La autenticación y autorización de suscripciones WSS siguen pendientes.
No se fijan rutas públicas, números de puerto ni formatos de mensajes en esta vista.

### Integración por eventos

Identidad, catálogo y operación se integran con RabbitMQ; reportes y tiempo real consumen eventos según sus responsabilidades.
**Toda comunicación interservicio es estrictamente RabbitMQ** (AMQP 0-9-1 sobre TLS, sin mTLS), incluida la petición/respuesta; los HTTPS y WSS de los clientes no son comunicación interservicio.
**Operación recibe el catálogo por eventos: no hay llamada directa catálogo-operación.**
El modelo de lectura derivado del catálogo no convierte a operación en propietaria del catálogo.
El diseño detallado de topología, eventos y garantías queda pendiente; la
[decisión 0004](decisiones/0004_eventos_sesiones_y_operacion_minima.md)
aprueba las reglas sin concretarlos.
El incremento de catálogo no publica eventos ni integra RabbitMQ u operación;
la tabla de componentes describe el objetivo, no conectores ya implementados.

El incremento P1 sí implementa y acepta un **broker de laboratorio aislado**:
imagen fijada, único listener AMQP/TLS en `5671`, sin puertos host, volumen
nombrado, red `messaging`, topología y ACL de laboratorio. No añade productores
ni consumidores de negocio y no convierte esa topología en contrato definitivo.
Véase la [decisión 0005](decisiones/0005_rabbitmq_aislado_p1.md) y su
[bitácora](../../infrastructure/rabbitmq/WORK_LOG.md).

### Datos y copias

Los servicios de dominio utilizan sus almacenes locales: PostgreSQL por identidad, catálogo y operación; MongoDB para proyecciones de reportes.
Los conectores del diagrama indican PostgreSQL/TLS y MongoDB Wire/TLS.
No se establece una base compartida para sustituir la separación por dominios.

El sincronizador local realiza un backup **horario e incremental desde la última actualización confirmada**:
PostgreSQL hacia copias lógicas D1 y documentos MongoDB hacia JSON en Workers KV.
La comunicación con D1 y KV utiliza sus API REST sobre HTTPS/TLS.
Cloudflare contiene **solo copias**, no servicios de negocio ni la fuente operativa.
No se propone replicación nativa ni sincronización bidireccional.

La ejecución horaria no promete un RPO de una hora ante caídas.
Confirmación, tratamiento de borrados y recuperación requieren diseño adicional; véase [datos](datos.md).

## Alcance funcional relacionado

Los únicos roles aprobados son **mesero** y **admin**, exclusivos de sus clientes operativo y administrativo.
Se admiten pagos mixtos con tarjeta, efectivo y transferencia en cualquier orden, división por productos y propina porcentual.
El primer recorrido conserva los identificadores técnicos `waiter` y `admin` y concreta las rutas de autenticación; no aprueba estructuras de pago ni algoritmos de redondeo.
El detalle funcional y sus pendientes se centralizan en [requisitos](../requisitos/README.md).

## Límites de esta aprobación

- Conservar en lo posible tablas y estructura de datos, separándolas por servicio, no autoriza pérdida de información ni aprueba un esquema físico.
- La distribución fuera de los esquemas aprobados de identidad y catálogo sigue como [propuesta](datos.md); no se autoriza importar datos anteriores.
- Los contratos fuera de identidad y catálogo administrativo, eventos, WSS y política de caché deben acordarse; JWT/DPoP y HTTPS están concretados para ambos recorridos. Las reglas de sesiones, permisos y versiones de layout aprobadas en la [decisión 0004](decisiones/0004_eventos_sesiones_y_operacion_minima.md) no los completan: nombres, topología definitiva, payloads, garantías e implementación quedan pendientes. El broker aislado de P1 solo aporta transporte de laboratorio y ACL de prueba.
- Consistencia distribuida, fallos, idempotencia y recuperación están aplazados, no resueltos por usar RabbitMQ o PostgreSQL.
- RPO, RTO, retención y restauración siguen pendientes.
- No se aprueban outbox, checkpoints conjuntos, failover ni garantías de entrega por inferencia.
- No se autoriza recrear `source/backend`, SQLite local, mDNS, mTLS ni emparejamiento QR.

La [decisión de arquitectura](decisiones/0001_arquitectura_objetivo.md) distingue lo aprobado de lo pendiente.
La [decisión de identidad](decisiones/0002_login_local_y_dispositivos.md) concreta PostgreSQL, login y protección de tokens para el primer recorrido.
La [decisión de catálogo](decisiones/0003_catalogo_administrativo_local.md)
concreta el siguiente incremento sin modificar las decisiones históricas.
La [decisión de eventos, sesiones y operación mínima](decisiones/0004_eventos_sesiones_y_operacion_minima.md)
aprueba RabbitMQ estricto con petición/respuesta, sesiones de 12 horas, permisos
y versiones; sigue pendiente de implementación salvo el broker aislado de P1.
La [decisión del broker aislado](decisiones/0005_rabbitmq_aislado_p1.md)
concreta la imagen, el TLS sin mTLS, la topología y ACL de laboratorio y su
evidencia; no completa los servicios ni los contratos de eventos.
Las reglas de organización y verificación permanecen en [desarrollo](../development/adding-a-feature.md).
