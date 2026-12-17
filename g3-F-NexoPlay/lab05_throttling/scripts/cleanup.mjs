// Runs inside recommendation-service: removes only the seeded load-test data.
import { postgresPool } from "/app/src/config/postgres.js";
import { qdrantClient } from "/app/src/config/qdrant.js";
import { env } from "/app/src/config/env.js";

const filter = { must: [{ key: "loadtest", match: { value: "reco-throttle" } }] };
await qdrantClient.delete(env.videoCollection, { wait: true, filter });
await qdrantClient.delete(env.userCollection, { wait: true, filter });
const r = await postgresPool.query(
  `DELETE FROM video_metadata WHERE owner_id = '00000000-0000-4000-8000-00000000beef' AND title LIKE 'LOADTEST video %'`);
await postgresPool.end();
console.log(`deleted ${r.rowCount} video rows and tagged Qdrant points`);
