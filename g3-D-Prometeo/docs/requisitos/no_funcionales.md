# Requisitos no funcionales

Restricciones confirmadas del sistema objetivo, según la [arquitectura](../arquitectura/README.md) y su [decisión](../arquitectura/decisiones/0001_arquitectura_objetivo.md). Los criterios son verificaciones futuras, no resultados de este incremento documental.

## RNF-001 Componentes de la arquitectura objetivo

- **Descripción:** los clientes serán Flutter, la entrada será un API gateway NGINX y los servicios locales de identidad, catálogo, operación, reportes y realtime se implementarán con C++/Drogon.
- **Prioridad:** pendiente de priorización.
- **Estado:** aprobado — pendiente de implementación.
- **Criterios de aceptación:**
  - El inventario de despliegue identifica clientes Flutter, gateway NGINX y los cinco servicios locales C++/Drogon con sus responsabilidades.
  - Las consultas y comandos HTTPS de los clientes pasan por el gateway hacia los servicios REST; las conexiones WSS se dirigen al servicio de tiempo real como muestra el diagrama.
- **Pendientes:** endpoints, formatos públicos, identidad y detalle de capacidades: PEN-01, PEN-10 y PEN-11; no se adopta automáticamente `/api/v1` ni el contrato del Worker.

## RNF-002 Propiedad de datos por servicio

- **Descripción:** un servidor PostgreSQL tendrá tres bases separadas para identidad, catálogo y operación; el historial pertenece a operación; reportes tendrá proyecciones en MongoDB.
- **Prioridad:** pendiente de priorización.
- **Estado:** aprobado — pendiente de implementación.
- **Criterios de aceptación:**
  - El mapa de propiedad y la configuración de datos distinguen los PostgreSQL de identidad, catálogo y operación y el MongoDB de proyecciones de reportes.
  - El historial tiene a operación como servicio propietario y no se documenta como otro almacén de negocio independiente.
   - Los datos de reportes se identifican como proyecciones, no como reemplazo de los datos propietarios de esos dominios.
- **Pendientes:** asignación fina de tablas, infraestructura física, migración, retención y garantías de actualización de proyecciones: PEN-05 y PEN-07.

## RNF-003 Eventos entre dominios

- **Descripción:** la comunicación de catálogo hacia operación será exclusivamente por eventos, mediante RabbitMQ con TLS.
- **Prioridad:** pendiente de priorización.
- **Estado:** aprobado — pendiente de implementación.
- **Criterios de aceptación:**
  - Los cambios de catálogo necesarios para operación se demuestran mediante eventos transportados por RabbitMQ con TLS.
  - La inspección de ese recorrido no encuentra una llamada síncrona ni una consulta directa al almacén de catálogo como canal alternativo hacia operación.
- **Pendientes:** nombres, payloads, versiones, orden, entrega, duplicados y recuperación: PEN-05 y PEN-10; no se define semántica de entrega ni tecnología adicional.

## RNF-004 Realtime mediante WSS

- **Descripción:** el servicio realtime Drogon ofrecerá conexiones WSS autenticadas directamente a los clientes, según el diagrama.
- **Prioridad:** pendiente de priorización.
- **Estado:** aprobado — pendiente de implementación.
- **Criterios de aceptación:**
  - Se establece una conexión WSS autenticada desde un cliente Flutter al servicio realtime Drogon.
  - La conexión y el evento de prueba se atribuyen al servicio realtime objetivo, no al Durable Object anterior.
- **Pendientes:** autenticación, suscripción, audiencias, mensajes, versiones, reconexión y consistencia: PEN-01, PEN-05 y PEN-10.

## RNF-005 Cloudflare solo para respaldo

- **Descripción:** Cloudflare tendrá exclusivamente la función de respaldo horario incremental; el sincronizador local, sin lógica de negocio, enviará copias lógicas de PostgreSQL a D1 y documentos MongoDB como JSON a Workers KV, de forma unidireccional.
- **Prioridad:** pendiente de priorización.
- **Estado:** aprobado — pendiente de implementación.
- **Criterios de aceptación:**
  - Los recorridos de identidad, catálogo, operación, reportes y realtime del sistema objetivo no usan Cloudflare como backend de producto.
  - El componente que escribe el respaldo se ejecuta localmente, dirige las copias PostgreSQL a D1 y los documentos MongoDB a JSON en Workers KV, sin sincronización inversa.
  - Su código se limita a la sincronización, sin reglas de pagos, pedidos, permisos de negocio ni cálculo de reportes.
  - Su planificación e incrementalidad cumplen RF-005.
- **Pendientes:** alcance exacto de datos, checkpoint, confirmación, fallos y recuperación: PEN-05, PEN-08 y PEN-09; período de una hora no significa RPO/RTO acordados.

## RNF-006 Reemplazo completo

- **Descripción:** el objetivo final reemplazará el backend anterior por completo, sin conservarlo ejecutable como alternativa ni mantener transición o coexistencia como arquitectura objetivo.
- **Prioridad:** pendiente de priorización.
- **Estado:** aprobado — pendiente de implementación.
- **Criterios de aceptación:**
  - La documentación vigente describe una única arquitectura objetivo, sin versiones anteriores como opciones soportadas.
  - En el incremento futuro de reemplazo, el inventario ejecutable y de despliegue no ofrece el backend anterior como alternativa ni como parte de un esquema de coexistencia.
- **Límite actual:** este incremento solo redacta documentación; no autoriza retirar código ni servicios ahora.

## RNF-007 Datos y tablas existentes

- **Descripción:** se conservarán en lo posible las tablas existentes, separadas por servicio según la arquitectura; esta decisión no autoriza borrar datos ni define una migración concreta.
- **Prioridad:** pendiente de priorización.
- **Estado:** aprobado — pendiente de implementación.
- **Criterios de aceptación:**
  - Antes de modificar datos, una propuesta de asignación relaciona tablas existentes con sus servicios propietarios y señala las excepciones de conservación que requieran decisión.
  - Las decisiones pendientes de migración, roles anteriores e historial permanecen explícitas y no se presentan como autorizaciones de borrado o transformación.
  - La entrega de este incremento no contiene operaciones de migración ni de borrado de datos.
- **Pendientes:** viabilidad de conservación, diseño de migración, usuarios legacy, historial y borrados: PEN-06 y PEN-07.

## RNF-008 Migraciones D1 acumulativas

- **Descripción:** los cambios futuros de esquema D1 se realizarán con migraciones nuevas; no se editarán migraciones ya desplegadas.
- **Prioridad:** pendiente de priorización.
- **Estado:** aprobado — pendiente de implementación.
- **Criterios de aceptación:**
  - Una revisión futura de cambios de esquema D1 encuentra migraciones añadidas, no reescrituras de las identificadas como desplegadas.
  - Este incremento no modifica ningún archivo de migración.
- **Pendientes:** esquema del respaldo y plan de migración autorizado: PEN-07 y PEN-08.

## RNF-009 Tokens de 12 horas y prueba de posesión

- **Descripción:** el JWT de acceso usa RS256 y duración fija de 12 horas, valida localmente emisor y destinatario, y exige prueba DPoP de la clave de instalación sobre HTTPS.
- **Prioridad:** primer recorrido seleccionado por el usuario.
- **Estado:** implementado y verificado en identidad y transporte Flutter; despliegue en dispositivos físicos pendiente.
- **Criterios de aceptación:**
  - El token firmado tiene `exp - iat = 43200` y una huella de clave pública en `cnf.jkt`.
  - Se rechazan tokens alterados, expirados, de otro emisor/destinatario, o usados como Bearer sin DPoP.
  - Se rechazan pruebas de otra clave, repetidas, alteradas, antiguas o para otro método/URL; se comprueba `ath`.
  - Las claves privadas de instalación no se envían al servidor.
  - El gateway verifica TLS hacia identidad y esta hacia PostgreSQL; Flutter no desactiva validación de certificados.
  - Las claves, CA privada y secretos de infraestructura se generan fuera de Git; no aparecen en logs.
- **Límites:** DPoP no garantiza seguridad ante compromiso de la instalación o robo conjunto de token y clave; revocación anticipada sigue en PEN-01.

## RNF-010 Separación de responsabilidades y código limpio

- **Descripción:** aplicar `ub-mode` al modificar código; separar transporte, negocio, persistencia y presentación en archivos de responsabilidad acotada, también en los encargos a workers.
- **Prioridad:** transversal, solicitada por el usuario.
- **Estado:** aplicado al incremento; sin métricas cuantitativas de herramientas auxiliares.
- **Criterios de aceptación:**
  - `AGENTS.md` exige cargar la skill antes de modificar código y conserva las restricciones de autorización.
  - Los componentes y features nuevos tienen README y pruebas de comportamiento cercanas.
  - La revisión identifica funciones de propósito único y evita concentrar todo el recorrido en un controlador o pantalla.
  - No se afirman métricas de crapper/dryer/mutator sin comprobar herramientas, compatibilidad y ejecución.
- **Pendiente:** acordar herramientas cuantitativas adicionales; no se impone un umbral nuevo de tamaño o complejidad.

## Cualidades propuestas o pendientes, no aprobadas

No se fijan objetivos de latencia, volumen, disponibilidad, RPO, RTO ni tiempos de recuperación. Salvo la protección contra replay de las pruebas DPoP de este recorrido, los mecanismos de idempotencia de negocio, transacciones distribuidas, outbox, orden de eventos, reintentos, conflictos u operación offline siguen en PEN-05 y PEN-09. Las medidas presentes en el código anterior son evidencia de inventario, no decisiones sobre el sistema objetivo.
