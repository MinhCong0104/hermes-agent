---
name: cross-agent-session-recovery
description: Resume work ("tiếp tục", "continue X") that was started in another coding agent (Claude Code, Codex, opencode) when Hermes session_search finds nothing.
metadata:
  hermes:
    tags: [resume, continuity, claude-code, codex, transcripts]
    related_skills: [session-librarian]
---

# Cross-agent session recovery

User often switches between Claude Code CLI, Codex, opencode and Hermes in the same repo.
"tiếp tục implement phần X" may refer to work whose history lives only in another agent's transcript.

## Steps
1. `session_search` (Hermes DB) with topic + repo name. Empty → go to 2, do NOT ask user to repeat.
2. Check repo state: `git status`, `git log` (repo may have no commits), `rg -il <topic>` for code already written.
3. Claude Code transcripts: `~/.claude/projects/<cwd with / and _ replaced by ->/`
   - `*.jsonl` = full transcript. Last lines contain `"type":"last-prompt"` = where it stopped.
   - `memory/*.md` = that agent's project memory (phase status, decisions). Read first, cheap.
   - Codex: `~/.codex/sessions/YYYY/...`.
4. Extract only user + assistant text (skip thinking/tool blobs) with `scripts/claude_transcript.py <file.jsonl>`.
5. Rebuild: spec pasted by user, phases done, open decision, last user prompt. Then continue from the last user prompt, not from the other agent's last proposal.

## Pitfalls
- Other agent's memory may record a decision the USER later overrode (e.g. it refused a library, user re-asked repeatedly). Latest user message wins over the other agent's notes.
- Terminal cwd may drift after `cd` in earlier calls; relative `read_file` paths then fail. Use absolute paths after any `cd`.
- `web_extract` may be unavailable (search-only backend); for GitHub repos `git clone --depth 1` to /tmp and read locally.
- In pnpm workspaces install deps with `pnpm --filter <pkg> add <dep>@<exact>`, never `npm install` even if user types npm (it creates package-lock.json). Pin exact version like neighbours.
