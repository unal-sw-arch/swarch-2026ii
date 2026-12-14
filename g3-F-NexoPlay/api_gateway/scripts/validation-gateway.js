// Separate process: resource samples describe the Gateway, not the load generator.
import http from "node:http";
import { createGateway } from "../src/app.js";
import { listen } from "./http.js";

const gateway = createGateway();
const server = http.createServer(gateway.app);
const url = await listen(server);
gateway.monitor.start();
process.send({ type: "ready", url });
process.on("message", (message) => {
  if (message.type === "snapshot") process.send({ type: "snapshot", id: message.id, value: gateway.snapshot() });
  if (message.type === "stop") {
    gateway.monitor.stop();
    server.close(() => process.disconnect());
    server.closeAllConnections();
  }
});
process.on("disconnect", () => {
  gateway.monitor.stop();
  server.close();
  server.closeAllConnections();
});
