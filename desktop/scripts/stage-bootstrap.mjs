#!/usr/bin/env node
import { cpSync, existsSync, mkdirSync, rmSync } from 'node:fs';
import { dirname, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

const __dirname = dirname(fileURLToPath(import.meta.url));
const desktopDir = resolve(__dirname, '..');
const repoRoot = resolve(desktopDir, '..');
const destRoot = resolve(desktopDir, 'src-tauri', 'resources', 'bootstrap');

const entries = ['Install-All.ps1', 'lib', 'scripts', 'config'];

if (existsSync(destRoot)) {
  rmSync(destRoot, { recursive: true, force: true });
}
mkdirSync(destRoot, { recursive: true });

for (const entry of entries) {
  const src = resolve(repoRoot, entry);
  const dst = resolve(destRoot, entry);
  if (!existsSync(src)) {
    throw new Error(`Expected bootstrap asset not found: ${src}`);
  }
  cpSync(src, dst, { recursive: true });
}

console.log(`Staged bootstrap scripts and configs into ${destRoot}`);
