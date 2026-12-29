import { describe, expect, it } from 'vitest';
import { isAllowed, render, rustLibraries, withTexts } from './third-party-notices.mjs';

const library = (name, licence = 'MIT') => ({ name, version: '1.0.0', licence, url: `https://example.com/${name}`, folder: name });

describe('third-party notices', () => {
  it.each([
    ['MIT', true],
    ['MIT/Apache-2.0', true],
    ['GPL-3.0 OR MIT', true],
    ['(MIT OR Apache-2.0) AND Unicode-3.0', true],
    ['MIT AND GPL-3.0', false],
    ['MIT OR Apache-2.0 AND GPL-3.0', true],
    ['(MIT OR Apache-2.0) AND GPL-3.0', false],
    ['LicenseRef-Proprietary', false],
    ['', false],
    [undefined, false],
  ])('judges the licence %s', (licence, allowed) => expect(isAllowed(licence)).toBe(allowed));

  it('lists only what ends up in the program', () => {
    const dep = (pkg, kind) => ({ pkg, dep_kinds: [{ kind }] });
    const names = ['app', 'used', 'deeper', 'build', 'test'];
    const metadata = {
      packages: names.map((name) => ({ id: name, name, version: '1.0.0', license: 'MIT', repository: null, manifest_path: `/${name}/Cargo.toml` })),
      workspace_members: ['app'],
      resolve: {
        nodes: [
          { id: 'app', deps: [dep('used', null), dep('build', 'build'), dep('test', 'dev')] },
          { id: 'used', deps: [dep('deeper', null)] },
          ...['deeper', 'build', 'test'].map((id) => ({ id, deps: [] })),
        ],
      },
    };
    expect(rustLibraries(metadata).map((item) => item.name)).toEqual(['used', 'deeper']);
  });

  it('stops at an unknown licence and at a missing text', () => {
    const texts = (folder) => (folder === 'silent' ? [] : ['text']);
    expect(() => withTexts([library('closed', 'Proprietary'), library('silent')], texts)).toThrow(/closed 1\.0\.0 has the licence "Proprietary"[^]*silent 1\.0\.0 has no licence text/);
  });

  it('takes a missing text from where we say, and names code inside a library', () => {
    const texts = (folder) => (folder === 'tauri' ? ['tauri text'] : []);
    const result = withTexts([library('tauri'), library('tauri-plugin'), library('webview2-com-sys')], texts, (name) => `file ${name}`);
    expect(result.map((item) => [item.name, item.texts[0]])).toEqual([
      ['tauri', 'tauri text'],
      ['tauri-plugin', 'tauri text'],
      ['webview2-com-sys', 'file webview2-rs.txt'],
      ['Microsoft WebView2 Loader', 'file webview2-loader.txt'],
    ]);
  });

  it('writes each text once, with everyone who uses it', () => {
    const page = render([{ ...library('b'), texts: ['Same  \r\ntext'] }, { ...library('a'), texts: ['Same\ntext\n'] }]);
    expect(page).toContain('- a 1.0.0: MIT, https://example.com/a\n- b 1.0.0: MIT');
    expect(page.match(/Same\ntext/g)).toHaveLength(1);
    expect(page).toContain('Used by: a 1.0.0, b 1.0.0');
  });
});
