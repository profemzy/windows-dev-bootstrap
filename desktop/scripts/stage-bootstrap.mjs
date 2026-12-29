#!/usr/bin/env node
// Copies the setup scripts into the app's resources.
//
// Only files that Git tracks are shipped, plus new files that match the project's own layout. Anything else
// under these folders may be private, such as a local settings file or an agent bundle.
import { execFileSync } from 'node:child_process';
import { copyFileSync, existsSync, mkdirSync, readFileSync, rmSync } from 'node:fs';
import { dirname, resolve } from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';

const ROOTS = ['Install-All.ps1', 'lib', 'scripts', 'config', 'linux'];
const EXPECTED = [
  /^Install-All\.ps1$/,
  /^lib\/[\w-]+\.(?:ps1|sh)$/,
  /^scripts\/\d\d-[\w-]+\.ps1$/,
  /^config\/catalog\.json$/,
  /^config\/starship\.toml$/,
  /^config\/agents\/(?:AGENTS\.md|agents\.json)$/,
  /^config\/powershell\/profile\.ps1$/,
  /^config\/gitbash\/(?:init\.bash|inputrc|bashrc\.d\/\d\d-[\w-]+\.bash)$/,
];
const REQUIRED = ['Install-All.ps1', 'lib/Common.ps1', 'config/catalog.json', 'linux/SOURCE.json'];

/** The engine refuses the whole Linux installer when one of its files is missing or was added. */
export function checkLinux(files, source) {
  const shipped = files.filter((file) => file.startsWith('linux/') && file !== 'linux/SOURCE.json').map((file) => file.slice('linux/'.length));
  const listed = Object.keys(source.files);
  const wrong = [...listed.filter((file) => !shipped.includes(file)), ...shipped.filter((file) => !listed.includes(file))];
  if (wrong.length > 0) throw new Error(`The Linux installer does not match linux/SOURCE.json: ${wrong.join(', ')}`);
}

/** Splits candidates into what ships and what is left out. Paths use forward slashes. */
export function chooseFiles(tracked, untracked) {
  const expected = (file) => EXPECTED.some((pattern) => pattern.test(file));
  const files = [...tracked, ...untracked.filter(expected)].sort();
  const missing = REQUIRED.filter((file) => !files.includes(file));
  if (missing.length > 0) throw new Error(`Setup files are missing: ${missing.join(', ')}`);
  return { files, left: untracked.filter((file) => !expected(file)) };
}

function stage() {
  const repo = resolve(dirname(fileURLToPath(import.meta.url)), '..', '..');
  const target = resolve(repo, 'desktop', 'src-tauri', 'resources', 'bootstrap');
  const list = (...args) =>
    execFileSync('git', ['-C', repo, 'ls-files', '-z', ...args, '--', ...ROOTS], { encoding: 'utf8' })
      .split('\0')
      // A tracked file can be deleted in the working tree.
      .filter((file) => file && existsSync(resolve(repo, file)));

  const { files, left } = chooseFiles(list('--cached'), list('--others', '--exclude-standard'));
  checkLinux(files, JSON.parse(readFileSync(resolve(repo, 'linux', 'SOURCE.json'), 'utf8')));
  rmSync(target, { recursive: true, force: true });
  for (const file of files) {
    const to = resolve(target, file);
    mkdirSync(dirname(to), { recursive: true });
    copyFileSync(resolve(repo, file), to);
  }
  console.log(`Staged ${files.length} setup files.`);
  for (const file of left) console.warn(`Not shipped, because Git does not track it: ${file}`);
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) stage();
