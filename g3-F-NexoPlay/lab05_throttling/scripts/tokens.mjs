// Runs inside the api-gateway container: signs one JWT per seeded user with the
// gateway's own JWT_SECRET (the secret never leaves the container).
import jwt from "/app/node_modules/jsonwebtoken/index.js";
let input = "";
for await (const chunk of process.stdin) input += chunk;
const { userIds } = JSON.parse(input);
const tokens = userIds.map((sub) =>
  jwt.sign({ sub, role: "user", name: "loadtest" }, process.env.JWT_SECRET, { expiresIn: "3h" }));
process.stdout.write(JSON.stringify(tokens));
