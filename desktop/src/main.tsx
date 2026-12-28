import { isTauri } from '@tauri-apps/api/core';
import { StrictMode, type ReactNode } from 'react';
import { createRoot } from 'react-dom/client';
import { App } from './App';
import { AppProvider, errorText } from './app-state';
import type { Backend } from './services/backend';
import { tauriBackend } from './services/tauri';
import { applyTheme, storedTheme } from './services/theme';
import './styles/tokens.css';
import './styles/app.css';

async function pickBackend(): Promise<Backend> {
  if (isTauri()) return tauriBackend;
  if (__PREVIEW__) return (await import('./services/preview')).previewBackend;
  throw new Error('Open this page in the WinDev Bootstrap app.');
}

const root = createRoot(document.getElementById('root')!);
const render = (content: ReactNode) => root.render(<StrictMode>{content}</StrictMode>);

applyTheme(storedTheme());
try {
  const backend = await pickBackend();
  // The title bar does not follow the page.
  const theme = storedTheme();
  void backend.setTheme(theme === 'system' ? null : theme).catch(() => {});
  const [startup, source] = await Promise.all([backend.startup(), backend.loadCatalog()]);
  render(
    <AppProvider backend={backend} startup={startup} source={source}>
      <App />
    </AppProvider>,
  );
} catch (e) {
  render(<main className="page__scroll selectable">WinDev Bootstrap could not start. {errorText(e)}</main>);
}
