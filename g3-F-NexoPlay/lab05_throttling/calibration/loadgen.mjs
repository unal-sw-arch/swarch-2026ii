// Open-model load generator: requests are launched at a scheduled arrival rate,
// independent of how fast the server answers (a slow server does not slow the
// generator down, unlike closed-loop thread groups).
//
// usage: node loadgen.mjs <tokens.json> <out-prefix> <profile>
//   profile: comma-separated "rps:seconds" stages, e.g. "10:30,20:30,40:30"
import { readFileSync, writeFileSync } from "node:fs";

const [tokensFile, out, profileArg] = process.argv.slice(2);
const GATEWAY = process.env.GATEWAY || "http://localhost:6767";
const STREAMING = process.env.STREAMING || "http://localhost:8082";
const TIMEOUT_MS = Number(process.env.TIMEOUT_MS || 10000);
const PROBE_RPS = Number(process.env.PROBE_RPS || 5);
const tokens = JSON.parse(readFileSync(tokensFile, "utf8"));
const stages = profileArg.split(",").map((s) => {
  const [rps, sec] = s.split(":").map(Number);
  return { rps, sec };
});
const total = stages.reduce((a, s) => a + s.sec, 0);

const samples = [];
const probes = [];
const t0 = performance.now();
const now = () => (performance.now() - t0) / 1000;
const stageAt = (t) => {
  let acc = 0;
  for (const [i, s] of stages.entries()) { acc += s.sec; if (t < acc) return i; }
  return stages.length - 1;
};
let inFlight = 0, maxInFlight = 0;

async function fire(url, headers, sink, stage) {
  const start = now();
  inFlight++; maxInFlight = Math.max(maxInFlight, inFlight);
  const rec = { t: +start.toFixed(3), stage };
  try {
    const res = await fetch(url, { headers, signal: AbortSignal.timeout(TIMEOUT_MS) });
    const body = await res.text();
    rec.status = res.status;
    if (res.status === 200) { try { rec.mode = JSON.parse(body).mode; } catch { rec.mode = "?"; } }
    rec.retryAfter = res.headers.get("retry-after");
  } catch (e) {
    rec.status = e.name === "TimeoutError" ? "timeout" : "neterr";
    rec.err = String(e.cause?.code || e.message).slice(0, 80);
  }
  rec.ms = Math.round((now() - start) * 1000);
  inFlight--;
  sink.push(rec);
}

let sent = 0, probeSent = 0;
const pending = [];
await new Promise((resolve) => {
  const timer = setInterval(() => {
    const t = now();
    if (t >= total) { clearInterval(timer); return resolve(); }
    // expected arrivals so far = integral of the stepwise rate
    let due = 0, acc = 0;
    for (const s of stages) {
      const span = Math.min(Math.max(t - acc, 0), s.sec);
      due += span * s.rps; acc += s.sec;
    }
    const st = stageAt(t);
    while (sent < Math.floor(due)) {
      const token = tokens[sent % tokens.length];
      pending.push(fire(`${GATEWAY}/api/recommendations?limit=20`,
        { authorization: `Bearer ${token}` }, samples, st));
      sent++;
    }
    while (PROBE_RPS > 0 && probeSent < Math.floor(t * PROBE_RPS)) {
      pending.push(fire(`${STREAMING}/videos?limit=20`, {}, probes, st));
      probeSent++;
    }
  }, 5);
  const ticker = setInterval(() => {
    const t = now();
    if (t >= total) return clearInterval(ticker);
    process.stderr.write(`t=${t.toFixed(0)}s stage=${stageAt(t)} sent=${sent} done=${samples.length} inFlight=${inFlight}\n`);
  }, 10000);
});
await Promise.all(pending);

const pct = (arr, p) => {
  if (!arr.length) return null;
  const s = [...arr].sort((a, b) => a - b);
  return s[Math.min(s.length - 1, Math.ceil((p / 100) * s.length) - 1)];
};
function summarize(list, sec) {
  const by = {};
  for (const r of list) (by[r.status] ??= []).push(r.ms);
  const ok = list.filter((r) => r.status === 200);
  return {
    sent: list.length,
    offeredRps: +(list.length / sec).toFixed(1),
    ok200Rps: +(ok.length / sec).toFixed(1),
    status: Object.fromEntries(Object.entries(by).map(([k, v]) => [k, v.length])),
    modes: ok.reduce((m, r) => ((m[r.mode] = (m[r.mode] || 0) + 1), m), {}),
    errorPct: +((100 * (list.length - ok.length)) / Math.max(1, list.length)).toFixed(1),
    latency200: { p50: pct(ok.map((r) => r.ms), 50), p95: pct(ok.map((r) => r.ms), 95), p99: pct(ok.map((r) => r.ms), 99), max: pct(ok.map((r) => r.ms), 100) },
    latencyAll: { p50: pct(list.map((r) => r.ms), 50), p95: pct(list.map((r) => r.ms), 95) },
  };
}
const report = {
  gateway: GATEWAY, timeoutMs: TIMEOUT_MS, stages, maxInFlight,
  perStage: stages.map((s, i) => ({ targetRps: s.rps, seconds: s.sec,
    reco: summarize(samples.filter((r) => r.stage === i), s.sec),
    probe: summarize(probes.filter((r) => r.stage === i), s.sec) })),
};
writeFileSync(`${out}.samples.json`, JSON.stringify({ samples, probes }));
writeFileSync(`${out}.report.json`, JSON.stringify(report, null, 2));
console.log(JSON.stringify(report, null, 2));
