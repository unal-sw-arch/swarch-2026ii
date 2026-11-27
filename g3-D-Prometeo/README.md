# Prometeo — operación y administración de restaurante

![Prometeo](diagrams/Prometeo_banner.png)

## Equipo

- Daniel Aguilar Castro
- Omar Chaparro Flechas
- Baruj Vladimir Ramirez Escalante
- David Alejandro Herrera Novoa
- Cristian Camilo Castillo Meneses

## Estado del proyecto

La arquitectura siguiente está **aprobada como objetivo final** y su núcleo ya
está implementado: ambos clientes Flutter, gateway NGINX, servicios de
identidad, catálogo, operación, reportes y tiempo real, PostgreSQL separado por
dominio, MongoDB para proyecciones, RabbitMQ para la comunicación entre
servicios y WSS directo para los clientes. El flujo completo de salón (layout
visual, pedidos, cuentas divididas, propinas, cobros e historial) funciona con
pruebas por componente y E2E de transporte; la UI Linux renderizada está
verificada y los APK Android están compilados con la CA y los orígenes de la
LAN, aunque **no se han probado en un dispositivo físico**.

**Diferencias conocidas frente al diagrama:** el sincronizador local y las
copias horarias a Cloudflare D1/Workers KV **no están implementados**, y el
servicio de reportes abre MongoDB sin TLS (`mongodb://` lógico, red Docker
interna) aunque el diagrama dibuje MongoDB Wire/TLS. La publicación de eventos
es best-effort: si RabbitMQ falla tras guardar un cambio, ese evento no se
reintenta (no hay outbox). UI web, keystore físico y restauración de copias
siguen sin verificar.
El backend anterior se retiró por completo, sin mantenerlo ejecutable ni diseñar una convivencia progresiva.
El entorno nuevo usa una base de desarrollo independiente; no importa ni borra datos anteriores.

El repositorio contiene los clientes Flutter y los servicios locales del objetivo; el
backend Cloudflare anterior ya fue retirado. La conservación de tablas y datos es un
asunto distinto de conservar el backend anterior.

## Componentes y conectores

![Arquitectura objetivo de componentes y conectores](diagrams/Components-and-connectors-view.png)

- **Clientes Flutter:** cliente operativo para meseros y cliente administrativo.
- **API gateway NGINX:** reverse proxy HTTPS, sin reglas de negocio.
- **Servicios locales C++/Drogon:** identidad y acceso, catálogo, operación del restaurante, reportes y tiempo real.
- **PostgreSQL:** almacenamiento separado para identidad, catálogo y operación; este último incluye historial.
- **MongoDB:** proyecciones de reportes.
- **RabbitMQ:** publicación-suscripción AMQP 0-9-1/TLS. Operación recibe el catálogo por eventos, sin llamada directa al servicio de catálogo.
- **Tiempo real WSS:** conexiones autenticadas y suscripciones autorizadas.
- **Sincronizador local:** respaldo lógico unidireccional, sin negocio, hacia Cloudflare D1 y Workers KV. **Todavía no implementado.**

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

## Arrancar el primer recorrido en la red local

Requisitos: Linux nativo sin root, Docker Engine/Compose, Python 3 y OpenSSL.
Desde esta carpeta, sustituye `DIRECCION_LAN` por la IP o nombre del servidor:

```bash
# Primera vez: prepara .local y arranca TODO (bases, broker, API, WSS, reportes)
scripts/local/start_stack.sh --prepare \
  --host prometeo --host DIRECCION_LAN --enable-development-fixtures

# Siguientes veces
scripts/local/start_stack.sh
```

El script espera a PostgreSQL/RabbitMQ, aplica migraciones pendientes, ejecuta
la provisión AMQP idempotente y levanta identidad, catálogo, operación,
reportes, MongoDB, realtime, gateway y descubrimiento LAN. `--no-build` reutiliza las imágenes ya
construidas.

En la **misma red local** los clientes descubren el servidor por UDP `5354`: el
host lógico `prometeo` se conserva para TLS/DPoP y el socket va a la IP anunciada
por el servidor. No hace falta IP fija ni DNS del router; solo que la red permita
broadcast. Si hay firewall, debe permitir `5354/udp` además de `8443/tcp` y
`9443/tcp`.

La vista de **Operación** de ambos clientes incluye el canvas visual del salón:
arrastrar, redimensionar, rotar, snap, colisiones, grupos, copiar/pegar, zoom y
colores por estado de pedido. En admin, al abrir un salón la barra lateral se
colapsa y solo queda el editor a pantalla completa: el alta de mesa y pared está
en la barra inferior del lienzo (mesa pide solo el identificador; pared se crea
directa), ambas centradas en el contenido y movidas al hueco libre más cercano
si hay colisión; las bajas y agrupaciones viven en el menú contextual del
lienzo. Las asignaciones se eligen por nombre de usuario. En el operativo la
barra inferior es Pedido/Mover/Cobrar/Trasladar, con Historial en un único
acceso y Pedido sin mesa como acción flotante; las vistas de pedido, cobro,
historial y personalización son páginas completas, no diálogos. Los cambios de
geometría se guardan por objeto al soltar.

Con el servidor arrancado, el cliente se lanza así:

```bash
scripts/local/run_flutter.sh admin        # o operational
```

El lanzador toma la dirección y el certificado de `.local/`, comprueba que el
servidor responde y ejecuta `flutter run -d linux`. Usa `-d chrome` u otro
dispositivo con `--device`; `--dry-run` muestra la orden sin ejecutarla.

El gateway HTTPS escucha en el puerto 8443. Además, con el perfil `realtime`,
WSS se publica en `REALTIME_HTTPS_BIND:REALTIME_HTTPS_PORT` (por defecto
`127.0.0.1:9443`). Si el primer `--host` de `prepare_dev.py` es una IP/DNS LAN,
el bind pasa a `0.0.0.0`, el origen público y el certificado cubren ese host, y
otros dispositivos de la red pueden usar la app con la CA de desarrollo
instalada. Identidad, catálogo, operación, PostgreSQL y RabbitMQ permanecen en
redes Docker. Las tres bases son
`prometeo_identity`, `prometeo_catalog` y `prometeo_operation`; identidad y
catálogo tienen esquema funcional, y operación ofrece lecturas de salones/layout,
comandos de salón (alta, ocultación y asignación) y estructura del layout
(mesas, paredes y grupos) reservados a administrador.

| Usuario de desarrollo | Contraseña | Cliente |
|---|---|---|
| `admin` | `admin` | Administrativo |
| `daguilastro` | `1234567890@Bc` | Operativo |

**Credenciales inseguras de prueba, nunca de producción.** Solo se crean con
opt-in al inicializar el volumen nuevo. No hay registro del primer administrador.

Consulta [preparación, certificados y comandos Flutter](scripts/local/README.md)
para confiar en la CA y para la variante manual de `flutter run`.
En web también debes declarar los orígenes permitidos con `--cors-origin`;
no hay CORS abierto por defecto. No desactives la validación de certificados.
La CA de desarrollo va incluida en los APK; en web el navegador debe confiar en
ella. En la misma red local el cliente descubre la IP del servidor por UDP
`5354` y conserva el host lógico `prometeo` para TLS/DPoP; si la red bloquea
broadcast o aísla clientes, hay que resolver el nombre o usar la IP como host
adicional.

El token dura 12 horas y exige prueba DPoP con la clave de esa instalación.
Varias instalaciones pueden usar una cuenta simultáneamente; copiar únicamente
el token no permite restaurarlo en otra.

**Alcance implementado:** login, restauración y logout con JWT/DPoP; lecturas y
comandos de catálogo exclusivos de administrador; alta/ocultación/asignación de
salones; CRUD de mesas, paredes y grupos; geometría parcial por objeto con
versiones; pedidos sobre mesa o externos, líneas con nota e ingredientes
retirables, entrega, traslado y cierre; pagos parciales y totales, cuentas
divididas, propina y cambio; historial filtrado y actividades administrativas;
reportes por `summary`, `sales` y `overview` sobre MongoDB; handshake WSS con
suscripciones por salón y retirada por permisos o revocación; descubrimiento
LAN por UDP; catálogo demo de desarrollo para pruebas manuales.
**Pendiente o no verificado:** sincronizador y copias Cloudflare, TLS interno
de MongoDB, outbox/reintento de eventos, multi-instancia, restauración de
copias, UI web y aceptación en Android físico. La aceptación E2E conecta
transporte Flutter con NGINX, Drogon, PostgreSQL, RabbitMQ y realtime reales; no
acredita renderizado UI ni keystore físico. Evidencia E2E en `/tmp/opencode/`
(fuera del repositorio).

Catálogo valida JWT con pública montada y consume DPoP en su propia base;
las mutaciones usan `/api/v1/catalog/admin/...`. Los precios son pesos enteros
BIGINT de 0 a 9007199254740991. La semilla mínima es opt-in, sin asignaciones
a salones ni sobrescritura de catálogo existente. Véanse la
[decisión 0003](docs/arquitectura/decisiones/0003_catalogo_administrativo_local.md),
[datos](docs/arquitectura/datos.md) y [evidencia](docs/development/testing.md).

El backend Cloudflare anterior ya no forma parte del repositorio; el Compose no
lo arranca ni lo ofrece como alternativa. Cloudflare queda reservado para las
copias futuras descritas arriba.

## Verificaciones del código presente

En `apps/operational_client/` y `apps/admin_client/`:

```bash
flutter analyze
flutter test
```

Las herramientas y pruebas adicionales de los nuevos servicios se acordarán antes de implementarlos.
Cada incremento requiere aprobación propia, con alcance, criterios de aceptación y plan de commits.
