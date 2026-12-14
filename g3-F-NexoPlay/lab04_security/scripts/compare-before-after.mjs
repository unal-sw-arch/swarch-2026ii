// Lab 4 — comparación antes/después con la MISMA carga contra un Gateway:
// 2 req/s legítimas desde 127.0.0.1 + 100 req/s abusivas desde 127.0.0.2 durante 10 s.
// Levanta un catálogo de prueba en :18088 y el Gateway indicado en :6767 (deben estar libres).
// Uso (Linux; macOS requiere `sudo ifconfig lo0 alias 127.0.0.2`):
//   node lab04_security/scripts/compare-before-after.mjs <carpeta api_gateway con node_modules> "<etiqueta>"
// La cabecera x-test-origin solo sirve para que el catálogo de prueba cuente quién llegó;
// el WAF no la usa (identifica por la IP TCP).
import http from "node:http";
import { spawn } from "node:child_process";
const [,, gatewayDir, label] = process.argv;
let upstream = { "127.0.0.1": 0, "127.0.0.2": 0 };
const catalog = http.createServer((req, res) => {
  // count by original client via a header the test client sets (only for counting, not for the WAF)
  const who = req.headers["x-test-origin"] || "?"; upstream[who] = (upstream[who] || 0) + 1;
  res.setHeader("content-type", "application/json"); res.end(JSON.stringify({ items: [] }));
}).listen(18088);
const env = { ...process.env, RECOMMENDATION_URL: "http://127.0.0.1:18088", AUTH_URL: "http://127.0.0.1:1",
  PROCESSING_URL: "http://127.0.0.1:1", INTERACTIONS_URL: "http://127.0.0.1:1", JWT_SECRET: "test-only", FRONTEND_ORIGIN: "http://localhost:8080" };
const gw = spawn("node", ["src/index.js"], { cwd: gatewayDir, env, stdio: ["ignore", "pipe", "pipe"] });
let logs = ""; gw.stdout.on("data", d => logs += d); gw.stderr.on("data", d => logs += d);
await new Promise(r => setTimeout(r, 1500));
const agent1 = new http.Agent({ keepAlive: true }), agent2 = new http.Agent({ keepAlive: true, maxSockets: 50 });
const stats = { legit: {}, attack: {} };
function hit(kind, addr, agent) {
  return new Promise(res => {
    const req = http.get({ host: "127.0.0.1", port: 6767, path: "/api/recommendations", localAddress: addr, agent,
      headers: { "x-test-origin": addr } }, r => { r.resume(); r.on("end", () => { stats[kind][r.statusCode] = (stats[kind][r.statusCode] || 0) + 1; res(); }); });
    req.on("error", e => { stats[kind][e.code] = (stats[kind][e.code] || 0) + 1; res(); });
  });
}
const p = []; const t0 = Date.now();
const iL = setInterval(() => p.push(hit("legit", "127.0.0.1", agent1)), 500);
const iA = setInterval(() => p.push(hit("attack", "127.0.0.2", agent2)), 10);
await new Promise(r => setTimeout(r, 10000)); clearInterval(iL); clearInterval(iA); await Promise.all(p);
gw.kill("SIGTERM"); catalog.close();
const alerts = logs.split("\n").filter(l => l.includes("WAF_ALERT")).length;
console.log(JSON.stringify({ label, durationMs: Date.now() - t0, legitimate: stats.legit, attacker: stats.attack,
  upstreamReceived: { legitimate: upstream["127.0.0.1"], attacker: upstream["127.0.0.2"] }, wafAlertsLogged: alerts }, null, 2));
process.exit(0);
