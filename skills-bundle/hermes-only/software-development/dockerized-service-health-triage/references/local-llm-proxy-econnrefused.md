# Local coding-agent "Connection refused (ECONNREFUSED)" — proxy container down

Symptom: Claude Code (or other agent CLI) says *"Connection refused — a firewall or proxy may be
blocking it (ECONNREFUSED)"*. On this laptop it is almost never a firewall: the CLI talks to a
**local LLM proxy container**, and that container is stopped.

## Triage (4 calls, in order)
1. Where does the client actually send requests?
   `rg -n 'BASE_URL|proxy' ~/.claude/settings.json` (mask tokens in the same command) + `env | rg -i proxy`.
   Here: `ANTHROPIC_BASE_URL=http://127.0.0.1:8096/claude-code/default` → `tdai-proxy` container.
2. Is anything listening? `ss -ltnp | rg :<port>`; `curl -m3 http://127.0.0.1:<port>/`.
   Curl exit 7 / `000` = nothing bound.
3. Which container owns the port: `docker inspect <c> --format '{{json .HostConfig.PortBindings}} restart={{.HostConfig.RestartPolicy.Name}} finished={{.State.FinishedAt}}'`,
   then `docker logs --tail 15 <c>` — a `server.shutdown {"signal":"SIGTERM"}` line = it was stopped, not crashed.
4. Was it a mass stop? `docker ps -a` — many containers `Exited` at the **same minute** while
   `systemctl is-active docker` = active and `uptime` shows no reboot → someone/some tool ran
   `docker stop $(docker ps -q)` (shell history may be empty if an agent did it).
   `unless-stopped` does NOT bring back explicitly stopped containers.

## Fix
`docker start tdai-memory-core tdai-memory-hub tdai-proxy` (start deps first), wait for
`(healthy)`, then `curl` the port: `404` on `/` = listening (fine). Check upstream too
(`curl <upstream>/v1/models` → `401` without key = reachable).

## Gotchas
- `tdai-memory.service` is `Type=oneshot RemainAfterExit=yes` → systemd stays "active (exited)"
  after containers die; it will not notice or restart them.
- Proxy log `CREDIT_REPORT ... fetch failed` after each request is non-blocking noise.
- `session-init ... bypassed → skipping all injection` = proxy only forwards; no memory written or
  injected. Then the proxy is just an extra point of failure — offer direct upstream as an option.
- Don't restart the other stopped containers (contacthub, odoo dev, ...) unasked; list them.

## Auditing what TencentDB-Agent-Memory stored
Data: volume `tdai-memory-core-data` → `/data/tdai-memory` in `tdai-memory-core`.
`docker cp tdai-memory-core:/data/tdai-memory /tmp/tdai`, analyse, then `rm -rf /tmp/tdai`.
- `records/*.jsonl` — extracted memories (`type`: episodic/persona/instruction, `scene_name`,
  `teamId`/`agentId`, `createdAt`).
- `conversations/*.jsonl` — raw conversation log (large).
- `profiles/<team|agent>/persona.md` + `scene_blocks/*.md` — per-agent profile.
- `skills/skl-*/vN/files/` — auto-extracted skills.
- `metadata/*/metadata.db` (sqlite: meta_teams/agents/tasks) — copy looked EMPTY even though the
  API had 5 teams/19 agents/8 tasks. Do not conclude "no teams" from the file; query the API (below).
Report counts by type/month/topic; regex-scan for credentials and report only counts, never content.
## How injection works / why sessions are "bypassed"
No MCP needed for Claude. Once a session is bound to team+agent+task, the proxy itself:
injects L2/L3 memory + Skill + Knowledge into the system prompt, adds `<tdai_memory_tools>` /
`<skill_tools>` / `<knowledge_tools>` blocks (model curls `/memory-bridge`, `/skill-bridge` on the
proxy; proxy adds the service token), and writes each turn back to memory-core.
Binding: first request shows a form (via `AskUserQuestion`) to pick team→agent→task; choosing
"Default mode" or skipping → session `bypassed` **permanently** (no inject, no write-back). Symptom:
almost no new `records` for weeks. Fix: send all 3 headers (`headerAutoSelect` in
`.proxy-config/config.yaml`; missing `x-task-id` falls back to the form).

## Meta API (team/agent/task) — memory-core :8420
Admin key: `~/TencentDB-Agent-Memory/deploy/global-images/.admin-key` (read into a var, never print).
Every call: `POST /v3/meta/<entity>/<op>`, headers `x-tdai-user-key: $K`,
`x-tdai-service-id: default` (missing → 400 `missing_instance_id`), JSON body.
- user_id: `POST /v3/meta/auth/verify {"user_key":K}` → `data.user.user_id`.
- list: `team/list {"user_key":K}`; `agent/list {"team_id":..}`; `task/list {"team_id":..}`.
- create: `team/create {name, owner_user_id, description}`;
  `agent/create {team_id, owner_user_id, name, description}`;
  `task/create {team_id, creator_user_id, title, description, linked_agents:[{agent_id}]}`.
Schemas: `MemoryCore/src/metadata/router/v3-meta-schemas.ts`.

## Binding each repo to its own team (done for all Orca repos)
1. Repos: `orca-ide repo list --json` (never bare `orca` on Linux = screen reader).
2. Map repo→existing team by memory topics (scene_name/persona); confirm the mapping with the user;
   new team per unmapped repo with one agent ("Odoo Backend Engineer" for Odoo, "Dev" for Next.js/
   Python) + task "General <name>".
3. Write per-repo `<repo>/.claude/settings.local.json` → merge `env.ANTHROPIC_CUSTOM_HEADERS =
   "x-team-id: T\nx-agent-id: A\nx-task-id: K"` (keep other keys; check `git check-ignore`).
   Not global settings.json — that would dump every project into one agent.
4. Verify for real: `cd <repo> && claude -p "trả lời đúng 1 chữ: ok"`, then
   `docker logs --since 2m tdai-proxy | rg 'session-init|injection'` → expect
   `initialized agent=… task=… team=…` and `entering injection pipeline`.
Already-bypassed sessions stay bypassed — tell user to open a new session.

Ports 8096/8420/8125/8424 publish on `0.0.0.0` by default → flag LAN/Tailscale exposure of memory
that contains secrets; fix = bind `127.0.0.1`.
