// Runs inside the recommendation-service container (cwd /app) so it reuses its
// pg/qdrant clients and env. Seeds synthetic COMPLETED videos + READY vectors.
// Every seeded record is tagged so cleanup.mjs can remove exactly these.
import { randomUUID } from "node:crypto";
import { postgresPool } from "/app/src/config/postgres.js";
import { qdrantClient } from "/app/src/config/qdrant.js";
import { env } from "/app/src/config/env.js";

const VIDEOS = Number(process.env.SEED_VIDEOS || 200);
const USERS = Number(process.env.SEED_USERS || 300);
const DIM = 384;
const OWNER = "00000000-0000-4000-8000-00000000beef";
const tag = { loadtest: "reco-throttle" };

function unitVector() {
  const v = Array.from({ length: DIM }, () => Math.random() * 2 - 1);
  const n = Math.hypot(...v);
  return v.map((x) => x / n);
}
const space = {
  embedding_model_version: env.embeddingModelVersion,
  text_template_version: env.textTemplateVersion,
};
const categories = ["music", "education", "gaming", "sports", "news"];

const videoIds = Array.from({ length: VIDEOS }, () => randomUUID());
for (const [i, id] of videoIds.entries()) {
  await postgresPool.query(
    `INSERT INTO video_metadata (id, owner_id, title, description, category, status,
       thumbnail_object_key, duration_seconds, width, height, processed_at)
     VALUES ($1, $2, $3, 'synthetic load-test video', $4, 'COMPLETED',
       NULL, 60, 1280, 720, now())`,
    [id, OWNER, `LOADTEST video ${i}`, categories[i % categories.length]],
  );
}
await qdrantClient.upsert(env.videoCollection, {
  wait: true,
  points: videoIds.map((id) => ({
    id, vector: unitVector(),
    payload: { video_id: id, status: "READY", ...space, ...tag },
  })),
});

const userIds = Array.from({ length: USERS }, () => randomUUID());
for (let i = 0; i < userIds.length; i += 100) {
  await qdrantClient.upsert(env.userCollection, {
    wait: true,
    points: userIds.slice(i, i + 100).map((id) => ({
      id, vector: unitVector(),
      payload: { user_id: id, status: "READY", ...space, ...tag },
    })),
  });
}
await postgresPool.end();
process.stdout.write(JSON.stringify({ videoIds, userIds }));
