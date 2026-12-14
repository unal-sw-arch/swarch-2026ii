import http from "node:http";
import https from "node:https";
import { performance } from "node:perf_hooks";

export function request(url, { localAddress, method = "GET", headers = {}, timeoutMs = 3000 } = {}) {
  return new Promise((resolve) => {
    const started = performance.now();
    let finished = false;
    let deadline;
    function finish(result) {
      if (finished) return;
      finished = true;
      clearTimeout(deadline);
      resolve({ ...result, durationMs: performance.now() - started });
    }
    const transport = new URL(url).protocol === "https:" ? https : http;
    const req = transport.request(url, { method, localAddress, headers, agent: false }, (res) => {
      const chunks = [];
      let bytes = 0;
      res.on("data", (chunk) => {
        bytes += chunk.length;
        if (bytes > 1024 * 1024) req.destroy(new Error("response_too_large"));
        else chunks.push(chunk);
      });
      res.on("error", (error) => finish({ error: error.message }));
      res.on("end", () => {
        const body = Buffer.concat(chunks).toString("utf8");
        let json;
        try { json = JSON.parse(body); } catch { /* Invalid JSON is a failed business response in the validator. */ }
        finish({ statusCode: res.statusCode, headers: res.headers, json, sourceAddress: req.socket?.localAddress });
      });
    });
    req.on("error", (error) => finish({ error: error.message }));
    deadline = setTimeout(() => req.destroy(new Error("request_timeout")), timeoutMs);
    req.end();
  });
}

export function listen(server, host = "127.0.0.1") {
  return new Promise((resolve, reject) => {
    const onError = (error) => reject(error);
    server.once("error", onError);
    server.listen(0, host, () => {
      server.off("error", onError);
      resolve(`http://${host}:${server.address().port}`);
    });
  });
}

export function close(server) {
  return new Promise((resolve, reject) => {
    server.close((error) => error ? reject(error) : resolve());
    server.closeAllConnections();
  });
}
