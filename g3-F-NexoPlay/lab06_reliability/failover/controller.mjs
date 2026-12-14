// Lab 6 Part B: failover controller of the Metadata DB warm spare.
//
// Every PERIOD_MS it reads the roles (ConfigMap metadata-db-state), finds the
// Pods and checks both instances over SQL:
//   - primary healthy  = answers within CHECK_TIMEOUT_MS and is not in recovery;
//   - standby healthy  = answers and is in recovery (replaying WAL).
// While the primary is healthy it keeps the client Service's EndpointSlice on
// the primary's IP. After FAILURE_THRESHOLD consecutive failed checks, and only
// if the standby is healthy, it fails over:
//   1. removes the failed primary from the Service (no client reaches it);
//   2. fences it: scales its StatefulSet to 0, so it cannot come back as a
//      second primary when its node returns;
//   3. promotes the standby with pg_promote();
//   4. points the Service to the promoted instance;
//   5. records the new roles. There is no automatic failback.
// Each step is logged as one JSON line with its timestamp.
import { readFileSync } from "node:fs";
import https from "node:https";
import { createRequire } from "node:module";

const pg = createRequire("/app/package.json")("pg");

const NS = process.env.NAMESPACE ?? "nexoplay";
const SERVICE = process.env.SERVICE ?? "metadata-db";
const STATE = process.env.STATE_CONFIGMAP ?? "metadata-db-state";
const SLICE = `${SERVICE}-primary`;
const PERIOD_MS = Number(process.env.PERIOD_MS ?? 1000);
const CHECK_TIMEOUT_MS = Number(process.env.CHECK_TIMEOUT_MS ?? 800);
const FAILURE_THRESHOLD = Number(process.env.FAILURE_THRESHOLD ?? 3);
const HEARTBEAT_EVERY = Number(process.env.HEARTBEAT_EVERY ?? 5);
const FIELD_MANAGER = "metadata-db-failover";
const db = {
  port: 5432,
  user: process.env.POSTGRES_USER,
  password: process.env.POSTGRES_PASSWORD,
  database: process.env.POSTGRES_DB ?? "metadataba_db",
};

const log = (event, fields = {}) =>
  console.log(JSON.stringify({ ts: new Date().toISOString(), event, ...fields }));
const sleep = (ms) => new Promise((resolve) => setTimeout(resolve, ms));

// --- Kubernetes API (in-cluster ServiceAccount) --------------------------
const SA = "/var/run/secrets/kubernetes.io/serviceaccount";
const agent = new https.Agent({ ca: readFileSync(`${SA}/ca.crt`), keepAlive: true });

function kube(method, path, body, contentType = "application/json") {
  return new Promise((resolve, reject) => {
    const req = https.request(
      {
        host: process.env.KUBERNETES_SERVICE_HOST,
        port: process.env.KUBERNETES_SERVICE_PORT,
        method, path, agent, timeout: 3000,
        headers: {
          // Bound tokens are rotated on disk: read it on every call.
          authorization: `Bearer ${readFileSync(`${SA}/token`, "utf8")}`,
          accept: "application/json",
          ...(body ? { "content-type": contentType } : {}),
        },
      },
      (res) => {
        let data = "";
        res.on("data", (chunk) => (data += chunk));
        res.on("end", () => {
          const json = data ? JSON.parse(data) : null;
          if (res.statusCode >= 400) reject(new Error(`${method} ${path}: ${res.statusCode} ${json?.message ?? data}`));
          else resolve(json);
        });
      },
    );
    req.on("timeout", () => req.destroy(new Error("Kubernetes API timeout")));
    req.on("error", reject);
    if (body) req.write(JSON.stringify(body));
    req.end();
  });
}

const apply = (path, body) =>
  kube("PATCH", `${path}?fieldManager=${FIELD_MANAGER}&force=true`, body, "application/apply-patch+yaml");

async function readState() {
  const cm = await kube("GET", `/api/v1/namespaces/${NS}/configmaps/${STATE}`);
  return cm.data ?? {};
}

function writeState(data) {
  return kube("PATCH", `/api/v1/namespaces/${NS}/configmaps/${STATE}`, { data }, "application/merge-patch+json");
}

async function readPods() {
  const list = await kube("GET", `/api/v1/namespaces/${NS}/pods?labelSelector=app%3Dmetadata-db`);
  const pods = {};
  for (const p of list.items) {
    pods[p.metadata.labels.instance] = {
      name: p.metadata.name,
      ip: p.status.podIP,
      node: p.spec.nodeName,
      deleting: Boolean(p.metadata.deletionTimestamp),
    };
  }
  return pods;
}

// --- Client route: the Service's only EndpointSlice ----------------------
let routedTo; // "ip/pod" currently written, or "" for no endpoint

async function route(pod) {
  const key = pod ? `${pod.ip}/${pod.name}` : "";
  if (key === routedTo) return false;
  await apply(`/apis/discovery.k8s.io/v1/namespaces/${NS}/endpointslices/${SLICE}`, {
    apiVersion: "discovery.k8s.io/v1",
    kind: "EndpointSlice",
    metadata: {
      name: SLICE,
      namespace: NS,
      labels: {
        "kubernetes.io/service-name": SERVICE,
        "endpointslice.kubernetes.io/managed-by": `${FIELD_MANAGER}.nexoplay`,
      },
    },
    addressType: "IPv4",
    ports: [{ name: "postgres", port: 5432, protocol: "TCP" }],
    endpoints: pod
      ? [{ addresses: [pod.ip], conditions: { ready: true }, nodeName: pod.node,
           targetRef: { kind: "Pod", namespace: NS, name: pod.name } }]
      : [],
  });
  log("route_set", { service: SERVICE, endpoint: pod ? { pod: pod.name, ip: pod.ip, node: pod.node } : null });
  routedTo = key;
  return true;
}

// --- Health checks over SQL ----------------------------------------------
const PRIMARY_SQL = `
  SELECT pg_current_wal_lsn()::text AS lsn,
         coalesce((SELECT json_agg(json_build_object(
                     'standby', application_name, 'state', state,
                     'replay_lsn', replay_lsn::text,
                     'lag_bytes', pg_wal_lsn_diff(pg_current_wal_lsn(), replay_lsn),
                     'replay_lag_ms', round(extract(epoch FROM replay_lag) * 1000)))
                   FROM pg_stat_replication), '[]') AS replicas`;
const STANDBY_SQL = `
  SELECT pg_last_wal_receive_lsn()::text AS received_lsn,
         pg_last_wal_replay_lsn()::text AS lsn,
         pg_last_xact_replay_timestamp() AS last_replayed_commit,
         (SELECT status FROM pg_stat_wal_receiver) AS receiver`;

async function check(pod) {
  if (!pod?.ip) return { ok: false, error: "no pod" };
  const started = Date.now();
  const client = new pg.Client({ ...db, host: pod.ip, connectionTimeoutMillis: CHECK_TIMEOUT_MS, query_timeout: CHECK_TIMEOUT_MS });
  client.on("error", () => {});
  try {
    await client.connect();
    const { rows: [{ recovery }] } = await client.query("SELECT pg_is_in_recovery() AS recovery");
    const { rows: [info] } = await client.query(recovery ? STANDBY_SQL : PRIMARY_SQL);
    return { ok: true, recovery, ms: Date.now() - started, ...info };
  } catch (error) {
    return { ok: false, ms: Date.now() - started, error: error.code ?? error.message };
  } finally {
    client.end().catch(() => {});
  }
}

async function promote(pod) {
  const client = new pg.Client({ ...db, host: pod.ip, connectionTimeoutMillis: 2000, query_timeout: 35000 });
  client.on("error", () => {});
  await client.connect();
  try {
    const { rows: [{ promoted }] } = await client.query("SELECT pg_promote(true, 30) AS promoted");
    const { rows: [after] } = await client.query("SELECT pg_is_in_recovery() AS recovery, pg_current_wal_lsn()::text AS lsn");
    return { promoted, ...after };
  } finally {
    await client.end().catch(() => {});
  }
}

// --- Control loop ----------------------------------------------------------
let failures = 0;
let firstFailedAt = null;
let lastOk = null; // { at, lsn } of the primary's last good check
let tick = 0;

async function failover(state, pods, standbyCheck) {
  const oldPrimary = state.primary;
  const newPrimary = state.standby;
  const detectedAt = Date.now();
  log("failure_detected", {
    failed_primary: oldPrimary, node: pods[oldPrimary]?.node, consecutive_failures: failures,
    first_failed_check: new Date(firstFailedAt).toISOString(), last_ok_check: lastOk?.at,
    primary_lsn_at_last_ok: lastOk?.lsn, standby: newPrimary,
    standby_replay_lsn: standbyCheck.lsn, standby_last_replayed_commit: standbyCheck.last_replayed_commit,
  });

  await route(null);
  log("old_primary_unrouted", { instance: oldPrimary });

  await kube("PATCH", `/apis/apps/v1/namespaces/${NS}/statefulsets/${oldPrimary}/scale`,
    { spec: { replicas: 0 } }, "application/merge-patch+json");
  log("old_primary_fenced", { statefulset: oldPrimary, replicas: 0 });

  const t = Date.now();
  const result = await promote(pods[newPrimary]);
  log("standby_promoted", { instance: newPrimary, pod: pods[newPrimary].name, promote_ms: Date.now() - t, ...result });
  if (!result.promoted || result.recovery) throw new Error(`promotion of ${newPrimary} did not complete`);

  await route(pods[newPrimary]);
  await writeState({
    primary: newPrimary, standby: "", previous_primary: oldPrimary,
    epoch: String(Number(state.epoch ?? 0) + 1), last_failover_at: new Date(detectedAt).toISOString(),
  });
  log("failover_completed", {
    new_primary: newPrimary, fenced: oldPrimary,
    detection_ms: detectedAt - firstFailedAt,
    takeover_ms: Date.now() - detectedAt,
    since_last_ok_check_ms: lastOk ? Date.now() - Date.parse(lastOk.at) : null,
  });
  failures = 0;
  firstFailedAt = null;
}

async function step() {
  tick++;
  const state = await readState();
  if (!state.primary) return log("no_state", { configmap: STATE });
  const pods = await readPods();
  const [p, s] = await Promise.all([check(pods[state.primary]), state.standby ? check(pods[state.standby]) : null]);
  const primaryOk = p.ok && p.recovery === false;
  const standbyOk = Boolean(s?.ok && s.recovery === true);

  if (primaryOk) {
    if (failures > 0) log("primary_check_recovered", { primary: state.primary, after_failures: failures });
    failures = 0;
    firstFailedAt = null;
    lastOk = { at: new Date().toISOString(), lsn: p.lsn };
    const changed = await route(pods[state.primary]);
    if (changed || tick % HEARTBEAT_EVERY === 0) {
      log("heartbeat", {
        primary: { instance: state.primary, node: pods[state.primary].node, lsn: p.lsn, replicas: p.replicas, check_ms: p.ms },
        standby: state.standby
          ? { instance: state.standby, node: pods[state.standby]?.node, healthy: standbyOk, replay_lsn: s?.lsn,
              receiver: s?.receiver, last_replayed_commit: s?.last_replayed_commit, error: s?.error }
          : null,
      });
    }
    return;
  }

  failures++;
  if (failures === 1) firstFailedAt = Date.now();
  log("primary_check_failed", {
    primary: state.primary, node: pods[state.primary]?.node, consecutive_failures: failures,
    threshold: FAILURE_THRESHOLD, error: p.error ?? "primary is in recovery", check_ms: p.ms,
  });
  if (failures < FAILURE_THRESHOLD) return;
  if (!standbyOk) {
    return log("failover_blocked", { reason: "no healthy warm standby", standby: state.standby || null, error: s?.error });
  }
  await failover(state, pods, s);
}

log("controller_started", { namespace: NS, service: SERVICE, period_ms: PERIOD_MS,
  check_timeout_ms: CHECK_TIMEOUT_MS, failure_threshold: FAILURE_THRESHOLD });
for (;;) {
  const started = Date.now();
  try {
    await step();
  } catch (error) {
    log("controller_error", { error: error.message });
  }
  await sleep(Math.max(0, PERIOD_MS - (Date.now() - started)));
}
