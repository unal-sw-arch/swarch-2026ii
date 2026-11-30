// Content of the Lab 04 tour: views, elements, tests and steps

const VIEWS = {
  antes: "Despliegue (antes)",
  despliegue: "Despliegue (después)",
  cc: "C&C con límites de confianza",
};

const DATA = ["catalogdb", "accountsdb", "ordersdb", "notificationsdb"];
const SERVICES = ["catalog", "orders", "accounts", "notifications", "images"];

// Docker Compose service name -> node name in the diagrams
const NODE = {
  web: "web", "admin-desktop": "admin", "api-gateway": "gateway",
  "catalog-service": "catalog", "orders-service": "orders", "accounts-service": "accounts",
  "notifications-service": "notifications", "image-provider": "images", "message-broker": "broker",
  "catalog-db": "catalogdb", "accounts-db": "accountsdb", "orders-db": "ordersdb", "notifications-db": "notificationsdb",
  "api.resend.com": "resend", "red de la tienda": "adminbrowser",
};

// Results of codigo/seguridad/verificar-segmentacion.sh before and after the change
const TESTS = [
  ["web", "api-gateway", 8000, "permitido", "permitido"],
  ["admin-desktop", "api-gateway", 8000, "permitido", "permitido"],
  ["api-gateway", "catalog-service", 8001, "permitido", "permitido"],
  ["api-gateway", "orders-service", 8002, "permitido", "permitido"],
  ["api-gateway", "image-provider", 8003, "permitido", "permitido"],
  ["api-gateway", "accounts-service", 8004, "permitido", "permitido"],
  ["api-gateway", "notifications-service", 8005, "permitido", "permitido"],
  ["orders-service", "catalog-service", 8001, "permitido", "permitido"],
  ["notifications-service", "catalog-service", 8001, "permitido", "permitido"],
  ["catalog-service", "catalog-db", 5432, "permitido", "permitido"],
  ["accounts-service", "accounts-db", 5432, "permitido", "permitido"],
  ["orders-service", "orders-db", 27017, "permitido", "permitido"],
  ["notifications-service", "notifications-db", 27017, "permitido", "permitido"],
  ["orders-service", "message-broker", 5672, "permitido", "permitido"],
  ["accounts-service", "message-broker", 5672, "permitido", "permitido"],
  ["notifications-service", "message-broker", 5672, "permitido", "permitido"],
  ["notifications-service", "api.resend.com", 443, "permitido", "permitido"],
  ["web", "catalog-db", 5432, "bloqueado", "bloqueado"],
  ["web", "catalog-service", 8001, "bloqueado", "bloqueado"],
  ["api-gateway", "catalog-db", 5432, "bloqueado", "permitido"],
  ["api-gateway", "accounts-db", 5432, "bloqueado", "permitido"],
  ["api-gateway", "orders-db", 27017, "bloqueado", "permitido"],
  ["api-gateway", "notifications-db", 27017, "bloqueado", "permitido"],
  ["api-gateway", "message-broker", 5672, "bloqueado", "permitido"],
  ["image-provider", "accounts-db", 5432, "bloqueado", "permitido"],
  ["image-provider", "message-broker", 5672, "bloqueado", "permitido"],
  ["catalog-service", "accounts-db", 5432, "bloqueado", "permitido"],
  ["catalog-service", "orders-db", 27017, "bloqueado", "permitido"],
  ["orders-service", "accounts-db", 5432, "bloqueado", "permitido"],
  ["accounts-service", "catalog-db", 5432, "bloqueado", "permitido"],
  ["notifications-service", "accounts-db", 5432, "bloqueado", "permitido"],
  ["catalog-service", "api.resend.com", 443, "bloqueado", "permitido"],
  ["accounts-service", "api.resend.com", 443, "bloqueado", "permitido"],
  ["red de la tienda", "message-broker", 15672, "bloqueado", "permitido"],
].map(([from, to, port, expected, before]) => ({ from, to, port, expected, before, after: expected }));

// Short description shown when an element of a diagram is clicked
const ELEMENTS = {
  browser: ["Navegador del cliente", "Entra solo por el puerto 8080 (Kanasta Web)."],
  adminbrowser: ["Navegador del administrador", "Entra a Kanasta Admin por el puerto 6080 (noVNC)."],
  adminnative: ["Kanasta Admin instalada con Python", "Entra por el puerto 8000 del API Gateway, la entrada controlada."],
  web: ["web", "Red: public. Solo habla con el API Gateway."],
  admin: ["admin-desktop", "Red: public. Solo habla con el API Gateway."],
  gateway: ["api-gateway", "Redes: public y services. Único puente entre la zona pública y los servicios. No alcanza bases de datos ni el broker."],
  catalog: ["catalog-service", "Redes: services y data-catalog."],
  orders: ["orders-service", "Redes: services, messaging y data-orders."],
  accounts: ["accounts-service", "Redes: services, messaging y data-accounts."],
  notifications: ["notifications-service", "Redes: services, messaging, data-notifications y egress (único con salida a Internet)."],
  images: ["image-provider", "Red: services. Recibe archivos subidos, por eso es el contenedor más aislado."],
  broker: ["message-broker", "Red: messaging. Su consola (15672) ya no se publica."],
  catalogdb: ["catalog-db", "Red: data-catalog. Solo la alcanza el Catalog Service."],
  accountsdb: ["accounts-db", "Red: data-accounts. Usuarios y sesiones; solo la alcanza el Accounts Service."],
  ordersdb: ["orders-db", "Red: data-orders. Solo la alcanza el Orders Service."],
  notificationsdb: ["notifications-db", "Red: data-notifications. Solo la alcanza el Notifications Service."],
  resend: ["Resend", "Servicio de correo en Internet. Solo el Notifications Service llega a él (red egress)."],
  legend: ["Convenciones", "Cómo leer el diagrama."],
};

const STEPS = [
  {
    group: "Inicio",
    num: "",
    title: "Laboratorio 4 en un minuto",
    view: "despliegue",
    nodes: [],
    html: `
      <p class="kicker">Laboratorio 4 · Seguridad</p>
      <h1>Segmentación de red en Kanasta</h1>
      <p>Kanasta es el sistema de ventas a domicilio para tiendas de barrio del equipo <b>3-C</b>: 13 contenedores con
         Docker Compose instalados en el computador de la tienda.</p>
      <p>Para este laboratorio integramos el patrón <b>Segmentación de red</b>: separamos los contenedores en zonas de red y
         cada uno queda conectado solo a las zonas que necesita.</p>
      <div class="score">
        <div class="before"><span class="muted">Pruebas como se esperaba, antes</span><b>19 / 34</b></div>
        <div class="after"><span class="muted">Pruebas como se esperaba, después</span><b>34 / 34</b></div>
      </div>
      <ul>
        <li>Solo cambió <code>codigo/docker-compose.yml</code>: ningún contenedor nuevo y ninguna línea de código de los servicios.</li>
        <li>La compra completa sigue funcionando: página, cuenta, carrito, pedido y correos.</li>
      </ul>
      <h2>Cómo usar este recorrido</h2>
      <p>Cada paso sigue el procedimiento del laboratorio. A la derecha, el diagrama resalta lo que se explica. En las tablas
         de pruebas, <b>haz clic en una fila</b> para ver ese camino en el diagrama. Usa las pestañas para comparar el despliegue
         de antes y el de después, y las flechas del teclado para avanzar.</p>
      <p>Integrantes: Rene Alejandro Barrero Gonzalez, Cristian Alejandro Sanabria Pinzon, Juan Mateo Rozo Torres y
         Daniel Esteban López Guaca.</p>`,
  },
  {
    group: "Procedimiento",
    num: "Paso 1",
    title: "Interacción protegida",
    view: "antes",
    nodes: ["gateway", "images", "broker", ...SERVICES, ...DATA],
    clusters: ["cluster_back"],
    html: `
      <p class="kicker">Paso 1 · Identificar la interacción protegida</p>
      <h1>Una red interna plana</h1>
      <p>En el Prototipo 2 había dos redes. La red <code>frontend</code> separaba bien a los front-ends de las bases. Pero la red
         <code>backend</code> era <b>plana</b>: el API Gateway, los 5 servicios, el broker y las 4 bases estaban juntos.</p>
      <table>
        <tr><th>Exposición</th><th>Por qué importa</th></tr>
        <tr><td>El API Gateway alcanzaba las 4 bases y el broker.</td><td>Es el contenedor que recibe tráfico de fuera. Si se compromete, tiene acceso a todo.</td></tr>
        <tr><td>Cada servicio alcanzaba la base de los demás.</td><td>La regla <i>base de datos por servicio</i> solo existía en el diseño.</td></tr>
        <tr><td>Todos los contenedores tenían salida a Internet.</td><td>Un contenedor comprometido podía sacar datos de la tienda.</td></tr>
        <tr><td>Consola de RabbitMQ publicada (15672, <code>guest</code>/<code>guest</code>).</td><td>Desde la red de la tienda se podían ver y publicar mensajes de correo.</td></tr>
      </table>
      <p>Lo protegido: <b>la conexión de cada servicio con su base de datos</b>, la cola de correos y la salida a Internet.</p>`,
  },
  {
    group: "Procedimiento",
    num: "Paso 2",
    title: "Escenario de calidad",
    view: "antes",
    nodes: ["gateway", "images", "accountsdb", "broker", "resend"],
    html: `
      <p class="kicker">Paso 2 · Escenario medible</p>
      <h1>Escenario de seguridad</h1>
      <table>
        <tr><th>Elemento</th><th>Escenario</th></tr>
        <tr><td><b>Fuente</b></td><td>Un atacante que controla un contenedor de la zona de servicios: el <code>api-gateway</code>, expuesto, o el <code>image-provider</code>, que recibe archivos.</td></tr>
        <tr><td><b>Estímulo</b></td><td>Intenta conectarse directo a las bases de datos (sobre todo <code>accounts-db</code>, con usuarios y sesiones) y al broker, y sacar datos a Internet. Desde la red de la tienda, alguien intenta entrar a la consola del broker.</td></tr>
        <tr><td><b>Artefacto</b></td><td>Las 4 bases de datos, el <code>message-broker</code> y la salida a Internet del servidor.</td></tr>
        <tr><td><b>Entorno</b></td><td>Operación normal, con los 13 contenedores corriendo.</td></tr>
        <tr><td><b>Respuesta</b></td><td>La red rechaza toda conexión fuera de la lista de caminos permitidos; los flujos legítimos siguen funcionando.</td></tr>
        <tr><td><b>Medida</b></td><td>• <b>17/17</b> caminos prohibidos sin conexión en 3 s (por nombre y por IP).<br>• <b>17/17</b> caminos permitidos conectan.<br>• Compra completa con HTTP 200/201 y 2 eventos de correo.<br>• Solo 3 puertos publicados.</td></tr>
      </table>`,
  },
  {
    group: "Procedimiento",
    num: "Patrón",
    title: "Por qué segmentación de red",
    view: "despliegue",
    nodes: [],
    html: `
      <p class="kicker">Elección del patrón</p>
      <h1>El más simple que ataca el riesgo medido</h1>
      <table>
        <tr><th>Patrón</th><th>Qué habría exigido</th><th>¿Quita la red plana?</th></tr>
        <tr><td><b>Segmentación de red</b></td><td>Cambiar solo <code>docker-compose.yml</code>. Sin contenedores, código ni certificados nuevos.</td><td class="ok">Sí</td></tr>
        <tr><td>Canal seguro (TLS)</td><td>Certificados y confianza en clientes de Go, Node.js, Python y Java; manejo de llaves.</td><td class="bad">No</td></tr>
        <tr><td>Proxy inverso</td><td>Ya lo cumple el API Gateway; Nginx solo agrega un salto.</td><td class="bad">No</td></tr>
        <tr><td>WAF</td><td>Un contenedor nuevo, reglas y falsos positivos con GraphQL.</td><td class="bad">No</td></tr>
      </table>
      <p><b>Táctica:</b> limitar el acceso y limitar la exposición (resistir ataques). La red hace cumplir tres reglas que antes
         solo estaban en el diseño:</p>
      <ul>
        <li>Los front-ends solo hablan con el gateway.</li>
        <li>Cada base de datos tiene un único dueño.</li>
        <li>Solo los correos salen a Internet.</li>
      </ul>`,
  },
  {
    group: "Procedimiento",
    num: "Paso 3",
    title: "Línea base",
    view: "antes",
    nodes: [],
    html: `
      <p class="kicker">Paso 3 · Línea base (antes del cambio)</p>
      <h1>15 caminos abiertos que no deberían estarlo</h1>
      <p>Script <code>codigo/seguridad/verificar-segmentacion.sh</code>: abre una conexión TCP <b>desde dentro de cada contenedor real</b>,
         por nombre y por IP. Haz clic en una fila para verla en el diagrama.</p>
      <div data-tests="bloqueado" data-view="antes"></div>
      <h2>Impacto real</h2>
      <p>Cualquier contenedor de la red <code>backend</code>, con las credenciales por defecto, leía las sesiones activas:</p>
      <pre><code>$ docker run --rm --network kanasta_backend ... psql -h accounts-db ...
      email       | role  |  token
------------------+-------+----------
 admin@tienda.com | ADMIN | 3f4a64ed

$ curl -u guest:guest http://localhost:15672/api/overview   → 200</code></pre>`,
  },
  {
    group: "Procedimiento",
    num: "Paso 4",
    title: "Implementación",
    view: "despliegue",
    nodes: [],
    html: `
      <p class="kicker">Paso 4 · Implementar el patrón</p>
      <h1>Ocho redes, cada contenedor en las suyas</h1>
      <p>Haz clic en una zona para resaltarla en el diagrama.</p>
      <table>
        <tr><th>Red</th><th>Tipo</th><th>Contenedores</th></tr>
        <tr data-nodes="" data-zones="cluster_public" data-view="despliegue"><td><code>public</code></td><td>puertos publicados</td><td>web, admin-desktop, api-gateway</td></tr>
        <tr data-nodes="" data-zones="cluster_services" data-view="despliegue"><td><code>services</code></td><td>internal</td><td>api-gateway y los 5 servicios</td></tr>
        <tr data-nodes="" data-zones="cluster_messaging" data-view="despliegue"><td><code>messaging</code></td><td>internal</td><td>broker, orders, accounts, notifications</td></tr>
        <tr data-nodes="" data-zones="cluster_data_catalog,cluster_data_accounts,cluster_data_orders,cluster_data_notifications" data-view="despliegue"><td><code>data-*</code> (4)</td><td>internal</td><td>cada base con su servicio dueño</td></tr>
        <tr data-nodes="notifications,resend" data-view="despliegue"><td><code>egress</code></td><td>con Internet</td><td>solo notifications-service</td></tr>
      </table>
      <p class="file">codigo/docker-compose.yml</p>
      <pre><code>networks:
  public:
  services:
    internal: true
  messaging:
    internal: true
  data-accounts:
    internal: true
  ...
  egress:

  api-gateway:
    networks: [public, services]
  accounts-service:
    networks: [services, messaging, data-accounts]
  accounts-db:
    networks: [data-accounts]
  message-broker:
    networks: [messaging]     # sin "15672:15672"</code></pre>
      <p><code>internal: true</code> quita la salida a Internet y el acceso desde fuera del servidor. Docker aplica la regla
         directamente; no depende de un plugin de red.</p>`,
  },
  {
    group: "Procedimiento",
    num: "Paso 5",
    title: "Vista C&C",
    view: "cc",
    nodes: [],
    clusters: ["cluster_zone_public", "cluster_zone_private"],
    html: `
      <p class="kicker">Paso 5 · Vista arquitectónica</p>
      <h1>Límites de confianza en la vista C&amp;C</h1>
      <p>Los componentes y conectores <b>no cambian</b>: el patrón no agrega piezas. La vista marca con línea punteada:</p>
      <ul>
        <li><b>Zona pública:</b> Kanasta Web, Kanasta Admin y API Gateway, los únicos con puertos publicados.</li>
        <li><b>Zona privada:</b> servicios, broker y bases de datos, en redes <code>internal</code>.</li>
      </ul>
      <p>Solo cruzan el límite los conectores del API Gateway hacia los servicios y el conector REST (HTTPS) del
         Notifications Service hacia Resend. La vista de despliegue muestra el detalle de cada red.</p>`,
  },
  {
    group: "Procedimiento",
    num: "Paso 6",
    title: "Pruebas: caminos permitidos",
    view: "despliegue",
    nodes: [],
    html: `
      <p class="kicker">Paso 6 · Comportamiento deseado</p>
      <h1>17 de 17 caminos legítimos siguen abiertos</h1>
      <p>Haz clic en una fila para ver el camino en el diagrama.</p>
      <div data-tests="permitido"></div>`,
  },
  {
    group: "Procedimiento",
    num: "Paso 6",
    title: "Pruebas: caminos bloqueados",
    view: "despliegue",
    nodes: ["gateway", "accountsdb", "catalog", "resend"],
    html: `
      <p class="kicker">Paso 6 · Comportamiento no deseado</p>
      <h1>17 de 17 caminos prohibidos quedan cerrados</h1>
      <div class="score">
        <div class="before"><span class="muted">Antes</span><b>2 / 17</b></div>
        <div class="after"><span class="muted">Después</span><b>17 / 17</b></div>
      </div>
      <div data-tests="bloqueado"></div>
      <h2>El ataque de la línea base, ahora</h2>
      <pre><code>$ docker run --rm --network kanasta_services ... psql -h accounts-db ...
psql: error: could not translate host name "accounts-db" to address

$ ... psql -h 172.24.0.2 ...        # IP de accounts-db
psql: error: connection to server at "172.24.0.2", port 5432 failed: Network unreachable

$ curl -u guest:guest http://localhost:15672/api/overview   → conexión rechazada</code></pre>`,
  },
  {
    group: "Procedimiento",
    num: "Paso 6",
    title: "La tienda sigue funcionando",
    view: "despliegue",
    nodes: ["browser", "web", "gateway", "catalog", "catalogdb", "accounts", "accountsdb", "orders", "ordersdb", "broker", "notifications", "notificationsdb"],
    html: `
      <p class="kicker">Paso 6 · Prueba positiva</p>
      <h1>Una compra completa atraviesa todas las zonas</h1>
      <p class="file">codigo/seguridad/verificar-flujo.sh</p>
      <pre><code>Página de la tienda (GET :8080/)                HTTP 200
Catálogo por el gateway                         HTTP 200
Crear cuenta (POST /api/accounts/register)      HTTP 201
Agregar 1,5 kg de banano (addToCart)            total 4800, estimated true
Confirmar pedido (placeOrder)                   status PENDING
Correos procesados (asíncrono)                  ORDER_PLACED ACCOUNT_CREATED</code></pre>
      <ol class="flow">
        <li><code>public</code>: el navegador entra a Kanasta Web y esta llama al API Gateway.</li>
        <li><code>services</code>: el gateway llama a Accounts, Catalog y Orders.</li>
        <li><code>data-*</code>: cada servicio usa su propia base.</li>
        <li><code>messaging</code>: Accounts y Orders publican eventos; Notifications los consume.</li>
      </ol>`,
  },
  {
    group: "Procedimiento",
    num: "Paso 7",
    title: "Decisiones y limitaciones",
    view: "despliegue",
    nodes: ["gateway", "images", "orders"],
    html: `
      <p class="kicker">Paso 7 · Documentar el cambio</p>
      <h1>Decisiones, ventajas y límites</h1>
      <h2>Decisiones del proyecto</h2>
      <ul>
        <li>El API Gateway es el único puente entre <code>public</code> y <code>services</code>. No entra a <code>messaging</code> ni a <code>data-*</code>.</li>
        <li>El Image Provider, que recibe archivos de fuera, solo está en <code>services</code>.</li>
        <li>El puerto 8000 sigue publicado: lo usa Kanasta Admin instalada con Python, y el gateway autentica.</li>
        <li>La consola de RabbitMQ se reemplaza por <code>docker compose exec message-broker rabbitmqctl list_queues</code>.</li>
      </ul>
      <h2>Ventajas y desventajas</h2>
      <ul>
        <li>➕ Sin costo en ejecución, sin piezas nuevas y con las reglas en un solo archivo.</li>
        <li>➖ Cada conexión nueva necesita su red; por eso las pruebas están automatizadas.</li>
      </ul>
      <h2>Limitaciones</h2>
      <ul>
        <li><b>No autentica a los servicios.</b> Lo comprobamos: desde el <code>image-provider</code>, con el encabezado falso
            <code>X-User-Role: ADMIN</code>, el Orders Service entrega todos los pedidos.</li>
        <li>Filtra por red, no por puerto: quien comparte red ve todos los puertos del otro.</li>
        <li>Las credenciales por defecto siguen ahí; ahora solo las alcanza el servicio dueño.</li>
        <li>Quien controle Docker en el servidor puede saltarse las redes.</li>
      </ul>`,
  },
  {
    group: "Cierre",
    num: "",
    title: "Recomendaciones",
    view: "despliegue",
    nodes: [],
    html: `
      <p class="kicker">Recomendaciones</p>
      <h1>Para equipos con otra tecnología</h1>
      <ol class="flow">
        <li><b>Kubernetes:</b> <code>NetworkPolicy</code> que niega todo por defecto, más una regla por cada camino. Antes de confiar en ella,
            confirme que el plugin de red la aplica (Calico, Cilium) con un camino prohibido de prueba.</li>
        <li><b>Nube o máquinas virtuales:</b> bases en subredes privadas sin IP pública, con grupos de seguridad que solo acepten el grupo de su servicio.</li>
        <li><b>Automatizar la matriz de pruebas</b> en CI, para que nadie abra un camino "para depurar" sin que se note.</li>
        <li><b>Agregar autenticación entre servicios</b> (mTLS o un token firmado por el gateway). La red reduce quién llega, pero no dice quién es.</li>
        <li><b>No publicar puertos de bases ni consolas:</b> usar <code>docker compose exec</code> o <code>kubectl port-forward</code> temporal.</li>
      </ol>`,
  },
  {
    group: "Cierre",
    num: "",
    title: "Resumen",
    view: "despliegue",
    nodes: [],
    html: `
      <p class="kicker">Resumen</p>
      <h1>Lista de verificación</h1>
      <table class="checklist">
        <tr><th>Requisito del laboratorio</th><th>En Kanasta</th><th></th></tr>
        <tr><td>Un patrón integrado al proyecto real</td><td>Segmentación de red en <code>docker-compose.yml</code></td><td>✔</td></tr>
        <tr><td>Escenario de seis partes con medida</td><td>34 pruebas de conexión + compra completa</td><td>✔</td></tr>
        <tr><td>Vista C&amp;C o de despliegue actualizada</td><td>Despliegue con zonas y C&amp;C con límites de confianza</td><td>✔</td></tr>
        <tr><td>Línea base</td><td>19/34 antes (15 caminos abiertos)</td><td>✔</td></tr>
        <tr><td>Prueba legítima y prueba del ataque</td><td>17/17 permitidos, 17/17 bloqueados, compra OK</td><td>✔</td></tr>
        <tr><td>Guía técnica (README) con las 8 secciones</td><td><code>documentacion/lab04-seguridad/README.md</code></td><td>✔</td></tr>
        <tr><td>Sin secretos en el repositorio</td><td>El cambio no agrega llaves ni contraseñas</td><td>✔</td></tr>
      </table>
      <p>Para repetir las pruebas:</p>
      <pre><code>cd codigo
docker compose up -d --build
./seguridad/verificar-segmentacion.sh
./seguridad/verificar-flujo.sh</code></pre>`,
  },
];
