import test from "node:test";
import assert from "node:assert/strict";
import { EventEmitter } from "node:events";
import { createThrottle, throttleConfig } from "./throttle.js";

function fixture(options = {}) {
  let now = 100_000;
  const events = [];
  const throttle = createThrottle({
    env: {}, ratePerSecond: 10, burst: 3, maxInFlight: 100, retryAfterSeconds: 2,
    now: () => now, onEvent: (event) => events.push(event), ...options,
  });
  return {
    throttle, events, advance: (ms) => { now += ms; },
    call(method = "GET") {
      const req = { method, headers: {} };
      const res = Object.assign(new EventEmitter(), {
        headers: {}, set(k, v) { this.headers[k] = v; },
        status(v) { this.statusCode = v; return this; }, json(v) { this.body = v; return this; },
      });
      let admitted = false;
      throttle(req, res, () => { admitted = true; });
      return { admitted, req, res, finish: () => res.emit("finish"), close: () => res.emit("close") };
    },
  };
}

test("admits the burst, then rejects with 429 and Retry-After without calling next()", () => {
  const f = fixture();
  for (let i = 0; i < 3; i += 1) assert.ok(f.call().admitted);
  const rejected = f.call();
  assert.equal(rejected.admitted, false);
  assert.equal(rejected.res.statusCode, 429);
  assert.equal(rejected.res.headers["Retry-After"], "2");
  assert.equal(rejected.res.body.error, "RECOMMENDATIONS_THROTTLED");
  assert.equal(rejected.req.throttleDecision, "rate");
  assert.equal(f.throttle.snapshot().rejectedRate, 1);
});

test("tokens refill at the configured rate and never exceed the burst", () => {
  const f = fixture();
  for (let i = 0; i < 3; i += 1) f.call();
  f.advance(100); // 10 req/s -> one token per 100 ms
  assert.ok(f.call().admitted);
  assert.equal(f.call().admitted, false);
  f.advance(60_000); // a long pause refills only up to the burst
  for (let i = 0; i < 3; i += 1) assert.ok(f.call().admitted);
  assert.equal(f.call().admitted, false);
});

test("the in-flight cap rejects while admitted requests are unfinished and frees slots on finish or close", () => {
  const f = fixture({ burst: 100, ratePerSecond: 1000, maxInFlight: 2 });
  const a = f.call();
  const b = f.call();
  const c = f.call();
  assert.ok(a.admitted && b.admitted);
  assert.equal(c.res.statusCode, 429);
  assert.equal(c.req.throttleDecision, "in_flight");
  a.finish();
  a.close(); // finish + close must release only once
  assert.equal(f.throttle.snapshot().inFlight, 1);
  assert.ok(f.call().admitted);
  b.close(); // client abort also frees the slot
  assert.equal(f.throttle.snapshot().inFlight, 1);
  assert.equal(f.throttle.snapshot().maxInFlightSeen, 2);
});

test("an in-flight rejection does not consume a token", () => {
  const f = fixture({ burst: 2, maxInFlight: 1 });
  const first = f.call();
  assert.equal(f.call().req.throttleDecision, "in_flight");
  first.finish();
  assert.ok(f.call().admitted); // the second token was still available
});

test("alerts are summarized at most once per second", () => {
  const f = fixture({ burst: 1 });
  f.call();
  for (let i = 0; i < 5; i += 1) f.call();
  assert.equal(f.events.length, 1);
  f.advance(1000); // refills the single token
  assert.ok(f.call().admitted);
  f.call(); // next rejection after one second emits the summary
  assert.equal(f.events.length, 2);
  assert.equal(f.events[1].rejectedSinceLastAlert, 5);
});

test("disabled throttle and preflight requests always pass", () => {
  const f = fixture({ enabled: "false", burst: 1 });
  for (let i = 0; i < 10; i += 1) assert.ok(f.call().admitted);
  const g = fixture({ burst: 1 });
  g.call();
  assert.ok(g.call("OPTIONS").admitted);
});

test("invalid settings stop startup", () => {
  assert.throws(() => throttleConfig({ ratePerSecond: 0 }, {}), RangeError);
  assert.throws(() => throttleConfig({ burst: 1.5 }, {}), RangeError);
  assert.throws(() => throttleConfig({ enabled: "yes" }, {}), RangeError);
  assert.deepEqual(
    { ...throttleConfig({}, {}) },
    { enabled: true, ratePerSecond: 300, burst: 50, maxInFlight: 64, retryAfterSeconds: 2 },
  );
});
