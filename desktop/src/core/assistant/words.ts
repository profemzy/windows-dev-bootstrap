/**
 * Finds catalog items in a description of someone's work, without a model. It matches whole words, tries the
 * longest name first, and notices when a name is mentioned in order to rule it out.
 */
import type { Catalog, CatalogItem } from '../catalog';
import { askAboutRivals, NEVER_TICKED, type Proposal, type ProposedItem, type Topic, versionIn } from './proposal';

export const MAX_DESCRIPTION = 8000;

interface Token {
  /** Lower case, without accents. */
  text: string;
  start: number;
  end: number;
  /** What stands between this token and the previous one. */
  gap: string;
}

type Polarity = 'yes' | 'no' | 'unsure';

interface Term {
  words: string[];
  item?: string;
  role?: string;
  /** A kind of tool, which only counts when it is ruled out: "no containers". */
  topic?: Topic;
  /** Suggests, but does not tick. */
  hint: boolean;
  /** Descriptive words can be plural. A tool's own name cannot: "makes" is not Make. */
  plural: boolean;
}

interface Match {
  at: number;
  length: number;
  terms: Term[];
  polarity: Polarity;
  /** "Do not install X", which beats any other mention of X. */
  firm?: boolean;
  /** Directly after another name, as in "Docker containers". */
  described?: boolean;
}

const set = (words: string) => new Set(words.split(' '));

/** Tool names that are also everyday words. They only count where the text shows that the tool is meant. */
const EVERYDAY = set(
  'act age bat bottom bruno bun cursor delta dive dust flux glow go helix java just k6 kind make mise node packer postman procs rust stern sublime tofu trippy vault zed argo basics bash linux ping compose bandwidth',
);
const PLAINLY_TOOLS = set('java k6 bash linux ping bandwidth postman basics bruno argo');
/** Words before which a tool is named: "we use make". */
const NAMING = set('use uses using used install add want need prefer like love run running with without no not plus tool tools command called via utilise nutze mit avec utilise uso con');
/** Words after which one was: "the just command". */
const NAMED = set('cli tool command recipes binary language');
const JOINERS = set('and or nor plus und oder et ou y o e');
const FILLERS = set('a an the any either also both of le la les un une der die das den dem ein eine el los las');

const NEGATORS = set(
  'no not never without avoid avoiding except excluding exclude skip hate dislike drop dropped ditched remove removed blocks forbids bans prohibits nor cannot cant dont doesnt didnt wont isnt arent wasnt pas sans sauf kein keine keinen nicht ohne statt sin nada sem nao senza non geen niet zonder',
);
/** Longer phrases first. `list` rules out what follows; `comma` does so only up to the next comma. */
const PHRASES: [words: string[], effect: 'none' | 'list' | 'comma' | 'unsure'][] = (
  [
    ['not only', 'none'],
    ['not just', 'none'],
    ['not necessarily', 'none'],
    ['no problem', 'none'],
    ['no way around', 'none'],
    ['never give up', 'none'],
    ['not give up', 'none'],
    ['no doubt', 'none'],
    ['not to mention', 'none'],
    ['not new to', 'none'],
    ['not afraid of', 'none'],
    ['dont mind', 'none'],
    ['nothing but', 'none'],
    ['no idea about', 'unsure'],
    ['no experience with', 'unsure'],
    ['not sure', 'unsure'],
    ['not yet', 'unsure'],
    ['dont know', 'unsure'],
    ['anything but', 'list'],
    ['anything except', 'list'],
    ['other than', 'comma'],
    ['apart from', 'comma'],
    ['instead of', 'comma'],
    ['rather than', 'comma'],
    ['au lieu de', 'comma'],
    ['plutot que', 'comma'],
    ['en vez de', 'comma'],
    ['get rid of', 'list'],
    ['stopped using', 'list'],
    ['no longer', 'list'],
    ['moved away from', 'list'],
    ['moved from', 'list'],
    ['switched from', 'list'],
    ['migrated from', 'list'],
    ['used to', 'unsure'],
    ['thinking about', 'unsure'],
    ['thinking of', 'unsure'],
    ['curious about', 'unsure'],
    ['another team', 'unsure'],
    ['other team', 'unsure'],
    ['other teams', 'unsure'],
    ['different team', 'unsure'],
    ['maybe', 'unsure'],
    ['perhaps', 'unsure'],
    ['might', 'unsure'],
    ['considering', 'unsure'],
    ['evaluating', 'unsure'],
    ['unsure', 'unsure'],
  ] as const
).map(([phrase, effect]) => [phrase.split(' '), effect]);

/** After something was ruled out, these start a new thought. */
const RESTART = set('only but however although though yet so because we i use uses using add want need like love run write prefer have mais aber sondern pero ma maar');
/** What follows is about somebody else: "my colleagues use Neovim". */
const OTHERS = set('colleague colleagues teammate teammates coworker coworkers others');
/** "Do not install", as opposed to "I do not know". */
const REQUESTS = set('install add include want need');
const LEAVING = /^(?:migrat|mov|switch|transition|com|cam)/;
const RULED_OUT_AFTER = /^(?:(?:is|are|was|were) (?:not|never|banned|forbidden|blocked|prohibited|disallowed|off limits)|isnt|arent|(?:but )?(?:its |thats |they are |theyre )?not (?:allowed|for me|my thing)|(?:which )?(?:i|we) (?:dont|do not|never) (?:need|want|use|like)|(?:\w+ ){0,3}(?:nicht|niet)$|banned|forbidden|prohibited)\b(?! only| just| yet)/;

const MAX_FILLER = 6;

function tokenise(text: string): Token[] {
  const tokens: Token[] = [];
  let last = 0;
  // Apostrophes stay inside a word, and names such as C++, C# and .NET keep their signs.
  for (const found of text.matchAll(/(?:(?<![\p{L}\p{N}])\.(?=net\b))?[\p{L}\p{M}\p{N}]+(?:['\u2019][\p{L}\p{M}]+)*[+#]*/giu)) {
    const start = found.index;
    const raw = found[0].toLowerCase().normalize('NFD').replace(/\p{M}/gu, '');
    // j'utilise, l'infra: the article is not part of the word. In English it is: don't.
    const text_ = raw.replace(/^(?:[jldnmst]|qu)['\u2019]/, '').replace(/['\u2019]s$/, '').replace(/['\u2019]/g, '');
    tokens.push({ text: text_, start, end: start + found[0].length, gap: text.slice(last, start) });
    last = start + found[0].length;
  }
  return tokens;
}

const wordsOf = (name: string) => tokenise(name).map((t) => t.text);
/** Words belong to one name when nothing but a space, hyphen, dot or slash is between them. */
const joined = (gap: string) => /^(?:\s+|[-./_&]|\s*&\s*)$/.test(gap);
const ends = (gap: string) => /[!?;:()\n\u2013\u2014]|\.(?:\s|$)|\s-\s/.test(gap);

function termsOf(catalog: Catalog): Map<string, Term[]> {
  const byFirst = new Map<string, Term[]>();
  const add = (name: string, term: Pick<Term, 'item' | 'role' | 'topic' | 'plural'>) => {
    const words = wordsOf(name);
    if (words.length === 0) return;
    const full: Term = { ...term, words, hint: name.endsWith('?') };
    byFirst.set(words[0], [...(byFirst.get(words[0]) ?? []), full]);
  };
  for (const item of catalog.items) {
    if (item.kind === 'tool') {
      const names = new Set([wordsOf(item.id).join(' '), wordsOf(item.name.replace(/\s*\(.*\)/, '')).join(' ')]);
      for (const name of names) add(name, { item: item.id, plural: false });
    }
    for (const alias of item.aliases ?? []) add(alias, { item: item.id, plural: true });
  }
  for (const profile of catalog.profiles) {
    for (const alias of [profile.name, ...(profile.aliases ?? [])]) add(alias, { role: profile.id, plural: true });
  }
  add('container', { topic: 'containers', plural: true });
  return byFirst;
}

/** Without HTML comments, which nobody sees in the page they copied. Positions stay the same. */
const visible = (description: string) => description.slice(0, MAX_DESCRIPTION).replace(/<!--[\s\S]*?(?:-->|$)/g, (comment) => '\n'.repeat(comment.length));

const cache = new WeakMap<Catalog, Map<string, Term[]>>();
function terms(catalog: Catalog): Map<string, Term[]> {
  let index = cache.get(catalog);
  if (!index) cache.set(catalog, (index = termsOf(catalog)));
  return index;
}

function findMatches(tokens: Token[], text: string, catalog: Catalog): Match[] {
  const index = terms(catalog);
  const inUrl = [...text.matchAll(/\b[a-z][a-z0-9+.-]*:\/\/\S+/gi)].map((m) => [m.index, m.index + m[0].length]);
  const found = new Map<string, Match>();
  for (const [at, token] of tokens.entries()) {
    if (inUrl.some(([from, to]) => token.start >= from && token.start < to)) continue;
    const singular = token.text.replace(/s$/, '');
    const candidates = [...(index.get(token.text) ?? []), ...(singular !== token.text ? (index.get(singular) ?? []).filter((t) => t.plural && t.words.length === 1) : [])];
    for (const term of candidates) {
      const fits = term.words.every((word, i) => {
        const other = tokens[at + i];
        if (!other || (i > 0 && !joined(other.gap))) return false;
        return other.text === word || (term.plural && i === term.words.length - 1 && word.length > 2 && other.text === `${word}s`);
      });
      if (!fits) continue;
      const key = `${at}/${term.words.length}`;
      const match = found.get(key) ?? { at, length: term.words.length, terms: [], polarity: 'yes' };
      match.terms.push(term);
      found.set(key, match);
    }
  }
  for (const match of misspelt(tokens, index, found)) found.set(`${match.at}/1`, match);

  // The longest name wins: "Visual Studio Code" is not Visual Studio.
  const taken = new Set<number>();
  const kept: Match[] = [];
  for (const match of [...found.values()].sort((a, b) => b.length - a.length || a.at - b.at)) {
    const span = Array.from({ length: match.length }, (_, i) => match.at + i);
    if (span.some((i) => taken.has(i))) continue;
    for (const i of span) taken.add(i);
    kept.push(match);
  }
  kept.sort((a, b) => a.at - b.at);
  return kept.filter((match) => isMeant(match, kept, tokens, catalog, text));
}

/** One slip in a long, distinctive name: "terrafrom", "kuberentes". */
function* misspelt(tokens: Token[], index: Map<string, Term[]>, found: Map<string, Match>): Generator<Match> {
  const names = [...index].filter(([word]) => word.length >= 5).map(([word, all]) => [word, all.filter((t) => t.words.length === 1 && t.item)] as const);
  for (const [at, { text }] of tokens.entries()) {
    if (text.length < 5 || index.has(text) || found.has(`${at}/1`)) continue;
    for (const [word, all] of names) {
      if (all.length > 0 && !EVERYDAY.has(word) && oneSlip(text, word)) {
        yield { at, length: 1, terms: all, polarity: 'yes' };
        break;
      }
    }
  }
}

function oneSlip(a: string, b: string): boolean {
  if (a[0] !== b[0] || Math.abs(a.length - b.length) > 1 || a === `${b}s`) return false;
  let i = 0;
  while (a[i] === b[i] && i < a.length) i += 1;
  const swapped = a.length === b.length && a[i] === b[i + 1] && a[i + 1] === b[i] && a.slice(i + 2) === b.slice(i + 2);
  // One letter too many or too few of a pair: "azzure".
  const squeeze = (word: string) => word.replace(/(.)\1/g, '$1');
  if (squeeze(a) === squeeze(b)) return true;
  // Short words are too close to others for more than a swap: "packet" is not Packer.
  if (swapped || Math.min(a.length, b.length) < 7) return swapped;
  return a.slice(i + 1) === b.slice(i + 1) || a.slice(i) === b.slice(i + 1) || a.slice(i + 1) === b.slice(i);
}

/** Decides whether an everyday word is used as the name of a tool. */
function isMeant(match: Match, all: Match[], tokens: Token[], catalog: Catalog, text: string): boolean {
  const word = tokens[match.at].text;
  if (match.length > 1 || !EVERYDAY.has(word) || PLAINLY_TOOLS.has(word)) return true;
  const raw = text.slice(tokens[match.at].start, tokens[match.at].end);
  const before = tokens[match.at - 1];
  const after = tokens[match.at + 1];
  const gapBefore = tokens[match.at].gap;
  const gapAfter = after?.gap ?? text.slice(tokens[match.at].end);

  if (/[`"]$/.test(gapBefore) && /^[`"]/.test(gapAfter)) return true;
  if (after && joined(gapAfter) && NAMED.has(after.text)) return true;
  // A name written with a capital in the middle of a sentence: "we like Go".
  const proper = match.terms.some((t) => t.item && catalog.item.get(t.item)!.name === raw && /^[A-Z]/.test(raw));
  if (proper && before && !ends(gapBefore)) return true;

  const closed = !after || !/^\s+$/.test(gapAfter) || JOINERS.has(after.text) || set('for but to in on as because').has(after.text);
  if (!closed) return false;
  if (before && !ends(gapBefore) && !gapBefore.includes(',') && NAMING.has(before.text)) return true;
  // Part of a list with a name that is certain: "python, go and rust".
  const opened = !before || !/^\s+$/.test(gapBefore) || JOINERS.has(before.text);
  if (!opened) return false;
  const certain = (m: Match) => m.terms.some((t) => t.item) && !(m.length === 1 && EVERYDAY.has(tokens[m.at].text) && !PLAINLY_TOOLS.has(tokens[m.at].text));
  const near = (from: number, step: 1 | -1): boolean => {
    let at = from;
    for (let steps = 0; steps < 12; steps += 1) {
      at += step;
      const token = tokens[at];
      if (!token || ends(step === 1 ? token.gap : tokens[at + 1].gap)) return false;
      const other = all.find((m) => at >= m.at && at < m.at + m.length);
      if (other && certain(other)) return true;
      if (!other && !JOINERS.has(token.text)) return false;
    }
    return false;
  };
  return near(match.at, 1) || near(match.at, -1);
}

const phraseAt = (tokens: Token[], at: number) =>
  PHRASES.find(([words]) => words.every((w, i) => tokens[at + i]?.text === w && (i === 0 || !ends(tokens[at + i].gap))));

/** Works out what the text says about each match: wanted, ruled out, or not clear. */
function judge(tokens: Token[], matches: Match[]): void {
  const starts = new Map(matches.map((m) => [m.at, m]));
  let state = 'yes' as Polarity;
  let untilComma = false;
  /** Words since the state began, or since the last match under it. */
  let filler = 0;
  let last: Match | null = null;
  let comma = false;
  let preferring = false;
  let leaving = false;
  let firm = false;
  const start = (polarity: Polarity, comma_ = false) => {
    state = polarity;
    untilComma = comma_;
    filler = 0;
    last = null;
    comma = false;
    firm = false;
  };

  for (let at = 0; at < tokens.length; at += 1) {
    const { text: word, gap } = tokens[at];
    if (ends(gap)) {
      start('yes');
      preferring = leaving = false;
    } else if (gap.includes(',')) {
      comma = true;
      if (untilComma) start('yes');
    }

    const match = starts.get(at);
    if (match) {
      if (state !== 'yes' && last) {
        // "no A or B" rules out both. After "no A, B" it is not clear what B is.
        const joiner = tokens[at - 1].text;
        const list = filler === 0;
        if (list && (joiner === 'or' || joiner === 'nor' || !comma)) {
          if (joiner === 'or' || joiner === 'nor') for (const m of matches) if (m.polarity === 'unsure' && m.at > (last as Match).at - 20 && m.at < at) m.polarity = state;
          match.polarity = state;
        } else if (comma && filler < 3) match.polarity = 'unsure';
        else start('yes');
      } else match.polarity = state;
      if (state !== 'yes') last ??= match;
      match.firm = firm && match.polarity === 'no';
      filler = 0;
      comma = false;
      at += match.length - 1;
      continue;
    }

    const phrase = phraseAt(tokens, at);
    if (phrase) {
      const [words, effect] = phrase;
      if (effect !== 'none') start(effect === 'unsure' ? 'unsure' : 'no', effect === 'comma');
      else start('yes');
      at += words.length - 1;
      continue;
    }
    if (word === 'without' && state === 'no' && !last) {
      // "can't live without"
      start('yes');
    } else if (NEGATORS.has(word)) {
      // "No, I use Docker" answers something else.
      const next = tokens[at + 1];
      if (!(word === 'no' && next && /[,]/.test(next.gap))) {
        start('no');
        firm = !!next && REQUESTS.has(next.text) && !ends(next.gap);
      }
    } else if (OTHERS.has(word) && state === 'yes') {
      start('unsure');
    } else if (/^(?:prefer|rather|like)/.test(word) && state === 'yes') {
      preferring = true;
    } else if ((LEAVING.test(word) && state !== 'no') || /^replac/.test(word)) {
      leaving = true;
      if (/^replac/.test(word)) start('unsure');
    } else if (word === 'from' && leaving) {
      start('unsure');
    } else if ((word === 'to' || word === 'with' || word === 'by') && leaving && state !== 'yes') {
      start('yes');
      leaving = false;
    } else if (((word === 'to' && preferring) || word === 'over' || word === 'than') && comesAfterMatch(at) && starts.has(at + 1)) {
      start('no');
    } else if (state !== 'yes') {
      if (word === 'but' || word === 'only' || word === 'sondern' || (last && RESTART.has(word))) start('yes');
      else if (!JOINERS.has(word) && !FILLERS.has(word)) {
        filler += 1;
        if (!last && filler > MAX_FILLER) start('yes');
      }
    }
  }

  function comesAfterMatch(at: number): boolean {
    for (let i = at - 1; i >= 0 && at - i <= 5 && !ends(tokens[i + 1].gap); i -= 1) if (matches.some((m) => m.at <= i && i < m.at + m.length)) return true;
    return false;
  }

  // "Docker Desktop is not allowed", "Docker: no"
  for (const [i, match] of matches.entries()) {
    const from = match.at + match.length;
    const rest: string[] = [];
    for (let at = from; at < tokens.length && rest.length < 6; at += 1) {
      if (ends(tokens[at].gap) || starts.has(at)) break;
      rest.push(tokens[at].text);
    }
    const next = tokens[from];
    const answered = next && /^\s*[:?=]\s*$/.test(next.gap) && (next.text === 'no' || next.text === 'nope' || next.text === 'never');
    if (!answered && !RULED_OUT_AFTER.test(rest.join(' '))) continue;
    match.polarity = 'no';
    // The whole list before it: "Docker and Podman are not allowed".
    for (let k = i - 1; k >= 0; k -= 1) {
      const between = tokens.slice(matches[k].at + matches[k].length, matches[k + 1].at);
      if (ends(tokens[matches[k + 1].at].gap) || between.length === 0 || !between.every((t) => JOINERS.has(t.text) && !ends(t.gap))) break;
      matches[k].polarity = 'no';
    }
  }
}

/** "No Kubernetes tools" is about the whole group, and "no Docker" also about Docker Compose. */
function relatives(catalog: Catalog, match: Match, tokens: Token[]): CatalogItem[] {
  // In "no Docker Desktop containers" the word only describes the name before it.
  if (match.terms.some((t) => t.topic)) return match.described ? [] : catalog.items.filter((i) => i.component === 'wsl-docker-cli');
  const words = tokens.slice(match.at, match.at + match.length).map((t) => t.text);
  const phrase = words.join(' ');
  return catalog.items.filter((item) => {
    if (item.group.toLowerCase() === phrase) return true;
    const name = [...wordsOf(item.id), ...wordsOf(item.name)];
    return item.kind === 'tool' && words.every((w) => name.includes(w));
  });
}

const TOPICS: [Topic, RegExp][] = [
  ['containers', /^(?:docker|container|containers|containerised|containerized|dockerised|dockerized|conteneurs?|contenedores)$/],
  ['cloud', /^(?:cloud|clouds|multicloud)$/],
  ['editor', /^(?:editor|editors|ide|ides)$/],
];
const TOPIC_ITEMS: Record<Topic, (item: CatalogItem) => boolean> = {
  containers: (i) => i.exclusiveGroup === 'container-engine' && i.id !== 'docker-cli',
  cloud: (i) => i.group === 'Cloud',
  editor: (i) => i.component === 'editors',
};

export function matchWords(description: string, catalog: Catalog): Proposal {
  const text = visible(description);
  const tokens = tokenise(text);
  const matches = findMatches(tokens, text, catalog);
  judge(tokens, matches);
  for (const [i, m] of matches.entries()) m.described = i > 0 && matches[i - 1].at + matches[i - 1].length === m.at && joined(tokens[m.at].gap);

  const items = new Map<string, ProposedItem & { polarity: Polarity; hint: boolean; named: boolean; firm: boolean }>();
  const quote = (m: Match) => text.slice(tokens[m.at].start, tokens[m.at + m.length - 1].end);
  const isNamed = (m: Match, id: string) => {
    const name = [...wordsOf(id), ...wordsOf(catalog.item.get(id)!.name)];
    return tokens.slice(m.at, m.at + m.length).every((t) => name.some((w) => w === t.text || (t.text.length > 3 && w.startsWith(t.text))));
  };
  const put = (id: string, polarity: Polarity, hint: boolean, match: Match) => {
    const known = items.get(id);
    if (known?.firm) return;
    // A clear statement beats a hint. Two that disagree leave it to the user.
    if (known && !known.hint && (hint || known.polarity === polarity) && !match.firm) return;
    // Ruling out a tool by name counts for more than mentioning its kind of work: "GitOps, but not Argo".
    if (known && !known.hint && known.polarity === 'no' && known.named && !isNamed(match, id)) return;
    const overrides = polarity === 'no' && isNamed(match, id) && known && known.polarity === 'yes' && !known.named;
    const agreed = known && !known.hint && !hint && !overrides && !match.firm ? 'unsure' : polarity;
    items.set(id, {
      id,
      want: agreed !== 'no',
      evidence: { source: 'description', text: quote(match) },
      reason: null,
      ticked: agreed === 'no' || (agreed === 'yes' && !hint && !NEVER_TICKED.has(id)),
      polarity: agreed,
      hint,
      named: isNamed(match, id),
      firm: !!match.firm,
    });
  };
  for (const match of matches) {
    for (const { item, hint } of match.terms) {
      // Preferring pnpm over npm does not rule out Node.js.
      if (item && !(hint && match.polarity === 'no')) put(item, match.polarity, hint, match);
    }
  }
  for (const match of matches.filter((m) => m.polarity === 'no' && m.terms.some((t) => t.item || t.topic))) {
    for (const item of relatives(catalog, match, tokens)) if (!items.has(item.id) || items.get(item.id)!.hint) put(item.id, 'no', false, match);
  }

  // "Docker" next to "Docker Desktop" is the same product, not a second one.
  for (const [id, item] of items) {
    const group = catalog.item.get(id)!.exclusiveGroup;
    if (!group || !item.want) continue;
    const said = wordsOf(item.evidence!.text);
    const fuller = [...items.values()].some((other) => {
      const full = wordsOf(other.evidence!.text);
      return other.id !== id && other.want && catalog.item.get(other.id)!.exclusiveGroup === group && full.length > said.length && said.every((w) => full.includes(w));
    });
    if (fuller) items.delete(id);
  }

  const found = catalog.items.filter((i) => items.has(i.id)).map((i): ProposedItem => {
    const { polarity: _, hint: __, named: ___, firm: ____, ...item } = items.get(i.id)!;
    return item;
  });
  const named = (topic: Topic) => found.some((p) => p.want && p.ticked && TOPIC_ITEMS[topic](catalog.item.get(p.id)!));
  const ruledOut = new Set(matches.filter((m) => m.polarity === 'no').flatMap((m) => tokens.slice(m.at, m.at + m.length)));
  const open = (words: RegExp) => tokens.some((t, at) => words.test(t.text) && !ruledOut.has(t) && !tokens.slice(Math.max(0, at - 2), at).some((n) => NEGATORS.has(n.text)));
  const unclear = TOPICS.filter(([topic, words]) => open(words) && !named(topic)).map(([topic]) => topic);

  return askAboutRivals(catalog, {
    source: 'words',
    role: roleFor(catalog, matches),
    items: found,
    nodeVersion: versionIn(text, 'node'),
    pythonVersion: versionIn(text, 'python'),
    unclear,
    missing: [],
  });
}

/** Whether the text says anything about the user's role. */
export const mentionsRole = (description: string, catalog: Catalog) => {
  const text = visible(description);
  const tokens = tokenise(text);
  return findMatches(tokens, text, catalog).some((m) => m.terms.some((t) => t.role));
};

/**
 * What people call themselves counts most. After that, each tool counts for the smallest role that covers its
 * kind of work. If that role has the tool by default, it counts for more, and the most for the later roles, whose
 * own tools say the most about the job. Of equals, the smaller role wins.
 */
function roleFor(catalog: Catalog, matches: Match[]): string {
  const score = new Map<string, number>();
  const count = (role: string, points: number) => score.set(role, (score.get(role) ?? 0) + points);
  const named = new Set<string>();
  for (const match of matches.filter((m) => m.polarity !== 'no')) {
    for (const { role, words } of match.terms) if (role) named.add(`${role} ${words.join(' ')}`);
    const votes = new Map<string, number>();
    for (const { item: id, hint } of match.terms) {
      // A role brings many tools with it, so what is never ticked cannot choose it either.
      if (!id || hint || NEVER_TICKED.has(id)) continue;
      const item = catalog.item.get(id)!;
      const at = catalog.profiles.findIndex((p) => p.components.includes(item.component));
      // Nor does one tool call for the role that has everything.
      if (at < 1 || catalog.profiles[at].components.length === catalog.components.length) continue;
      const role = catalog.profiles[at].id;
      votes.set(role, Math.max(votes.get(role) ?? 0, item.default ? at : 1));
    }
    for (const [role, points] of votes) count(role, points);
  }
  // Saying the same word twice does not count twice.
  for (const name of named) count(name.slice(0, name.indexOf(' ')), 4);
  // Without a sign of the kind of work, the smallest role adds the least that nobody asked for.
  let best = catalog.profiles.reduce((a, b) => (b.components.length < a.components.length ? b : a)).id;
  for (const { id } of catalog.profiles) if ((score.get(id) ?? 0) > (score.get(best) ?? 0)) best = id;
  return best;
}
