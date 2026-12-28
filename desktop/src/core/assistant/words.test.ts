import { describe, expect, it } from 'vitest';
import { real } from '../test-catalog';
import { matchWords } from './words';

const read = (text: string) => {
  const { items, ...rest } = matchWords(text, real);
  const pick = (test: (i: (typeof items)[number]) => boolean) => items.filter(test).map((i) => i.id);
  return { ...rest, yes: pick((i) => i.want && i.ticked), maybe: pick((i) => i.want && !i.ticked), no: pick((i) => !i.want) };
};
/** Tools that are not wanted, as well as those that are. */
const mentioned = (text: string) => matchWords(text, real).items.map((i) => i.id);

describe('matchWords', () => {
  it('handles the example in the design', () => {
    const result = read(
      'I look after AKS clusters and write Terraform. Pipelines run in GitHub Actions, plus some Python scripts. We use Podman, not Docker Desktop. I prefer IntelliJ to VS Code.',
    );
    expect(result.role).toBe('devops');
    expect(result.yes).toEqual(expect.arrayContaining(['azure-cli', 'kubelogin', 'podman', 'jetbrains-toolbox', 'terraform', 'python', 'actionlint']));
    expect(result.maybe).toEqual(['act']);
    expect(result.no.sort()).toEqual(['docker-desktop', 'vscode']);
    expect(result.unclear).toEqual([]);
  });

  it('quotes the words of the user', () => {
    const [item] = matchWords('We love   PostMan.', real).items;
    expect(item).toMatchObject({ id: 'postman', evidence: { source: 'description', text: 'PostMan' } });
  });

  it.each([
    ['Visual Studio Code', ['vscode']],
    ['GitHub Desktop and GitHub Copilot', ['github-desktop', 'copilot-cli']],
    ['C#, C++ and .NET', ['cpp-build-tools', 'dotnet-sdk']],
    ['k8s, k9s', ['kubectl', 'k9s']],
    ['I use JavaScript', ['node']],
    ['Node.js services', ['node']],
    ['terrafrom and kuberentes', ['kubectl', 'terraform']],
  ])('takes the longest name: %s', (text, ids) => {
    expect(mentioned(text).sort()).toEqual([...ids].sort());
  });

  it.each([
    'I act as team lead and just make sure we go live.',
    'I just need a code editor for my task',
    'We make apps. Things go wrong. A kind person, at my age.',
    'The bottom line is the delta between plans, so we dive deep.',
    'We go to production daily and act on alerts',
    'a node in the cluster, dust in the vault',
    'Send me an email at someone@example.org',
    'See https://github.com/hashicorp/terraform',
    'The packet arrived late',
  ])('leaves everyday words alone: %s', (text) => {
    expect(mentioned(text)).toEqual([]);
  });

  it.each([
    ['We write services in Go', 'go'],
    ['python, go and rust', 'go'],
    ['Go and Python developer', 'go'],
    ['I use make', 'make'],
    ['we have a justfile', 'just'],
    ['tools: just, ripgrep, bat', 'bat'],
    ['I use `delta`', 'delta'],
    ['Secrets are in HashiCorp Vault', 'vault'],
    ['The act command', 'act'],
  ])('knows when a tool is meant: %s', (text, id) => {
    expect(read(text).yes).toContain(id);
  });

  it.each([
    ['no Docker Desktop', 'docker-desktop'],
    ['anything but VS Code', 'vscode'],
    ['Podman instead of Docker Desktop', 'docker-desktop'],
    ['Neovim over VS Code', 'vscode'],
    ["We don't use Terraform", 'terraform'],
    ['without Helm or Terraform', 'terraform'],
    ['everything except Terraform', 'terraform'],
    ['Docker Desktop is not allowed here', 'docker-desktop'],
    ['Terraform and Docker Desktop are banned', 'terraform'],
    ['VS Code: no', 'vscode'],
    ['I would rather use Neovim than VS Code', 'vscode'],
    ['pas de Terraform', 'terraform'],
    ['ohne Terraform', 'terraform'],
    ['sin Terraform', 'terraform'],
  ])('leaves out what is ruled out: %s', (text, id) => {
    expect(read(text).no).toContain(id);
    expect(read(text).yes).not.toContain(id);
  });

  it.each([
    ['No Docker Desktop, but Podman', 'podman'],
    ['We do not use Terraform. Helm is fine.', 'helm'],
    ['not only Terraform but also Pulumi', 'terraform'],
    ["can't live without Neovim", 'neovim'],
    ['Instead of VS Code, Neovim', 'neovim'],
    ['I am not a fan of VS Code, I use Neovim', 'neovim'],
    ['No, I use Terraform', 'terraform'],
    ['moving from VS Code to Neovim', 'neovim'],
    ["I don't mind VS Code", 'vscode'],
    ['I would never give up Neovim', 'neovim'],
    ['I do not want Claude Code or Copilot, only Codex', 'codex'],
  ])('does not rule out more than that: %s', (text, id) => {
    expect(read(text).yes).toContain(id);
  });

  it.each([
    ['maybe Rust later', 'rust'],
    ['Terraform here. No Terraform there.', 'terraform'],
    ['no VS Code, Neovim', 'neovim'],
    ['moving from Terraform to Pulumi', 'terraform'],
  ])('leaves it to the user when it is not clear: %s', (text, id) => {
    expect(read(text).maybe).toContain(id);
  });

  it('never ticks tools that open the network or copy data out', () => {
    const { yes, maybe } = read('I use Tailscale, WireGuard, cloudflared and rclone');
    expect(yes).toEqual([]);
    expect(maybe.sort()).toEqual(['cloudflared', 'rclone', 'tailscale', 'wireguard']);
  });

  it('takes a group for all its tools', () => {
    expect(read('no Kubernetes tools').no).toEqual(expect.arrayContaining(['kubectl', 'helm', 'k9s', 'stern']));
    expect(read('no Docker').no).toEqual(expect.arrayContaining(['docker-cli', 'docker-desktop', 'docker-compose']));
  });

  it('does not take a kind of person or a package manager for the tool', () => {
    expect(read('Not a developer').no).toEqual([]);
    expect(read('I prefer pnpm over npm').no).toEqual([]);
  });

  it('asks about containers when it is open', () => {
    expect(read('I use Docker every day').unclear).toEqual(['containers']);
    expect(read('No containers, and I have no cloud experience').unclear).toEqual([]);
    expect(read('I use Docker Desktop. Docker images are my job').unclear).toEqual([]);
    const both = read('We use Podman and Docker Desktop');
    expect(both.unclear).toEqual(['containers']);
    expect(both.yes).toEqual([]);
  });

  it.each([
    ['I am a DevOps engineer', 'devops'],
    ['On call for production, we use Prometheus', 'sre'],
    ['React and TypeScript', 'dev'],
    ['Terraform and Helm on AWS', 'devops'],
    ['hello', 'minimal'],
    ['I use Claude, Codex and Ollama', 'minimal'],
    ['the disk is full', 'minimal'],
    ['Java services', 'dev'],
    ['C# and SQL Server', 'dev'],
    ['Tailscale and WireGuard', 'minimal'],
  ])('finds the role: %s', (text, role) => {
    expect(read(text).role).toBe(role);
  });

  it('reads a version only when there is one', () => {
    expect(read('Node 20 and Python 3.11')).toMatchObject({ nodeVersion: '20', pythonVersion: '3.11' });
    expect(read('Node 20 and Node 22, Python 3')).toMatchObject({ nodeVersion: null, pythonVersion: null });
    expect(read('a 3 node cluster')).toMatchObject({ nodeVersion: null });
  });

  it('is fast, whatever the text', () => {
    const started = performance.now();
    for (const text of ['no docker or '.repeat(2000), 'go, make, act, '.repeat(2000), 'x'.repeat(200_000), '{"'.repeat(9000), '\u0000\ud800'.repeat(4000)]) matchWords(text, real);
    expect(performance.now() - started).toBeLessThan(2000);
  });
});

describe('ruling out more than one name', () => {
  const ticked = (text: string) => {
    const items = matchWords(text, real).items.filter((i) => i.ticked);
    return { yes: items.filter((i) => i.want).map((i) => i.id), no: items.filter((i) => !i.want).map((i) => i.id) };
  };

  it('leaves out every container tool after "no containers"', () => {
    expect(ticked('I write Python. No containers please.').no).toEqual(expect.arrayContaining(['docker-cli', 'docker-compose', 'docker-desktop', 'podman']));
    expect(ticked('We use Podman, but no Docker Desktop containers.')).toMatchObject({ yes: ['podman'], no: expect.not.arrayContaining(['docker-cli']) });
    expect(ticked('I build containers with Podman.')).toEqual({ yes: ['podman'], no: [] });
  });

  it('lets a plain request not to install something win', () => {
    for (const text of ['Terraform is what we had. Do not install Terraform.', "Please don't install Terraform. Terraform was fine."]) expect(ticked(text).no).toContain('terraform');
  });

  it('does not tick what another team looks after', () => {
    expect(ticked('I write React. Another team handles Kubernetes and Terraform.').yes).toEqual(['node']);
  });
});
