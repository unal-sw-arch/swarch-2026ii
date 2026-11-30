import http from "node:http";
import { fork } from "node:child_process";
import { once } from "node:events";
import { mkdir, writeFile } from "node:fs/promises";
import { createWriteStream } from "node:fs";
import { isIP } from "node:net";
import { resolve } from "node:path";
import { fileURLToPath } from "node:url";
import { parseArgs } from "node:util";
import { numberSetting } from "../src/wafConfig.js";
import { request, listen, close } from "./http.js";
import { runScenario } from "./scenario.js";

const { values } = parseArgs({ options: {
  target: { type: "string" }, output: { type: "string" },
  "duration-ms": { type: "string", default: "10000" },
  "legitimate-rps": { type: "string", default: "2" },
  "attack-rps": { type: "string", default: "100" },
  "latency-budget-ms": { type: "string", default: "1000" },
  "timeout-ms": { type: "string", default: "3000" },
  "legitimate-address": { type: "string", default: "127.0.0.1" },
  "attack-address": { type: "string", default: "127.0.0.2" },
  "control-address": { type: "string", default: "127.0.0.3" },
} });
const options = {
  durationMs: numberSetting("duration-ms", values["duration-ms"], { min: 1000, max: 600_000 }),
  legitimateRps: numberSetting("legitimate-rps", values["legitimate-rps"], { max: 2000, integer: false }),
  attackRps: numberSetting("attack-rps", values["attack-rps"], { max: 2000, integer: false }),
  latencyBudgetMs: numberSetting("latency-budget-ms", values["latency-budget-ms"], { max: 60_000 }),
  timeoutMs: numberSetting("timeout-ms", values["timeout-ms"], { max: 60_000 }),
  legitimateAddress: values["legitimate-address"], attackAddress: values["attack-address"],
  token: process.env.WAF_VALIDATION_TOKEN,
};
if (options.timeoutMs < options.latencyBudgetMs) throw new Error("timeout-ms must be at least latency-budget-ms");
const addresses = [options.legitimateAddress, options.attackAddress, values["control-address"]];
if (addresses.some((ip) => !isIP(ip)) || new Set(addresses).size !== 3) {
  throw new Error("Use three distinct local source IP addresses for legitimate, attack and control traffic");
}
const output = resolve(values.output ?? fileURLToPath(new URL("../../artifacts/waf", import.meta.url)));
await mkdir(output, { recursive: true });
const log = createWriteStream(resolve(output, "gateway.jsonl"));
log.on("error", (error) => { console.error(error.message); process.exitCode = 1; });
await once(log, "open");
let fixture;
let child;
const upstreamCounts = { legitimate: 0, attacker: 0, other: 0 };
const sampleEvents = [];
let detectionCount = 0;
try {
  let getSnapshot;
  if (values.target) {
    const target = new URL(values.target);
    if (!["http:", "https:"].includes(target.protocol) || target.username || target.password || target.search || target.hash || target.pathname !== "/") {
      throw new Error("target must be the Gateway origin, without credentials, path or query");
    }
    options.target = new URL("/api/recommendations", target).href;
    getSnapshot = async () => {
      const response = await request(new URL("/health", target), { localAddress: values["control-address"], timeoutMs: options.timeoutMs });
      if (response.statusCode !== 200) throw new Error(`Cannot read target metrics: ${response.error ?? response.statusCode}`);
      log.write(JSON.stringify({ event: "VALIDATION_SNAPSHOT", timestamp: new Date().toISOString(), ...response.json }) + "\n");
      return response.json;
    };
  } else {
    fixture = http.createServer((req, res) => {
      const kind = req.headers["x-waf-validation-client"];
      upstreamCounts[Object.hasOwn(upstreamCounts, kind) ? kind : "other"] += 1;
      setTimeout(() => {
        res.writeHead(200, { "Content-Type": "application/json" });
        res.end(JSON.stringify({ mode: "GENERAL", items: [{ id: "validation-video", title: "Controlled catalog fixture" }] }));
      }, 5);
    });
    const upstream = await listen(fixture);
    child = fork(fileURLToPath(new URL("./validation-gateway.js", import.meta.url)), [], {
      env: { ...process.env, AUTH_URL: upstream, PROCESSING_URL: upstream, RECOMMENDATION_URL: upstream, INTERACTIONS_URL: upstream, JWT_SECRET: "validation-only-not-for-production" },
      stdio: ["ignore", "pipe", "pipe", "ipc"],
    });
    const partials = { stdout: "", stderr: "" };
    const consumeLog = (data, stream) => {
      partials[stream] += data.toString();
      const lines = partials[stream].split("\n");
      partials[stream] = lines.pop();
      for (const line of lines) {
        log.write(line + "\n");
        let event;
        try { event = JSON.parse(line); } catch { continue; }
        if (event.event === "WAF_RESOURCE_SAMPLE") sampleEvents.push(event);
        if (event.event === "WAF_ALERT") detectionCount += 1;
      }
    };
    child.stdout.on("data", (data) => consumeLog(data, "stdout"));
    child.stderr.on("data", (data) => consumeLog(data, "stderr"));
    const [ready] = await Promise.race([
      once(child, "message"),
      once(child, "exit").then(([code]) => { throw new Error(`Validation Gateway exited before startup (${code}); see gateway.jsonl`); }),
    ]);
    if (ready.type !== "ready") throw new Error("Validation Gateway did not start");
    options.target = `${ready.url}/api/recommendations`;
    let requestId = 0;
    getSnapshot = () => new Promise((resolveSnapshot, reject) => {
      const id = ++requestId;
      const onMessage = (message) => {
        if (message.type === "snapshot" && message.id === id) {
          cleanup(); resolveSnapshot(message.value);
        }
      };
      const onExit = () => { cleanup(); reject(new Error("Validation Gateway exited during the test")); };
      const timeout = setTimeout(() => { cleanup(); reject(new Error("Gateway metrics timed out")); }, options.timeoutMs);
      function cleanup() { clearTimeout(timeout); child.off("message", onMessage); child.off("exit", onExit); }
      child.on("message", onMessage); child.once("exit", onExit);
      child.send({ type: "snapshot", id });
    });
  }
  const report = await runScenario(options, getSnapshot);
  report.scope = values.target ? "deployed-gateway-and-recommendation-service" : "real-gateway-with-controlled-catalog-fixture";
  report.resourceScope = "Gateway Node.js process; load generator excluded; downstream resources are not measured";
  report.runtime = { node: process.version, platform: process.platform, architecture: process.arch };
  if (!values.target) {
    report.upstream = upstreamCounts;
    report.resourceSamples = sampleEvents;
    report.checks.blockedTrafficNeverReachedUpstream = upstreamCounts.attacker === (report.attack.attacker.statuses[200] ?? 0);
    report.checks.detectionLogCollected = detectionCount > 0;
    report.passed = Object.values(report.checks).every(Boolean);
  }
  await writeFile(resolve(output, "report.json"), JSON.stringify(report, null, 2) + "\n");
  console.log(JSON.stringify({ passed: report.passed, scope: report.scope, baselineSuccessRate: report.baseline.legitimate.successRate, attackSuccessRate: report.attack.legitimate.successRate, attackBlocked: report.attack.attacker.statuses[429] ?? 0, checks: report.checks, report: resolve(output, "report.json") }, null, 2));
  if (!report.passed) process.exitCode = 1;
} catch (error) {
  await writeFile(resolve(output, "report.json"), JSON.stringify({ passed: false, timestamp: new Date().toISOString(), error: error.message }, null, 2) + "\n");
  console.error(error.message);
  process.exitCode = 1;
} finally {
  if (child && child.exitCode === null) {
    const exited = once(child, "exit");
    if (child.connected) child.send({ type: "stop" });
    const deadline = setTimeout(() => child.kill(), 3000);
    await exited;
    clearTimeout(deadline);
  }
  if (fixture) await close(fixture);
  if (!log.destroyed) {
    log.end();
    await once(log, "finish");
  }
}
