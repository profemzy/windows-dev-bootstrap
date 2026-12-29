/** Suggestions from the user's own model. The answer goes through the same checks as a pasted one. */
import type { Catalog, CatalogItem } from '../catalog';
import { answerSchema, buildMessages, withChange, type Change, type PromptSize } from './prompt';
import { readProposal, type Proposal } from './proposal';

export interface Question {
  system: string;
  user: string;
  schema: unknown;
}
export interface Reply {
  text: string;
  /** What the service says it read, if it says so. */
  promptTokens: number | null;
}
export type Ask = (question: Question) => Promise<Reply>;

export interface Suggestions {
  proposal: Proposal;
  dropped: string[];
}

const TOO_LITTLE = 'This model read only a part of the request. Raise its context length, or choose another model.';
const REPAIR = 'Your last answer could not be read. Answer again with one complete JSON object in the format above, and nothing else.';

export async function suggestWithModel(ask: Ask, catalog: Catalog, description: string, size: PromptSize, change?: Change): Promise<Suggestions> {
  const messages = buildMessages(description, catalog, { change, size });
  const schema = answerSchema(catalog);
  const text = change ? withChange(description, change.request) : description;
  for (const user of [messages.user, `${messages.user}\n\n${REPAIR}`]) {
    const reply = await ask({ system: messages.system, user, schema });
    // A token is about four characters. A count far below that means that the service cut the request.
    if (reply.promptTokens && reply.promptTokens < (messages.system.length + user.length) / 10) throw new Error(TOO_LITTLE);
    const result = readProposal(reply.text, text, catalog);
    if (result.ok) return { proposal: { ...result.proposal, source: 'model' }, dropped: result.dropped };
  }
  throw new Error('The answer of the model cannot be used. Try again, or choose another model.');
}

/** Made-up words, so that a model finds them only if it really read the list. */
const PROBES = ['harbour', 'violin', 'meadow'];

/** The list of tools with a made-up one at the start, in the middle and at the end. */
export function probeCatalog(catalog: Catalog, size: PromptSize): { catalog: Catalog; ids: string[] } {
  // The short list goes by component, so each probe needs its own: the first, the middle and the last one.
  const used = catalog.components.filter((c) => catalog.items.some((i) => i.component === c.id));
  const places = [used[0]!, used[Math.floor(used.length / 2)]!, used.at(-1)!];
  const probes = PROBES.map((word, i): CatalogItem => {
    // Only the description has the word, except in the short list, which has no descriptions.
    const id = size === 'full' ? `check-${i + 1}` : `check-${word}`;
    return { id, name: `Check ${i + 1}`, description: `Shows the word "${word}".`, component: places[i]!.id, kind: 'tool', group: '', default: false, sides: ['windows'] };
  });
  const middle = Math.floor(catalog.items.length / 2);
  const items = [probes[0]!, ...catalog.items.slice(0, middle), probes[1]!, ...catalog.items.slice(middle), probes[2]!];
  return { catalog: { ...catalog, items, item: new Map(items.map((i) => [i.id, i])) }, ids: probes.map((p) => p.id) };
}

/** Tries the connection with a made-up description. Returns how much of the list this model can handle. */
export async function testModel(ask: Ask, real: Catalog): Promise<PromptSize> {
  const text = `I need the check tools that show the words ${PROBES.join(', ')}.`;
  for (const size of ['full', 'short'] as const) {
    const { catalog, ids } = probeCatalog(real, size);
    try {
      const { proposal } = await suggestWithModel(ask, catalog, text, size);
      if (ids.every((id) => proposal.items.some((i) => i.id === id && i.want))) return size;
    } catch (e) {
      const message = e instanceof Error ? e.message : String(e);
      // A shorter list only helps when this one was too long or too hard.
      if (size === 'short' || !/context|token|too (?:long|large)|cannot be used|only a part|complete/i.test(message)) throw e;
    }
  }
  throw new Error('The model answers, but it did not find the right tools in the list. Raise its context length, or choose a larger model.');
}
