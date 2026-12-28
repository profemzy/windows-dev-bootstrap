import { describe, expect, it } from 'vitest';
import cases from '../../../tests/fixtures/selection-cases.json';
import { DEFAULT_CONFIG, type SetupConfig } from './config';
import {
  chooseProfile,
  clearComponent,
  clearGroup,
  exactSetup,
  isCustomised,
  neededBy,
  resolveSelection,
  setItem,
  suggestComponent,
} from './selection';
import { real, small } from './test-catalog';

const setup = (partial: Partial<SetupConfig> = {}): SetupConfig => ({ ...DEFAULT_CONFIG, ...partial });
const sorted = (ids: readonly string[]) => [...ids].sort();
const items = (config: SetupConfig, catalog = small) => sorted(resolveSelection(catalog, config).items);

describe('shared cases with the engine', () => {
  it.each(cases)('$name', (test) => {
    const config = setup(test.config as Partial<SetupConfig>);
    if (test.expectError) {
      expect(() => resolveSelection(small, config)).toThrow();
      return;
    }
    const selection = resolveSelection(small, config);
    expect(sorted(selection.components)).toEqual(sorted(test.expectComponents!));
    expect(sorted(selection.items)).toEqual(sorted(test.expectItems!));
  });
});

describe('the shipped catalog', () => {
  it.each(real.profiles.map((p) => p.id))('profile %s resolves in run order', (profile) => {
    const selection = resolveSelection(real, setup({ profile }));
    expect(selection.items.length).toBeGreaterThan(0);
    const order = selection.components.map((id) => real.component.get(id)!.order);
    expect(order).toEqual([...order].sort((a, b) => a - b));
  });

  it('can turn every item on and off again', () => {
    for (const profile of ['minimal', 'full']) {
      const base = setup({ profile });
      for (const item of real.items) {
        const on = setItem(real, base, item.id, true);
        const selected = resolveSelection(real, on);
        expect(selected.has(item.id), `${item.id} on`).toBe(true);
        if (neededBy(real, selected, item.id).length === 0) {
          expect(resolveSelection(real, setItem(real, on, item.id, false)).has(item.id), `${item.id} off`).toBe(false);
        }
      }
    }
  });
});

describe('editing a selection', () => {
  it('undoes itself', () => {
    expect(setItem(small, setItem(small, setup(), 'btop', true), 'btop', false)).toEqual(setup());
    expect(setItem(small, setItem(small, setup(), 'git', false), 'git', true)).toEqual(setup());
  });

  it('switches within an exclusive group and back', () => {
    const base = setup({ profile: 'full' });
    const podman = setItem(small, base, 'podman', true);
    const desktop = setItem(small, podman, 'docker-desktop', true);
    expect(items(podman)).toContain('podman');
    expect(items(desktop)).toContain('docker-desktop');
    expect(items(desktop)).not.toContain('podman');
    expect(setItem(small, desktop, 'docker-cli', true)).toEqual(base);
    const none = clearGroup(small, desktop, 'container-engine');
    expect(items(none).filter((id) => small.item.get(id)!.exclusiveGroup)).toEqual([]);
  });

  it('clears and restores a component', () => {
    const base = setItem(small, setup({ profile: 'devops' }), 'helmfile', true);
    const cleared = clearComponent(small, base, 'devops');
    expect(resolveSelection(small, cleared).components).not.toContain('devops');
    expect(items(suggestComponent(small, cleared, 'devops'))).toEqual(items(setup({ profile: 'devops' })));
    const added = suggestComponent(small, setup({ profile: 'minimal' }), 'editors');
    expect(items(added)).toContain('vscode');
  });

  it('drops a component when its last item is cleared', () => {
    const next = setItem(small, setup(), 'vscode', false);
    expect(resolveSelection(small, next).components).not.toContain('editors');
    expect(items(setItem(small, next, 'zed', true))).toContain('zed');
  });

  it('names what needs an item', () => {
    const selection = resolveSelection(small, setItem(small, setup(), 'helm', true));
    expect(neededBy(small, selection, 'kubectl')).toEqual(['Helm']);
    expect(neededBy(small, selection, 'helm')).toEqual([]);
  });

  it('knows what was added only because something needs it', () => {
    const rust = resolveSelection(real, setItem(real, setup({ profile: 'minimal' }), 'rust', true));
    expect(rust.added).toEqual(['cpp-build-tools']);
    expect(neededBy(real, rust, 'cpp-build-tools')).toEqual(['Rust']);
    expect(resolveSelection(real, setup({ profile: 'minimal' })).added).toEqual([]);
  });

  it('starts over with a new role', () => {
    const custom = setItem(small, setup({ nodeVersion: '22' }), 'zed', true);
    expect(isCustomised(custom)).toBe(true);
    expect(chooseProfile(custom, 'devops')).toEqual(setup({ profile: 'devops', nodeVersion: '22' }));
  });
});

describe('exactSetup', () => {
  it('selects only the given items and what they need', () => {
    const base = setup({ profile: 'full', distroName: 'Debian' });
    const retry = exactSetup(small, base, ['helm', 'git']);
    expect(items(retry)).toEqual(['git', 'helm', 'kubectl']);
    expect(retry.distroName).toBe('Debian');
  });

  it('works for every single shipped item', () => {
    for (const item of real.items) {
      const selected = resolveSelection(real, exactSetup(real, setup(), [item.id]));
      expect(selected.has(item.id)).toBe(true);
      const needed = new Set<string>();
      const add = (id: string) => !needed.has(id) && (needed.add(id), real.item.get(id)!.requires?.forEach(add));
      add(item.id);
      expect(sorted(selected.items)).toEqual(sorted([...needed]));
    }
  });

  it('keeps one of an exclusive group, preferably the selected one', () => {
    const both = ['docker-cli', 'podman', 'docker-desktop'];
    const podman = setItem(small, setup({ profile: 'full' }), 'podman', true);
    expect(items(exactSetup(small, podman, both))).toEqual(['podman', 'wsl2']);
    expect(items(exactSetup(small, setup(), both))).toEqual(['docker-cli']);
    expect(() => exactSetup(small, setup(), [])).toThrow();
  });
});
