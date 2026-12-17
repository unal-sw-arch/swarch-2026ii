import { rateLimitConfig } from "./wafConfig.js";

// Only the TCP peer determines identity. Forwarded headers are untrusted in this
// deployment, which exposes the Gateway directly and runs a single replica.
export function clientIp(req) {
  const ip = req.socket?.remoteAddress || "unknown";
  return ip.startsWith("::ffff:") ? ip.slice(7) : ip;
}

export function createRateLimiter(options = {}) {
  const config = rateLimitConfig(options, options.env);
  const { windowMs, maxRequests, blockMs, maxClients } = config;
  const now = options.now ?? Date.now;
  const onAlert = options.onAlert ?? ((event) => console.warn(JSON.stringify(event)));
  const clients = new Map();
  const counters = { allowed: 0, blocked: 0, capacityRejected: 0, detections: 0 };
  let nextCleanupAt = 0;
  let nextCapacityAlertAt = 0;
  let lastDetectionAt = null;

  function reject(req, res, decision, status, retryMs) {
    req.wafDecision = decision;
    res.set("Retry-After", String(Math.max(1, Math.ceil(retryMs / 1000))));
    return res.status(status).json({ error: status === 429 ? "Too many requests" : "Traffic protection capacity reached. Please retry." });
  }

  const middleware = (req, res, next) => {
    const timestamp = now();
    const ip = clientIp(req);
    // Periodic, bounded work instead of scanning the entire map on every
    // request once it grows. The map itself has a hard capacity limit.
    if (timestamp >= nextCleanupAt) {
      for (const [knownIp, client] of clients) {
        if (client.resetAt <= timestamp && client.blockedUntil <= timestamp) clients.delete(knownIp);
      }
      nextCleanupAt = timestamp + Math.min(windowMs, blockMs, 1000);
    }

    let client = clients.get(ip);
    if (!client) {
      if (clients.size >= maxClients) {
        counters.capacityRejected += 1;
        if (timestamp >= nextCapacityAlertAt) {
          onAlert({ event: "WAF_CAPACITY_ALERT", severity: "critical", timestamp: new Date(timestamp).toISOString(), maxClients });
          nextCapacityAlertAt = timestamp + 1000;
        }
        return reject(req, res, "capacity_rejected", 503, 1000);
      }
      client = { count: 0, resetAt: timestamp + windowMs, blockedUntil: 0, firstSeenAt: timestamp };
      clients.set(ip, client);
    }
    if (client.blockedUntil > timestamp) {
      counters.blocked += 1;
      return reject(req, res, "rate_limited", 429, client.blockedUntil - timestamp);
    }
    if (timestamp >= client.resetAt) {
      client.count = 0;
      client.resetAt = timestamp + windowMs;
      client.firstSeenAt = timestamp;
    }
    client.count += 1;
    if (client.count > maxRequests) {
      client.blockedUntil = timestamp + blockMs;
      counters.blocked += 1;
      counters.detections += 1;
      lastDetectionAt = new Date(timestamp).toISOString();
      onAlert({
        event: "WAF_ALERT", severity: "warning", ip, detectedAt: lastDetectionAt,
        firstSeenAt: new Date(client.firstSeenAt).toISOString(),
        reason: "excessive_request_rate", limit: maxRequests, windowMs, blockMs,
        resources: options.getResources?.() ?? null,
      });
      return reject(req, res, "rate_limited", 429, blockMs);
    }
    counters.allowed += 1;
    req.wafDecision = "allowed";
    next();
  };
  middleware.snapshot = () => ({ ...counters, activeClients: clients.size, lastDetectionAt, config });
  return middleware;
}
