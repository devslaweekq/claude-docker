# Changelog — scripts split into `common/` and `claude/`: groundwork for a second agent

## [1.8.1] - 2026-12-24

### Added

- `claude-docker/scripts/common/` — the part of the image that is the same for every agent, so another one can be added later with the same menu:
  - `menu-common.sh` — the menu, moved out of `menu.sh`: header box, `/workspace` listing, scratch / new folder / bash, the MCP server picker and the first-run MCP screen, the session picker (resume, cleanup) and the numeric fallback. An agent's `menu.sh` only supplies its own pieces (see `scripts/common/README.md`): a few variables (title texts, API host and base-URL env var for the proxy guard, session lister, defaults dir) and three functions (`agent_run`, `mcp_connected_servers`, `mcp_apply`).
  - `README.md` — what a new agent has to provide to reuse the shared scripts.

### Changed

- `claude-docker/scripts/builds/` renamed to `claude-docker/scripts/claude/`: only Claude-specific scripts live there — `menu.sh` (defaults seeding, Claude's side of the MCP picker, the CLI call), `ensure-claude-cli.sh` and `sessions.js` (both unchanged).
- `proxy-guard.sh` moved to `scripts/common/`. Same logic; what was hardcoded (default target `api.anthropic.com`, `ANTHROPIC_BASE_URL`, `CLAUDE_PROFILE`, "Claude" in the messages) now comes from the agent's `menu.sh`, with the same values.
- `update-certs.sh` moved to `scripts/common/` without any change.
- `Dockerfile` and `.dockerignore` follow the new paths; `menu-common.sh` is copied into the image next to the other scripts.
- `docker-publish.yml` rebuilds the image on any change under `claude-docker/scripts/` (it listed the five old `scripts/builds/` files one by one).
- `docs/vscode-extension-plan.md` points to `scripts/claude/`.
- `.gitignore`: `node_modules/` and `tmp/` (local dependency tree and scratch space) are ignored.

Nothing changes for Claude Code users: behavior, texts and colors are the same as before.
