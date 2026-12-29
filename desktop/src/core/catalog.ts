/** config/catalog.json, as described in docs/ARCHITECTURE.md. */

export interface CatalogComponent {
  id: string;
  order: number;
  name: string;
  category: string;
  description: string;
}

export type ToolsIn = 'windows' | 'wsl';

export interface CatalogItem {
  id: string;
  component: string;
  kind: 'tool' | 'setting';
  name: string;
  description: string;
  /** Other words people use for it. One that ends in `?` only suggests the item, without ticking it. */
  aliases?: string[] | null;
  group: string;
  default: boolean;
  requiresAdmin?: boolean;
  homepage?: string | null;
  exclusiveGroup?: string | null;
  /** In a loaded catalog: everything the item needs in this mode, on either side. */
  requires?: string[] | null;
  /** Where it can live. "Tools in Linux" in docs/ARCHITECTURE.md explains the values. */
  place?: string | null;
  wslRequires?: string[] | null;
  /** In a loaded catalog: where this mode puts the item. Never empty. */
  sides: ToolsIn[];
  auth?: { command: string; description?: string } | null;
}

export interface CatalogProfile {
  id: string;
  name: string;
  description: string;
  /** Words that point to this role. */
  aliases?: string[] | null;
  components: string[];
  items?: string[] | null;
  excludeItems?: string[] | null;
}

/** What one mode offers: components in run order, and items reachable by id. */
export interface Catalog {
  components: CatalogComponent[];
  items: CatalogItem[];
  profiles: CatalogProfile[];
  item: ReadonlyMap<string, CatalogItem>;
  component: ReadonlyMap<string, CatalogComponent>;
  /** Items that only the other mode offers. A setup may name them, so that one file works in both. */
  elsewhere: ReadonlySet<string>;
}

/** Where an item is installed, or nothing when this mode does not offer it. The engine has the same rule. */
export function itemSides(item: CatalogItem, toolsIn: ToolsIn): ToolsIn[] {
  const place = item.place || 'windows';
  if (toolsIn === 'windows') return place === 'wsl-mode' ? [] : ['windows'];
  const sides: ToolsIn[] = [];
  if (place === 'windows' || place === 'both') sides.push('windows');
  if (place === 'follows' || place === 'both' || place === 'wsl-mode') sides.push('wsl');
  return sides;
}

function requirements(item: CatalogItem, sides: ToolsIn[]): string[] {
  return [
    ...(sides.includes('windows') ? (item.requires ?? []) : []),
    ...(sides.includes('wsl') ? [...(item.wslRequires ?? []), 'wsl', 'wsl-distro'] : []),
  ];
}

export function loadCatalog(raw: unknown, toolsIn: ToolsIn = 'windows'): Catalog {
  const file = raw as Pick<Catalog, 'components' | 'items' | 'profiles'> | null;
  if (!Array.isArray(file?.components) || !Array.isArray(file.items) || !Array.isArray(file.profiles)) {
    throw new Error('The tool catalog is damaged. Reinstall WinDev Bootstrap.');
  }
  const components = [...file.components].sort((a, b) => a.order - b.order);
  const items = file.items.flatMap((item) => {
    const sides = itemSides(item, toolsIn);
    return sides.length > 0 ? [{ ...item, sides, requires: requirements(item, sides) }] : [];
  });
  const item = new Map(items.map((i) => [i.id, i]));
  const elsewhere = new Set(file.items.map((i) => i.id).filter((id) => !item.has(id)));
  return {
    components,
    items,
    profiles: file.profiles.map((p) => ({ ...p, items: p.items?.filter((id) => !elsewhere.has(id)) })),
    item,
    component: new Map(components.map((c) => [c.id, c])),
    elsewhere,
  };
}

/** One for each place where tools can go. The two offer different items. */
export type Catalogs = Readonly<Record<ToolsIn, Catalog>>;

export function loadCatalogs(raw: unknown): Catalogs {
  return { windows: loadCatalog(raw), wsl: loadCatalog(raw, 'wsl') };
}

export function itemName(catalog: Catalog, id: string): string {
  return catalog.item.get(id)?.name ?? id;
}
