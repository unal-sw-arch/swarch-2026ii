import { performance } from "node:perf_hooks";
import { clientIp } from "./rateLimiter.js";

export function createRequestMetrics(onEvent = (event) => console.log(JSON.stringify(event))) {
  const counts = { received: 0, inFlight: 0, completed: 0, successful: 0, rateLimited: 0, throttled: 0, capacityRejected: 0, errors: 0, aborted: 0 };
  let durationTotalMs = 0;
  let maxDurationMs = 0;
  return {
    middleware(req, res, next) {
      counts.received += 1;
      counts.inFlight += 1;
      const started = performance.now();
      let recorded = false;
      function record(aborted) {
        if (recorded) return;
        recorded = true;
        counts.inFlight -= 1;
        const durationMs = performance.now() - started;
        if (aborted) counts.aborted += 1;
        else {
          counts.completed += 1;
          durationTotalMs += durationMs;
          maxDurationMs = Math.max(maxDurationMs, durationMs);
          if (res.statusCode === 429 && req.throttleDecision && req.throttleDecision !== "admitted") counts.throttled += 1;
          else if (res.statusCode === 429) counts.rateLimited += 1;
          else if (req.wafDecision === "capacity_rejected") counts.capacityRejected += 1;
          else if (res.statusCode >= 200 && res.statusCode < 400) counts.successful += 1;
          else counts.errors += 1;
        }
        onEvent({
          event: aborted ? "REQUEST_ABORTED" : "REQUEST_COMPLETED",
          decision: req.wafDecision ?? "not_evaluated", ip: clientIp(req),
          ...(req.throttleDecision && { throttle: req.throttleDecision }),
          method: req.method,
          // OAuth codes and any query parameters must not be copied to logs.
          path: (req.originalUrl || req.url || "/").split("?")[0],
          statusCode: aborted ? null : res.statusCode, durationMs,
          timestamp: new Date().toISOString(),
        });
      }
      res.once("finish", () => record(false));
      res.once("close", () => record(!res.writableFinished));
      next();
    },
    snapshot: () => ({ ...counts, meanDurationMs: counts.completed ? durationTotalMs / counts.completed : 0, maxDurationMs }),
  };
}
