import { createGateway } from "./app.js";

const gateway = createGateway();
const server = gateway.app.listen(6767, () => {
  gateway.monitor.start();
  console.log(JSON.stringify({ event: "GATEWAY_STARTED", port: 6767, waf: gateway.limiter.snapshot().config, resources: gateway.monitor.snapshot().config }));
});

let stopping = false;
function shutdown() {
  if (stopping) return;
  stopping = true;
  gateway.monitor.stop();
  server.close(() => process.exit(0));
  setTimeout(() => process.exit(1), 10_000).unref();
}
server.on("error", (error) => {
  gateway.monitor.stop();
  console.error(error);
  process.exitCode = 1;
});
process.once("SIGTERM", shutdown);
process.once("SIGINT", shutdown);
