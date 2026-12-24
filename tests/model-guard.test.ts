import { spawnSync } from 'node:child_process';
import { readFileSync, readdirSync } from 'node:fs';
import { describe, expect, it } from 'vitest';

/**
 * Every Claude Code session here runs on Anthropic's default model and effort (Derek, 24 Dec 2026: "ALL sessions in
 * ALL projects on all environments and machines"), so nothing in the repo may pin either. A SessionStart hook
 * (`.claude/hooks/check-model-effort.sh`) still checks the auto compact window. CI's own Claude calls are not
 * sessions: the review and the narration stay on Sonnet 5.5 (Derek, 1 Nov 2026, cost), and no workflow runs the
 * claude CLI.
 */

const SETTINGS = '.claude/settings.json';
const HOOK = '.claude/hooks/check-model-effort.sh';
const HOOK_COMMAND = 'bash "$CLAUDE_PROJECT_DIR/.claude/hooks/check-model-effort.sh"';

const settings: unknown = JSON.parse(readFileSync(SETTINGS, 'utf8'));

/** `obj[key]` when `obj` is a plain object, else undefined. */
function field(obj: unknown, key: string): unknown {
  if (typeof obj !== 'object' || obj === null || Array.isArray(obj)) return undefined;
  return new Map<string, unknown>(Object.entries(obj)).get(key);
}

/** Every hook command registered for `event`. */
function commands(event: string): unknown[] {
  const groups = field(field(settings, 'hooks'), event);
  if (!Array.isArray(groups)) return [];
  return groups.flatMap((group: unknown) => {
    const hooks = field(group, 'hooks');
    return Array.isArray(hooks) ? hooks.map((h: unknown) => field(h, 'command')) : [];
  });
}

/**
 * Runs the hook with `input` on stdin and a clean environment: PATH, CLAUDE_PROJECT_DIR (the repo) and the
 * `NAME=value` pairs given, so the session's own CLAUDE_EFFORT or ANTHROPIC_MODEL never leaks in.
 */
function runHook(input: string, ...env: string[]) {
  const script = `in="$1"; shift; printf '%s' "$in" | env -i PATH="$PATH" CLAUDE_PROJECT_DIR="$PWD" "$@" bash ${HOOK}`;
  return spawnSync('bash', ['-c', script, 'guard', input, ...env], { encoding: 'utf8' });
}

describe("Claude Code sessions run on Anthropic's default model and effort", () => {
  it('pins no model and no effort', () => {
    const text = readFileSync(SETTINGS, 'utf8');
    for (const key of ['model', 'effortLevel', 'modelSettings', 'CLAUDE_CODE_EFFORT_LEVEL', 'ANTHROPIC_MODEL']) {
      expect(text).not.toContain(`"${key}"`);
    }
    expect(JSON.parse(readFileSync('.claude/fleet-defaults.json', 'utf8'))).toMatchObject({ model: 'default', effort: 'default' });
  });

  it('runs the model guard on SessionStart', () => {
    expect(commands('SessionStart')).toContain(HOOK_COMMAND);
  });

  it('the guard is an executable script', () => {
    const r = spawnSync('test', ['-x', HOOK], { encoding: 'utf8' });
    expect(r.status).toBe(0);
  });

  it.each(['claude-opus-5-5', 'claude-opus-5-5[1m]', 'claude-sonnet-5-5', 'claude-opus-9'])('the guard says nothing on %s, at any effort', (model) => {
    for (const env of [[], ['CLAUDE_EFFORT=medium'], ['CLAUDE_CODE_EFFORT_LEVEL=low']]) {
      const r = runHook(JSON.stringify({ hook_event_name: 'SessionStart', model }), ...env);
      expect(r.status).toBe(0);
      expect(r.stdout).toBe('');
      expect(r.stderr).toBe('');
    }
  });

  it('the guard warns on another auto compact window, and never fails the session', () => {
    const r = runHook(JSON.stringify({ model: 'claude-opus-9' }), 'CLAUDE_CODE_AUTO_COMPACT_WINDOW=200000');
    expect(r.status).toBe(0);
    expect(r.stderr).toContain('auto compact window is 200000 (want 400000)');
    const out: unknown = JSON.parse(r.stdout);
    expect(out).toMatchObject({ hookSpecificOutput: { hookEventName: 'SessionStart' } });
    expect(String(field(field(out, 'hookSpecificOutput'), 'additionalContext'))).not.toMatch(/--(model|effort)/);
  });

  it('the guard survives input that is not JSON', () => {
    const r = runHook('not json', 'CLAUDE_CODE_EFFORT_LEVEL=high');
    expect(r.status).toBe(0);
    expect(r.stdout).toBe('');
  });
});

describe('the fleet template test of the guard', () => {
  // scripts/__tests__/check-model-effort.test.sh (Flo's template, with the macOS case: no `timeout` on PATH).
  it('passes every case', () => {
    const r = spawnSync('bash', ['scripts/__tests__/check-model-effort.test.sh'], { encoding: 'utf8', timeout: 60_000 });
    expect(r.stdout).toContain('fail=0');
    expect(r.status).toBe(0);
  });
});

describe("CI's Claude calls stay on Sonnet 5.5", () => {
  it('the review is pinned to claude-sonnet-5-5', () => {
    const src = readFileSync('scripts/claude-review.mjs', 'utf8');
    expect(src).toContain("export const MODEL = 'claude-sonnet-5-5';");
    expect(src).not.toContain('claude-opus');
  });

  it('the narration is pinned to claude-sonnet-5-5', () => {
    const src = readFileSync('scripts/ship/pr-video-script.sh', 'utf8');
    expect(src).toContain('MODEL="claude-sonnet-5-5"');
    expect(src).not.toMatch(/MODEL="claude-opus/);
  });

  it('no workflow runs the claude CLI or the Claude Code action', () => {
    const dir = '.github/workflows';
    for (const name of readdirSync(dir)) {
      const text = readFileSync(`${dir}/${name}`, 'utf8');
      expect(text, name).not.toMatch(/claude-code-action|@anthropic-ai\/claude-code|^\s*(run:\s*)?claude\s+(-p|--)/m);
      expect(text, name).not.toContain('claude-opus');
    }
  });
});
