import { defineConfig } from "vitest/config";

export default defineConfig({
  test: {
    include: ["test/**/*.test.ts"],
    testTimeout: 30_000,
    hookTimeout: 30_000,
    // Miniflare her testte ayrı bir workerd süreci açar; sıralı çalıştır.
    fileParallelism: false,
  },
});
