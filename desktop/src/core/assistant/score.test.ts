import { readFileSync } from 'node:fs';
import { describe, expect, it } from 'vitest';
import { DEFAULT_CONFIG } from '../config';
import { resolveSelection } from '../selection';
import { real } from '../test-catalog';
import { applyProposal, NEVER_TICKED } from './proposal';
import { matchWords } from './words';

/** How well word matching does on descriptions that its author did not write or see. */
interface Case {
  name: string;
  group: string;
  text: string;
  must: string[];
  mustNotTick: string[];
  roles: string[];
}
const cases = JSON.parse(readFileSync(new URL('../../../../tests/fixtures/assistant-cases.json', import.meta.url), 'utf8')) as Case[];

const scored = cases.map((c) => {
  const proposal = matchWords(c.text, real);
  const config = applyProposal(real, { ...DEFAULT_CONFIG }, proposal);
  const selection = resolveSelection(real, config);
  const suggested = new Set([...selection.items, ...proposal.items.filter((i) => i.want).map((i) => i.id)]);
  return {
    ...c,
    proposal,
    config,
    selection,
    missed: c.must.filter((id) => !suggested.has(id)),
    wrong: c.mustNotTick.filter((id) => selection.has(id)),
    roleOk: c.roles.includes(proposal.role),
  };
});

const measure = (list: typeof scored) => {
  const must = list.reduce((n, c) => n + c.must.length, 0);
  return {
    cases: list.length,
    found: must === 0 ? 100 : Math.round((1000 * (must - list.reduce((n, c) => n + c.missed.length, 0))) / must) / 10,
    wrong: Math.round((100 * list.reduce((n, c) => n + c.wrong.length, 0)) / list.length) / 100,
    role: Math.round((1000 * list.filter((c) => c.roleOk).length) / list.length) / 10,
  };
};

/**
 * The result when word matching was last changed on purpose. Its first result, before the cases were looked at,
 * was 96.1% found, 0.23 wrong per case and 88.3% of roles. Lower these only with a good reason.
 */
const BASELINE = { found: 98.1, wrong: 0.03, role: 98.3 };

const say = (text: string) => process.stdout.write(`${text}\n`);

describe('word matching on the blind cases', () => {
  const total = measure(scored);

  it('prints the measures by group', () => {
    say(`\n${'group'.padEnd(12)}cases  found %  wrong per case  role %`);
    const row = (name: string, m: typeof total) => say(`${name.padEnd(12)}${String(m.cases).padStart(5)}${m.found.toFixed(1).padStart(9)}${m.wrong.toFixed(2).padStart(16)}${m.role.toFixed(1).padStart(8)}`);
    for (const group of new Set(cases.map((c) => c.group))) row(group, measure(scored.filter((c) => c.group === group)));
    row('total', total);
    for (const c of scored) if (c.missed.length + c.wrong.length > 0 || !c.roleOk) say(`  ${c.group}, ${c.name}: missed [${c.missed}], wrong [${c.wrong}], role ${c.proposal.role}`);
  });

  it('is no worse than before', () => {
    expect(total.found).toBeGreaterThanOrEqual(BASELINE.found);
    expect(total.wrong).toBeLessThanOrEqual(BASELINE.wrong);
    expect(total.role).toBeGreaterThanOrEqual(BASELINE.role);
  });

  it('never breaks a safety rule', () => {
    for (const { proposal, config, text } of scored) {
      expect(proposal.items.filter((i) => i.ticked && i.want && NEVER_TICKED.has(i.id))).toEqual([]);
      for (const item of proposal.items) expect(text).toContain(item.evidence!.text);
      // Only the role, the list of tools and the two versions may differ from the default.
      const { profile, components, skip, includeItems, excludeItems, nodeVersion, pythonVersion, ...rest } = config;
      expect(DEFAULT_CONFIG).toMatchObject(rest);
    }
  });
});
