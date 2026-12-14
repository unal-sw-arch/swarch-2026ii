import { numberSetting } from "./wafConfig.js";

// Capacity throttle (performance scenario 2). Unlike the per-IP rate limiter,
// it counts every request to one route, whoever sends it: its limits describe
// what the downstream service can serve, not what one client may ask for.
// Two independent gates, both checked before the request is proxied:
//   - token bucket: at most `ratePerSecond` admissions on average, with bursts
//     up to `burst` (Manage Work Requests);
//   - in-flight cap: at most `maxInFlight` admitted requests still being served
//     (Bound Queue Sizes). It reacts when the service slows down even if the
//     arrival rate is within budget.
// Rejections are immediate 429 responses with Retry-After; they never reach
// the service and never wait in a queue.
export function throttleConfig(options = {}, env = process.env) {
  const enabled = String(options.enabled ?? env.RECO_THROTTLE_ENABLED ?? "true").toLowerCase();
  if (!["true", "false"].includes(enabled)) throw new RangeError("RECO_THROTTLE_ENABLED must be true or false");
  return Object.freeze({
    enabled: enabled === "true",
    ratePerSecond: numberSetting("RECO_THROTTLE_RPS", options.ratePerSecond ?? env.RECO_THROTTLE_RPS ?? 300, { max: 1_000_000, integer: false }),
    burst: numberSetting("RECO_THROTTLE_BURST", options.burst ?? env.RECO_THROTTLE_BURST ?? 50, { max: 1_000_000 }),
    maxInFlight: numberSetting("RECO_THROTTLE_MAX_IN_FLIGHT", options.maxInFlight ?? env.RECO_THROTTLE_MAX_IN_FLIGHT ?? 64, { max: 1_000_000 }),
    retryAfterSeconds: numberSetting("RECO_THROTTLE_RETRY_AFTER_S", options.retryAfterSeconds ?? env.RECO_THROTTLE_RETRY_AFTER_S ?? 2, { max: 3600 }),
  });
}

export function createThrottle(options = {}) {
  const config = throttleConfig(options, options.env);
  const now = options.now ?? Date.now;
  const onEvent = options.onEvent ?? ((event) => console.warn(JSON.stringify(event)));
  const route = options.route ?? "/api/recommendations";
  const counters = { admitted: 0, rejectedRate: 0, rejectedInFlight: 0, inFlight: 0, maxInFlightSeen: 0 };
  let tokens = config.burst;
  let refilledAt = now();
  let nextAlertAt = 0;
  let rejectedSinceAlert = 0;

  function refill(timestamp) {
    const elapsedSeconds = Math.max(0, timestamp - refilledAt) / 1000;
    tokens = Math.min(config.burst, tokens + elapsedSeconds * config.ratePerSecond);
    refilledAt = timestamp;
  }

  function reject(req, res, reason, timestamp) {
    req.throttleDecision = reason;
    if (reason === "rate") counters.rejectedRate += 1;
    else counters.rejectedInFlight += 1;
    rejectedSinceAlert += 1;
    // One summary event per second at most: a spike must not flood the logs.
    if (timestamp >= nextAlertAt) {
      onEvent({
        event: "THROTTLE_ALERT", severity: "warning", route, reason,
        rejectedSinceLastAlert: rejectedSinceAlert, inFlight: counters.inFlight,
        timestamp: new Date(timestamp).toISOString(),
      });
      rejectedSinceAlert = 0;
      nextAlertAt = timestamp + 1000;
    }
    res.set("Retry-After", String(config.retryAfterSeconds));
    return res.status(429).json({ error: "RECOMMENDATIONS_THROTTLED", retryAfterSeconds: config.retryAfterSeconds });
  }

  const middleware = (req, res, next) => {
    if (!config.enabled || req.method === "OPTIONS") return next();
    const timestamp = now();
    // The in-flight gate is checked first so that a slow service does not
    // also consume tokens for requests that would be rejected anyway.
    if (counters.inFlight >= config.maxInFlight) return reject(req, res, "in_flight", timestamp);
    refill(timestamp);
    if (tokens < 1) return reject(req, res, "rate", timestamp);
    tokens -= 1;
    counters.admitted += 1;
    counters.inFlight += 1;
    counters.maxInFlightSeen = Math.max(counters.maxInFlightSeen, counters.inFlight);
    req.throttleDecision = "admitted";
    let released = false;
    const release = () => {
      if (released) return;
      released = true;
      counters.inFlight -= 1;
    };
    res.once("finish", release);
    res.once("close", release);
    next();
  };
  middleware.snapshot = () => ({ ...counters, config });
  return middleware;
}
