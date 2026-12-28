/**
 * Edits single settings in the text of a .wslconfig file. Everything else stays as it is: comments, unknown
 * keys, order, spacing.
 */

const SECTION = /^\s*\[([^\]]*)\]/;
const SETTING = /^(\s*)([^=#;[\s][^=]*?)(\s*=\s*)([^#]*?)(\s*(?:#.*)?)$/;

interface Match {
  line: number;
  parts: RegExpExecArray;
}

function find(lines: string[], section: string, key: string): { settings: Match[]; end: number | null } {
  const settings: Match[] = [];
  let inside = false;
  let end: number | null = null;
  lines.forEach((text, line) => {
    const header = SECTION.exec(text);
    if (header) {
      inside = header[1].trim().toLowerCase() === section.toLowerCase();
      if (inside) end = line + 1;
      return;
    }
    if (!inside) return;
    if (text.trim() !== '') end = line + 1;
    const parts = SETTING.exec(text);
    if (parts && parts[2].trim().toLowerCase() === key.toLowerCase()) settings.push({ line, parts });
  });
  return { settings, end };
}

export function getSetting(text: string, section: string, key: string): string | null {
  const last = find(text.split('\n'), section, key).settings.at(-1);
  return last ? last.parts[4].trim() : null;
}

/** Sets a value, or removes the setting when `value` is null so that WSL uses its default. */
export function setSetting(text: string, section: string, key: string, value: string | null): string {
  const lines = text.split('\n');
  const { settings, end } = find(lines, section, key);

  if (value === null) {
    const drop = new Set(settings.map((s) => s.line));
    return lines.filter((_, i) => !drop.has(i)).join('\n');
  }
  if (settings.length > 0) {
    for (const { line, parts } of settings) lines[line] = `${parts[1]}${parts[2]}${parts[3]}${value}${parts[5]}`;
    return lines.join('\n');
  }
  if (end !== null) {
    lines.splice(end, 0, `${key}=${value}`);
    if (end === lines.length - 1) lines.push('');
    return lines.join('\n');
  }
  const before = text.trimEnd();
  return `${before}${before ? '\n\n' : ''}[${section}]\n${key}=${value}\n`;
}
