// Lab 6 Part B: write workload for the failover test. Inserts one completed
// catalog entry into video_metadata through the metadata-db Service every
// INTERVAL_MS, with a sequence number in the title, and prints one JSON line
// per attempt. ok=true means the commit was acknowledged to the client; the
// test then checks that every acknowledged row exists on the new primary.
// It stands in for Processing/Encoder, which publish catalog entries.
import { createRequire } from "node:module";

const pg = createRequire("/app/package.json")("pg");
const RUN = process.env.RUN_ID ?? "run";
const INTERVAL_MS = Number(process.env.INTERVAL_MS ?? 200);
const OWNER = "00000000-0000-4000-8000-000000000006";

const pool = new pg.Pool({
  host: process.env.POSTGRES_HOST ?? "metadata-db",
  port: 5432,
  user: process.env.POSTGRES_USER,
  password: process.env.POSTGRES_PASSWORD,
  database: process.env.POSTGRES_DB ?? "metadataba_db",
  max: 1,
  connectionTimeoutMillis: 1000,
  query_timeout: 1500,
});
pool.on("error", () => {});

const SQL = `INSERT INTO video_metadata (id, owner_id, title, category, status, processed_at)
             VALUES (gen_random_uuid(), $1, $2, 'lab06-failover', 'COMPLETED', now())
             RETURNING inet_server_addr()::text AS server`;

for (let seq = 1; ; seq++) {
  const next = performance.now() + INTERVAL_MS;
  const ts = new Date().toISOString();
  const started = performance.now();
  const title = `lab06-${RUN}-${String(seq).padStart(6, "0")}`;
  try {
    const { rows: [row] } = await pool.query(SQL, [OWNER, title]);
    console.log(JSON.stringify({ ts, seq, ok: true, ms: Math.round(performance.now() - started), server: row.server }));
  } catch (error) {
    console.log(JSON.stringify({ ts, seq, ok: false, ms: Math.round(performance.now() - started), error: error.code ?? error.message }));
  }
  await new Promise((resolve) => setTimeout(resolve, Math.max(0, next - performance.now())));
}
