import { readFileSync, readdirSync } from 'node:fs';
import { describe, expect, it } from 'vitest';

/**
 * CI's own Claude calls: the review and the narration stay on Sonnet 5.5 (Derek, 1 Nov 2026, cost), and no workflow
 * runs the claude CLI. What a developer uses is not the repo's business, so nothing here checks it.
 */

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
