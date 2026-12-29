import { describe, expect, it } from 'vitest';
import { chooseFiles } from './stage-bootstrap.mjs';

const base = ['Install-All.ps1', 'lib/Common.ps1', 'config/catalog.json'];

describe('staging the setup scripts', () => {
  it('ships tracked files and new files of the expected layout only', () => {
    const { files, left } = chooseFiles(
      ['Install-All.ps1', 'config/agents/anything.json'],
      ['lib/Common.ps1', 'lib/wsl-prepare.sh', 'config/catalog.json', 'config/agents/settings.json', 'config/notes.txt', 'lib/old/x.ps1'],
    );
    expect(files).toEqual(['Install-All.ps1', 'config/agents/anything.json', 'config/catalog.json', 'lib/Common.ps1', 'lib/wsl-prepare.sh']);
    expect(left).toEqual(['config/agents/settings.json', 'config/notes.txt', 'lib/old/x.ps1']);
  });

  it('fails when an essential file is missing', () => {
    for (const file of base) expect(() => chooseFiles(base.filter((f) => f !== file), [])).toThrow(file);
    expect(chooseFiles(base, []).files).toHaveLength(3);
  });
});
