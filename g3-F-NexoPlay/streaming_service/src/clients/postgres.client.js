
import pg from "pg";
import { env } from "../../env.js";

const { Pool } = pg;

export const pool = new Pool({
  ...env.postgres,
  max: 10,
  connectionTimeoutMillis: 5000,
  idleTimeoutMillis: 30000,
  // A query on a connection to a database host that stopped answering would
  // otherwise wait for TCP to give up (minutes). With a bound, the query fails,
  // the pool discards that connection and the next one is opened through the
  // Service, which after a failover points to the promoted standby.
  query_timeout: Number(process.env.POSTGRES_QUERY_TIMEOUT_MS || 10000),
  keepAlive: true
});

pool.on("error", (error) => {
  console.error("Error on idle PostgreSQL connection:", error.message);
});

export async function closePostgres() {
  await pool.end();
}
