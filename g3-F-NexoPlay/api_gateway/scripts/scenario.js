import { setTimeout as delay } from "node:timers/promises";
import { performance } from "node:perf_hooks";
import { request } from "./http.js";

export function summarize(results, latencyBudgetMs) {
  const statuses = {};
  const latencies = [];
  let successful = 0;
  let invalidBodies = 0;
  let retryAfterValid = 0;
  const networkErrors = {};
  for (const result of results) {
    const key = result.statusCode ?? "network_error";
    statuses[key] = (statuses[key] ?? 0) + 1;
    if (result.error) networkErrors[result.error] = (networkErrors[result.error] ?? 0) + 1;
    latencies.push(result.durationMs);
    const validBody = result.json && Array.isArray(result.json.items);
    if (result.statusCode === 200 && !validBody) invalidBodies += 1;
    if (result.statusCode === 200 && validBody && result.durationMs <= latencyBudgetMs) successful += 1;
    if (result.statusCode === 429 && /^\d+$/.test(result.headers?.["retry-after"] ?? "") && Number(result.headers["retry-after"]) > 0) retryAfterValid += 1;
  }
  latencies.sort((a, b) => a - b);
  return {
    sent: results.length, successful, successRate: results.length ? successful / results.length : 0,
    statuses, invalidBodies, retryAfterValid, networkErrors,
    meanLatencyMs: latencies.length ? latencies.reduce((a, b) => a + b, 0) / latencies.length : 0,
    p95LatencyMs: latencies.length ? latencies[Math.ceil(latencies.length * 0.95) - 1] : 0,
    maxLatencyMs: latencies.at(-1) ?? 0,
  };
}

async function traffic({ target, durationMs, rate, localAddress, kind, token, timeoutMs }) {
  const started = performance.now();
  const pending = new Set();
  const results = [];
  const total = Math.ceil(durationMs * rate / 1000);
  for (let index = 0; index < total; index += 1) {
    const waitMs = started + index * 1000 / rate - performance.now();
    if (waitMs > 0) await delay(waitMs);
    if (pending.size >= 256) {
      results.push({ error: "generator_concurrency_limit", durationMs: timeoutMs });
      continue;
    }
    const work = request(target, {
      localAddress, timeoutMs,
      headers: {
        "x-waf-validation-client": kind,
        // Attempted spoofing must not create new limiter identities.
        ...(kind === "attacker" ? { "x-forwarded-for": `192.0.2.${index % 254 + 1}` } : {}),
        ...(token ? { Authorization: `Bearer ${token}` } : {}),
      },
    }).then((result) => results.push(result)).finally(() => pending.delete(work));
    pending.add(work);
  }
  await Promise.all(pending);
  const remainingMs = started + durationMs - performance.now();
  if (remainingMs > 0) await delay(remainingMs);
  return results;
}

function checkSnapshot(value) {
  if (!value?.waf?.config || !value?.resources?.config || !Number.isInteger(value.resources.sampleCount)) {
    throw new Error("The target /health endpoint does not expose the WAF validation metrics");
  }
  return value;
}

async function phase({ name, attack, getSnapshot, options }) {
  const before = checkSnapshot(await getSnapshot());
  const startedAt = new Date().toISOString();
  const common = { target: options.target, durationMs: options.durationMs, timeoutMs: options.timeoutMs, token: options.token };
  const [legitimateResults, attackResults] = await Promise.all([
    traffic({ ...common, rate: options.legitimateRps, localAddress: options.legitimateAddress, kind: "legitimate" }),
    attack ? traffic({ ...common, rate: options.attackRps, localAddress: options.attackAddress, kind: "attacker" }) : Promise.resolve([]),
  ]);
  // Ensure at least two monitoring periods fit into each phase. The caller
  // validates duration against the target's configured interval.
  const after = checkSnapshot(await getSnapshot());
  const finishedAt = new Date().toISOString();
  return {
    name, startedAt, finishedAt,
    legitimate: summarize(legitimateResults, options.latencyBudgetMs),
    attacker: summarize(attackResults, options.latencyBudgetMs),
    detections: after.waf.detections - before.waf.detections,
    blockedByGateway: after.waf.blocked - before.waf.blocked,
    // Conservative bound: include an already open window at phase start and
    // scheduling/network jitter. Even a partial boundary window has a quota.
    maxAdmittedAttackRequests: before.waf.config.maxRequests * (1 + Math.ceil((Date.parse(finishedAt) - Date.parse(startedAt)) / before.waf.config.windowMs)),
    lastDetectionAt: after.waf.lastDetectionAt,
    capacityRejected: after.waf.capacityRejected - before.waf.capacityRejected,
    resources: {
      samples: after.resources.sampleCount - before.resources.sampleCount,
      criticalSamples: after.resources.criticalSamples - before.resources.criticalSamples,
      lastCriticalAt: after.resources.lastCriticalAt,
      // These maxima cover the monitored process lifetime, including baseline.
      cumulativePeakCpuPercent: after.resources.peakCpuPercent,
      cumulativePeakRssBytes: after.resources.peakRssBytes,
    },
  };
}

export function acceptanceChecks(baseline, attack) {
  const blocked = attack.attacker.statuses[429] ?? 0;
  return {
    baselineSuccessAtLeast95Percent: baseline.legitimate.sent > 0 && baseline.legitimate.successRate >= 0.95,
    legitimateSuccessDuringAttackAtLeast95Percent: attack.legitimate.sent > 0 && attack.legitimate.successRate >= 0.95,
    excessTrafficRejected: blocked > 0 && blocked + (attack.attacker.statuses[200] ?? 0) === attack.attacker.sent && attack.attacker.invalidBodies === 0,
    admissionBoundRespected: (attack.attacker.statuses[200] ?? 0) <= attack.maxAdmittedAttackRequests,
    clientBlocksMatchGateway: attack.blockedByGateway === blocked + (attack.legitimate.statuses[429] ?? 0),
    validRetryAfterOnEveryBlock: blocked > 0 && attack.attacker.retryAfterValid === blocked,
    detectionRecorded: attack.detections > 0 && attack.lastDetectionAt >= attack.startedAt && attack.lastDetectionAt <= attack.finishedAt,
    resourceSamplesCollected: baseline.resources.samples > 0 && attack.resources.samples > 0,
    resourcesBelowCriticalThresholds: baseline.resources.criticalSamples === 0 && attack.resources.criticalSamples === 0,
    clientTableNotExhausted: baseline.capacityRejected === 0 && attack.capacityRejected === 0,
  };
}

export async function runScenario(options, getSnapshot) {
  const initial = checkSnapshot(await getSnapshot());
  const config = initial.waf.config;
  if (options.durationMs < initial.resources.config.sampleMs * 2) {
    throw new Error("Each phase must span at least two resource sampling intervals");
  }
  // This is a calibration guard, not a claim that all real users fit the quota.
  // Leave headroom for scheduling jitter; both phases use the same legitimate IP.
  const normalRequestsPerWindow = Math.ceil(options.legitimateRps * Math.min(config.windowMs, options.durationMs * 2) / 1000);
  if (normalRequestsPerWindow > config.maxRequests * 0.9) {
    throw new Error("Legitimate load exceeds 90% of the configured IP quota; calibrate RATE_LIMIT_MAX_REQUESTS or the test rate");
  }
  if (Math.ceil(options.attackRps * Math.min(config.windowMs, options.durationMs) / 1000) <= config.maxRequests) {
    throw new Error("Attack load must exceed the configured quota within a window");
  }
  const baseline = await phase({ name: "baseline", attack: false, getSnapshot, options });
  const attack = await phase({ name: "attack", attack: true, getSnapshot, options });
  const checks = acceptanceChecks(baseline, attack);
  return {
    schemaVersion: 1, generatedAt: new Date().toISOString(),
    profile: { target: options.target, durationPerPhaseMs: options.durationMs, legitimateRps: options.legitimateRps, attackRps: options.attackRps, legitimateAddress: options.legitimateAddress, attackAddress: options.attackAddress, latencyBudgetMs: options.latencyBudgetMs, timeoutMs: options.timeoutMs },
    rateLimit: config, resourceThresholds: initial.resources.config,
    baseline, attack, checks, passed: Object.values(checks).every(Boolean),
  };
}
