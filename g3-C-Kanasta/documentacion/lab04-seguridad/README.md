# Laboratorio 4: Seguridad — Segmentación de red en Kanasta

Guía técnica de la integración del patrón **Segmentación de red** (*Network Segmentation*) en Kanasta, el sistema de ventas a domicilio para tiendas de barrio del equipo 3-C.

---

## 1. Información del equipo

| | |
|---|---|
| **Equipo** | 3-C |
| **Proyecto** | Kanasta |
| **Patrón elegido** | Segmentación de red (opción C) |
| **Pull Request** | [https://github.com/unal-sw-arch/swarch-2026ii/pull/32](https://github.com/unal-sw-arch/swarch-2026ii/pull/32) |

| Integrantes |
|---|
| Rene Alejandro Barrero Gonzalez |
| Cristian Alejandro Sanabria Pinzon |
| Juan Mateo Rozo Torres |
| Daniel Esteban López Guaca |

---

## 2. Vista arquitectónica

### Vista de despliegue después del cambio

![Vista de despliegue con segmentación de red](../arquitectura/vista-despliegue.png)

Las zonas son redes de Docker. Una red `internal` no tiene salida a Internet y no se alcanza desde fuera del servidor. Cada contenedor indica en *redes:* a qué redes está conectado. Las flechas rojas punteadas son ejemplos de caminos bloqueados que se probaron.

| Red (zona) | Tipo | Contenedores | Para qué |
|---|---|---|---|
| `public` | normal, con puertos publicados | `web`, `admin-desktop`, `api-gateway` | Entrada desde los navegadores (8080, 6080) y el API Gateway (8000). |
| `services` | `internal` | `api-gateway` y los 5 servicios | El gateway llama a los servicios; Orders y Notifications llaman al Catalog Service. |
| `messaging` | `internal` | `message-broker`, `orders-service`, `accounts-service`, `notifications-service` | Publicar y consumir eventos de correo (AMQP). |
| `data-catalog` | `internal` | `catalog-db`, `catalog-service` | Base de datos del catálogo, solo para su dueño. |
| `data-accounts` | `internal` | `accounts-db`, `accounts-service` | Cuentas y sesiones, solo para su dueño. |
| `data-orders` | `internal` | `orders-db`, `orders-service` | Pedidos y carritos, solo para su dueño. |
| `data-notifications` | `internal` | `notifications-db`, `notifications-service` | Configuración de correo e historial, solo para su dueño. |
| `egress` | normal | `notifications-service` | Única salida a Internet de la zona privada (API de Resend). |

### Vista de despliegue antes del cambio

![Vista de despliegue antes](vista-despliegue-antes.png)

Antes había solo dos redes: `frontend` y `backend`. La red `backend` era **plana**: el API Gateway, los 5 servicios, el broker y las 4 bases de datos estaban juntos y todos tenían salida a Internet. Además, la consola de RabbitMQ estaba publicada en el puerto 15672 con el usuario `guest`/`guest`.

### Vista de componentes y conectores (límites de confianza)

![Vista C&C con límites de confianza](../arquitectura/vista-cc.png)

Los componentes y conectores **no cambian**: el patrón no agrega contenedores ni toca el código. La vista C&C ahora marca los dos límites de confianza:

- **Zona pública:** Kanasta Web, Kanasta Admin y API Gateway.
- **Zona privada:** servicios, broker y bases de datos.

Solo dos tipos de conectores cruzan el límite:

- los conectores REST, GraphQL y HTTP del API Gateway hacia los servicios;
- el conector REST (HTTPS) del Notifications Service hacia Resend.

### Cambios que introduce el patrón

1. La red `backend` se divide en `services`, `messaging` y cuatro redes `data-*`, todas `internal`.
2. Se agrega la red `egress`, solo para el Notifications Service.
3. La red `frontend` pasa a llamarse `public`.
4. Se quita la publicación del puerto 15672 (consola de RabbitMQ).

---

## 3. Descripción del patrón y táctica

**Segmentación de red:** se dividen los contenedores en zonas de red y cada contenedor se conecta solo a las zonas que necesita. Una conexión entre dos contenedores existe únicamente si comparten una red. Todo lo demás queda bloqueado por la propia infraestructura (Docker Engine con sus reglas de red), no por el código de la aplicación.

- **Táctica de seguridad:** *limitar el acceso* (*limit access*) y *limitar la exposición* (*limit exposure*), en la categoría de **resistir ataques**.
- **Rol en Kanasta:** convierte las reglas de la arquitectura en reglas de red.
  - *Los front-ends solo hablan con el API Gateway* (patrón API Gateway).
  - *Cada base de datos tiene un único dueño* (base de datos por servicio).
  - *Solo los correos salen a Internet* (despliegue local en la tienda).

  Antes estas reglas existían solo en el diseño. Ahora la red las hace cumplir.
- **Beneficio esperado:** si un contenedor se compromete (por ejemplo, el API Gateway, que recibe tráfico de fuera, o el Image Provider, que recibe archivos subidos), el atacante **no puede llegar** a las bases de datos de otros servicios ni al broker, ni sacar datos a Internet. El daño queda contenido en la zona de ese contenedor.

### Por qué este patrón y no otro

Elegimos el patrón **más simple de implementar** que además ataca el riesgo medido en nuestro proyecto:

| Patrón | Qué habría exigido en Kanasta | ¿Ataca la red `backend` plana? |
|---|---|---|
| **Segmentación de red** | Cambiar solo `docker-compose.yml` (unas 30 líneas). Sin contenedores nuevos, sin código, sin certificados. Docker lo hace cumplir. | **Sí** |
| Canal seguro (TLS) | Crear y distribuir certificados; configurar la confianza en clientes de Go, Node.js, Python (PyQt) y Java; manejar llaves privadas. | No: cifra, pero no limita quién se conecta. |
| Proxy inverso | Ya existe: el API Gateway hace de proxy inverso. Agregar Nginx solo añade un salto más. | No |
| WAF | Agregar un contenedor nuevo (por ejemplo, ModSecurity), escribir y ajustar reglas, y manejar falsos positivos con los cuerpos de GraphQL. | No |

### Ventajas y desventajas (*trade-offs*)

- ➕ Costo casi nulo: no hay saltos extra ni procesos nuevos, y el rendimiento no cambia.
- ➕ Las reglas son explícitas y quedan en el mismo archivo del despliegue: se revisan en el Pull Request.
- ➖ Cada conexión nueva entre componentes exige agregar la red correspondiente. Si se olvida, el flujo falla, y por eso existe el script de pruebas.
- ➖ La depuración es menos cómoda: ya no se puede abrir la consola de RabbitMQ ni conectarse a una base de datos desde cualquier contenedor. Se usa `docker compose exec` sobre el contenedor dueño.
- ➖ La segmentación filtra **por red, no por puerto ni por identidad**. Dos contenedores que comparten red se ven en todos sus puertos (ver limitaciones, sección 7).

---

## 4. Escenario de calidad

| Elemento | Escenario |
|---|---|
| **Fuente** | Un atacante que logró controlar un contenedor de la zona de servicios: el `api-gateway`, expuesto al tráfico externo, o el `image-provider`, que recibe archivos subidos. |
| **Estímulo** | Desde ese contenedor intenta abrir conexiones directas a las bases de datos (`accounts-db` con usuarios y sesiones, `catalog-db`, `orders-db`, `notifications-db`) y al broker. También intenta sacar datos a Internet. Desde la red de la tienda, otra persona intenta entrar a la consola de RabbitMQ. |
| **Artefacto** | Las 4 bases de datos, el `message-broker` (cola `notifications`) y la salida a Internet del servidor de la tienda. |
| **Entorno** | Operación normal: los 13 contenedores corriendo con `docker compose up` y la tienda recibiendo pedidos. |
| **Respuesta** | La red de Docker rechaza toda conexión que no esté en la lista de caminos permitidos. Los flujos legítimos siguen funcionando: navegar, crear cuenta, comprar y procesar correos. |
| **Medida de la respuesta** | En `seguridad/verificar-segmentacion.sh`:<br>• **17 de 17** caminos prohibidos no logran conexión TCP en 3 s, ni por nombre ni por IP.<br>• **17 de 17** caminos permitidos sí conectan.<br>• El flujo de compra responde **HTTP 200/201** y genera los **2 eventos de correo**.<br>• El servidor publica **solo 3 puertos** (8080, 6080, 8000). |

**Justificación:** el riesgo medido es la red plana. Cualquier contenedor alcanzaba cualquier base de datos con las credenciales por defecto, como muestra la [línea base](#línea-base-antes-del-cambio). El patrón que elimina caminos de red es la segmentación. Los otros tres patrones cifran o filtran el tráfico que entra, pero no quitan esos caminos internos.

---

## 5. Pasos de implementación

### Requisitos

- Docker Engine con Docker Compose v2. Se probó con Docker Engine 26.1.5 y Compose 2.26.1 en Linux.
- `bash` y `curl` en el computador anfitrión, para los scripts de prueba. En Windows se pueden usar Git Bash o WSL.

### Archivos cambiados

| Archivo | Cambio |
|---|---|
| `codigo/docker-compose.yml` | 8 redes en lugar de 2, las redes de cada servicio y la consola de RabbitMQ sin publicar. **Único cambio que afecta la ejecución.** |
| `codigo/seguridad/verificar-segmentacion.sh` | Nuevo: matriz de 34 pruebas de conexión desde los contenedores reales. |
| `codigo/seguridad/verificar-flujo.sh` | Nuevo: compra completa por las entradas públicas. |
| `documentacion/arquitectura/vista-despliegue.*`, `vista-cc.*`, `descripcion-arquitectura.md` | Vistas actualizadas con zonas y límites de confianza. |
| `documentacion/requisitos-no-funcionales.md`, `README.md` | RNF-14 y la descripción del despliegue. |
| `documentacion/lab04-seguridad/` | Esta guía y las evidencias. |
| `recorrido lab 04/` | Recorrido interactivo de la solución. |

No cambió ninguna línea del código de los servicios ni de los front-ends.

### Proceso

1. **Inventario de conexiones.** Para cada contenedor anotamos con quién habla realmente, revisando las variables `*_URL` del `docker-compose.yml`:
   - `web` y `admin-desktop` → `api-gateway`
   - `api-gateway` → los 5 servicios
   - `orders-service` y `notifications-service` → `catalog-service`
   - 3 servicios → `message-broker`
   - cada servicio → su base de datos
   - `notifications-service` → Resend
2. **Una red por grupo de conexiones.** Cada grupo de la lista se convirtió en una red. Cada contenedor quedó solo en las redes de sus conexiones.
3. **Sin Internet por defecto.** Todas las redes privadas llevan `internal: true`. La única excepción es `egress`, solo para el Notifications Service.
4. **Menos puertos publicados.** Se quitó `15672:15672` del broker.
5. **Verificación.** Se ejecutan las mismas pruebas antes y después.

### Comandos

```bash
cd codigo

# Línea base: la versión anterior del despliegue (rama main del Prototipo 2)
git show main:codigo/docker-compose.yml > docker-compose.antes.yml
COMPOSE_FILE=docker-compose.antes.yml docker compose up -d --build
COMPOSE_FILE=docker-compose.antes.yml ./seguridad/verificar-segmentacion.sh   # muestra 15 diferencias
COMPOSE_FILE=docker-compose.antes.yml docker compose down -v
rm docker-compose.antes.yml

# Con la segmentación
docker compose up -d --build
./seguridad/verificar-segmentacion.sh     # 34 de 34 como se esperaba
./seguridad/verificar-flujo.sh            # compra completa
docker network ls --filter name=kanasta_  # las 8 redes
```

### Decisiones propias del proyecto

- **El API Gateway queda en `public` y `services`.** Es el único puente entre las dos zonas, como ya lo decía la vista C&C.
- **El API Gateway no entra a `messaging` ni a ninguna `data-*`.** Solo enruta HTTP; no necesita el broker ni las bases.
- **El Image Provider solo está en `services`.** Guarda las imágenes en un volumen, no en una base de datos, y no publica eventos. Es el contenedor más aislado porque es el que recibe archivos de fuera.
- **Se mantiene publicado el puerto 8000.** Kanasta Admin instalada con Python, sin contenedor, entra por ahí. Es la entrada controlada: el gateway autentica y revisa permisos.
- **La consola de RabbitMQ deja de publicarse.** Para revisar la cola se usa `docker compose exec message-broker rabbitmqctl list_queues`.
- **No se usa Kubernetes.** Kanasta se instala en el computador de cada tienda con Docker Compose. Docker aplica las redes `internal` directamente (no depende de un plugin de red como las *NetworkPolicy* de Kubernetes), y las pruebas lo confirman con el error `Network unreachable`.

---

## 6. Código y configuración relevante

**`codigo/docker-compose.yml`: declaración de las zonas**

```yaml
networks:
  public:
  services:
    internal: true
  messaging:
    internal: true
  data-catalog:
    internal: true
  data-accounts:
    internal: true
  data-orders:
    internal: true
  data-notifications:
    internal: true
  egress:
```

`internal: true` hace que Docker no le dé salida a Internet a esa red y que no se pueda publicar ningún puerto en ella.

**`codigo/docker-compose.yml`: cada contenedor solo en sus redes (extracto)**

```yaml
  api-gateway:
    ports:
      - "8000:8000"
    networks: [public, services]

  accounts-service:
    networks: [services, messaging, data-accounts]

  notifications-service:
    networks: [services, messaging, data-notifications, egress]

  image-provider:
    networks: [services]

  accounts-db:
    networks: [data-accounts]

  message-broker:
    image: rabbitmq:3-management
    networks: [messaging]        # antes: ports "15672:15672"
```

El cambio completo está en [evidencias/07-cambio-docker-compose.diff](evidencias/07-cambio-docker-compose.diff).

**`codigo/seguridad/verificar-segmentacion.sh`: la prueba se ejecuta desde el contenedor real**

```bash
# Tries a TCP connection from a container, by name and by every IP of the target
connects() {
  ...
  for target in $targets; do
    if docker compose exec -T "$from" sh -c "
      if command -v nc >/dev/null; then nc -z -w 3 $target $port;
      else python3 -c 'import socket,sys; socket.create_connection((sys.argv[1], int(sys.argv[2])), 3)' $target $port; fi
    " >/dev/null 2>&1; then
      return 0
    fi
  done
  return 1
}
```

Se prueba también **por IP**. Así un bloqueo no se confunde con un simple "no encuentra el nombre": el destino no se alcanza ni sabiendo su dirección.

**Secretos:** este cambio no agrega llaves ni contraseñas. Las credenciales de las bases (`kanasta`/`kanasta`) ya estaban en el Prototipo 2 y son solo para la instalación local. La API key de Resend se guarda desde Kanasta Admin en la base de datos y nunca en el repositorio.

---

## 7. Verificación y resultados

### Línea base (antes del cambio)

Resultado de `verificar-segmentacion.sh` con el `docker-compose.yml` anterior ([evidencia completa](evidencias/01-linea-base-pruebas.txt)):

```
[OK   ] web                    -> catalog-db:5432          esperado: bloqueado  obtenido: bloqueado
[OK   ] web                    -> catalog-service:8001     esperado: bloqueado  obtenido: bloqueado
[FALLA] api-gateway            -> catalog-db:5432          esperado: bloqueado  obtenido: permitido
[FALLA] api-gateway            -> accounts-db:5432         esperado: bloqueado  obtenido: permitido
[FALLA] api-gateway            -> orders-db:27017          esperado: bloqueado  obtenido: permitido
[FALLA] api-gateway            -> notifications-db:27017   esperado: bloqueado  obtenido: permitido
[FALLA] api-gateway            -> message-broker:5672      esperado: bloqueado  obtenido: permitido
[FALLA] image-provider         -> accounts-db:5432         esperado: bloqueado  obtenido: permitido
[FALLA] image-provider         -> message-broker:5672      esperado: bloqueado  obtenido: permitido
[FALLA] catalog-service        -> accounts-db:5432         esperado: bloqueado  obtenido: permitido
[FALLA] catalog-service        -> orders-db:27017          esperado: bloqueado  obtenido: permitido
[FALLA] orders-service         -> accounts-db:5432         esperado: bloqueado  obtenido: permitido
[FALLA] accounts-service       -> catalog-db:5432          esperado: bloqueado  obtenido: permitido
[FALLA] notifications-service  -> accounts-db:5432         esperado: bloqueado  obtenido: permitido
[FALLA] catalog-service        -> api.resend.com:443       esperado: bloqueado  obtenido: permitido
[FALLA] accounts-service       -> api.resend.com:443       esperado: bloqueado  obtenido: permitido
[FALLA] host                   -> localhost:15672          esperado: bloqueado  obtenido: permitido

Resultado: 19 pruebas como se esperaba, 15 con diferencias.
```

La separación entre front-ends y bases ya funcionaba (las dos primeras líneas). Lo que faltaba era separar el interior de la red `backend`.

**Impacto real de la exposición** ([evidencia](evidencias/02-linea-base-impacto.txt)). Desde la red `backend`, con las credenciales por defecto, cualquiera lee las sesiones activas, incluida la del administrador. La consola del broker responde a `guest`/`guest`:

```
$ docker run --rm --network kanasta_backend -e PGPASSWORD=kanasta postgres:16-alpine \
    psql -h accounts-db -U kanasta -d accounts -c "SELECT u.email, u.role, left(s.token, 8) AS token FROM sessions s JOIN users u ON u.id = s.user_id"
      email       | role  |  token
------------------+-------+----------
 admin@tienda.com | ADMIN | 3f4a64ed

$ curl -s -u guest:guest -o /dev/null -w "%{http_code}" http://localhost:15672/api/overview
200
```

(El token se recorta a 8 caracteres para no publicar una sesión completa.)

### Después del cambio

**Matriz de pruebas** ([evidencia completa](evidencias/03-despues-pruebas.txt)):

| # | Desde | Hacia | Esperado | Antes | Después |
|---|---|---|---|---|---|
| 1–7 | `web`, `admin-desktop` → `api-gateway`; `api-gateway` → 5 servicios | puertos 8000–8005 | permitido | ✅ permitido | ✅ permitido |
| 8–9 | `orders-service`, `notifications-service` | `catalog-service:8001` | permitido | ✅ | ✅ |
| 10–13 | cada servicio | su propia base de datos | permitido | ✅ | ✅ |
| 14–16 | Orders, Accounts, Notifications | `message-broker:5672` | permitido | ✅ | ✅ |
| 17 | `notifications-service` | `api.resend.com:443` | permitido | ✅ | ✅ |
| 18–19 | `web` | `catalog-db`, `catalog-service` | bloqueado | ✅ bloqueado | ✅ bloqueado |
| 20–24 | `api-gateway` | 4 bases de datos y el broker | bloqueado | ❌ permitido | ✅ bloqueado |
| 25–26 | `image-provider` | `accounts-db`, broker | bloqueado | ❌ permitido | ✅ bloqueado |
| 27–31 | un servicio | la base de **otro** servicio | bloqueado | ❌ permitido | ✅ bloqueado |
| 32–33 | `catalog-service`, `accounts-service` | Internet (`api.resend.com:443`) | bloqueado | ❌ permitido | ✅ bloqueado |
| 34 | computador anfitrión | consola RabbitMQ `:15672` | bloqueado | ❌ permitido | ✅ bloqueado |
| | | | **Total como se esperaba** | **19 / 34** | **34 / 34** |

```
Resultado: 34 pruebas como se esperaba, 0 con diferencias.
```

**El mismo ataque de la línea base, ahora** ([evidencia](evidencias/04-despues-impacto.txt)). Desde la red `services`, donde viven el gateway y el Image Provider, la base de cuentas no existe ni se alcanza por IP:

```
$ docker run --rm --network kanasta_services ... psql -h accounts-db ...
psql: error: could not translate host name "accounts-db" to address: Try again

$ docker run --rm --network kanasta_services ... psql -h 172.24.0.2 ...   # IP de accounts-db
psql: error: connection to server at "172.24.0.2", port 5432 failed: Network unreachable

$ curl -s -u guest:guest -o /dev/null -w "%{http_code}" http://localhost:15672/api/overview
000   (curl exit code 7: conexión rechazada)
```

**Prueba positiva: la tienda sigue funcionando** ([evidencia](evidencias/05-despues-flujo-compra.txt)):

```
Página de la tienda (GET http://localhost:8080/) HTTP 200
Catálogo por el gateway (GET /api/catalog/products) HTTP 200
Crear cuenta (POST /api/accounts/register)       HTTP 201
Agregar 1,5 kg de banano (GraphQL addToCart)     {"data":{"addToCart":{"total":4800,"estimated":true}}}
Confirmar pedido (GraphQL placeOrder)            {"data":{"placeOrder":{"id":"6b0c...8673","status":"PENDING","total":4800}}}
Correos procesados para prueba...@correo.com (asíncrono) ORDER_PLACED ACCOUNT_CREATED
```

El flujo recorre todas las zonas: `public` → `services` → `data-*` → `messaging` → Notifications Service. Las redes y los puertos publicados están en [evidencias/06-redes-y-puertos.txt](evidencias/06-redes-y-puertos.txt). Kanasta Admin también sigue entrando al gateway (prueba 2).

### Limitaciones

- **La segmentación no autentica a los servicios.** Dentro de la red `services`, un contenedor comprometido todavía puede llamar a otro servicio con encabezados de identidad falsos. Lo comprobamos: desde el `image-provider`, con `X-User-Role: ADMIN`, el Orders Service entrega todos los pedidos ([evidencia](evidencias/08-limitacion-zona-services.txt)). Los servicios confían en los encabezados que pone el gateway. La segmentación reduce **quién** puede llegar, pero no reemplaza la autenticación entre servicios.
- **Filtra por red, no por puerto.** Quien comparte red ve todos los puertos del otro. Por ejemplo, en `messaging` los servicios también alcanzan el puerto interno de administración de RabbitMQ.
- **Las credenciales por defecto siguen ahí** (`kanasta`/`kanasta`, `guest`/`guest`). Ahora solo las puede usar el servicio dueño, pero conviene cambiarlas.
- **Un solo servidor.** Quien tenga acceso a Docker en el computador de la tienda puede saltarse cualquier red. La segmentación protege entre contenedores, no contra el dueño del anfitrión.
- **`public` no es `internal`.** Kanasta Web y Kanasta Admin conservan salida a Internet, porque Docker no permite publicar puertos en una red `internal`.
- **Las pruebas son de conexión TCP.** Muestran que el camino está abierto o cerrado, no que la aplicación sea segura en todo lo demás.

---

## 8. Recomendaciones

1. **En Kubernetes, empezar con "negar todo".** Use una `NetworkPolicy` *default-deny* por namespace y luego permita cada camino por etiquetas (`app: catalog-service` → `app: catalog-db`). Confirme primero que el plugin de red la aplica (por ejemplo, Calico o Cilium): pruebe un camino prohibido con un pod temporal antes de dar la política por buena.
2. **En máquinas virtuales o en la nube, usar subredes privadas y grupos de seguridad.** Las bases van en una subred sin IP pública. Su grupo de seguridad acepta solo el grupo de seguridad de su servicio (no rangos de IP), y la salida a Internet pasa por un NAT solo para quien la necesite.
3. **Automatizar la matriz de pruebas.** Guarde la lista de caminos permitidos y prohibidos como un script y ejecútelo en CI después de levantar el sistema. Si alguien agrega una red "para depurar", la prueba falla antes de llegar a `main`.
4. **Sumar autenticación entre servicios.** La red no reemplaza la identidad. Con varios servicios internos, agregue mTLS o un token firmado por el gateway (por ejemplo, un JWT corto) y haga que cada servicio lo valide, en vez de confiar en encabezados solo porque llegan por la red interna.
5. **No publicar puertos de bases ni consolas "para revisar".** Use `docker compose exec` o `kubectl port-forward` temporal. Así la superficie expuesta queda solo en las entradas que el diseño define.
