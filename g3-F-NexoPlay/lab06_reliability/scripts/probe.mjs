// In-cluster client for Lab 6 Part A. Runs inside a Pod, sends GET requests to
// the Streaming Service through its ClusterIP Service and prints one JSON line
// per request: time, status, latency and the replica that answered. For the
// catalog (/videos) it also records the title of the newest entry, which Part B
// uses to measure the freshness of the data served after a failover.
const target = process.env.TARGET ?? "http://streaming-service.nexoplay.svc.cluster.local/videos";
const intervalMs = Number(process.env.INTERVAL_MS ?? 100);
const timeoutMs = Number(process.env.TIMEOUT_MS ?? 2000);
// CONCURRENT=1 (Part B): start a request every interval even if the previous
// one has not finished, so one slow request does not hide the moment the
// service recovers. Lines may then be printed out of timestamp order.
const concurrent = process.env.CONCURRENT === "1";

async function probe() {
  const ts = new Date().toISOString();
  const started = performance.now();
  try {
    const res = await fetch(target, { signal: AbortSignal.timeout(timeoutMs), headers: { connection: "close" } });
    const body = await res.text();
    let newest;
    try { newest = JSON.parse(body).items?.[0]?.title; } catch { /* not the catalog */ }
    return { ts, status: res.status, ms: Math.round(performance.now() - started), servedBy: res.headers.get("x-served-by"), ...(newest && { newest }) };
  } catch (error) {
    return { ts, status: 0, ms: Math.round(performance.now() - started), error: error.cause?.code ?? error.name };
  }
}

for (;;) {
  const next = performance.now() + intervalMs;
  if (concurrent) probe().then((r) => console.log(JSON.stringify(r)));
  else console.log(JSON.stringify(await probe()));
  await new Promise((resolve) => setTimeout(resolve, Math.max(0, next - performance.now())));
}
