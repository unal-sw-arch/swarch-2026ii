import test from "node:test";
import assert from "node:assert/strict";
import { createResourceMonitor } from "./resourceMonitor.js";

test("CPU uses interval deltas and the configured CPU budget; alerts transition and recover", () => {
  let time = 0;
  let cpu = 0;
  let rss = 10 * 1024 * 1024;
  const events = [];
  const monitor = createResourceMonitor({
    env: {}, cpuCores: 2, memoryBudgetMb: 100,
    monotonicNow: () => time, now: () => 100_000 + time,
    readCpu: () => ({ user: cpu, system: 0 }), readMemory: () => ({ rss }),
    onEvent: (event) => events.push(event),
  });
  const sample = (cpuDelta, memoryMb = 10) => {
    time += 1000; cpu += cpuDelta; rss = memoryMb * 1024 * 1024;
    return monitor.sample();
  };
  assert.equal(sample(1_000_000).cpuPercent, 50);
  assert.equal(sample(1_600_000).severity, "warning");
  assert.equal(sample(1_600_000).severity, "warning");
  assert.equal(sample(1_950_000).severity, "critical");
  assert.equal(sample(100_000).severity, "normal");
  assert.equal(sample(100_000, 95).severity, "critical");
  assert.deepEqual(events.filter((e) => e.event === "WAF_RESOURCE_ALERT").map((e) => e.severity), ["warning", "critical", "critical"]);
  assert.equal(events.filter((e) => e.event === "WAF_RESOURCE_RECOVERED").length, 1);
  assert.equal(monitor.snapshot().criticalSamples, 2);
  assert.equal(monitor.snapshot().peakCpuPercent, 97.5);
  assert.equal(monitor.snapshot().sampleCount, 6);
  assert.ok(monitor.snapshot().firstCriticalAt < monitor.snapshot().lastCriticalAt);
});
