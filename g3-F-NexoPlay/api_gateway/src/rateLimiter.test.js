import test from "node:test";
import assert from "node:assert/strict";
import { createRateLimiter } from "./rateLimiter.js";
import { resourceConfig } from "./wafConfig.js";

function fixture(options = {}) {
  let now = 100_000;
  const alerts = [];
  const limiter = createRateLimiter({ env: {}, windowMs: 10_000, maxRequests: 2, blockMs: 10_000, now: () => now, onAlert: (event) => alerts.push(event), ...options });
  return {
    limiter, alerts, advance: (ms) => { now += ms; },
    call(ip = "192.0.2.10", headers = {}) {
      const req = { socket: { remoteAddress: ip }, headers };
      const res = { headers: {}, set(k, v) { this.headers[k] = v; }, status(v) { this.statusCode = v; return this; }, json(v) { this.body = v; return this; } };
      let allowed = false;
      limiter(req, res, () => { allowed = true; });
      return { allowed, req, res };
    },
  };
}

test("allows the limit, blocks the excess before next(), and isolates another IP", () => {
  const f = fixture();
  assert.ok(f.call().allowed);
  assert.ok(f.call().allowed);
  assert.equal(f.call().res.statusCode, 429);
  assert.ok(f.call("192.0.2.20").allowed);
  assert.equal(f.alerts.length, 1);
  assert.equal(f.limiter.snapshot().blocked, 1);
});

test("Retry-After decreases, repeated blocks do not extend the penalty, and access recovers", () => {
  const f = fixture();
  f.call(); f.call();
  assert.equal(f.call().res.headers["Retry-After"], "10");
  f.advance(5000);
  assert.equal(f.call().res.headers["Retry-After"], "5");
  assert.equal(f.alerts.length, 1);
  f.advance(5000);
  assert.ok(f.call().allowed);
});

test("a block survives a window reset until the full penalty has elapsed", () => {
  const f = fixture({ windowMs: 1000, blockMs: 3000 });
  f.call(); f.call(); f.call();
  f.advance(1000);
  assert.equal(f.call().res.statusCode, 429);
  f.advance(2000);
  assert.ok(f.call().allowed);
});

test("an elapsed window replenishes the quota without requiring a block", () => {
  const f = fixture();
  f.call(); f.call(); f.advance(10_000);
  assert.ok(f.call().allowed);
  assert.ok(f.call().allowed);
  assert.equal(f.call().res.statusCode, 429);
});

test("forwarded headers cannot evade a block and IPv4 mapped addresses share a quota", () => {
  const f = fixture();
  f.call("::ffff:192.0.2.10");
  f.call("192.0.2.10");
  assert.equal(f.call("192.0.2.10", { "x-forwarded-for": "192.0.2.50", "x-real-ip": "192.0.2.60" }).res.statusCode, 429);
});

test("client state is bounded, known clients continue, and expired entries free capacity", () => {
  const f = fixture({ maxClients: 1 });
  assert.ok(f.call().allowed);
  assert.equal(f.call("192.0.2.20").res.statusCode, 503);
  assert.equal(f.call("192.0.2.21").res.statusCode, 503);
  assert.equal(f.alerts.length, 1);
  assert.ok(f.call().allowed);
  assert.equal(f.limiter.snapshot().activeClients, 1);
  f.advance(10_000);
  assert.ok(f.call("192.0.2.20").allowed);
  assert.equal(f.limiter.snapshot().activeClients, 1);
});

test("all rate settings fail closed at construction for invalid numbers and empty values", () => {
  for (const setting of ["windowMs", "maxRequests", "blockMs", "maxClients"]) {
    for (const value of [0, -1, "invalid", "", " ", Infinity, NaN, 1.5, true]) {
      assert.throws(() => fixture({ [setting]: value }), RangeError, `${setting}=${String(value)}`);
    }
  }
  assert.throws(() => createRateLimiter({ env: { RATE_LIMIT_MAX_REQUESTS: "invalid" } }), /RATE_LIMIT_MAX_REQUESTS/);
  assert.equal(createRateLimiter({ env: { RATE_LIMIT_MAX_REQUESTS: "4" } }).snapshot().config.maxRequests, 4);
});

test("resource settings reject invalid budgets, intervals and inverted thresholds", () => {
  for (const env of [{ WAF_CPU_CORES: "0" }, { WAF_SAMPLE_INTERVAL_MS: "99" }, { WAF_MEMORY_BUDGET_MB: "invalid" }, { WAF_CPU_WARNING_PERCENT: "96" }, { WAF_MEMORY_WARNING_PERCENT: "95" }]) {
    assert.throws(() => resourceConfig({}, env), RangeError);
  }
});
