import test from "node:test";
import assert from "node:assert/strict";
import http from "node:http";
import jwt from "jsonwebtoken";
import { createGateway } from "./app.js";
import { request, listen, close } from "../scripts/http.js";
import { runScenario } from "../scripts/scenario.js";

test("real HTTP traffic is filtered before proxying; authentication, CORS and metrics remain intact", async () => {
  const upstreamCalls = [];
  const logs = [];
  const upstream = http.createServer((req, res) => {
    upstreamCalls.push({ path: req.url, userId: req.headers["x-user-id"] });
    res.writeHead(200, { "Content-Type": "application/json" });
    res.end(JSON.stringify({ items: ["video"] }));
  });
  const upstreamUrl = await listen(upstream);
  const secret = "test-only-signing-secret";
  const gateway = createGateway({
    env: { JWT_SECRET: secret, AUTH_URL: upstreamUrl, PROCESSING_URL: upstreamUrl, INTERACTIONS_URL: upstreamUrl, RECOMMENDATION_URL: upstreamUrl, FRONTEND_ORIGIN: "http://frontend.test" },
    logger: { log: (line) => logs.push(JSON.parse(line)), warn: (line) => logs.push(JSON.parse(line)), error: (line) => logs.push(JSON.parse(line)) },
    rateLimit: { maxRequests: 4, windowMs: 10_000, blockMs: 10_000 },
  });
  const server = http.createServer(gateway.app);
  try {
    const url = await listen(server);
    const headers = { Origin: "http://frontend.test" };
    assert.equal((await request(`${url}/api/videos`, { headers })).statusCode, 401);
    const token = jwt.sign({ sub: "00000000-0000-4000-8000-000000000001", role: "user" }, secret, { expiresIn: "1h" });
    assert.equal((await request(`${url}/api/videos?code=must-not-be-logged`, { headers: { ...headers, Authorization: `Bearer ${token}`, "x-user-id": "forged-user" } })).statusCode, 200);
    assert.equal(upstreamCalls[0].userId, "00000000-0000-4000-8000-000000000001");
    assert.equal((await request(`${url}/api/recommendations`, { headers: { "x-user-id": "forged-user" } })).statusCode, 200);
    assert.equal(upstreamCalls[1].userId, undefined);
    assert.equal((await request(`${url}/api/recommendations`, { method: "OPTIONS", headers: { ...headers, "Access-Control-Request-Method": "GET" } })).statusCode, 204);
    const rejected = await request(`${url}/api/recommendations`, { headers: { ...headers, "x-forwarded-for": "192.0.2.99" } });
    assert.equal(rejected.statusCode, 429);
    assert.equal(rejected.headers["retry-after"], "10");
    assert.equal(rejected.headers["access-control-allow-origin"], "http://frontend.test");
    assert.equal(upstreamCalls.length, 2);
    const legitimate = await request(`${url}/api/recommendations`, { localAddress: "127.0.0.2" });
    assert.equal(legitimate.statusCode, 200);
    assert.deepEqual(legitimate.json.items, ["video"]);
    assert.equal(gateway.snapshot().requests.rateLimited, 1);
    assert.equal(gateway.snapshot().requests.errors, 1);
    assert.equal(logs.filter((e) => e.event === "WAF_ALERT").length, 1);
    assert.ok(!JSON.stringify(logs).includes("must-not-be-logged"));
    assert.ok(!JSON.stringify(logs).includes(token));
  } finally {
    gateway.monitor.stop();
    await close(server);
    await close(upstream);
  }
});

test("invalid WAF configuration prevents Gateway startup", () => {
  assert.throws(() => createGateway({ env: { RATE_LIMIT_WINDOW_MS: "0" } }), /RATE_LIMIT_WINDOW_MS/);
});

test("Studio and viewer origins can manage videos through the same authenticated gateway", async () => {
  const calls = [];
  const upstream = http.createServer((req, res) => {
    calls.push({ path: req.url, method: req.method, userId: req.headers["x-user-id"] });
    res.writeHead(200, { "Content-Type": "application/json" });
    res.end(JSON.stringify({ items: [] }));
  });
  const upstreamUrl = await listen(upstream);
  const secret = "studio-gateway-test-secret";
  const gateway = createGateway({
    env: { JWT_SECRET: secret, PROCESSING_URL: upstreamUrl, AUTH_URL: upstreamUrl, INTERACTIONS_URL: upstreamUrl, RECOMMENDATION_URL: upstreamUrl, FRONTEND_ORIGIN: "http://localhost:8080", STUDIO_ORIGIN: "http://localhost:8083" },
    logger: { log() {}, warn() {}, error() {} },
  });
  const server = http.createServer(gateway.app);
  try {
    const url = await listen(server);
    const token = jwt.sign({ sub: "00000000-0000-4000-8000-000000000001", role: "user" }, secret, { expiresIn: "1h" });
    for (const origin of ["http://localhost:8080", "http://localhost:8083"]) {
      const preflight = await request(`${url}/api/videos`, { method: "OPTIONS", headers: { Origin: origin, "Access-Control-Request-Method": "GET", "Access-Control-Request-Headers": "authorization" } });
      assert.equal(preflight.statusCode, 204);
      assert.equal(preflight.headers["access-control-allow-origin"], origin);
      const response = await request(`${url}/api/videos?status=FAILED&limit=20`, { headers: { Origin: origin, Authorization: `Bearer ${token}`, "x-user-id": "forged" } });
      assert.equal(response.statusCode, 200);
      assert.equal(response.headers["access-control-allow-origin"], origin);
      assert.deepEqual(calls.at(-1), { path: "/videos?status=FAILED&limit=20", method: "GET", userId: "00000000-0000-4000-8000-000000000001" });
    }
    const edit = await request(`${url}/api/videos/video-id/metadata`, { method: "PUT", headers: { Origin: "http://localhost:8083", Authorization: `Bearer ${token}` } });
    assert.equal(edit.statusCode, 200);
    assert.equal(calls.at(-1).path, "/videos/video-id/metadata");
    const untrusted = await request(`${url}/api/videos`, { headers: { Origin: "http://untrusted.test", Authorization: `Bearer ${token}` } });
    assert.equal(untrusted.headers["access-control-allow-origin"], undefined);
    assert.equal((await request(`${url}/api/videos`, { headers: { Origin: "http://localhost:8083" } })).statusCode, 401);
  } finally {
    gateway.monitor.stop(); await close(server); await close(upstream);
  }
});

test("the deployment validator obtains metrics over HTTP and checks concurrent business responses", async () => {
  const upstream = http.createServer((req, res) => {
    res.writeHead(200, { "Content-Type": "application/json" });
    res.end(JSON.stringify({ items: [] }));
  });
  const upstreamUrl = await listen(upstream);
  const gateway = createGateway({
    env: { AUTH_URL: upstreamUrl, PROCESSING_URL: upstreamUrl, INTERACTIONS_URL: upstreamUrl, RECOMMENDATION_URL: upstreamUrl },
    logger: { log() {}, warn() {}, error() {} },
    rateLimit: { windowMs: 1000, blockMs: 1000, maxRequests: 10 },
    resources: { sampleMs: 100 },
  });
  const server = http.createServer(gateway.app);
  try {
    const url = await listen(server);
    gateway.monitor.start();
    const getSnapshot = async () => {
      const response = await request(`${url}/health`, { localAddress: "127.0.0.3" });
      assert.equal(response.statusCode, 200);
      return response.json;
    };
    const report = await runScenario({ target: `${url}/api/recommendations`, durationMs: 1000, legitimateRps: 2, attackRps: 50, legitimateAddress: "127.0.0.1", attackAddress: "127.0.0.2", latencyBudgetMs: 1000, timeoutMs: 3000 }, getSnapshot);
    assert.equal(report.passed, true, JSON.stringify(report.checks));
    assert.equal(report.attack.legitimate.successRate, 1);
    assert.ok(report.attack.attacker.statuses[429] > 0);
    assert.ok(report.attack.resources.samples > 0);
  } finally {
    gateway.monitor.stop();
    await close(server);
    await close(upstream);
  }
});
