/** config/catalog.json, as described in docs/ARCHITECTURE.md. */

export interface CatalogComponent {
  id: string;
  order: number;
  name: string;
  category: string;
  description: string;
}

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
  requires?: string[] | null;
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

/** The catalog file with components in run order and items reachable by id. */
export interface Catalog {
  components: CatalogComponent[];
  items: CatalogItem[];
  profiles: CatalogProfile[];
  item: ReadonlyMap<string, CatalogItem>;
  component: ReadonlyMap<string, CatalogComponent>;
}

export function loadCatalog(raw: unknown): Catalog {
  const file = raw as Pick<Catalog, 'components' | 'items' | 'profiles'> | null;
  if (!Array.isArray(file?.components) || !Array.isArray(file.items) || !Array.isArray(file.profiles)) {
    throw new Error('The tool catalog is damaged. Reinstall WinDev Bootstrap.');
  }
  const components = [...file.components].sort((a, b) => a.order - b.order);
  return {
    components,
    items: file.items,
    profiles: file.profiles,
    item: new Map(file.items.map((i) => [i.id, i])),
    component: new Map(components.map((c) => [c.id, c])),
  };
}

export function itemName(catalog: Catalog, id: string): string {
  return catalog.item.get(id)?.name ?? id;
}
