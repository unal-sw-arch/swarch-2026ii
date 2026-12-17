// Content of the tour. Each slide has steps; each step shows a card and moves the visual.
const PHASE = { antes: "Antes (1 réplica)", despues: "Después (balanceador + 3 réplicas)" };
const LEVELS = PERF.antes.map(r => r.users);

function chartBox(visual) {
  const box = document.createElement("div");
  box.className = "chart";
  visual.appendChild(box);
  return box;
}

const CHARTS = {
  security: visual => barChart(chartBox(visual), {
    title: "Caminos de red verificados con verificar-segmentacion.sh",
    max: 40,
    bars: [
      { label: "Prohibidos abiertos · antes", value: 15, color: "#d32f2f", suffix: " de 17" },
      { label: "Prohibidos abiertos · después", value: 0, color: "#2e7d32", suffix: " de 17" },
      { label: "Permitidos que funcionan · después", value: 17, color: "#2e7d32", suffix: " de 17" },
      { label: "Pruebas automáticas hoy", value: 40, color: "#1565c0", suffix: " de 40 correctas" },
      { label: "Puertos publicados", value: 3, color: "#455a64", suffix: " (8080, 6080, 8000)" },
    ],
  }),
  cpu: visual => barChart(chartBox(visual), {
    title: "CPU con 100 usuarios, línea base (100 % = un núcleo)",
    max: 120,
    bars: [
      { label: "Catalog Service (1 proceso)", value: 112, color: "#d32f2f", suffix: " %" },
      { label: "Catalog DB (PostgreSQL)", value: 21, color: "#90a4ae", suffix: " %" },
      { label: "API Gateway", value: 16, color: "#90a4ae", suffix: " %" },
    ],
  }),
  throughput: visual => lineChart(chartBox(visual), {
    title: "Throughput vs usuarios activos (mediana de 3 corridas)",
    labelFrom: 3, xs: LEVELS, xLabel: "usuarios activos (hilos de JMeter, eje no lineal)", yLabel: "peticiones exitosas por segundo",
    series: [
      { name: PHASE.antes, color: "#c62828", values: PERF.antes.map(r => r.throughput), format: v => Math.round(v) },
      { name: PHASE.despues, color: "#1f8a5b", values: PERF.despues.map(r => r.throughput), format: v => Math.round(v) },
    ],
  }),
  latency: visual => lineChart(chartBox(visual), {
    title: "Latencia p95 vs usuarios activos (mediana de 3 corridas)",
    labelFrom: 3, xs: LEVELS, xLabel: "usuarios activos (hilos de JMeter, eje no lineal)", yLabel: "p95 (ms)",
    series: [
      { name: PHASE.antes, color: "#c62828", values: PERF.antes.map(r => r.p95), format: v => Math.round(v) },
      { name: PHASE.despues, color: "#1f8a5b", values: PERF.despues.map(r => r.p95), format: v => Math.round(v) },
    ],
  }),
  failover: visual => failoverChart(chartBox(visual), FAILOVER),
  runs: visual => barChart(chartBox(visual), {
    title: "Segundos desde la falla hasta la primera escritura correcta",
    max: 20,
    bars: [
      { label: "Corrida 1", value: 9.97, color: "#6a1b9a", suffix: " s", decimals: 1 },
      { label: "Corrida 2", value: 10.22, color: "#6a1b9a", suffix: " s", decimals: 1 },
      { label: "Corrida 3", value: 7.3, color: "#6a1b9a", suffix: " s", decimals: 1 },
      { label: "Meta del escenario", value: 20, color: "#b0bec5", suffix: " s" },
    ],
  }),
};

const n = (value, label, suffix = "", decimals = 0) =>
  `<div class="num"><b data-count="${value}" data-suffix="${suffix}" data-decimals="${decimals}">0</b><span>${label}</span></div>`;

const SLIDES = [
  // ---------------------------------------------------------------- cover
  {
    layout: "cover", title: "Portada",
    cover: `<div class="cover">
      <div style="flex:1.15">
        <img src="img/logo.svg" style="width:360px" alt="Kanasta">
        <div class="kicker" style="color:#1f8a5b; margin-top:22px">Arquitectura de Software · 2026-II · Presentación final</div>
        <h1>De una tienda en línea a un sistema seguro, escalable y confiable</h1>
        <div class="team"><div>Rene Alejandro Barrero Gonzalez</div><div>Cristian Alejandro Sanabria Pinzon</div><div>Juan Mateo Rozo Torres</div><div>Daniel Esteban López Guaca</div></div>
      </div>
      <div style="flex:1"><img class="shot" src="img/web-catalogo.png" alt="Kanasta Web"></div></div>`,
    steps: [{ team: 4 }],
  },

  // ---------------------------------------------------------------- the system
  {
    section: "intro", kicker: "El sistema", title: "Kanasta: ventas a domicilio para tiendas de barrio",
    visual: { image: "img/web-catalogo.png" },
    steps: [
      { card: { type: "info", tag: "Qué es", title: "Una tienda en línea por cada tienda de barrio",
        html: "<p>Fruterías, carnicerías y tiendas de mercado venden a sus vecinos. Cada tienda instala su propia copia de Kanasta en un computador del local.</p>" } },
      { card: { type: "info", tag: "Cliente", title: "Kanasta Web",
        html: "<p>Busca productos, arma el carrito y pide a domicilio; paga al recibir. Venta <b>por peso o volumen</b> con aviso de valor aproximado.</p>" } },
      { image: "img/admin-pedidos.png", card: { type: "info", tag: "Tienda", title: "Kanasta Admin",
        html: "<p>Aplicación de escritorio para catálogo, pedidos, clientes y correos automáticos (cuenta, contraseña, recibo).</p>" } },
      { card: { type: "scen", tag: "En juego", title: "Tres atributos de calidad",
        html: "<ul><li><b>Seguridad:</b> datos personales y sesiones.</li><li><b>Rendimiento:</b> muchos vecinos a la misma hora.</li><li><b>Confiabilidad:</b> si el catálogo cae, nadie compra.</li></ul>" } },
    ],
  },

  // ---------------------------------------------------------------- journey
  {
    section: "intro", layout: "full", kicker: "Proceso de desarrollo", title: "Cómo evolucionó la arquitectura",
    visual: { journey: [
      { title: "Prototipo 1", color: "#1f8a5b", html: "<p>Sistema distribuido mínimo.</p><p>Web SSR (Node.js), catálogo (Python), pedidos (Node.js, GraphQL), imágenes.</p><p>PostgreSQL + MongoDB.</p><p class='big'>6</p><p>contenedores</p>" },
      { title: "Prototipo 2", color: "#1f8a5b", html: "<p>+ App de escritorio, API Gateway (Go), cuentas (Java), notificaciones asíncronas (Go + RabbitMQ).</p><p>4 lenguajes, 4 bases.</p><p class='big'>13</p><p>contenedores</p>" },
      { title: "Lab 4 · Seguridad", color: "#c62828", html: "<p>Taller de escenarios → <b>segmentación de red</b>.</p><p>9 redes aisladas, mínimo privilegio.</p><p class='big'>17/17</p><p>caminos prohibidos bloqueados</p>" },
      { title: "Lab 5 · Rendimiento", color: "#e65100", html: "<p>Taller de escenarios → <b>balanceador de carga</b>.</p><p>Nginx + 3 réplicas, medido con JMeter.</p><p class='big'>+72 %</p><p>throughput</p>" },
      { title: "Lab 6 · Confiabilidad", color: "#6a1b9a", html: "<p>Taller de escenarios → <b>Cluster Pattern</b> en Kubernetes y <b>Warm Spare</b> de la base.</p><p class='big'>&lt; 10 s</p><p>conmutación, 0 datos perdidos</p>" },
      { title: "", color: "#1f8a5b", html: "<p><b>Método en cada atributo:</b> escenario de calidad medible → patrón → implementación en el proyecto real → medición antes y después → análisis de beneficios y costos.</p>" },
    ] },
    steps: [{ milestone: 1 }, { milestone: 2 }, { milestone: 3 }, { milestone: 4 }, { milestone: 5 }, { milestone: 6 }],
  },

  // ---------------------------------------------------------------- prototype 1
  {
    section: "intro", kicker: "Proceso · Prototipo 1", title: "El punto de partida: un sistema distribuido mínimo",
    visual: { diagram: "p1" },
    steps: [
      { card: { type: "info", tag: "Vista C&C", title: "4 componentes lógicos y de presentación, 2 bases",
        html: "<p>Estilos cliente-servidor y por niveles; conectores REST y GraphQL; todo en contenedores.</p>" } },
      { focus: ["web"], card: { type: "info", tag: "Presentación", title: "Kanasta Web (Node.js, SSR)",
        html: "<p>Arma el HTML en el servidor y llama a los servicios.</p>" } },
      { focus: ["web", "catalog", "catalogdb"], card: { type: "info", tag: "Lógica + datos", title: "Catalog Service + PostgreSQL",
        html: "<p>Python (FastAPI): productos, categorías, búsqueda e inventario.</p>" } },
      { focus: ["orders", "ordersdb", "catalog"], card: { type: "info", tag: "Lógica + datos", title: "Orders Service + MongoDB",
        html: "<p>Node.js con GraphQL: carritos y pedidos; reserva existencias en el catálogo.</p>" } },
    ],
  },

  // ---------------------------------------------------------------- prototype 2
  {
    section: "intro", kicker: "Proceso · Prototipo 2", title: "El sistema completo: 13 contenedores, 4 lenguajes",
    visual: { diagram: "p2" },
    steps: [
      { focus: ["browser", "web", "admin"], card: { type: "info", tag: "Presentación", title: "Dos front-ends",
        html: "<p>Kanasta Web (SSR) para clientes y Kanasta Admin (PyQt5) para la tienda.</p>" } },
      { focus: ["web", "admin", "gateway"], card: { type: "info", tag: "Comunicación", title: "API Gateway (Go)",
        html: "<p>Entrada única: sesión, permisos y enrutamiento hacia los servicios.</p>" } },
      { focus: ["accounts", "accountsdb", "gateway"], card: { type: "info", tag: "Lógica", title: "Accounts Service (Java)",
        html: "<p>Cuentas, contraseñas y sesiones, con su propia base PostgreSQL.</p>" } },
      { focus: ["orders", "accounts", "broker", "notifications", "notificationsdb", "resend"], card: { type: "info", tag: "Asíncrono", title: "Notificaciones por eventos",
        html: "<p>Orders y Accounts publican eventos en RabbitMQ; Notifications (Go) envía los correos con Resend.</p>" } },
      { card: { type: "info", tag: "Resultado", title: "Base de los tres laboratorios",
        html: "<div class='nums'>" + n(13, "contenedores") + n(4, "lenguajes") + n(4, "bases de datos") + "</div>" } },
    ],
  },

  // ---------------------------------------------------------------- security: problem
  {
    section: "seg", kicker: "Atributo 1 · Seguridad · Problema", title: "Una red interna plana",
    visual: { diagram: "segAntes" },
    steps: [
      { focus: ["gateway", "images"], caption: "Puntos de entrada expuestos: API Gateway e Image Provider",
        card: { type: "scen", tag: "Escenario", title: "Un atacante controla un contenedor expuesto",
          html: "<p>El API Gateway recibe tráfico externo; el Image Provider recibe archivos subidos.</p>" } },
      { focus: ["cluster_back", "gateway", "catalogdb", "accountsdb", "ordersdb", "notificationsdb", "broker"],
        caption: "Todos los servicios y bases compartían la red backend",
        card: { type: "prob", tag: "Problema", title: "Desde ahí se alcanza todo",
          html: "<p>Las 4 bases de datos y el broker estaban en la misma red que el gateway.</p>" } },
      { focus: ["accountsdb", "broker"], caption: "Sesiones y cola de eventos alcanzables",
        card: { type: "prob", tag: "Impacto medido", title: "15 de 17 caminos prohibidos abiertos",
          html: "<p>Con credenciales por defecto se leían las <b>sesiones del administrador</b>; la consola de RabbitMQ aceptaba <code>guest/guest</code>.</p>" } },
    ],
  },

  // ---------------------------------------------------------------- security: pattern
  {
    section: "seg", kicker: "Atributo 1 · Seguridad · Patrón", title: "Segmentación de red",
    visual: { diagram: "segDespues" },
    steps: [
      { card: { type: "pat", tag: "Patrón", title: "Segmentación de red",
        html: "<p>Táctica: <b>limitar el acceso</b> con mínimo privilegio. 9 redes de Docker; cada contenedor solo en las que necesita.</p>" } },
      { focus: ["cluster_public", "web", "admin", "gateway"], caption: "Zona pública: los únicos 3 puertos publicados",
        card: { type: "pat", tag: "Zona pública", title: "Solo los front-ends y el gateway",
          html: "<p>Puertos 8080, 6080 y 8000. La consola del broker deja de publicarse.</p>" } },
      { focus: ["cluster_data_catalog", "cluster_data_accounts", "cluster_data_orders", "cluster_data_notifications",
                "catalog", "catalogdb", "orders", "ordersdb", "accounts", "accountsdb", "notifications", "notificationsdb"],
        caption: "Una red interna por base: solo su servicio dueño la alcanza",
        card: { type: "pat", tag: "Zona de datos", title: "Una red por base de datos",
          html: "<p>Cada servicio llega solo a su base; ninguna red de datos tiene salida a Internet.</p>" } },
      { focus: ["gateway", "accountsdb", "gateway->accountsdb", "catalog", "resend", "catalog->resend"],
        caption: "✗ Caminos bloqueados y probados",
        card: { type: "ben", tag: "Bloqueado", title: "Lo que antes era posible, ya no",
          html: "<p>Gateway → Accounts DB y Catalog → Internet: sin conexión en 3 s, ni por nombre ni por IP.</p>" } },
      { focus: ["notifications", "resend", "cluster_internet"], caption: "Única salida a Internet: los correos",
        card: { type: "ben", tag: "Salida", title: "Solo Notifications sale a Internet",
          html: "<p>Una red <code>egress</code> exclusiva para hablar con Resend.</p>" } },
    ],
  },

  // ---------------------------------------------------------------- security: results
  {
    section: "seg", kicker: "Atributo 1 · Seguridad · Beneficios y costos", title: "Lo que ganamos y lo que cuesta",
    visual: { chart: "security" },
    steps: [
      { chart: { visible: 2 }, card: { type: "ben", tag: "Beneficio", title: "De 15 caminos abiertos a 0",
        html: "<p>Los 17 caminos prohibidos del escenario quedaron bloqueados.</p>" } },
      { chart: { visible: 5 }, card: { type: "ben", tag: "Beneficio", title: "Nada legítimo se rompió",
        html: "<p>Los 17 caminos permitidos funcionan; el flujo de compra y los correos siguen. Hoy son 40 pruebas automáticas. Sin costo de rendimiento.</p>" } },
      { chart: { visible: 5 }, card: { type: "cost", tag: "Costo", title: "Más configuración que mantener",
        html: "<ul><li>Cada conexión nueva exige declarar su red.</li><li>Depurar es menos cómodo.</li><li>Filtra por red, no por puerto ni identidad; no cifra el tráfico interno.</li></ul>" } },
    ],
  },

  // ---------------------------------------------------------------- performance: problem
  {
    section: "perf", kicker: "Atributo 2 · Rendimiento y escalabilidad · Problema", title: "Un catálogo de un solo proceso",
    visual: { diagram: "perfAntes" },
    steps: [
      { focus: ["gateway", "catalog", "orders", "notifications"], caption: "Todo el sistema consulta al Catalog Service",
        card: { type: "scen", tag: "Escenario", title: "100 clientes navegando el catálogo",
          html: "<p>Meta con 100 usuarios: p95 ≤ 400 ms, error &lt; 1 %, throughput ≥ 1,5× la línea base.</p>" } },
      { focus: ["catalog", "catalogdb"], caption: "Un solo contenedor, un solo proceso de Python",
        card: { type: "prob", tag: "Problema", title: "El catálogo usa un solo núcleo",
          html: "<p>Es el servicio más consultado y sus consultas son las más costosas (<code>JOIN</code>, <code>AVG</code>).</p><p>Línea base con 100 usuarios: <b>p95 = 479 ms</b>, 266 req/s.</p>" } },
    ],
  },
  {
    section: "perf", kicker: "Atributo 2 · Rendimiento · Evidencia del cuello", title: "El catálogo se satura; el resto espera",
    visual: { chart: "cpu" },
    steps: [
      { chart: { visible: 1 }, card: { type: "prob", tag: "Medido", title: "110–115 % de CPU desde 10 usuarios",
        html: "<p>El proceso único del catálogo está al límite...</p>" } },
      { chart: { visible: 3 }, card: { type: "prob", tag: "Medido", title: "...mientras la base y el gateway tienen capacidad libre",
        html: "<p>El cuello de botella no es la base de datos: es el catálogo. Más copias del catálogo deberían ayudar.</p>" } },
    ],
  },

  // ---------------------------------------------------------------- performance: pattern
  {
    section: "perf", kicker: "Atributo 2 · Rendimiento · Patrón", title: "Balanceador de carga",
    visual: { diagram: "perfDespues" },
    steps: [
      { focus: ["cataloglb"], caption: "catalog-lb: Nginx 1.27",
        card: { type: "pat", tag: "Patrón", title: "Load Balancer",
          html: "<p>Táctica: <b>mantener múltiples copias del cómputo</b>. Nginx con <code>least_conn</code>, <code>max_fails=3</code> y reintentos.</p>" } },
      { focus: ["cluster_catalog_pool", "cataloglb", "catalog", "catalog2", "catalog3"], caption: "Red catalog-pool: nadie más llega a una réplica",
        card: { type: "pat", tag: "Réplicas", title: "3 réplicas idénticas y sin estado",
          html: "<p>En su propia red interna, para no romper la segmentación del Lab 4.</p>" } },
      { focus: ["catalog", "catalog2", "catalog3", "catalogdb"], caption: "Pool de 20 conexiones por réplica · max_connections 200",
        card: { type: "cost", tag: "Lección", title: "Más réplicas, más conexiones",
          html: "<p>Sin pool, 3 réplicas agotaron PostgreSQL (<code>too many clients</code>, hasta 27 % de errores). Se agregó un pool en las dos fases.</p>" } },
      { focus: ["gateway", "orders", "notifications", "cataloglb"], caption: "Solo cambia la variable CATALOG_URL",
        card: { type: "info", tag: "Integración", title: "Ningún otro servicio cambió su código",
          html: "<p>Gateway, Orders y Notifications apuntan a <code>catalog-lb</code>.</p>" } },
    ],
  },

  // ---------------------------------------------------------------- performance: results
  {
    section: "perf", kicker: "Atributo 2 · Rendimiento · Resultados", title: "Throughput: más trabajo atendido",
    visual: { chart: "throughput" },
    steps: [
      { chart: { visible: [PHASE.antes], labels: true }, card: { type: "info", tag: "Método", title: "JMeter, misma carga en las dos fases",
        html: "<p>7 niveles (1 a 500 usuarios), 3 corridas por nivel, ventana estable de 60 s, CPU separadas para JMeter.</p>" } },
      { chart: { visible: [PHASE.antes, PHASE.despues], labels: true }, card: { type: "ben", tag: "Beneficio", title: "+69 % a +72 % de throughput",
        html: "<div class='nums'>" + n(266, "req/s antes (100 u)") + n(457, "req/s después") + "</div>" } },
      { chart: { visible: [PHASE.antes, PHASE.despues], band: [10, 25] }, card: { type: "info", tag: "Rodilla", title: "Entre 10 y 25 usuarios en las dos fases",
        html: "<p>El balanceador no mueve la rodilla: sube la meseta 1,7 veces.</p>" } },
    ],
  },
  {
    section: "perf", kicker: "Atributo 2 · Rendimiento · Resultados", title: "Latencia p95: menos espera",
    visual: { chart: "latency" },
    steps: [
      { chart: { visible: [PHASE.antes], labels: true }, card: { type: "prob", tag: "Antes", title: "La espera crece con los usuarios",
        html: "<p>Con 100 usuarios, 479 ms: no cumple la meta de 400 ms.</p>" } },
      { chart: { visible: [PHASE.antes, PHASE.despues], labels: true }, card: { type: "ben", tag: "Beneficio", title: "−34 % a −39 % de p95",
        html: "<div class='nums'>" + n(309, "ms p95 con 100 u") + n(0, "errores en 42 corridas") + "</div>" } },
      { chart: { visible: [PHASE.antes, PHASE.despues] }, card: { type: "cost", tag: "Costo", title: "Nada es gratis",
        html: "<ul><li>Un salto más: con 1 usuario, −12 % de throughput.</li><li>Más memoria y conexiones; el balanceador es un punto único.</li><li>1,7× y no 3×: mismo servidor y una sola base.</li></ul>" } },
    ],
  },

  // ---------------------------------------------------------------- reliability: problem
  {
    section: "rel", kicker: "Atributo 3 · Confiabilidad · Problema", title: "Puntos únicos de falla",
    visual: { diagram: "cc" },
    steps: [
      { focus: ["cataloglb", "catalog", "catalog2", "catalog3"], caption: "Procesos que pueden caer",
        card: { type: "prob", tag: "Problema 1", title: "Un proceso del catálogo se cae",
          html: "<p>La tienda deja de mostrar productos si nadie lo reemplaza.</p>" } },
      { focus: ["catalog", "catalog2", "catalog3", "catalogdb"], caption: "Las 3 réplicas dependen de una sola base",
        card: { type: "prob", tag: "Problema 2", title: "La Catalog DB es única",
          html: "<p>Si su servidor se pierde, nadie ve productos, opina ni confirma pedidos. Más réplicas del servicio no ayudan.</p>" } },
      { card: { type: "scen", tag: "Escenarios (Taller 3)", title: "Dos fallas, dos metas medibles",
          html: "<ul><li>Cae un proceso: ≤ 1 % de peticiones fallidas, réplicas listas en ≤ 30 s.</li><li>Cae el servidor de la base: detección ≤ 10 s, primera escritura ≤ 20 s, <b>0 escrituras confirmadas perdidas</b>.</li></ul>" } },
    ],
  },

  // ---------------------------------------------------------------- reliability: part A
  {
    section: "rel", kicker: "Atributo 3 · Confiabilidad · Parte A", title: "Cluster Pattern en Kubernetes",
    visual: { diagram: "cluster" },
    steps: [
      { focus: ["cluster_cp", "api", "np"], caption: "kind: 1 plano de control + 3 nodos de trabajo",
        card: { type: "pat", tag: "Patrón", title: "Cluster Pattern (Activo/Activo)",
          html: "<p>Kubernetes mantiene el número deseado de Pods, los reparte en nodos y les da una dirección estable.</p>" } },
      { focus: ["deploy", "pod1", "pod2"], caption: "2 réplicas en nodos distintos, con sondas /health/ready y /health/live",
        card: { type: "pat", tag: "Deployment", title: "El Catalog Service real, 2 réplicas",
          html: "<p>Misma imagen del proyecto, recursos acotados y sondas de vida y disponibilidad.</p>" } },
      { focus: ["client", "np", "svc", "pod1", "pod2"], caption: "Service NodePort 30081: las dos réplicas atienden a la vez",
        card: { type: "info", tag: "Service", title: "Ruta estable para el cliente",
          html: "<p>El cliente no conoce los Pods: el Service reparte entre los que están listos.</p>" } },
      { focus: ["deploy", "pod1"], caption: "Se borra un Pod: el Deployment crea otro",
        card: { type: "ben", tag: "Autorreparación", title: "Pod borrado → 2 réplicas listas",
          html: "<div class='nums'>" + n(4.7, "segundos", " s", 1) + n(358, "peticiones del cliente") + n(0, "fallidas") + "</div>" } },
      { focus: ["deploy", "pod1", "pod2", "svc"], caption: "kubectl scale --replicas=4 y de vuelta a 2",
        card: { type: "ben", tag: "Escalamiento", title: "2 → 4 → 2 réplicas",
          html: "<div class='nums'>" + n(4.6, "a 4 réplicas", " s", 1) + n(1.4, "de vuelta a 2", " s", 1) + "</div>" } },
    ],
  },

  // ---------------------------------------------------------------- reliability: part B
  {
    section: "rel", kicker: "Atributo 3 · Confiabilidad · Parte B", title: "Redundancia pasiva (Warm Spare) de la Catalog DB",
    visual: { diagram: "warm" },
    steps: [
      { card: { type: "pat", tag: "Patrón", title: "Warm Spare: una réplica lista, pero sin clientes",
          html: "<p><i>Hot</i> exigiría dos bases escribiendo (conflictos de inventario); <i>Cold</i> tardaría minutos y perdería datos.</p>" } },
      { focus: ["shop", "cat", "dbsvc", "dba"], caption: "La base activa atiende todo el tráfico",
        card: { type: "info", tag: "Activa", title: "catalog-db-a en su propio nodo",
          html: "<p>El Service <code>catalog-db</code> solo selecciona el Pod con la etiqueta <code>active=true</code>.</p>" } },
      { focus: ["dba", "dbb"], caption: "Streaming replication: 0 bytes de retraso medidos",
        card: { type: "info", tag: "En espera", title: "La réplica copia cada cambio",
          html: "<div class='nums'>" + n(0, "bytes de retraso") + n(0, "conexiones de clientes") + n(39, "MiB de memoria") + "</div>" } },
      { focus: ["mon", "dba"], caption: "Ping/eco cada segundo; falla = 3 chequeos fallidos",
        card: { type: "pat", tag: "Detector", title: "Catalog DB Failover Monitor",
          html: "<p>Componente nuevo del proyecto que vigila la base activa.</p>" } },
      { focus: ["mon", "dbb", "api", "dbsvc"], caption: "1) aislar la caída  2) promover  3) mover la ruta",
        card: { type: "pat", tag: "Conmutación", title: "Aislar antes de promover",
          html: "<p>El StatefulSet de la base caída pasa a 0; <code>pg_promote()</code> en la réplica; la etiqueta pasa a ella. Si el nodo vuelve, no hay dos bases activas.</p>" } },
    ],
  },

  // ---------------------------------------------------------------- reliability: failover trace
  {
    section: "rel", kicker: "Atributo 3 · Confiabilidad · Prueba real", title: "Se apaga el servidor de la base activa",
    visual: { chart: "failover" },
    steps: [
      { chart: { until: -0.01 }, card: { type: "scen", tag: "Antes", title: "Un cliente lee y escribe cada 0,1 s",
          html: "<p>Cada punto es una petición: lecturas y opiniones nuevas (escrituras), todas correctas.</p>" } },
      { chart: { until: 8.8, marks: ["fault"] }, card: { type: "prob", tag: "Falla", title: "docker stop del nodo kanasta-worker3",
          html: "<p>Sin apagado ordenado. Las peticiones en curso esperan 3 s y fallan (puntos rojos).</p>" } },
      { chart: { until: 9.3, marks: ["fault", "failure_detected", "standby_promoted", "route_switched"] },
        card: { type: "pat", tag: "Monitor", title: "Detecta, aísla, promueve y mueve la ruta",
          html: "<div class='nums'>" + n(8.8, "detectada", " s", 1) + n(9.2, "promovida", " s", 1) + n(9.3, "ruta nueva", " s", 1) + "</div>" } },
      { chart: { until: 16, marks: ["fault", "failure_detected", "standby_promoted", "route_switched"] },
        card: { type: "ben", tag: "Recuperado", title: "El cliente vuelve a leer y escribir",
          html: "<div class='nums'>" + n(10, "primera escritura", " s", 0) + n(3, "peticiones fallidas") + n(0, "escrituras perdidas") + "</div>" } },
    ],
  },
  {
    section: "rel", kicker: "Atributo 3 · Confiabilidad · Beneficios y costos", title: "Tres corridas, las mismas conclusiones",
    visual: { chart: "runs" },
    steps: [
      { chart: { visible: 4 }, card: { type: "ben", tag: "Beneficio", title: "Las 4 metas se cumplen en las 3 corridas",
          html: "<div class='nums'>" + n(1454, "escrituras confirmadas") + n(0, "perdidas") + n(3, "fallidas como máximo") + "</div>" } },
      { chart: { visible: 4 }, card: { type: "cost", tag: "Costo", title: "Más piezas que operar",
          html: "<ul><li>El doble de disco y ≈ 40 MiB para la réplica ociosa; un monitor más.</li><li>Replicación asíncrona: con más carga podría perderse lo último confirmado.</li><li>Sin retorno automático: tras la conmutación no hay réplica hasta reconstruirla.</li></ul>" } },
    ],
  },

  // ---------------------------------------------------------------- synthesis
  {
    section: "intro", layout: "grid", kicker: "Síntesis", title: "Cada atributo: problema, patrón, beneficio y costo",
    steps: [
      { card: { type: "prob", tag: "Seguridad", title: "Segmentación de red",
          html: "<p><b>Problema:</b> red plana, un contenedor comprometido alcanza todas las bases.</p><p><b>Beneficio:</b> 17/17 caminos prohibidos bloqueados, sin costo de rendimiento.</p><p><b>Costo:</b> más configuración; filtra por red, no por identidad.</p>" } },
      { card: { type: "cost", tag: "Rendimiento", title: "Balanceador de carga",
          html: "<p><b>Problema:</b> catálogo de un solo proceso saturado.</p><p><b>Beneficio:</b> +72 % throughput, −35 % p95, 0 errores.</p><p><b>Costo:</b> un salto más, más recursos, balanceador único.</p>" } },
      { card: { type: "pat", tag: "Confiabilidad", title: "Cluster Pattern + Warm Spare",
          html: "<p><b>Problema:</b> procesos que caen y una base de datos única.</p><p><b>Beneficio:</b> 4,7 s de autorreparación; conmutación &lt; 10 s sin perder datos.</p><p><b>Costo:</b> doble almacenamiento, un monitor, sin retorno automático.</p>" } },
      { card: { type: "info", tag: "Interacciones", title: "Las decisiones se afectan entre sí",
          html: "<ul><li>Las réplicas del Lab 5 multiplicaron las conexiones a la base → hubo que agregar el pool.</li><li>El balanceador entró en su propia red para no romper la segmentación del Lab 4.</li><li>El Lab 6 protege justo el punto único que el Lab 5 dejó: la base de datos.</li></ul>" } },
      { card: { type: "info", tag: "Método", title: "Medir antes de cambiar",
          html: "<p>Cada patrón salió de una línea base medida: sesiones legibles, un núcleo saturado, una base sin respaldo.</p>" } },
      { card: { type: "info", tag: "Medida", title: "El cliente es la medida",
          html: "<p>Un Pod <i>Running</i> no prueba que se pueda comprar: contamos peticiones y escrituras reales.</p>" } },
    ],
  },

  // ---------------------------------------------------------------- closing
  {
    section: "intro", kicker: "Cierre", title: "Lo que sigue para Kanasta",
    visual: { image: "img/web-catalogo.png" },
    steps: [
      { card: { type: "info", tag: "Rendimiento", title: "Caché y más procesos por réplica",
          html: "<p>La lista de productos cambia poco y es lo más pedido.</p>" } },
      { card: { type: "info", tag: "Confiabilidad", title: "Una herramienta probada para la base",
          html: "<p>Patroni o CloudNativePG: elección de líder y retorno automático.</p>" } },
      { card: { type: "info", tag: "Seguridad", title: "TLS entre servicios y limitación en el gateway",
          html: "<p>Cifrar el tráfico interno y proteger contra picos.</p>" } },
      { card: { type: "info", tag: "Despliegue", title: "Todo Kanasta en Kubernetes",
          html: "<p class='thanks'>¡Gracias!</p>" } },
    ],
  },
];
