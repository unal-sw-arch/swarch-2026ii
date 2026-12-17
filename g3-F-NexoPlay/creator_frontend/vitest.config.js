import { defineConfig, mergeConfig } from "vitest/config";
import viteConfig from "./vite.config";

export default mergeConfig(
  viteConfig,
  defineConfig({
    esbuild: { jsx: "automatic" },
    test: {
      environment: "jsdom",
      include: ["checks/**/*.test.jsx"],
      setupFiles: ["./checks/setup.js"],
    },
  }),
);
