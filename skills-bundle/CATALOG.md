# Danh mục skill
Mỗi dòng: tên, đường dẫn trong gói, mô tả (lấy từ `description` trong SKILL.md), file đi kèm.

## Dùng chung (Hermes + Claude Code) (19)

| Skill | Đường dẫn | Mô tả | Kèm |
|---|---|---|---|
| `archify` | `shared/archify` | Create validated architecture, workflow, sequence, data-flow, lifecycle/state, entity-relationship, class/interface, tree, timeline, and exe | LICENSE, THIRD_PARTY_NOTICES.md, assets, bin, brand-marks, delta … |
| `archify-review` | `shared/archify-review` | Review Archify issues, PRs, or code through value, cost, and impact to support evidence-based maintenance decisions. Use for issue triage, c | - |
| `find-skills` | `shared/find-skills` | Helps users discover and install agent skills when they ask questions like "how do I do X", "find a skill for X", "is there a skill that can | - |
| `gws-docs` | `shared/gws-docs` | Read and write Google Docs. | - |
| `gws-docs-write` | `shared/gws-docs-write` | Google Docs: Append text to a document. | - |
| `gws-drive` | `shared/gws-drive` | Google Drive: Manage files, folders, and shared drives. | - |
| `gws-drive-upload` | `shared/gws-drive-upload` | Google Drive: Upload a file with automatic metadata. | - |
| `gws-gmail` | `shared/gws-gmail` | Gmail: Send, read, and manage email. | - |
| `gws-sheets` | `shared/gws-sheets` | Google Sheets: Read and write spreadsheets. | - |
| `gws-sheets-append` | `shared/gws-sheets-append` | Google Sheets: Append a row to a spreadsheet. | - |
| `gws-sheets-read` | `shared/gws-sheets-read` | Google Sheets: Read values from a spreadsheet. | - |
| `orca-cli` | `shared/orca-cli` | Orca CLI | - |
| `orca-computer-use` | `shared/orca-computer-use` | Orca Computer Use | - |
| `orchestration` | `shared/orchestration` | Orca Orchestration | - |
| `recipe-create-doc-from-template` | `shared/recipe-create-doc-from-template` | Copy a Google Docs template, fill in content, and share with collaborators. | - |
| `recipe-create-events-from-sheet` | `shared/recipe-create-events-from-sheet` | Read event data from a Google Sheets spreadsheet and create Google Calendar entries for each row. | - |
| `recipe-create-gmail-filter` | `shared/recipe-create-gmail-filter` | Create a Gmail filter to automatically label, star, or categorize incoming messages. | - |
| `recipe-create-shared-drive` | `shared/recipe-create-shared-drive` | Create a Google Shared Drive and add members with appropriate roles. | - |
| `reverse-engineer-anything` | `shared/reverse-engineer-anything` | Reverse engineer native, managed, Electron/JavaScript, packaged, firmware, and browser targets with REA. Use shipped-artifact or requested r | references |

## Chỉ Hermes (42)

| Skill | Đường dẫn | Mô tả | Kèm |
|---|---|---|---|
| `blocked-page-recovery` | `hermes-only/web/blocked-page-recovery` | Use when a fetch fails: 403/429, paywall, WAF, bot wall. | scripts |
| `box` | `hermes-only/productivity/box` | Box manages cloud files, sharing, search, and metadata. | references |
| `competitor-news-monitor` | `hermes-only/research/competitor-news-monitor` | Watch named companies for material news; cited digests. | - |
| `cross-agent-session-recovery` | `hermes-only/autonomous-ai-agents/cross-agent-session-recovery` | Resume work ("tiếp tục", "continue X") that was started in another coding agent (Claude Code, Codex, opencode) when Hermes session_search fi | scripts |
| `cryptojacking-incident-response` | `hermes-only/software-development/cryptojacking-incident-response` | Detect and neutralize cryptominer malware on Linux Docker hosts (and exposed databases). Covers the load-average/CPU climb symptom, finding  | references, scripts |
| `dockerized-app-production-readiness` | `hermes-only/software-development/dockerized-app-production-readiness` | Take a Docker Compose app (API + worker + Postgres + Redis + nginx) to production-ready: pg_dump backup + verified restore scripts with a re | references, scripts, templates |
| `dockerized-service-health-triage` | `hermes-only/software-development/dockerized-service-health-triage` | Triage a vague "service X hình như bị lỗi / seems broken" report about a Dockerized web service behind nginx — separate real faults from log | references |
| `document-to-action-items` | `hermes-only/productivity/document-to-action-items` | Extract cited obligations, deadlines, tasks from documents. | - |
| `docx` | `hermes-only/productivity/docx` | Create, read, edit, template, and review Word .docx files. | LICENSE, references, scripts, tests |
| `email-inbox-triage` | `hermes-only/email/email-inbox-triage` | Triage an inbox: prioritize threads, draft replies safely. | - |
| `external-provider-adapters` | `hermes-only/software-development/external-provider-adapters` | Plug external/unofficial APIs (Zalo zca-js, lookup/messaging providers) into a backend behind a provider interface: encrypted credentials, Q | references |
| `frontend-ui-build-and-verify` | `hermes-only/software-development/frontend-ui-build-and-verify` | Build a React/Vite/Tailwind SPA against an existing API (often following a design skill such as evon ui-ux), serve it via the project's ngin | references |
| `github` | `hermes-only/software-development/github` | GitHub via gh CLI: PRs, issues, reviews, repos, auth. | references, scripts, templates |
| `github-issue-to-pr` | `hermes-only/github/github-issue-to-pr` | Carry a GitHub issue to a verified PR with honest CI state. | - |
| `grounded-citations` | `hermes-only/research/grounded-citations` | Ground answers and documents in cited, verifiable sources. | references, scripts |
| `inspecting-hermes-desktop-dom` | `hermes-only/software-development/inspecting-hermes-desktop-dom` | Read the live Hermes desktop DOM/CSS over CDP. | - |
| `linux-workstation-maintenance` | `hermes-only/software-development/linux-workstation-maintenance` | Maintain the user's local Linux dev box (Fedora, btrfs, Docker, uv/npm/pnpm caches, GNOME Remote Desktop). Use for "còn dư bao nhiêu GB", "x | - |
| `meeting-action-items` | `hermes-only/productivity/meeting-action-items` | Turn meeting notes into cited decisions, owners, tickets. | - |
| `merge-reconciler` | `hermes-only/autonomous-ai-agents/merge-reconciler` | Neutral third-party resolution of agent merge conflicts. | - |
| `meta-graph-api` | `hermes-only/software-development/meta-graph-api` | Work with Meta (Facebook) Graph API for Pages — OAuth/token acquisition, long-lived and Page tokens, System User tokens, token diagnostics ( | references |
| `meta-graph-api-integration` | `hermes-only/software-development/meta-graph-api-integration` | Build/debug integrations with Meta (Facebook) Graph API — OAuth login, long-lived User/Page/System-user tokens, debug_token diagnostics, err | references |
| `microsoft-office` | `hermes-only/productivity/microsoft-office` | Create, read, and edit Word, PowerPoint, and Excel files. | LICENSE, references, scripts, tests |
| `nginx-reverse-proxy` | `hermes-only/software-development/nginx-reverse-proxy` | Configure, diagnose, and safely edit nginx reverse-proxy vhosts on a remote server — find which server block actually serves a domain, fix w | references, scripts |
| `odoo-chat-support` | `hermes-only/odoo/odoo-chat-support` | Odoo Chat Support Agent | - |
| `odoo-data-ops` | `hermes-only/productivity/odoo-data-ops` | Read and edit Odoo data from outside the UI — via XML-RPC (the safe, ORM-respecting path) or direct PostgreSQL (the last-resort path when th | references, scripts |
| `odoo-docker-migration` | `hermes-only/software-development/odoo-docker-migration` | Migrate Dockerized Odoo apps (container + PostgreSQL DB + filestore) between Linux servers with minimal downtime, or stand up a new Odoo fro | references, scripts, templates |
| `odoo-frontend-debugging` | `hermes-only/software-development/odoo-frontend-debugging` | Trace and fix Odoo 16-19 web client (OWL) errors such as Invalid props / unknown key, missing props, undefined template values, record-speci | references, scripts |
| `odoo-local-feature-development` | `hermes-only/software-development/odoo-local-feature-development` | Pull a running (often legacy, e.g. Odoo 12) dockerized Odoo instance's code from a fleet server into a local dev env, then build and verify  | references, scripts, templates |
| `pdf` | `hermes-only/productivity/pdf` | Create, read, merge, fill, and secure PDF files. | LICENSE, references, scripts, tests |
| `plan` | `hermes-only/software-development/plan` | Plan mode: write an actionable markdown plan to .hermes/plans/, no execution. Bite-sized tasks, exact paths, complete code. | - |
| `pm2-nextjs-deploy` | `hermes-only/software-development/pm2-nextjs-deploy` | Edit, rebuild, and restart a Next.js app running under PM2 on a remote server over SSH — fix build-time env (NEXT_PUBLIC_*, NEXTAUTH_URL), a | - |
| `postgresql-performance-triage` | `hermes-only/software-development/postgresql-performance-triage` | Diagnose and fix PostgreSQL slowness/failure reports on shared multi-tenant hosts (Odoo + Metabase + other apps on one PG instance) — connec | - |
| `product-price-monitor` | `hermes-only/productivity/product-price-monitor` | Watch product, flight, or listing prices; alert on target. | - |
| `provider-refusal-and-ssh-hygiene` | `hermes-only/software-development/provider-refusal-and-ssh-hygiene` | Prevent and recover from LLM provider safety refusals ("violative cyber content", stop_reason="refusal", finish_reason="content_filter", "[c | - |
| `resume-cv-authoring` | `hermes-only/productivity/resume-cv-authoring` | Rewrite, translate, or fact-check a CV/resume against the user's real work history (git repos, commits, modules), then render a print-ready  | references |
| `sdlc-review` | `hermes-only/devops/sdlc-review` | Review Kanban handoffs and route verified outcomes. | - |
| `session-librarian` | `hermes-only/productivity/session-librarian` | Organize sessions by prompt: find, rename, archive, prune. | - |
| `untrusted-binary-static-analysis` | `hermes-only/software-development/untrusted-binary-static-analysis` | Phân tích tĩnh file thực thi lạ (Windows EXE/ELF/APK/Electron) user gửi — "phân tích luồng hoạt động chương trình này", "file này có độc khô | references, scripts |
| `vni-erp` | `hermes-only/productivity/vni-erp` | Hỏi đáp và can thiệp dữ liệu trên erp.vni.edu.vn (Odoo 18 Enterprise, DB vni3) — CRM tuyển sinh, đơn hàng học phí, lớp học pti.class, kế toá | scripts |
| `web-ui-build-and-verify` | `hermes-only/software-development/web-ui-build-and-verify` | Build an admin/CRUD web frontend (React + Vite + TS + Tailwind v4 + TanStack Query) on top of an existing API, following a design skill (evo | references |
| `weekly-review-planning` | `hermes-only/productivity/weekly-review-planning` | Weekly reset: commitments, stalled work, next-week plan. | - |
| `xlsx` | `hermes-only/productivity/xlsx` | Create, read, edit Excel .xlsx workbooks and CSVs. | LICENSE, references, scripts, tests |

## Chỉ Claude Code (33)

| Skill | Đường dẫn | Mô tả | Kèm |
|---|---|---|---|
| `api-patterns` | `claude-only/api-patterns` | API design principles and decision-making. REST vs GraphQL vs tRPC selection, response formats, versioning, pagination. | api-style.md, auth.md, documentation.md, graphql.md, rate-limiting.md, response.md … |
| `architecture` | `claude-only/architecture` | Architectural decision-making framework. Requirements analysis, trade-off evaluation, ADR documentation. Use when making architecture decisi | context-discovery.md, examples.md, pattern-selection.md, patterns-reference.md, trade-off-analysis.md |
| `bash-linux` | `claude-only/bash-linux` | Bash/Linux terminal patterns. Critical commands, piping, error handling, scripting. Use when working on macOS or Linux systems. | - |
| `brainstorming` | `claude-only/brainstorming` | Socratic questioning protocol + user communication. MANDATORY for complex requests, new features, or unclear requirements. Includes progress | dynamic-questioning.md |
| `code-review-checklist` | `claude-only/code-review-checklist` | Code review guidelines covering code quality, security, and best practices. | - |
| `database-design` | `claude-only/database-design` | Database design principles and decision-making. Schema design, indexing strategy, ORM selection, serverless databases. | database-selection.md, indexing.md, migrations.md, optimization.md, orm-selection.md, schema-design.md … |
| `gsap-core` | `claude-only/gsap-core` | Official GSAP skill for the core API — gsap.to(), from(), fromTo(), easing, duration, stagger, defaults, gsap.matchMedia() (responsive, pref | LICENSE-gsap-skills |
| `gsap-frameworks` | `claude-only/gsap-frameworks` | Official GSAP skill for Vue, Svelte, and other non-React frameworks — lifecycle, scoping selectors, cleanup on unmount. Use when the user wa | - |
| `gsap-performance` | `claude-only/gsap-performance` | Official GSAP skill for performance — prefer transforms, avoid layout thrashing, will-change, batching. Use when optimizing GSAP animations, | - |
| `gsap-plugins` | `claude-only/gsap-plugins` | Official GSAP skill for GSAP plugins — registration, ScrollToPlugin, ScrollSmoother, Flip, Draggable, Inertia, Observer, SplitText, Scramble | - |
| `gsap-react` | `claude-only/gsap-react` | Official GSAP skill for React — useGSAP hook, refs, gsap.context(), cleanup. Use when the user wants animation in React or Next.js, or asks  | - |
| `gsap-scrolltrigger` | `claude-only/gsap-scrolltrigger` | Official GSAP skill for ScrollTrigger — scroll-linked animations, pinning, scrub, triggers. Use when building or recommending scroll-based a | - |
| `gsap-timeline` | `claude-only/gsap-timeline` | Official GSAP skill for timelines — gsap.timeline(), position parameter, nesting, playback. Use when sequencing animations, choreographing k | - |
| `gsap-utils` | `claude-only/gsap-utils` | Official GSAP skill for gsap.utils — clamp, mapRange, normalize, interpolate, random, snap, toArray, wrap, pipe. Use when the user asks abou | - |
| `i18n-localization` | `claude-only/i18n-localization` | Internationalization and localization patterns. Detecting hardcoded strings, managing translations, locale files, RTL support. | scripts |
| `lint-and-validate` | `claude-only/lint-and-validate` | Automatic quality control, linting, and static analysis procedures. Use after every code modification to ensure syntax correctness and proje | scripts |
| `mcp-builder` | `claude-only/mcp-builder` | MCP (Model Context Protocol) server building principles. Tool design, resource patterns, best practices. | - |
| `metabase-expert` | `claude-only/metabase-expert` | Edit the native SQL of a Metabase saved question (card) WITHOUT breaking its filters/parameters or mangling Vietnamese column names. Use whe | - |
| `nodejs-best-practices` | `claude-only/nodejs-best-practices` | Node.js development principles and decision-making. Framework selection, async patterns, security, and architecture. Teaches thinking, not c | - |
| `odoo-development-skill` | `claude-only/odoo-development-skill` | Universal Odoo development skill based on strict OCA standards, covering versions 14-19. Includes agents for code review, upgrade analysis,  | LICENSE, README.md, agents, skills |
| `odoo-expert` | `claude-only/odoo-expert` | Expert coding guidelines and best practices for Odoo development (v10-v19+), including the 18→19 breaking-change migration reference. | - |
| `odoo-skill` | `claude-only/odoo-skill` | Use when developing or debugging Odoo PDF reports. Covers BOTH engines — (1) QWeb/wkhtmltopdf: logo/image centering, header layout, fonts, " | - |
| `performance-profiling` | `claude-only/performance-profiling` | Performance profiling principles. Measurement, analysis, and optimization techniques. | scripts |
| `postgres-patterns` | `claude-only/postgres-patterns` | PostgreSQL database patterns for query optimization, schema design, indexing, and security. Based on Supabase best practices. | - |
| `powershell-windows` | `claude-only/powershell-windows` | PowerShell Windows patterns. Critical pitfalls, operator syntax, error handling. | - |
| `python-patterns` | `claude-only/python-patterns` | Python development principles and decision-making. Framework selection, async patterns, type hints, project structure. Teaches thinking, not | - |
| `red-team-tactics` | `claude-only/red-team-tactics` | Red team tactics principles based on MITRE ATT&CK. Attack phases, detection evasion, reporting. | - |
| `rust-pro` | `claude-only/rust-pro` | Master Rust 1.75+ with modern async patterns, advanced type system | - |
| `systematic-debugging` | `claude-only/systematic-debugging` | 4-phase systematic debugging methodology with root cause analysis and evidence-based verification. Use when debugging complex issues. | - |
| `tdd-workflow` | `claude-only/tdd-workflow` | Test-Driven Development workflow principles. RED-GREEN-REFACTOR cycle. | - |
| `testing-patterns` | `claude-only/testing-patterns` | Testing patterns and principles. Unit, integration, mocking strategies. | scripts |
| `vulnerability-scanner` | `claude-only/vulnerability-scanner` | Advanced vulnerability analysis principles. OWASP 2025, Supply Chain Security, attack surface mapping, risk prioritization. | checklists.md, scripts |
| `weblate-translation` | `claude-only/weblate-translation` | Use when translating untranslated or fuzzy terms for an Odoo module, when asked to translate a component, fill missing msgstr, or sync .po f | - |

## Chỉ bot Zalo (Hermes profile `zalo-bot`) (1)

| Skill | Đường dẫn | Mô tả | Kèm |
|---|---|---|---|
| `odoo-transfer-receipt-intake` | `zalo-bot-only/odoo-transfer-receipt-intake` | Book bank-transfer receipt images sent over chat (Zalo) into Odoo — read slip, match instalment, confirm with sender, post invoice + payment | references |
