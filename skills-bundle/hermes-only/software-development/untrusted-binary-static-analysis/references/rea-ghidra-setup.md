# REA (morluto/rea, npm rea-agents) + Ghidra, no sudo

REA = MCP for reverse engineering (native/JS/Electron/.NET/web). Official sources only: github morluto/rea, rea.tools, npm `rea-agents`.

## Register MCP
- Preview: `npx -y rea-agents@<ver> setup --client claude_code --client hermes --dry-run --format json </dev/null`
- Apply: same with `--yes`. Client ids use underscore (`claude_code`, not `claude-code`).
- Writes `~/.claude.json` mcpServers.rea and `~/.hermes/config.yaml` mcp_servers.rea (`npx -y rea-agents@<ver> mcp`), backups `*.rea.backup`, skill `reverse-engineer-anything` into both skill dirs.
- Side effect: Hermes config.yaml gets re-serialized (long folded strings → single line). Content same; mention it.
- Verify: `npx rea-agents@<ver> doctor --format json` → registrations state `aligned`.
- Hermes gateway restart needed to load tools; it kills current chat → let user run `hermes gateway restart`.
- Uninstall: `npx rea-agents@<ver> uninstall`.

## Ghidra provider
- REA accepts Ghidra 12.1.x only (12.2 rejected); verified 12.1.4. Requires FULL 64-bit JDK ≥21 (javac). Fedora `java-25-openjdk-headless` = runtime only → doctor `unsupported_version ... runtime only`.
- Ghidra: download release zip, check sha256 from GitHub release API `digest`, unzip to `~/.local/opt/`.
  API: `https://api.github.com/repos/NationalSecurityAgency/ghidra/releases/tags/Ghidra_12.1.4_build`
- JDK 21 user-level (Temurin): `https://api.adoptium.net/v3/assets/latest/21/hotspot?architecture=x64&image_type=jdk&os=linux&vendor=eclipse` → `binary.package.link` + `checksum`, tar to `~/.local/opt/`.
- Export `GHIDRA_INSTALL_DIR` + `JAVA_HOME`, rerun setup `--yes --skill=false` → env gets stored in both client registrations.
- Footprint ~1.2G (Ghidra 876M, JDK 347M). Heap: `GHIDRA_HEADLESS_MAXMEM=512M` on tight hosts.
- Linux needs procps `ps` on PATH.
