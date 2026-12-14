// Prints the per-stage table, the 5-second goodput timeline, the recovery time
// after the last load change and the peak CPU per container of one run.
// usage: node summarize.mjs <work/name>   (reads .report.json, .samples.json, .stats.csv)
import { existsSync, readFileSync } from "node:fs";

const base = process.argv[2];
const report = JSON.parse(readFileSync(`${base}.report.json`, "utf8"));
const pct = (values, p) => {
  if (!values.length) return null;
  const sorted = [...values].sort((a, b) => a - b);
  return sorted[Math.min(sorted.length - 1, Math.ceil((p / 100) * sorted.length) - 1)];
};

console.log(`\n# ${base}\n`);
console.log("| target req/s | offered | 200/s | errors % | 200 p50 | 200 p95 | 200 p99 | 429 | timeouts | Streaming probe p95 |");
console.log("| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |");
for (const s of report.perStage) {
  const c = s.reco;
  console.log(`| ${s.targetRps} | ${c.offeredRps} | ${c.ok200Rps} | ${c.errorPct} | ${c.latency200.p50} ms | ${c.latency200.p95} ms | ${c.latency200.p99} ms | ${c.status["429"] ?? 0} | ${c.status.timeout ?? 0} | ${s.probe.latency200.p95 ?? "-"} ms |`);
}

if (existsSync(`${base}.samples.json`)) {
  const { samples } = JSON.parse(readFileSync(`${base}.samples.json`, "utf8"));
  const rejected = samples.filter((s) => s.status === 429).map((s) => s.ms);
  if (rejected.length) console.log(`\n429 responses: ${rejected.length}, p95 ${pct(rejected, 95)} ms, Retry-After ${samples.find((s) => s.status === 429).retryAfter}`);
  const windows = {};
  for (const s of samples) {
    const w = (windows[Math.floor(s.t / 5) * 5] ??= { ok: 0, fast: 0, n: 0 });
    w.n += 1;
    if (s.status === 200) { w.ok += 1; if (s.ms <= 1000) w.fast += 1; }
  }
  console.log("\nper 5 s window: 200/s (of which answered in <= 1 s)");
  console.log(Object.entries(windows).map(([t, w]) => `${t}s ${w.ok / 5}(${w.fast / 5})`).join("  "));
  const lastChange = report.stages.slice(0, -1).reduce((a, s) => a + s.sec, 0);
  const clean = Object.entries(windows).find(([t, w]) => +t >= lastChange && w.ok === w.n && w.fast === w.ok);
  console.log(`\nrecovery after the load drops at t=${lastChange}s: ${clean ? `${+clean[0] - lastChange} s (first all-fast 5 s window)` : "not observed"}`);
}

if (existsSync(`${base}.stats.csv`)) {
  const peaks = {};
  for (const line of readFileSync(`${base}.stats.csv`, "utf8").split("\n").slice(1)) {
    const [, name, value] = line.split(",");
    if (!name) continue;
    const v = parseFloat(value);
    if (Number.isFinite(v)) peaks[name] = Math.max(peaks[name] ?? 0, v);
  }
  console.log("\npeak CPU % (100 = one core) and PostgreSQL connections:");
  for (const [name, v] of Object.entries(peaks)) console.log(`  ${name.replace(/^microservices-arquisoft-mvp1-/, "")}: ${v}`);
}
