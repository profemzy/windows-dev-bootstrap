import { StrictMode } from 'react';
import { createRoot } from 'react-dom/client';
import './styles/tokens.css';
import './styles/app.css';
import App from './App';

// Progressive enhancement for <input type="checkbox" switch> in Chromium/WebView2 & Firefox
if (typeof HTMLInputElement !== 'undefined' && !('switch' in HTMLInputElement.prototype)) {
  void import('input-switch-polyfill/input-switch-polyfill.css');
  void import('input-switch-polyfill');
}

createRoot(document.getElementById('root')!).render(
  <StrictMode>
    <App />
  </StrictMode>,
);
