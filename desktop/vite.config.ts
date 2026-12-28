import { defineConfig, type Plugin } from 'vite';
import react from '@vitejs/plugin-react';

const host = process.env.TAURI_DEV_HOST;

function fixSwitchPolyfillCssUrl(): Plugin {
  return {
    name: 'fix-input-switch-polyfill-css-url',
    transform(code, id) {
      if (id.includes('input-switch-polyfill') && code.includes('import.meta.resolve')) {
        return {
          code: code.replace(
            /fetch\(import\.meta\.resolve\('\.\/input-switch-polyfill\.css'\)\)[\s\S]*?\.then\(\(css\)\s*=>\s*new CSSStyleSheet\(\)\.replace\(css\)\)/,
            'Promise.resolve(new CSSStyleSheet())',
          ),
          map: null,
        };
      }
      return null;
    },
  };
}

export default defineConfig({
  plugins: [fixSwitchPolyfillCssUrl(), react()],
  optimizeDeps: {
    exclude: ['input-switch-polyfill'],
  },
  clearScreen: false,
  build: {
    target: 'esnext',
  },
  server: {
    port: 1420,
    strictPort: true,
    host: host || '127.0.0.1',
    hmr: host
      ? {
          protocol: 'ws',
          host,
          port: 1421,
        }
      : undefined,
    watch: {
      ignored: ['**/src-tauri/**'],
    },
  },
});
