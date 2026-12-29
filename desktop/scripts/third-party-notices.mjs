#!/usr/bin/env node
// Writes the licence texts of every library inside the app to its resources. Most licences ask for that.
//
// Fails when a library has a licence that is not on the list below, or has no licence text, so that a new library
// cannot slip in unnoticed.
import { execFileSync } from 'node:child_process';
import { existsSync, mkdirSync, readdirSync, readFileSync, realpathSync, writeFileSync } from 'node:fs';
import { dirname, join, resolve } from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';

const HERE = dirname(fileURLToPath(import.meta.url));
const DESKTOP = resolve(HERE, '..');
const TARGET = 'x86_64-pc-windows-msvc';

/** Licences approved by the Open Source Initiative, and CC0, that we accept. */
const ALLOWED = ['0BSD', 'Apache-2.0', 'BSD-2-Clause', 'BSD-3-Clause', 'CC0-1.0', 'ISC', 'MIT', 'MIT-0', 'MPL-2.0', 'Unicode-3.0', 'Unlicense', 'Zlib'];

/** Libraries that are published without their licence text: another library with the same one, or a file in licences/. */
const TEXT_FROM = {
  'alloc-stdlib': { library: 'alloc-no-stdlib' },
  selectors: { library: 'cssparser' },
  'tauri-plugin': { library: 'tauri' },
  'webview2-com': { file: 'webview2-rs.txt' },
  'webview2-com-macros': { file: 'webview2-rs.txt' },
  'webview2-com-sys': { file: 'webview2-rs.txt' },
};

/** Code that a library brings along from someone else. */
const INSIDE = [{ inside: 'webview2-com-sys', name: 'Microsoft WebView2 Loader', licence: 'BSD-3-Clause', url: 'https://www.nuget.org/packages/Microsoft.Web.WebView2', file: 'webview2-loader.txt' }];

/** True when an SPDX expression can be met with allowed licences only. A "/" is the old way to write OR. */
export function isAllowed(expression) {
  const tokens = (expression ?? '').replaceAll('/', ' OR ').match(/\(|\)|[^\s()]+/g) ?? [];
  let at = 0;
  const one = () => {
    if (tokens[at] !== '(') return ALLOWED.includes(tokens[at++]);
    at += 1;
    const inner = either();
    if (tokens[at++] !== ')') throw new Error(`Cannot read the licence "${expression}"`);
    return inner;
  };
  const both = () => {
    let ok = one();
    while (tokens[at] === 'AND') { at += 1; ok = one() && ok; }
    return ok;
  };
  const either = () => {
    let ok = both();
    while (tokens[at] === 'OR') { at += 1; ok = both() || ok; }
    return ok;
  };
  return either() && at === tokens.length;
}

/** The licence files at the top of a library's folder. */
function textsIn(folder) {
  return readdirSync(folder, { withFileTypes: true })
    .filter((entry) => entry.isFile() && /^(?:licen[cs]e|copying|notice|unlicense)/i.test(entry.name))
    .map((entry) => entry.name)
    .sort()
    .map((name) => readFileSync(join(folder, name), 'utf8'));
}

/** Rust libraries that end up in the Windows program: normal dependencies, not those for building or testing. */
export function rustLibraries(metadata) {
  const packages = new Map(metadata.packages.map((item) => [item.id, item]));
  const nodes = new Map(metadata.resolve.nodes.map((node) => [node.id, node]));
  const found = new Set();
  const visit = (id) => {
    if (found.has(id)) return;
    found.add(id);
    for (const dep of nodes.get(id).deps) if (dep.dep_kinds.some((kind) => kind.kind === null)) visit(dep.pkg);
  };
  metadata.workspace_members.forEach(visit);
  return [...found]
    .filter((id) => !metadata.workspace_members.includes(id))
    .map((id) => packages.get(id))
    .map((item) => ({ name: item.name, version: item.version, licence: item.license, url: item.repository, folder: dirname(item.manifest_path) }));
}

/** The libraries in the app's frontend, as Node.js would find them. */
function frontendLibraries() {
  const found = new Map();
  const visit = (name, from) => {
    let at = from;
    while (!existsSync(join(at, 'node_modules', name, 'package.json'))) {
      if (dirname(at) === at) throw new Error(`${name} is not installed. Run pnpm install first.`);
      at = dirname(at);
    }
    const folder = realpathSync(join(at, 'node_modules', name));
    if (found.has(folder)) return;
    const item = JSON.parse(readFileSync(join(folder, 'package.json'), 'utf8'));
    const url = typeof item.repository === 'string' ? item.repository : item.repository?.url;
    found.set(folder, { name, version: item.version, licence: item.license, url: url?.replace(/^git\+/, '').replace(/\.git$/, ''), folder });
    for (const dep of Object.keys(item.dependencies ?? {})) visit(dep, folder);
  };
  for (const name of Object.keys(JSON.parse(readFileSync(join(DESKTOP, 'package.json'), 'utf8')).dependencies)) visit(name, DESKTOP);
  return [...found.values()];
}

/** Adds the texts to each library, and says what is wrong instead of leaving something out. */
export function withTexts(libraries, read = textsIn, readFile = (name) => readFileSync(join(HERE, 'licences', name), 'utf8')) {
  const problems = [];
  const own = new Map(libraries.map((item) => [item, read(item.folder)]));
  const result = libraries.map((item) => {
    if (!isAllowed(item.licence)) problems.push(`${item.name} ${item.version} has the licence "${item.licence}", which is not on the list`);
    let texts = own.get(item);
    if (texts.length === 0) {
      const from = TEXT_FROM[item.name];
      if (from?.file) texts = [readFile(from.file)];
      else if (from) texts = own.get(libraries.find((other) => other.name === from.library)) ?? [];
    }
    if (texts.length === 0) problems.push(`${item.name} ${item.version} has no licence text`);
    return { ...item, texts };
  });
  if (problems.length > 0) throw new Error(`Check these libraries in scripts/third-party-notices.mjs:\n${problems.join('\n')}`);
  for (const extra of INSIDE) if (libraries.some((item) => item.name === extra.inside)) result.push({ ...extra, version: '', texts: [readFile(extra.file)] });
  return result;
}

/** One document: the list of libraries, then each different text once with the libraries that use it. */
export function render(libraries) {
  const label = (item) => `${item.name} ${item.version}`.trim();
  const sorted = [...libraries].sort((a, b) => (label(a).toLowerCase() < label(b).toLowerCase() ? -1 : 1));
  const texts = new Map();
  for (const item of sorted) {
    for (const raw of item.texts) {
      const text = raw.replace(/^\uFEFF/, '').replace(/\r\n?/g, '\n').replace(/[ \t]+$/gm, '').trim();
      if (!texts.has(text)) texts.set(text, new Set());
      texts.get(text).add(label(item));
    }
  }
  const line = '='.repeat(80);
  return [
    'WinDev Bootstrap contains the libraries below. Their licences follow the list.',
    'The tools that WinDev Bootstrap installs are not part of it and have their own licences.',
    '',
    ...sorted.map((item) => `- ${label(item)}: ${item.licence}${item.url ? `, ${item.url}` : ''}`),
    ...[...texts].flatMap(([text, users]) => ['', line, `Used by: ${[...users].join(', ')}`, line, '', text]),
    '',
  ].join('\n');
}

function write() {
  const metadata = execFileSync('cargo', ['metadata', '--format-version', '1', '--locked', '--filter-platform', TARGET], {
    cwd: join(DESKTOP, 'src-tauri'),
    encoding: 'utf8',
    maxBuffer: 256 * 1024 * 1024,
    stdio: ['ignore', 'pipe', 'inherit'],
  });
  const libraries = withTexts([...rustLibraries(JSON.parse(metadata)), ...frontendLibraries()]);
  const target = join(DESKTOP, 'src-tauri', 'resources');
  mkdirSync(target, { recursive: true });
  writeFileSync(join(target, 'THIRD-PARTY-NOTICES.txt'), render(libraries));
  console.log(`Wrote the licences of ${libraries.length} libraries.`);
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) write();
