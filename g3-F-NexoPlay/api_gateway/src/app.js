import express from "express";
import cors from "cors";
import jwt from "jsonwebtoken";
import { createProxyMiddleware } from "http-proxy-middleware";
import { createRateLimiter } from "./rateLimiter.js";
import { createResourceMonitor } from "./resourceMonitor.js";
import { createRequestMetrics } from "./requestMetrics.js";
import { createThrottle } from "./throttle.js";

export function createGateway({ env = process.env, logger = console, rateLimit = {}, resources = {}, throttle = {} } = {}) {
  const app = express();
  app.disable("x-powered-by");
  const emit = (event) => {
    const level = event.severity === "critical" ? "error" : event.event.endsWith("ALERT") ? "warn" : "log";
    logger[level](JSON.stringify(event));
  };
  // Construct both before opening a socket: invalid settings must stop startup.
  const monitor = createResourceMonitor({ ...resources, env, onEvent: emit });
  const limiter = createRateLimiter({ ...rateLimit, env, onAlert: emit, getResources: () => monitor.snapshot().latest });
  const recommendationsThrottle = createThrottle({ ...throttle, env, onEvent: emit, route: "/api/recommendations" });
  const metrics = createRequestMetrics(emit);
  const snapshot = () => ({
    waf: limiter.snapshot(), throttle: recommendationsThrottle.snapshot(),
    resources: monitor.snapshot(), requests: metrics.snapshot(),
  });
  app.use(metrics.middleware);
  // Preflights receive CORS headers, but cannot bypass inspection or logging.
  const frontendOrigins = [env.FRONTEND_ORIGIN, env.STUDIO_ORIGIN]
    .filter(Boolean).flatMap((value) => value.split(",").map((origin) => origin.trim())).filter(Boolean);
  app.use(cors({ origin: frontendOrigins, preflightContinue: true }));
  app.use(limiter);
  app.use((req, res, next) => req.method === "OPTIONS" ? res.sendStatus(204) : next());

  // Security: strip any x-user-* headers sent by the client,
  // so nobody can impersonate another user.
  app.use((req, res, next) => {
    delete req.headers["x-user-id"];
    delete req.headers["x-user-role"];
    next();
  });

  // Middleware that requires a valid token
  function requireAuth(req, res, next) {
    const header = req.headers.authorization || "";
    const [type, token] = header.split(" ");
    if (type !== "Bearer" || !token) {
      return res.status(401).json({ error: "Token required" });
    }
    try {
      const payload = jwt.verify(token, env.JWT_SECRET);
      if (
        !payload ||
        typeof payload !== "object" ||
        typeof payload.sub !== "string" ||
        !payload.sub
      ) {
        return res.status(401).json({ error: "Invalid token" });
      }
      req.user = payload;
      // Internal services learn who the user is from these headers
      req.headers["x-user-id"] = payload.sub;
      req.headers["x-user-role"] = payload.role;
      next();
    } catch {
      res.status(401).json({ error: "Invalid or expired token" });
    }
  }

  // Public reads: anonymous callers pass through, but a token that is sent
  // must be valid so the response can be personalized.
  function optionalAuth(req, res, next) {
    if (!req.headers.authorization) return next();
    return requireAuth(req, res, next);
  }

  app.get("/health", (req, res) => res.json({
    status: "ok",
    ...snapshot(),
    timestamp: new Date().toISOString(),
  }));

  // PUBLIC ROUTE: /auth/** goes to the Auth Service
  app.use(
    createProxyMiddleware({
      target: env.AUTH_URL,
      pathFilter: "/auth",
      changeOrigin: true,
    }),
  );

  // PROTECTED ROUTE: validate the token first, then forward
  app.use("/api/videos", requireAuth);
  app.use(
    createProxyMiddleware({
      target: env.PROCESSING_URL,
      pathFilter: "/api/videos",
      changeOrigin: true,
      pathRewrite: (path, req) => {
        const pathname = path.split("?")[0];

        if (req.method === "POST" && pathname === "/api/videos") {
          return path.replace(/^\/api\/videos/, "/upload_video");
        }

        return path.replace(/^\/api\/videos/, "/videos");
      },
    }),
  );

  // Anonymous catalog is allowed; a supplied token must be valid. Client identity
  // headers were stripped above, so only a verified token selects a profile.
  app.use("/api/recommendations", (req, res, next) => {
    if (req.headers.authorization) return requireAuth(req, res, next);
    next();
  });
  // Capacity throttle: after authentication, so invalid tokens are rejected
  // without consuming capacity, and before the proxy, so excess never reaches
  // the Recommendation Service.
  app.use("/api/recommendations", recommendationsThrottle);
  app.use(createProxyMiddleware({
    target: env.RECOMMENDATION_URL || "http://recommendation-service:8088",
    pathFilter: "/api/recommendations",
    changeOrigin: true,
  }));

  // INTERACTIONS: likes, views and comments. Reads are public; writes need a token.
  app.use("/api/interactions", (req, res, next) =>
    req.method === "GET" ? optionalAuth(req, res, next) : requireAuth(req, res, next),
  );
  app.use(
    createProxyMiddleware({
      target: env.INTERACTIONS_URL,
      pathFilter: "/api/interactions",
      changeOrigin: true,
      pathRewrite: { "^/api/interactions": "" },
    }),
  );

  return { app, limiter, throttle: recommendationsThrottle, monitor, metrics, snapshot };
}
