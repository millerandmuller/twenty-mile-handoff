import { resolve } from "node:path";
import { defineConfig } from "vitest/config";

// Two pages: the hospital board (index) and the Chrome composer.
// The shared folder sits outside the web root, so the dev server must be allowed to read it.
export default defineConfig({
  server: { fs: { allow: [resolve(import.meta.dirname, "..")] } },
  build: {
    rollupOptions: {
      input: {
        board: resolve(import.meta.dirname, "index.html"),
        compose: resolve(import.meta.dirname, "compose.html"),
      },
    },
  },
  test: { include: ["src/**/*.test.ts"] },
});
