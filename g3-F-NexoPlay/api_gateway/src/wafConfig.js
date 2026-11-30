export function numberSetting(name, value, { min = 1, max = Number.MAX_SAFE_INTEGER, integer = true } = {}) {
  const number = typeof value === "number" || (typeof value === "string" && value.trim())
    ? Number(value) : NaN;
  if (!Number.isFinite(number) || (integer && !Number.isSafeInteger(number)) || number < min || number > max) {
    throw new RangeError(`${name} must be ${integer ? "an integer" : "a finite number"} between ${min} and ${max}`);
  }
  return number;
}

export function rateLimitConfig(options = {}, env = process.env) {
  return Object.freeze({
    windowMs: numberSetting("RATE_LIMIT_WINDOW_MS", options.windowMs ?? env.RATE_LIMIT_WINDOW_MS ?? 10_000, { max: 2_147_483_647 }),
    maxRequests: numberSetting("RATE_LIMIT_MAX_REQUESTS", options.maxRequests ?? env.RATE_LIMIT_MAX_REQUESTS ?? 30),
    blockMs: numberSetting("RATE_LIMIT_BLOCK_MS", options.blockMs ?? env.RATE_LIMIT_BLOCK_MS ?? 10_000, { max: 2_147_483_647 }),
    maxClients: numberSetting("RATE_LIMIT_MAX_CLIENTS", options.maxClients ?? env.RATE_LIMIT_MAX_CLIENTS ?? 10_000, { max: 1_000_000 }),
  });
}

export function resourceConfig(options = {}, env = process.env) {
  const config = {
    sampleMs: numberSetting("WAF_SAMPLE_INTERVAL_MS", options.sampleMs ?? env.WAF_SAMPLE_INTERVAL_MS ?? 1000, { min: 100, max: 60_000 }),
    cpuCores: numberSetting("WAF_CPU_CORES", options.cpuCores ?? env.WAF_CPU_CORES ?? 1, { min: 0.01, max: 1024, integer: false }),
    cpuWarningPercent: numberSetting("WAF_CPU_WARNING_PERCENT", options.cpuWarningPercent ?? env.WAF_CPU_WARNING_PERCENT ?? 75, { max: 100, integer: false }),
    cpuCriticalPercent: numberSetting("WAF_CPU_CRITICAL_PERCENT", options.cpuCriticalPercent ?? env.WAF_CPU_CRITICAL_PERCENT ?? 95, { max: 100, integer: false }),
    memoryBudgetBytes: numberSetting("WAF_MEMORY_BUDGET_MB", options.memoryBudgetMb ?? env.WAF_MEMORY_BUDGET_MB ?? 512, { max: 1_048_576 }) * 1024 * 1024,
    memoryWarningPercent: numberSetting("WAF_MEMORY_WARNING_PERCENT", options.memoryWarningPercent ?? env.WAF_MEMORY_WARNING_PERCENT ?? 75, { max: 100, integer: false }),
    memoryCriticalPercent: numberSetting("WAF_MEMORY_CRITICAL_PERCENT", options.memoryCriticalPercent ?? env.WAF_MEMORY_CRITICAL_PERCENT ?? 90, { max: 100, integer: false }),
  };
  if (config.cpuWarningPercent >= config.cpuCriticalPercent || config.memoryWarningPercent >= config.memoryCriticalPercent) {
    throw new RangeError("WAF resource warning thresholds must be lower than critical thresholds");
  }
  return Object.freeze(config);
}
