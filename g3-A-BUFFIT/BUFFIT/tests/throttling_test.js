import http from 'k6/http';
import { check, sleep } from 'k6';
import { Counter, Rate, Trend } from 'k6/metrics';

// Métricas personalizadas (separando 429 esperado de errores inesperados del servidor)
const ordersAccepted = new Counter('orders_accepted');
const orderAttempts = new Counter('order_attempts');
const ordersThrottledRetry = new Counter('orders_throttled_retry');
const ordersFinalError = new Counter('orders_final_error');

const throttled429Rate = new Rate('throttled_429_rate');   // % de intentos /crearOrden con HTTP 429
const serverErrorRate = new Rate('server_error_rate');     // % de fallos inesperados (5xx, 400, timeout), SIN 429
const orderErrorRate = new Rate('order_error_rate');       // % de órdenes no confirmadas tras reintentos

const orderReqDuration = new Trend('order_req_duration', true);         // Latencia por intento /crearOrden (ms)
const orderConfirmDuration = new Trend('order_confirm_duration', true); // Latencia total hasta confirmar (ms)

// Trata 2xx y 429 (control de admisión esperado) como respuestas HTTP válidas en http_req_failed
http.setResponseCallback(http.expectedStatuses({ min: 200, max: 299 }, 429));

// Parámetros configurables por variables de entorno (-e TARGET_VUS=50 -e RAMP_UP=20s -e STEADY_DURATION=1m ...)
const isSmoke = __ENV.SMOKE === 'true';
const targetVUs = __ENV.TARGET_VUS ? Number(__ENV.TARGET_VUS) : null;
const rampUp = __ENV.RAMP_UP || '20s';
const steadyDuration = __ENV.STEADY_DURATION || '1m';
const rampDown = __ENV.RAMP_DOWN || '10s';
const applyThresholds = __ENV.APPLY_THRESHOLDS !== 'false';

function buildStages() {
  if (isSmoke) {
    return [
      { duration: '30s', target: 20 },
      { duration: '1m', target: 20 },
      { duration: '15s', target: 0 },
    ];
  }
  if (targetVUs !== null && !Number.isNaN(targetVUs) && targetVUs > 0) {
    return [
      { duration: rampUp, target: targetVUs },
      { duration: steadyDuration, target: targetVUs },
      { duration: rampDown, target: 0 },
    ];
  }
  return [
    { duration: '2m', target: 50 },
    { duration: '2m', target: 150 },
    { duration: '2m', target: 250 },
    { duration: '20m', target: 250 },
    { duration: '1m', target: 0 },
  ];
}

export const options = {
  stages: buildStages(),
  thresholds: applyThresholds
    ? {
        server_error_rate: ['rate<0.01'],       // Menos del 1% de errores inesperados del servidor
        order_error_rate: ['rate<0.01'],        // Menos del 1% de órdenes fallidas tras reintentos
        order_confirm_duration: ['p(95)<3000'], // 95% de órdenes confirmadas en menos de 3s
      }
    : {},
};

const BASE_URL = __ENV.BASE_URL || 'http://localhost:8000';
const DINING_HALL = __ENV.DINING_HALL || 'Comedor Central';
const USER_COUNT = Number(__ENV.USER_COUNT || (targetVUs && targetVUs > 0 ? targetVUs : 250));
const MAX_RETRIES = Number(__ENV.MAX_RETRIES || 3);
const THINK_MIN = Number(__ENV.THINK_MIN || 0.5);
const THINK_MAX = Number(__ENV.THINK_MAX || 1.5);
const CYCLE_SLEEP_MIN = Number(__ENV.CYCLE_SLEEP_MIN || 1.0);
const CYCLE_SLEEP_MAX = Number(__ENV.CYCLE_SLEEP_MAX || 2.5);

// Caché a nivel de VU: cada usuario virtual inicia sesión solo una vez (y renueva si expira)
let cachedAuth = null;

function randomBetween(min, max) {
  return min + Math.random() * Math.max(0, max - min);
}

export default function () {
  const jsonHeaders = { 'Content-Type': 'application/json' };

  // 1. Iniciar sesión solo si este VU aún no tiene token (POST /users/login)
  if (!cachedAuth) {
    const userIndex = ((__VU - 1) % USER_COUNT) + 1;
    const email = `k6_est_${userIndex}@unal.edu.co`;
    const loginRes = http.post(
      `${BASE_URL}/users/login`,
      JSON.stringify({ email, password: 'Password123!' }),
      { headers: jsonHeaders, tags: { step: 'login' } }
    );

    if (!check(loginRes, { 'login 200': (r) => r.status === 200 })) {
      serverErrorRate.add(1);
      ordersFinalError.add(1);
      orderErrorRate.add(1);
      sleep(2);
      return;
    }

    const { token, user } = loginRes.json();
    cachedAuth = { token, user };
  }

  const authHeaders = {
    'Content-Type': 'application/json',
    Authorization: `Bearer ${cachedAuth.token}`,
  };

  // 2. Consultar el menú del comedor específico (GET /inventario/opciones) - sin throttling
  const menuRes = http.get(
    `${BASE_URL}/inventario/opciones?comedor=${encodeURIComponent(DINING_HALL)}`,
    {
      headers: authHeaders,
      tags: { step: 'menu' },
    }
  );

  // Si el JWT expiró (15 min), limpiar caché y reloguear en el siguiente ciclo sin contar como error
  if (menuRes.status === 401) {
    cachedAuth = null;
    sleep(0.5);
    return;
  }

  if (!check(menuRes, { 'menu 200': (r) => r.status === 200 })) {
    serverErrorRate.add(1);
    ordersFinalError.add(1);
    orderErrorRate.add(1);
    sleep(2);
    return;
  }

  let menu;
  try {
    menu = menuRes.json();
  } catch (_) {
    serverErrorRate.add(1);
    ordersFinalError.add(1);
    orderErrorRate.add(1);
    sleep(2);
    return;
  }

  if (!menu?.proteinas?.length || !menu?.carbohidratos?.length) {
    serverErrorRate.add(1);
    ordersFinalError.add(1);
    orderErrorRate.add(1);
    sleep(2);
    return;
  }

  sleep(randomBetween(THINK_MIN, THINK_MAX)); // simula tiempo eligiendo el plato

  // 3. Confirmar pedido replicando el reintento de OrderSummary.jsx
  const payload = JSON.stringify({
    user_id: String(cachedAuth.user.id),
    user_type: 'ESTUDIANTE',
    dining_hall: DINING_HALL,
    pickup_time_slot: '12:00 PM - 12:15 PM',
    items: [
      { product_name: menu.proteinas[0], category: 'proteinas', quantity: 1 },
      { product_name: menu.carbohidratos[0], category: 'carbohidratos', quantity: 1 },
    ],
  });

  const startMs = Date.now();
  let confirmed = false;
  let hadUnexpectedServerError = false;

  for (let attempt = 0; attempt <= MAX_RETRIES; attempt++) {
    orderAttempts.add(1);
    const orderRes = http.post(`${BASE_URL}/pedidos/crearOrden`, payload, {
      headers: authHeaders,
      tags: { step: 'crearOrden' },
    });
    orderReqDuration.add(orderRes.timings.duration);

    if (orderRes.status === 201) {
      throttled429Rate.add(0);
      serverErrorRate.add(0);
      orderConfirmDuration.add(Date.now() - startMs);
      ordersAccepted.add(1);
      orderErrorRate.add(0);
      confirmed = true;
      break;
    }

    // Si el JWT expiró durante la prueba larga, limpiar caché y reloguear sin contar como error
    if (orderRes.status === 401) {
      cachedAuth = null;
      return;
    }

    let body = {};
    try {
      body = orderRes.json();
    } catch (_) {}

    if (orderRes.status === 429) {
      throttled429Rate.add(1);
      serverErrorRate.add(0);
      ordersThrottledRetry.add(1);
      if (body.reason === 'global_capacity' && attempt < MAX_RETRIES) {
        const waitSec = Number(body.retry_after || 2);
        const jitterSec = 0.2 + Math.random() * 0.8;
        sleep(waitSec + jitterSec);
        continue;
      }
      break;
    }

    // Error inesperado (5xx, timeout status=0, 400)
    throttled429Rate.add(0);
    serverErrorRate.add(1);
    hadUnexpectedServerError = true;
    break;
  }

  if (!confirmed) {
    ordersFinalError.add(1);
    orderErrorRate.add(1);
    if (!hadUnexpectedServerError) {
      // Falló por agotar reintentos de 429, no por 5xx
      serverErrorRate.add(0);
    }
  }

  // 4. Consultar "Mis pedidos" (GET /pedidos/user/:id) - sin throttling
  const myOrdersRes = http.get(`${BASE_URL}/pedidos/user/${cachedAuth.user.id}`, {
    headers: authHeaders,
    tags: { step: 'my_orders' },
  });
  check(myOrdersRes, { 'mis pedidos 200': (r) => r.status === 200 });

  sleep(randomBetween(CYCLE_SLEEP_MIN, CYCLE_SLEEP_MAX));
}
