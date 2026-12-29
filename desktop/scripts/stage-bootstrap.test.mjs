import { describe, expect, it } from 'vitest';
import { checkLinux, chooseFiles } from './stage-bootstrap.mjs';

const base = ['Install-All.ps1', 'lib/Common.ps1', 'config/catalog.json', 'linux/SOURCE.json'];

describe('staging the setup scripts', () => {
  it('ships tracked files and new files of the expected layout only', () => {
    const { files, left } = chooseFiles(
      ['Install-All.ps1', 'config/agents/anything.json', 'linux/SOURCE.json'],
      ['lib/Common.ps1', 'lib/wsl-prepare.sh', 'config/catalog.json', 'config/agents/settings.json', 'config/notes.txt', 'lib/old/x.ps1', 'linux/extra.sh'],
    );
    expect(files).toEqual(['Install-All.ps1', 'config/agents/anything.json', 'config/catalog.json', 'lib/Common.ps1', 'lib/wsl-prepare.sh', 'linux/SOURCE.json']);
    expect(left).toEqual(['config/agents/settings.json', 'config/notes.txt', 'lib/old/x.ps1', 'linux/extra.sh']);
  });

  it('ships the Linux installer exactly as its list says', () => {
    const source = { files: { 'apply.sh': 'a', 'lib/core.sh': 'b' } };
    const all = ['Install-All.ps1', 'linux/SOURCE.json', 'linux/apply.sh', 'linux/lib/core.sh'];
    expect(() => checkLinux(all, source)).not.toThrow();
    expect(() => checkLinux(all.slice(0, 3), source)).toThrow('lib/core.sh');
    expect(() => checkLinux([...all, 'linux/new.sh'], source)).toThrow('new.sh');
  });

  it('fails when an essential file is missing', () => {
    for (const file of base) expect(() => chooseFiles(base.filter((f) => f !== file), [])).toThrow(file);
    expect(chooseFiles(base, []).files).toHaveLength(4);
  });
});
