import react from '@vitejs/plugin-react';
import { defineConfig } from 'vitest/config';

// The Tauri CLI sets this for `tauri dev` and `tauri build`. Without it this is the browser preview, the only
// build that may contain sample data.
const isApp = Boolean(process.env.TAURI_ENV_PLATFORM);
const host = process.env.TAURI_DEV_HOST;

export default defineConfig({
  plugins: [react()],
  define: { __PREVIEW__: JSON.stringify(!isApp) },
  clearScreen: false,
  build: { target: 'chrome123' },
  server: {
    port: 1420,
    strictPort: true,
    host: host || '127.0.0.1',
    // The preview reads the catalog from the repository root.
    fs: { allow: ['..'] },
    watch: { ignored: ['**/src-tauri/**'] },
  },
  test: { environment: 'node', include: ['src/**/*.test.ts', 'scripts/**/*.test.mjs'] },
});
