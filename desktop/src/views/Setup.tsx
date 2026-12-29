import { useState, type ComponentType } from 'react';
import { SETUP_STEPS, useApp, useCatalog, type SetupStep } from '../app-state';
import { plural } from '../components/ui';
import { validateOptions } from '../core/config';
import { distroChoice } from '../core/distro';
import { OptionsStep } from './setup/OptionsStep';
import { ReviewStep, type ReviewProps } from './setup/ReviewStep';
import { Proposal } from './setup/Proposal';
import { RoleStep } from './setup/RoleStep';
import { ToolsStep } from './setup/ToolsStep';

const STEPS: Record<SetupStep, { label: string; title: string; view: ComponentType<ReviewProps> }> = {
  role: { label: 'Role', title: 'What do you work on?', view: RoleStep },
  tools: { label: 'Tools', title: 'Choose your tools', view: ToolsStep },
  options: { label: 'Options', title: 'Options', view: OptionsStep },
  review: { label: 'Review', title: 'Review and install', view: ReviewStep },
};

export function Setup() {
  const { step, go, audit, config, run, startRun, restart, assistant } = useApp();
  const [unattended, setUnattended] = useState(false);
  const { selection } = useCatalog();
  const { title, view: View } = STEPS[step];
  const at = SETUP_STEPS.indexOf(step);
  const invalid = Object.keys(validateOptions(config)).length > 0 || distroChoice(audit, config, selection).problem !== null;
  const blocked = selection.items.length === 0 || (invalid && (step === 'options' || step === 'review'));
  const running = run.phase === 'running';
  const start = (dryRun: boolean) => void startRun(config, { mode: 'install', dryRun, unattended });

  const steps = (
    <nav className="steps" aria-label="Setup steps">
      {SETUP_STEPS.map((id, index) => (
        <button key={id} type="button" className="steps__item" aria-current={id === step ? 'step' : undefined} onClick={() => go('setup', id)}>
          {index + 1}. {STEPS[id].label}
        </button>
      ))}
    </nav>
  );
  if (step === 'role' && assistant.open) return <Proposal steps={steps} open={assistant.open} />;

  return (
    <>
      <div className="page__scroll">
        <div className="page__inner">
          {steps}
          <h1 style={{ marginBottom: 16 }}>{title}</h1>
          <View unattended={unattended} onUnattended={setUnattended} />
        </div>
      </div>
      <footer className="page__footer">
        <span className="grow muted" aria-live="polite">
          {step === 'review' && running ? 'A run is already in progress.' : `${plural(selection.items.length, 'item')} selected`}
        </span>
        {at > 0 && (
          <button type="button" className="btn" onClick={() => go('setup', SETUP_STEPS[at - 1])}>
            Back
          </button>
        )}
        {step === 'review' ? (
          <>
            <button type="button" className="btn" disabled={blocked || running} title="Goes through every step and changes nothing" onClick={() => start(true)}>
              Preview changes
            </button>
            <button type="button" className={`btn ${restart?.restarted === false ? '' : 'btn--primary'}`} disabled={blocked || running} onClick={() => start(false)}>
              Install
            </button>
          </>
        ) : (
          <button type="button" className="btn btn--primary" disabled={blocked} onClick={() => go('setup', SETUP_STEPS[at + 1])}>
            Next
          </button>
        )}
      </footer>
    </>
  );
}
