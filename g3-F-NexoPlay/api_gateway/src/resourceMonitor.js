import { performance } from "node:perf_hooks";
import { resourceConfig } from "./wafConfig.js";

export function createResourceMonitor(options = {}) {
  const config = resourceConfig(options, options.env);
  const readCpu = options.readCpu ?? process.cpuUsage;
  const readMemory = options.readMemory ?? process.memoryUsage;
  const monotonicNow = options.monotonicNow ?? (() => performance.now());
  const wallNow = options.now ?? Date.now;
  const onEvent = options.onEvent ?? ((event) => console.log(JSON.stringify(event)));
  let previousCpu = readCpu();
  let previousTime = monotonicNow();
  let timer;
  let sampleCount = 0;
  let criticalSamples = 0;
  let firstCriticalAt = null;
  let lastCriticalAt = null;
  let peakCpuPercent = 0;
  let peakRssBytes = 0;
  let latest = null;
  let previousSeverity = "normal";

  function sample() {
    const currentCpu = readCpu();
    const currentTime = monotonicNow();
    const elapsedMs = currentTime - previousTime;
    if (elapsedMs <= 0) return latest;
    const cpuPercent = Math.max(0, ((currentCpu.user - previousCpu.user) + (currentCpu.system - previousCpu.system)) / (elapsedMs * 1000 * config.cpuCores) * 100);
    const rssBytes = readMemory().rss;
    const memoryPercent = rssBytes / config.memoryBudgetBytes * 100;
    previousCpu = currentCpu;
    previousTime = currentTime;
    const severity = cpuPercent >= config.cpuCriticalPercent || memoryPercent >= config.memoryCriticalPercent
      ? "critical" : cpuPercent >= config.cpuWarningPercent || memoryPercent >= config.memoryWarningPercent ? "warning" : "normal";
    latest = { timestamp: new Date(wallNow()).toISOString(), intervalMs: elapsedMs, cpuPercent, rssBytes, memoryPercent, severity };
    sampleCount += 1;
    peakCpuPercent = Math.max(peakCpuPercent, cpuPercent);
    peakRssBytes = Math.max(peakRssBytes, rssBytes);
    if (severity === "critical") {
      criticalSamples += 1;
      firstCriticalAt ??= latest.timestamp;
      lastCriticalAt = latest.timestamp;
    }
    onEvent({ event: "WAF_RESOURCE_SAMPLE", ...latest });
    if (severity !== previousSeverity) {
      onEvent({ event: severity === "normal" ? "WAF_RESOURCE_RECOVERED" : "WAF_RESOURCE_ALERT", ...latest });
      previousSeverity = severity;
    }
    return latest;
  }

  return {
    sample,
    start() {
      if (!timer) {
        previousCpu = readCpu();
        previousTime = monotonicNow();
        timer = setInterval(sample, config.sampleMs);
        timer.unref();
      }
    },
    stop() { clearInterval(timer); timer = undefined; },
    snapshot: () => ({ config, latest, sampleCount, criticalSamples, firstCriticalAt, lastCriticalAt, peakCpuPercent, peakRssBytes }),
  };
}
