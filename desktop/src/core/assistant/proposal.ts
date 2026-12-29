/**
 * A suggested setup, and the only two ways it is used: `readProposal` checks what a model or a chat assistant
 * wrote, and `applyProposal` changes the draft. Nothing else of an answer reaches the setup or gets run. See
 * "Describe your work" in docs/ARCHITECTURE.md.
 */
import { itemName, type Catalog, type CatalogItem } from '../catalog';
import { isVersion, type SetupConfig } from '../config';
import { chooseProfile, resolveSelection, setItem } from '../selection';

export const TOPICS = ['containers', 'cloud', 'editor'] as const;
export type Topic = (typeof TOPICS)[number];

export interface ProposedItem {
  id: string;
  want: boolean;
  /** The user's words that led to it. Null: there are none, so the item starts unticked. */
  evidence: { source: 'description' | string; text: string } | null;
  /** Written by a model. Plain text, already checked, and shown next to the description from the catalog. */
  reason: string | null;
  /** For an item that is not wanted, a tick means that it is left out. */
  ticked: boolean;
}

export interface Proposal {
  source: 'words' | 'model' | 'pasted' | 'project';
  role: string;
  /** At most one entry for each item. */
  items: ProposedItem[];
  nodeVersion: string | null;
  pythonVersion: string | null;
  unclear: Topic[];
  /** Names from the user's text that the catalog does not have. */
  missing: string[];
}

export type ReadResult = { ok: true; proposal: Proposal; dropped: string[] } | { ok: false; problems: string[] };

/** These open a network path or copy data out, so only the user ticks them. */
export const NEVER_TICKED: ReadonlySet<string> = new Set(['tailscale', 'wireguard', 'cloudflared', 'rclone']);

export const CONTAINER_ENGINES = 'container-engine';
export const MAX_REPLY = 256 * 1024;
const MAX_REASON = 140;
const MAX_NAME = 60;

type Fields = Record<string, unknown>;
const isObject = (value: unknown): value is Fields => typeof value === 'object' && value !== null && !Array.isArray(value);

/** Checks an answer from a model or a chat assistant. `text` is everything the user wrote. Trusts nothing. */
export function readProposal(reply: string, text: string, catalog: Catalog): ReadResult {
  const problem = (message: string): ReadResult => ({ ok: false, problems: [message] });
  if (reply.trim() === '') return problem('Paste the answer first.');
  if (reply.length > MAX_REPLY) return problem('This text is too long to be the answer. Copy only the last answer.');
  const answer = findAnswer(reply);
  if (answer === 'cut off') return problem('The answer is not complete. Copy all of it, or ask the assistant to answer again.');
  if (answer === 'none') return problem('There are no suggestions in this text. Copy the whole answer, or ask the assistant to use the format in the request.');

  const role = typeof answer.role === 'string' ? answer.role.trim().toLowerCase() : '';
  const profile = catalog.profiles.find((p) => p.id === role) ?? catalog.profiles.find((p) => p.name.toLowerCase() === role);
  const problems: string[] = [];
  if (!profile) problems.push('The answer does not name a role from the list.');
  if (!Array.isArray(answer.items)) problems.push('The answer has no list of tools.');
  if (!profile || !Array.isArray(answer.items)) return { ok: false, problems };

  const items = new Map<string, ProposedItem>();
  const dropped = new Set<string>();
  for (const raw of answer.items as unknown[]) {
    if (!isObject(raw) || typeof raw.id !== 'string') continue;
    const item = catalog.item.get(raw.id);
    if (!item) {
      dropped.add(plain(raw.id, MAX_NAME));
      continue;
    }
    if (typeof raw.want !== 'boolean') continue;
    const quote = typeof raw.quote === 'string' ? findQuote(raw.quote, text) : null;
    const next: ProposedItem = {
      id: item.id,
      want: raw.want,
      evidence: quote === null ? null : { source: 'description', text: quote },
      reason: typeof raw.reason === 'string' ? cleanReason(raw.reason) : null,
      ticked: quote !== null && !(raw.want && NEVER_TICKED.has(item.id)),
    };
    const known = items.get(item.id);
    // An answer that says yes and no leaves it to the user.
    if (!known) items.set(item.id, next);
    else if (known.want !== next.want) items.set(item.id, { ...known, want: true, ticked: false });
  }

  const proposal = askAboutRivals(catalog, {
    source: 'pasted',
    role: profile.id,
    items: catalog.items.flatMap((i) => items.get(i.id) ?? []),
    nodeVersion: checkVersion(answer.nodeVersion, text, 'node'),
    pythonVersion: checkVersion(answer.pythonVersion, text, 'python'),
    unclear: TOPICS.filter((t) => Array.isArray(answer.unclear) && answer.unclear.includes(t)),
    missing: readMissing(answer.missing, text, catalog),
  });
  return { ok: true, proposal, dropped: [...dropped].filter(Boolean) };
}

/** The first complete JSON object that looks like an answer, after any thinking text. */
function findAnswer(reply: string): Fields | 'cut off' | 'none' {
  const text = reply.split(/<\/think(?:ing)?>/i).at(-1)!;
  if (/<think(?:ing)?>/i.test(text)) return 'cut off';

  let first: Fields | null = null;
  let open = false;
  let at = text.indexOf('{');
  // Few answers have more than one. The limit keeps a text full of braces from taking long.
  for (let tries = 0; at >= 0 && tries < 40; tries += 1) {
    const end = endOfObject(text, at);
    if (end < 0) open = true;
    else {
      try {
        const value: unknown = JSON.parse(text.slice(at, end));
        if (isObject(value)) {
          if ('items' in value) return value;
          first ??= value;
        }
      } catch {
        // Not JSON. Look further.
      }
    }
    at = text.indexOf('{', at + 1);
  }
  // What is inside an object that never ends is only a part of the answer.
  if (open) return 'cut off';
  return first ?? 'none';
}

function endOfObject(text: string, start: number): number {
  let depth = 0;
  let quoted = false;
  for (let at = start; at < text.length; at += 1) {
    const char = text[at];
    if (quoted) {
      if (char === '\\') at += 1;
      else if (char === '"') quoted = false;
    } else if (char === '"') quoted = true;
    else if (char === '{') depth += 1;
    else if (char === '}' && (depth -= 1) === 0) return at + 1;
  }
  return -1;
}

/** The user's own words that the quote stands for, ignoring case and spacing. Null when they are not there. */
export function findQuote(quote: string, text: string): string | null {
  const words = quote.trim().split(/\s+/);
  if (quote.length > 2000 || !/[\p{L}\p{N}]/u.test(quote) || quote.trim().length < 2) return null;
  const pattern = words.map((w) => w.replace(/[\\^$.*+?()[\]{}|/]/g, '\\$&').replace(/['\u2019]/g, "['\u2019]")).join('\\s+');
  return new RegExp(`(?<![\\p{L}\\p{N}])${pattern}(?![\\p{L}\\p{N}])`, 'iu').exec(text)?.[0] ?? null;
}

/** One line of plain text without invisible or direction-changing characters. */
function plain(text: string, max: number): string {
  const line = text.slice(0, max * 4).replace(/[\p{C}\p{Z}\s]+/gu, ' ').trim();
  return line.length > max ? `${line.slice(0, max - 1).trimEnd()}\u2026` : line;
}

const LINK = /:\/\/|www\.|\b[a-z0-9-]+\.(?:com|net|org|io|dev|sh|ai|app|me|co|cloud|xyz|ru|cn|info|exe|ps1|bat|cmd|msi|zip)\b(?!\w)/i;
const COMMAND =
  /[`$|<>{}\\;]|&&|(?:^|\s)--?[a-z]|\b(?:curl|wget|iwr|irm|iex|invoke-\w+|start-process|sudo|chmod|rm|del|npx|msiexec|cmd|bash|sh)\s+\S|\b(?:winget|choco|scoop|npm|pnpm|yarn|pip3?|uv|go|cargo|brew|apt|apt-get|dotnet|docker|git)\s+(?:install|add|run|get|i|exec|clone|tool|pull)\b/i;

function cleanReason(reason: string): string | null {
  // Checked before it is cut, so that cutting cannot hide anything.
  if (reason.length > 2000 || LINK.test(reason) || COMMAND.test(reason)) return null;
  return plain(reason, MAX_REASON) || null;
}

function readMissing(raw: unknown, text: string, catalog: Catalog): string[] {
  if (!Array.isArray(raw)) return [];
  const known = new Set(catalog.items.flatMap((i) => [i.id, i.name.toLowerCase()]));
  const names = raw
    .filter((name): name is string => typeof name === 'string' && name.length <= MAX_NAME)
    .flatMap((name) => findQuote(name, text) ?? [])
    .map((name) => plain(name, MAX_NAME))
    .filter((name) => !known.has(name.toLowerCase()) && !LINK.test(name) && !COMMAND.test(name));
  return [...new Set(names)].slice(0, 10);
}

type Runtime = 'node' | 'python';

/** A version the user asked for. Null if there is none, or more than one. */
export function versionIn(text: string, runtime: Runtime): string | null {
  const pattern =
    runtime === 'node'
      ? /(\b(?:from|not|no|drop|dropping|instead of)\s+)?\bnode(?:\.?js)?\s*(?:version\s*)?v?(lts|[1-9]\d(?:\.\d{1,3}){0,2})(?![\w.]*\w)/gi
      : /(\b(?:from|not|no|drop|dropping|instead of)\s+)?\bpython\s*(?:version\s*)?v?(3\.\d{1,2}(?:\.\d{1,3})?)(?![\w.]*\w)/gi;
  const versions = new Set([...text.matchAll(pattern)].filter((m) => !m[1]).map((m) => m[2].toLowerCase()));
  return versions.size === 1 ? [...versions][0] : null;
}

/** Only a version that the user wrote, as `lts` or digits and dots. */
function checkVersion(raw: unknown, text: string, runtime: Runtime): string | null {
  if (typeof raw !== 'string') return null;
  const version = raw.trim().toLowerCase().replace(/^v(?=\d)/, '');
  // "The latest" says too little about what someone wants, so it does not count as asking for a version.
  return version !== 'latest' && isVersion(version, runtime) && new RegExp(`(?<![\\w.])v?${version.replaceAll('.', '\\.')}(?!\\w|\\.\\d)`, 'i').test(text) ? version : null;
}

/** Of an exclusive group only one can be selected. If the text wants several, the user decides, not the order. */
export function askAboutRivals(catalog: Catalog, proposal: Proposal): Proposal {
  const wanted = proposal.items.filter((i) => i.want && i.ticked);
  const groupOf = (i: ProposedItem) => catalog.item.get(i.id)!.exclusiveGroup;
  const contested = new Set(wanted.map(groupOf).filter((g) => g && wanted.filter((i) => groupOf(i) === g).length > 1));
  const engine = wanted.some((i) => groupOf(i) === CONTAINER_ENGINES);
  const unclear = new Set(proposal.unclear);
  if (contested.has(CONTAINER_ENGINES)) unclear.add('containers');
  // Docker on its own can mean the command line or the desktop app, so that question stays.
  else if (engine && proposal.source !== 'words') unclear.delete('containers');
  return {
    ...proposal,
    unclear: TOPICS.filter((t) => unclear.has(t)),
    items: proposal.items.map((i) => (i.want && contested.has(groupOf(i)) ? { ...i, ticked: false } : i)),
  };
}

/** The setup with the ticked suggestions. It touches the role, the list of tools and two versions, nothing else. */
export function applyProposal(catalog: Catalog, config: SetupConfig, proposal: Proposal): SetupConfig {
  try {
    let next = chooseProfile(config, proposal.role);
    if (proposal.nodeVersion) next.nodeVersion = proposal.nodeVersion;
    if (proposal.pythonVersion) next.pythonVersion = proposal.pythonVersion;
    const ticked = proposal.items.filter((i) => i.ticked);
    // What is wanted goes last, because it can need something that would otherwise be left out.
    for (const { id } of ticked.filter((i) => !i.want)) next = setItem(catalog, next, id, false);
    for (const { id } of ticked.filter((i) => i.want)) next = setItem(catalog, next, id, true);
    resolveSelection(catalog, next);
    return next;
  } catch {
    return config;
  }
}

export interface Effect {
  /** The role, when it is another one. */
  role: string | null;
  added: string[];
  removed: string[];
  /** The versions, when they are others. */
  nodeVersion: string | null;
  pythonVersion: string | null;
}

/**
 * What a change does to the setup. A proposal also holds notes that change nothing, such as leaving out a tool that
 * was not selected anyway.
 */
export function effectOf(catalog: Catalog, config: SetupConfig, before: Proposal, after: Proposal): Effect {
  const [a, b] = [before, after].map((p) => applyProposal(catalog, config, p)) as [SetupConfig, SetupConfig];
  const [had, has] = [resolveSelection(catalog, a), resolveSelection(catalog, b)];
  const ids = catalog.items.map((i) => i.id);
  return {
    role: a.profile === b.profile ? null : b.profile,
    added: ids.filter((id) => has.has(id) && !had.has(id)),
    removed: ids.filter((id) => had.has(id) && !has.has(id)),
    // A version matters only when its language is installed.
    nodeVersion: has.has('node') && a.nodeVersion !== b.nodeVersion ? b.nodeVersion : null,
    pythonVersion: has.has('python') && a.pythonVersion !== b.pythonVersion ? b.pythonVersion : null,
  };
}

/** The proposal after a change: newer words win over older ones. */
export function changeProposal(catalog: Catalog, current: Proposal, change: Proposal, roleToo: boolean): Proposal {
  const groups = new Set(change.items.filter((i) => i.want && i.ticked).map((i) => catalog.item.get(i.id)!.exclusiveGroup).filter(Boolean));
  const changed = new Map(change.items.map((i) => [i.id, i]));
  const kept = new Map(current.items.map((i) => [i.id, groups.has(catalog.item.get(i.id)!.exclusiveGroup) && i.want ? { ...i, ticked: false } : i]));
  const settled = (topic: Topic) => topic === 'containers' && groups.has(CONTAINER_ENGINES);
  return askAboutRivals(catalog, {
    ...current,
    role: roleToo ? change.role : current.role,
    items: catalog.items.flatMap((i) => changed.get(i.id) ?? kept.get(i.id) ?? []),
    nodeVersion: change.nodeVersion ?? current.nodeVersion,
    pythonVersion: change.pythonVersion ?? current.pythonVersion,
    unclear: TOPICS.filter((t) => change.unclear.includes(t) || (current.unclear.includes(t) && !settled(t))),
  });
}

/** The proposal with the user's own answer for one item. */
export function choose(catalog: Catalog, proposal: Proposal, id: string, want: boolean): Proposal {
  const group = catalog.item.get(id)!.exclusiveGroup;
  const items = new Map(proposal.items.map((i) => [i.id, want && group && i.want && catalog.item.get(i.id)!.exclusiveGroup === group ? { ...i, ticked: false } : i]));
  items.set(id, { id, evidence: null, reason: null, ...items.get(id), want, ticked: true });
  return { ...proposal, items: catalog.items.flatMap((i) => items.get(i.id) ?? []) };
}

/** Ticks or clears one row. Ticking one of an exclusive group clears the others. */
export function tick(catalog: Catalog, proposal: Proposal, id: string, on: boolean): Proposal {
  const item = proposal.items.find((i) => i.id === id)!;
  if (on && item.want) return choose(catalog, proposal, id, true);
  return { ...proposal, items: proposal.items.map((i) => (i === item ? { ...i, ticked: on } : i)) };
}

/** Takes an applied proposal back. Options that were changed since stay as they are. */
export function undoProposal(now: SetupConfig, before: SetupConfig, applied: SetupConfig): SetupConfig {
  const { profile, components, skip, includeItems, excludeItems } = before;
  return {
    ...now,
    ...{ profile, components, skip, includeItems, excludeItems },
    nodeVersion: now.nodeVersion === applied.nodeVersion ? before.nodeVersion : now.nodeVersion,
    pythonVersion: now.pythonVersion === applied.pythonVersion ? before.pythonVersion : now.pythonVersion,
  };
}

export interface Overview {
  /** Wanted, and not part of the role. */
  add: ProposedItem[];
  /** The same, but the user's text does not clearly ask for them. */
  maybe: ProposedItem[];
  /** Part of the role, and not wanted. */
  leaveOut: ProposedItem[];
  /** Part of the role, but another choice takes their place. */
  replaced: { item: CatalogItem; by: string }[];
  /** Not mentioned, but something selected needs them. */
  needed: CatalogItem[];
  /** Ids that should be left out, with the names of what still needs them. */
  stays: Map<string, string[]>;
  /** Part of the role, and still selected. */
  included: CatalogItem[];
  counts: { role: number; added: number; removed: number; total: number };
}

/**
 * What the screen shows. `suggested` decides the section of each item, so that a row does not jump when it is
 * ticked; `current` has the user's own ticks.
 */
export function overview(catalog: Catalog, config: SetupConfig, suggested: Proposal, current: Proposal): Overview {
  const role = resolveSelection(catalog, chooseProfile(config, current.role));
  const after = resolveSelection(catalog, applyProposal(catalog, config, current));
  const listed = new Set(suggested.items.map((i) => i.id));
  const extra = suggested.items.filter((i) => i.want && !role.has(i.id));
  const leaveOut = suggested.items.filter((i) => !i.want && role.has(i.id));
  const left = new Set(leaveOut.map((i) => i.id));
  const get = (ids: string[]) => ids.map((id) => catalog.item.get(id)!);
  const replaced = get(role.items).flatMap((item) => {
    if (after.has(item.id) || left.has(item.id) || !item.exclusiveGroup) return [];
    const by = after.items.find((id) => catalog.item.get(id)!.exclusiveGroup === item.exclusiveGroup);
    return by ? [{ item, by: itemName(catalog, by) }] : [];
  });
  const neededBy = (id: string) => after.items.filter((other) => catalog.item.get(other)!.requires?.includes(id)).map((other) => itemName(catalog, other));
  return {
    add: extra.filter((i) => i.ticked),
    maybe: extra.filter((i) => !i.ticked),
    leaveOut,
    replaced,
    needed: get(after.items.filter((id) => !role.has(id) && !listed.has(id) && neededBy(id).length > 0)),
    stays: new Map(current.items.filter((i) => left.has(i.id) && i.ticked && after.has(i.id)).map((i) => [i.id, neededBy(i.id)])),
    included: get(role.items.filter((id) => after.has(id) && !left.has(id))),
    counts: {
      role: role.items.length,
      added: after.items.filter((id) => !role.has(id)).length,
      removed: role.items.filter((id) => !after.has(id)).length,
      total: after.items.length,
    },
  };
}
