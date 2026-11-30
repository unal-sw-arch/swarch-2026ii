import test from "node:test";
import assert from "node:assert/strict";
import { summarize, acceptanceChecks } from "../scripts/scenario.js";

const good = () => ({
  startedAt: "2026-01-01T00:00:00.000Z", finishedAt: "2026-01-01T00:00:03.000Z",
  legitimate: { sent: 100, successRate: 1, statuses: { 200: 100 } },
  attacker: { sent: 100, statuses: { 200: 30, 429: 70 }, retryAfterValid: 70, invalidBodies: 0 },
  detections: 1, lastDetectionAt: "2026-01-01T00:00:01.000Z",
  blockedByGateway: 70, maxAdmittedAttackRequests: 60,
  capacityRejected: 0, resources: { samples: 3, criticalSamples: 0 },
});

test("the validator counts only timely successful business responses", () => {
  const result = summarize([
    { statusCode: 200, json: { items: [] }, durationMs: 10 },
    { statusCode: 200, json: { error: "not_a_catalog" }, durationMs: 10 },
    { statusCode: 200, json: { items: [] }, durationMs: 2000 },
    { statusCode: 500, durationMs: 10 },
    { error: "request_timeout", durationMs: 3000 },
    { statusCode: 429, headers: { "retry-after": "1" }, durationMs: 10 },
  ], 1000);
  assert.equal(result.successful, 1);
  assert.equal(result.sent, 6);
  assert.equal(result.invalidBodies, 1);
  assert.equal(result.retryAfterValid, 1);
  assert.equal(result.networkErrors.request_timeout, 1);
});

test("acceptance fails for lost legitimate traffic, critical resources, missing alerts or samples", () => {
  assert.ok(Object.values(acceptanceChecks(good(), good())).every(Boolean));
  for (const mutate of [
    (phase) => { phase.legitimate.successRate = 0.94; },
    (phase) => { phase.resources.criticalSamples = 1; },
    (phase) => { phase.detections = 0; },
    (phase) => { phase.resources.samples = 0; },
    (phase) => { phase.attacker.statuses = { 200: 30, 429: 69, 500: 1 }; },
    (phase) => { phase.attacker.retryAfterValid = 0; },
    (phase) => { phase.attacker.statuses = { 200: 99, 429: 1 }; phase.attacker.retryAfterValid = 1; phase.blockedByGateway = 1; },
  ]) {
    const attack = good(); mutate(attack);
    assert.ok(Object.values(acceptanceChecks(good(), attack)).some((value) => !value));
  }
});
