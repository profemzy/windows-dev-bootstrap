import { Channel, invoke } from '@tauri-apps/api/core';
import { getCurrentWindow } from '@tauri-apps/api/window';
import { openUrl } from '@tauri-apps/plugin-opener';
import type { RunEvent } from '../core/run';
import type { Backend } from './backend';

export const tauriBackend: Backend = {
  startup: () => invoke('startup'),
  saveDraft: (draft) => invoke('save_draft', { draft }),
  restartAsAdmin: (draft) => invoke('restart_as_admin', { draft }),
  setTheme: (theme) => getCurrentWindow().setTheme(theme),

  loadCatalog: () => invoke('load_catalog'),
  chooseScriptFolder: () => invoke('choose_script_folder'),
  useBuiltInScripts: () => invoke('use_built_in_scripts'),
  audit: (target) => invoke('audit_system', { target }),

  startRun: (config, options) => invoke('start_run', { config, options }),
  followRun: (onEvents) => invoke('follow_run', { events: new Channel<RunEvent[]>(onEvents) }),
  answerPrompt: (promptId, accepted) => invoke('answer_prompt', { promptId, accepted }),
  stopRun: () => invoke('stop_run'),
  openRunFile: (file) => invoke('open_run_file', { file }),

  importSetup: () => invoke('import_setup'),
  exportSetup: (config) => invoke('export_setup', { config }),
  pickPath: (pick) => invoke('pick_path', { pick }),
  openUrl: (url) => openUrl(url),

  openTerminal: (action) => invoke('open_terminal', { action }),
  sshKeys: () => invoke('ssh_keys'),
  readWslConfig: () => invoke('read_wslconfig'),
  saveWslConfig: (content, expected) => invoke('save_wslconfig', { content, expected }),
  restartWsl: () => invoke('restart_wsl'),
  dockerContexts: () => invoke('docker_contexts'),
  createDockerContext: (name, host, description, activate) =>
    invoke('create_docker_context', { name, host, description, activate }),
  useDockerContext: (name) => invoke('use_docker_context', { name }),
  removeDockerContext: (name) => invoke('remove_docker_context', { name }),
  agents: () => invoke('agents_overview'),
  saveAgentsFile: (content, expected) => invoke('save_agents_file', { content, expected }),

  assistantStatus: () => invoke('assistant_status'),
  assistantFindLocal: (request) => invoke('assistant_find_local', { request }),
  assistantModels: (request, address, key) => invoke('assistant_models', { request, address, key }),
  assistantPrepare: (request, address, key, model) => invoke('assistant_prepare', { request, address, key, model }),
  assistantAsk: (request, question, testing) => invoke('assistant_ask', { request, question, testing }),
  assistantCancel: (request) => invoke('assistant_cancel', { request }),
  assistantSave: (size) => invoke('assistant_save', { size }),
  assistantForget: () => invoke('assistant_forget'),
};
