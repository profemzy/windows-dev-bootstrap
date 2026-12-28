import { describe, expect, it } from 'vitest';
import { getSetting, setSetting } from './wslconfig';

const FILE = `# my settings
[wsl2]
memory = 8GB # half
kernelCommandLine=cgroup_no_v1=all
networkingMode=NAT

[experimental]
bestEffortDnsParsing=true
`;

describe('.wslconfig', () => {
  it('reads values without comments, ignoring case', () => {
    expect(getSetting(FILE, 'wsl2', 'memory')).toBe('8GB');
    expect(getSetting(FILE, 'WSL2', 'NetworkingMode')).toBe('NAT');
    expect(getSetting(FILE, 'wsl2', 'kernelCommandLine')).toBe('cgroup_no_v1=all');
    expect(getSetting(FILE, 'experimental', 'memory')).toBeNull();
    expect(getSetting('[wsl2]\n#memory=1GB\n', 'wsl2', 'memory')).toBeNull();
  });

  it('changes one value and nothing else', () => {
    expect(setSetting(FILE, 'wsl2', 'memory', '16GB')).toBe(FILE.replace('8GB', '16GB'));
    expect(setSetting(FILE, 'wsl2', 'networkingMode', 'mirrored')).toBe(FILE.replace('NAT', 'mirrored'));
  });

  it('adds a setting at the end of its section', () => {
    expect(setSetting(FILE, 'wsl2', 'dnsTunneling', 'true')).toBe(
      FILE.replace('networkingMode=NAT\n', 'networkingMode=NAT\ndnsTunneling=true\n'),
    );
    expect(setSetting(FILE, 'experimental', 'sparseVhd', 'true')).toBe(`${FILE}sparseVhd=true\n`);
  });

  it('adds a missing section, also to an empty file', () => {
    expect(setSetting('', 'wsl2', 'memory', '4GB')).toBe('[wsl2]\nmemory=4GB\n');
    expect(setSetting('[wsl2]\n', 'experimental', 'a', '1')).toBe('[wsl2]\n\n[experimental]\na=1\n');
    expect(setSetting('[wsl2]', 'wsl2', 'a', '1')).toBe('[wsl2]\na=1\n');
  });

  it('removes only the setting', () => {
    expect(setSetting(FILE, 'wsl2', 'networkingMode', null)).toBe(FILE.replace('networkingMode=NAT\n', ''));
    expect(setSetting(FILE, 'wsl2', 'swap', null)).toBe(FILE);
  });

  it('handles repeated settings and sections', () => {
    const text = '[wsl2]\nmemory=1GB\n[other]\nmemory=x\n[wsl2]\nmemory=2GB\n';
    expect(getSetting(text, 'wsl2', 'memory')).toBe('2GB');
    expect(setSetting(text, 'wsl2', 'memory', '3GB')).toBe('[wsl2]\nmemory=3GB\n[other]\nmemory=x\n[wsl2]\nmemory=3GB\n');
  });
});
