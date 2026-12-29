import { itemName, type Catalog, type CatalogItem } from './catalog';
import type { SetupConfig } from './config';

type SelectionConfig = Pick<SetupConfig, 'profile' | 'components' | 'skip' | 'includeItems' | 'excludeItems'>;

export interface Selection {
  /** In run order. */
  components: string[];
  /** In catalog order. */
  items: string[];
  has: (id: string) => boolean;
  /** Items nobody chose: they are here because something else needs them. */
  added: string[];
  /** Those that go into Linux, on their own or as well. */
  inLinux: string[];
  /** Chosen by name, but only offered where the tools do not go now. */
  elsewhere: string[];
}

/**
 * Which components and items a setup stands for. The engine has the same rules in lib/Catalog.ps1, and
 * tests/fixtures/selection-cases.json keeps the two equal. Throws a readable error for an invalid setup.
 */
export function resolveSelection(catalog: Catalog, config: SelectionConfig): Selection {
  for (const id of [...config.components, ...config.skip]) {
    if (!catalog.component.has(id)) throw new Error(`"${id}" is not a known component.`);
  }
  for (const id of [...config.includeItems, ...config.excludeItems]) {
    if (!catalog.item.has(id) && !catalog.elsewhere.has(id)) throw new Error(`"${id}" is not a known tool or setting.`);
  }
  const profile = catalog.profiles.find((p) => p.id === config.profile);
  if (!profile) throw new Error(`"${config.profile}" is not a known role.`);

  // 1. Components.
  const fromProfile = config.components.length === 0;
  const components = new Set(fromProfile ? profile.components : config.components);
  for (const id of config.skip) components.delete(id);

  // 2. Default items, and the profile's own lists. A skipped component stays skipped.
  const items = new Set(catalog.items.filter((i) => i.default && components.has(i.component)).map((i) => i.id));
  if (fromProfile) {
    for (const id of profile.items ?? []) {
      if (!config.skip.includes(catalog.item.get(id)!.component)) items.add(id);
    }
    for (const id of profile.excludeItems ?? []) items.delete(id);
  }

  // 3. The user's own choices.
  const explicit = new Set(config.includeItems.filter((id) => catalog.item.has(id) && !config.excludeItems.includes(id)));
  for (const id of explicit) items.add(id);
  for (const id of config.excludeItems) items.delete(id);

  // 4. Exclusive groups, then requirements, then the groups again in case a requirement joined one.
  applyExclusiveGroups(catalog, items, explicit);
  const chosen = new Set(items);
  const queue = [...items];
  for (let id = queue.pop(); id !== undefined; id = queue.pop()) {
    for (const required of catalog.item.get(id)?.requires ?? []) {
      if (!items.has(required)) {
        items.add(required);
        queue.push(required);
      }
    }
  }
  applyExclusiveGroups(catalog, items, explicit);

  for (const id of items) components.add(catalog.item.get(id)!.component);
  return {
    components: catalog.components.filter((c) => components.has(c.id)).map((c) => c.id),
    items: catalog.items.filter((i) => items.has(i.id)).map((i) => i.id),
    has: (id) => items.has(id),
    added: catalog.items.filter((i) => items.has(i.id) && !chosen.has(i.id)).map((i) => i.id),
    inLinux: catalog.items.filter((i) => items.has(i.id) && i.sides.includes('wsl')).map((i) => i.id),
    elsewhere: config.includeItems.filter((id) => catalog.elsewhere.has(id) && !config.excludeItems.includes(id)),
  };
}

function applyExclusiveGroups(catalog: Catalog, items: Set<string>, explicit: Set<string>): void {
  const groups = new Map<string, CatalogItem[]>();
  for (const item of catalog.items) {
    if (item.exclusiveGroup && items.has(item.id)) {
      groups.set(item.exclusiveGroup, [...(groups.get(item.exclusiveGroup) ?? []), item]);
    }
  }
  for (const group of groups.values()) {
    const chosen = group.filter((i) => explicit.has(i.id));
    if (chosen.length > 1) throw new Error(`Choose only one of ${chosen.map((i) => i.name).join(', ')}.`);
    const keep = chosen[0] ?? group[0];
    for (const item of group) if (item !== keep) items.delete(item.id);
  }
}

const without = (list: string[], ids: Iterable<string>) => {
  const drop = new Set(ids);
  return list.filter((id) => !drop.has(id));
};

/** Selects or clears one item with the smallest change to the setup. */
export function setItem(catalog: Catalog, config: SetupConfig, id: string, on: boolean): SetupConfig {
  const item = catalog.item.get(id)!;
  if (on) {
    const rivals = item.exclusiveGroup ? catalog.items.filter((i) => i.exclusiveGroup === item.exclusiveGroup) : [];
    const next = {
      ...config,
      includeItems: without(config.includeItems, rivals.map((i) => i.id)),
      excludeItems: without(config.excludeItems, [id]),
    };
    return resolveSelection(catalog, next).has(id) ? next : { ...next, includeItems: [...next.includeItems, id] };
  }
  let next = { ...config, includeItems: without(config.includeItems, [id]) };
  if (resolveSelection(catalog, next).has(id)) next = { ...next, excludeItems: [...next.excludeItems, id] };
  const left = resolveSelection(catalog, next).items.some((i) => catalog.item.get(i)!.component === item.component);
  return left ? next : clearComponent(catalog, next, item.component);
}

export function clearComponent(catalog: Catalog, config: SetupConfig, component: string): SetupConfig {
  const own = catalog.items.filter((i) => i.component === component).map((i) => i.id);
  const next = {
    ...config,
    includeItems: without(config.includeItems, own),
    excludeItems: without(config.excludeItems, own),
  };
  const selected = resolveSelection(catalog, next).components.includes(component);
  return selected && !next.skip.includes(component) ? { ...next, skip: [...next.skip, component] } : next;
}

/** Back to what the role suggests for this component, or to its defaults if the role leaves it out. */
export function suggestComponent(catalog: Catalog, config: SetupConfig, component: string): SetupConfig {
  const cleared = clearComponent(catalog, config, component);
  const next = { ...cleared, skip: without(cleared.skip, [component]) };
  if (resolveSelection(catalog, next).components.includes(component)) return next;
  const defaults = catalog.items.filter((i) => i.component === component && i.default).map((i) => i.id);
  return { ...next, includeItems: [...next.includeItems, ...defaults] };
}

/** Selects nothing from an exclusive group, unless something else requires a member. */
export function clearGroup(catalog: Catalog, config: SetupConfig, group: string): SetupConfig {
  const members = catalog.items.filter((i) => i.exclusiveGroup === group).map((i) => i.id);
  let next = { ...config, includeItems: without(config.includeItems, members) };
  // Excluding the first default can bring in another, so go through all of them.
  for (const id of members) {
    if (resolveSelection(catalog, next).has(id)) next = { ...next, excludeItems: [...next.excludeItems, id] };
  }
  return next;
}

export function isCustomised(config: SetupConfig): boolean {
  return [config.components, config.skip, config.includeItems, config.excludeItems].some((l) => l.length > 0);
}

export function chooseProfile(config: SetupConfig, profile: string): SetupConfig {
  return { ...config, profile, components: [], skip: [], includeItems: [], excludeItems: [] };
}

/** Names of the selected items that need this one, which therefore cannot be cleared. */
export function neededBy(catalog: Catalog, selection: Selection, id: string): string[] {
  return selection.items.filter((other) => catalog.item.get(other)?.requires?.includes(id)).map((other) => itemName(catalog, other));
}

/**
 * A setup that selects just `ids` and what they require, with the options of `base`. Used to retry and to
 * update. Of an exclusive group only one can be handled, preferably the one `base` selects.
 */
export function exactSetup(catalog: Catalog, base: SetupConfig, ids: string[]): SetupConfig {
  const preferred = resolveSelection(catalog, base);
  const wanted = catalog.items.filter((i) => ids.includes(i.id));
  const items = wanted.filter((item) => {
    const rivals = item.exclusiveGroup ? wanted.filter((i) => i.exclusiveGroup === item.exclusiveGroup) : [item];
    return item === (rivals.find((i) => preferred.has(i.id)) ?? rivals[0]);
  });
  if (items.length === 0) throw new Error('There is nothing to do.');
  const components = catalog.components.map((c) => c.id).filter((c) => items.some((i) => i.component === c));
  return {
    ...base,
    components,
    skip: [],
    includeItems: items.filter((i) => !i.default || i.exclusiveGroup).map((i) => i.id),
    excludeItems: catalog.items
      .filter((i) => i.default && components.includes(i.component) && !items.includes(i))
      .map((i) => i.id),
  };
}
