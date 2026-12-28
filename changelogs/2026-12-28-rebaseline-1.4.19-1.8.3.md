# Changelog — rebaseline 1.4.19 → 1.8.3 (all changes in one file)

Consolidated from the individual per-feature changelog files in this folder; every entry is preserved
as written, nothing was cut. Covers versions 1.4.19 through 1.8.3, newest first. Versions 1.4.21 and
1.8.0 have no separate changelog file. Everything before this range lives in
`2026-11-11-baseline-1.0.1-1.4.17.md`; version 1.4.18 (`2026-11-11-update-plugin-defaults.md`) sits
just below it.

## [1.8.3] - 2026-12-28

### Fixed

- `clodex` profile first start is no longer a dead end: with no provider configured, the container menu runs `clodex providers auth chatgpt` itself (the browser opens on the host — the container uses host networking), then `clodex models` to pick favorites, then starts the gateway. Without a TTY, or if a step is aborted, it falls back to printing exact instructions and the `clodex: setup needed, see above` banner. Previously it only printed instructions, and a session started without the gateway silently fell back to the saved non-clodex login.
- The same auto-run applies when a provider exists but no favorites are saved (the real gateway refuses to start on an empty favorites list).

Note: this fix lives in the Docker image (`claude-docker/scripts/claude/clodex.sh`); the .deb ships the launcher and templates only, so deb users get it through the `latest` image that docker-publish.yml builds on the same push.

## [1.8.2] - 2026-12-28

### Added

- New provider profile `clodex` — OpenAI models (ChatGPT plan via OpenAI's official "Sign in with ChatGPT" flow, or an OpenAI API key) as first-class choices in Claude Code's `/model` menu, through [clodex](https://github.com/bman654/clodex). Sessions stay Claude-Code-native: the fzf session menu, resume and the statusline work unchanged.
  - `claude-docker/scripts/claude/clodex.sh` → `/usr/local/bin/clodex-start` — sourced by the container menu when `CLAUDE_PROFILE=clodex`. Runtime npm fallback install (pinned `@bman654/clodex@2.25.3`, same as the image bake), first-run handling mirroring clodex's `needsFirstRunSetup`: with a TTY it runs `clodex providers auth chatgpt` and `clodex models` itself when providers/favorites are missing (either empty state makes the real gateway refuse to start); without a TTY it prints exact instructions and a banner hint. Background start of `clodex server --endpoint --quick --providers favorites` with logs in `~/.clodex/server.log`, readiness wait on clodex's own `GET /health` (30 s, `--noproxy '*'`, early bail if the process dies, reuse of a healthy gateway from another live session, squatter detection on the fixed port), then hardcoded `ANTHROPIC_BASE_URL=http://127.0.0.1:17645/anthropic` + dummy `ANTHROPIC_API_KEY` and `unset` of the Claude plan tokens so they never reach the gateway. Every failure path is non-fatal and leaves the menu usable.
  - `claude-docker/scripts/claude/clodex-credential-helper.sh` → `/usr/local/bin/clodex-credential-helper` — file-backed credential store implementing clodex's helper protocol exactly (`get|set|delete <service> <account>`, byte-exact `get`, atomic `set`, exit `2` = not found): the container has no OS keyring, credentials sit as 0600 files under `~/.clodex/credentials` (dir 0700) on the user's own disk.
  - `claude-docker/scripts/claude/menu.sh` — 9-line hook: sources `clodex-start` before the menu when the profile is active, so every menu path (claude, bash) inherits the env.
  - `claude-docker/Dockerfile` — clodex installed into the image (same RUN as jimp, pinned 2.25.3 = latest published, engines node≥22 vs Node 24 in the image) and the two new scripts copied with the usual naming pattern.
  - `claude-docker/launcher` — `clodex` added to `KNOWN_PROFILES`. Unlike `ollama`/`openai` it starts no compose service: the gateway runs inside the session container on `127.0.0.1:17645` and dies with it; the overlay `.env.clodex.local` handling (required file, `CLAUDE_PROFILE_ENV_FILE`, `CLAUDE_PROFILE` export) is fully reused.
  - `.env.clodex` — committed profile template: clears `CLAUDE_CODE_OAUTH_TOKEN` / `ANTHROPIC_API_KEY` / `ANTHROPIC_AUTH_TOKEN` (Claude plan credentials must never be sent to the non-Anthropic gateway), model variables as commented examples in clodex id format (`clodex:chatgpt:<model>` — pin any model your account can access, e.g. a newer `gpt-6.3`, after `clodex models --list`), and `PROXY_GUARD_TARGET=api.openai.com` because a loopback base URL would otherwise deactivate the fail-closed proxy guard by its own design. The base URL and the dummy key are intentionally NOT env-configurable — they are hardcoded in the container and never change.
  - Packaging mirrors in `scripts/install.sh`, `scripts/deb/postinst` (template download/install + the `cp` hint line) and `scripts/deb/build-deb.sh` (without it the .deb would fail installing the new template); `.github/workflows/deb-release.yml` rebuilds on `.env.clodex` changes.
  - Docs: `PORTS.md` (port 17645, loopback-only, no host service), a full clodex section in `claude-docker/README.md` (quick start: auth chatgpt with the browser on the host thanks to host networking, favorites via `clodex models`, custom models, state at `~/claude-docker/home/.clodex` with the hard-links caveat, proxy interplay) and a troubleshooting row for the expired/disabled ChatGPT sign-in.

### Notes

- First run is automatic: the container menu runs the ChatGPT sign-in (browser on the host) and the favorites picker itself, then starts the gateway; on abort or without a TTY it prints exact instructions and a banner hint instead of starting a doomed gateway.
- clodex state and credentials persist on the host at `~/claude-docker/home/.clodex` via the existing `${CLAUDE_HOME}:/home/node` bind mount; no new volumes. The filesystem must support hard links (ext4 is fine; some network mounts break clodex).
- clodex honors `HTTP(S)_PROXY` from the base `.env` for all its upstream OpenAI traffic; `NO_PROXY` keeps `127.0.0.1` so the Claude Code → gateway hop stays direct. The in-session guard watches `api.openai.com` through the proxy.
- ChatGPT-plan tokens renew automatically; the sign-in stays valid with usage at least once every 30 days (see the troubleshooting row).

Nothing changes for existing profiles: `ollama` and `openai` behave exactly as before (verified by re-running the launcher profile block against fixtures).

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

## [1.7.7] - 2026-12-24

### Removed
- Sentry MCP server: removed from `claude-defaults/mcp.json` and the README server list.

## [1.7.6] - 2026-12-24

### Removed
- Residue of the dropped plugins: `claude-mem` row removed from the consumer
  table in `PORTS.md`, and the commented-out claude-mem `zod` fix block deleted
  from `menu.sh` (plugin is no longer shipped, the note is not coming back).

## [1.7.5] - 2026-12-22

### Removed
- `figma` MCP server removed from `claude-defaults/mcp.json` (was `https://mcp.figma.com/mcp`).
- `figma@claude-plugins-official` plugin disabled (entry removed from `enabledPlugins` in `claude-defaults/settings.json`).
- `claude-mem@thedotmack` plugin dropped from defaults: entry removed from `enabledPlugins` and the `thedotmack` marketplace removed from the plugin repos in `claude-defaults/settings.json`.
- README updated accordingly: `figma` and `claude-mem` rows removed from the MCP server table, `claude-mem` removed from the pre-installed plugins list.

### Changed
- `menu.sh`: the claude-mem zod fix block is commented out instead of deleted (plugin no longer shipped; kept as a note in case it returns).

## [1.7.4] - 2026-12-21

### Added
- Default status line for Claude Code: model name, current directory basename, git branch and context-window usage percentage (green < 50%, yellow 50–79%, red ≥ 80%).
- `claude-docker/claude-defaults/statusline.sh` — the statusline script, baked into the image at `/opt/claude-defaults/`.
- `statusLine` block in the shipped `claude-defaults/settings.json`; existing installs pick it up automatically via the startup settings merge (only keys missing locally are added).
- `menu.sh` seeds `statusline.sh` into `~/.claude/` on startup (seed once, never overwrites user edits), so the shipped `statusLine.command` path always exists.

### Changed
- Ollama profile default model replaced: `qwen3-coder` → `hf.co/DavidAU/Qwen3.8-27B-TURBO-Fable-Cold-Fusion-735-882-Heretic-Uncensored-NEO-CODER-MAX-MTP-GGUF:...Q4_K_M.gguf` in `.env.ollama` (~17 GiB RAM — needs a roomy machine; lighter setups should override via `.env.ollama.local`).

## [1.7.3] - 2026-12-17

### Changed

- `hw-check.sh` built-in model table is replaced with a snapshot of live `--online` results (2026-12-17): Qwen3-Coder-Next, Qwen4-35B-A3B, Qwen3.6, Qwen3.8, KAT-Coder, Qwen3-Coder-30B, gemma-4, Nemotron 3.5, Qwen3.5 and others, with real Q4_K_M file sizes and KV sizes from `config.json`. It stays the offline fallback; roleplay/community re-tunes were left out.
- `--online` also queries the Hugging Face "trending" list, so brand-new releases with few downloads show up, not only the all-time most downloaded repos.

### Fixed

- `--online` summed every `Q4_K_M` variant in a repo (plain and `UD-`), doubling the weights of some models, and counted MTP helper files; it now takes one variant (plain preferred, shards summed) and skips `mmproj`/`mtp` files.
- The "coder" ranking bonus never applied on systems whose `awk` is mawk (`IGNORECASE` is gawk-only); it now uses `tolower`.

### Added

- Hidden dev hook `HWCHECK_DUMP_CAND=1` (with `--online`): prints the live candidate rows and exits; used to re-snapshot the table.

## [1.7.2] - 2026-12-17

### Changed

- `launcher --hw --online` no longer merges Hugging Face results into the hand-written model table; it ignores the table and evaluates live repos only. Candidates are the most downloaded GGUF repos (plus a `coder` search) from trusted publishers, limited to 3-250B params, with a tool-calling chat template, no uncensored re-tunes, one repo per model family. For the shortlist the real Q4_K_M file size (all shards) comes from the repo file tree and the KV cache from the base model's `config.json` (MLA and linear-attention models handled, per-parameter estimate as a fallback). Ranking is a size heuristic (+ coder bonus), not a benchmark.
- Without `--online` the built-in table is used exactly as before, and it is also the fallback when the API is unreachable, `curl`/`jq` are missing or nothing usable is found.

## [1.7.1] - 2026-12-17

### Added

- Husky pre-commit hook (`.husky/pre-commit` runs `npx lint-staged`) with `.lintstagedrc.json`: staged files are formatted with `prettier --write --ignore-unknown` and re-staged, so the CI `format:check` step can no longer fail on formatting. `npm install` activates it (`prepare: husky`). `husky` and `lint-staged` are dev dependencies.

### Fixed

- `docker-compose.yml`: quote style of the `litellm` `command` list, which failed the CI Prettier check on 1.7.0.

## [1.7.0] - 2026-12-17

### Added

- Provider profiles: `launcher --profile <ollama|openai>` (or `CLAUDE_PROFILE`). The base `.env` is overlaid by `.env.<profile>.local`; a missing file stops the launcher with the exact `cp` hint. The launcher passes `CLAUDE_PROFILE` into the session. Requires Docker Compose 2.24.0 or newer (checked at start with a clear message).
- Profile templates `.env.ollama` and `.env.openai` (copy to `.env.<profile>.local`; `*.local` is gitignored) and `litellm/config.yaml` (OpenAI wildcard route, `drop_params`, master key from the environment).
- Auto-started services: compose `ollama` and `ollama-gpu` (picked when the Docker `nvidia` runtime exists) and `litellm`, all on the host network (ports 11434 / 4000). They are ref-counted across sessions, skipped when the port already answers (e.g. a host-installed Ollama) and stopped on exit. `OLLAMA_MODEL` is pulled automatically when missing; models live in `${OLLAMA_HOME:-~/claude-docker/ollama}`.
- `launcher --hw` runs the new `hw-check.sh`: detects CPU, RAM, swap, disk, GPUs (NVIDIA / AMD / Intel), drivers, Docker and its `nvidia` runtime, keeps a reserve for the browser and the editor, and recommends 2-4 coding models that fit (Hugging Face link, `ollama pull` string, quantization, memory estimate, GPU / partial / CPU mode) plus a ready-to-paste `.env.ollama.local` block. Options: `--online` (refresh from the Hugging Face API), `--ctx`, `--reserve-ram`, `--reserve-vram`, `--json`.
- Proxy guard is profile/URL aware: an explicit `PROXY_GUARD_TARGET` wins; otherwise the host of `ANTHROPIC_BASE_URL` decides. A loopback or `NO_PROXY`-covered endpoint (including an IPv4 inside a `NO_PROXY` CIDR such as `100.64.0.0/10`) turns the guard off because claude never uses the proxy for it; an external endpoint is guarded and probed through the proxy. Messages carry a `[profile <name>]` marker. The default scenario is unchanged.
- README: "Providers and profiles" (recipe, files, variables and troubleshooting tables, quick starts) and "Hardware check"; `PORTS.md` lists Ollama and LiteLLM; install scripts and the `.deb` ship the new files (`.env.ollama`, `.env.openai`, `litellm/config.yaml`, `hw-check.sh`) and create the `ollama` data directory; `deb-release.yml` triggers on them.

### Changed

- `.env.example` is now the common + standard Claude file with a layout header; the generic custom-endpoint block stays commented as "Option 3" with a pointer to profiles.
- Both compose files load an optional profile overlay after `.env` (`env_file` list with `required: false`); without a profile they behave as before.
- The "Next step" text of `install.sh` and the `.deb` postinst mentions `--profile` and `--hw`.

### Removed

- Headroom: `--headroom`, the compose service, `HEADROOM_HOME`, port 8787, `~/claude-docker/headroom`, and every mention in the docs, install scripts and CI.

### Fixed

- Proxy guard: `NO_PROXY`/`no_proxy` matching dropped the last list entry (a literal comma glued to the last item) and treated a bare `*` as "nothing" (the unquoted list was glob-expanded). A `NO_PROXY` that covers the guarded host, including `*`, is now detected and refused.

## [1.6.3] - 2026-12-17

### Fixed

- `proxy-guard.sh`: the startup check that `NO_PROXY` does not cover the API host now reads both `NO_PROXY` and `no_proxy` (it used to read `no_proxy` only when `NO_PROXY` was empty), so an API host listed only in the lowercase variable no longer slips past the guard.

## [1.6.2] - 2026-12-17

### Added

- `proxy-guard.sh`: fail-closed proxy guard, sourced by `menu.sh`. When `HTTP_PROXY`/`HTTPS_PROXY` are set, claude no longer risks falling back to a direct (blockable) connection:
  - startup check refuses to launch when the proxy is unreachable, does not tunnel to `api.anthropic.com`, `HTTPS_PROXY` is missing while `HTTP_PROXY` is set, or `NO_PROXY` covers the API host;
  - an in-session watcher re-checks the proxy every `PROXY_GUARD_INTERVAL` seconds (default 5) and kills claude after `PROXY_GUARD_FAILS` consecutive failures (default 2), then prints the reason.
- `.env` knobs: `PROXY_GUARD=off`, `PROXY_GUARD_TARGET`, `PROXY_GUARD_INTERVAL`, `PROXY_GUARD_FAILS` (documented in `.env.example` and the README "Proxy" section).

### Changed

- `menu.sh`: `--exec` passthrough runs claude as a child instead of `exec`, so the guard can watch it; `run_claude` no longer aborts before the screen reset when claude exits non-zero.
- `docker-publish.yml`: rebuild the image when `proxy-guard.sh` changes.

## [1.6.1] - 2026-12-14

### Fixed

- `menu.sh`: the claude-mem `zod` auto-install now runs only when `claude-mem@thedotmack` is enabled in `enabledPlugins` of `~/.claude/settings.json`, so no needless `npm install` on startup while the plugin is disabled.

## [1.6.0] - 2026-12-10

### Added

#### `--gpu`, `--audio`, `--media` launcher flags

- `--gpu` — the session runs from a new `claude-gpu` compose service (`extends: claude` + NVIDIA device
  reservation, profile `gpu`), so the container sees the host GPU (`nvidia-smi`, CUDA). Requires the NVIDIA
  driver and NVIDIA Container Toolkit on the host; the launcher prints a warning if Docker has no `nvidia` runtime.
- `--audio` — mounts the host PulseAudio / PipeWire-pulse socket (only the socket file, honouring
  `PULSE_SERVER` or `$XDG_RUNTIME_DIR/pulse/native`) and sets `PULSE_SERVER` inside the container, so
  `pactl` / `parec` see host sources, including `*.monitor` (system audio). This also exposes the microphone.
  If the socket is missing, the launcher warns and continues without audio.
- `--media` — shorthand for `--gpu --audio`.
- The flags also apply to passthrough (`launcher --gpu <claude args…>`) and can be combined with `--comfyui`,
  `--headroom`, etc.
- Window forwarding needs no flag: the Wayland / X11 socket was already forwarded to every session (clipboard).

### Changed

- Image: added `pulseaudio-utils` (`pactl`, `parec`) — **rebuild/pull the image** (`launcher --pull` after
  a push, or `launcher --build`) for `--audio` to be usable.

## [1.5.3] - 2026-12-02

### Fixed

#### markitdown MCP failed to connect (`CONNECTION_CLOSED`)

- `uvx markitdown-mcp` picked the container's CPython 3.15, for which `onnxruntime` (a dependency of
  `magika` → `markitdown`) has no wheels, so dependency resolution failed and the server exited at once.
- The server is now pinned to Python 3.12 in `claude-defaults/mcp.json` (`uvx --python 3.12 markitdown-mcp`);
  uv downloads 3.12 on first use.
- An already connected `markitdown` entry in `~/.claude.json` keeps the old args: switch it off and on again
  in "Configure MCP servers" (or `claude mcp remove markitdown -s user`) to pick up the fix.

## [1.5.2] - 2026-12-02

### Added

#### markitdown MCP server

- New `markitdown` entry in `claude-defaults/mcp.json` (`uvx markitdown-mcp`, stdio). It exposes
  `convert_to_markdown(uri)` and turns PDF, DOCX, XLSX, PPTX, HTML etc. into Markdown. `uvx` fetches the
  package on first use, so the image does not grow. Listed in the README MCP table.
- `claude-defaults/CLAUDE.md` tells Claude to read non-plain-text documents through this tool.

#### Default-on MCP servers

- `menu.sh` now connects `playwright` and `markitdown` automatically at startup, once per server (also on
  existing installs after an update). The names are recorded in `~/.claude-docker-mcp-default-on`, so
  switching a server off in "Configure MCP servers" sticks.

### Changed

#### Project rules: automatic version bump

- `.claude/CLAUDE.md`: the version bump and changelog happen automatically, once per batch of uncommitted
  changes (detected via `package.json` diff / unpushed commits), without asking for permission.

## [1.5.1] - 2026-11-26

### Added

#### Custom endpoint authentication (base URL + API key)

- `.env` can now point Claude Code at any Anthropic-compatible API instead of using the OAuth token:
  `ANTHROPIC_BASE_URL` plus `ANTHROPIC_API_KEY` (X-Api-Key) or `ANTHROPIC_AUTH_TOKEN` (Bearer), with optional
  `ANTHROPIC_MODEL` and `ANTHROPIC_DEFAULT_{OPUS,SONNET,HAIKU}_MODEL`. The variables reach the container through the
  existing `env_file`, so the launcher and compose files are unchanged.
- `menu.sh` now skips the first-run login wizard when `ANTHROPIC_API_KEY` or `ANTHROPIC_AUTH_TOKEN` is set, as it
  already did for `CLAUDE_CODE_OAUTH_TOKEN`.
- Documented in `.env.example`, `claude-docker/README.md` (Authentication, configuration reference, troubleshooting) and
  the post-install hints of `scripts/install.sh` and `scripts/deb/postinst`.
- Known limitation: `--headroom` overrides `ANTHROPIC_BASE_URL` with the local proxy, so it cannot be combined with a
  custom endpoint.
- The VS Code extension plan (`docs/vscode-extension-plan.md`) now includes auth profiles for the same modes.

### Removed

#### ffmpeg and its dependency tree

- `ffmpeg` is no longer installed in the image. Debian's `ffmpeg` pulls in about 180 packages (~450 MB installed:
  `libllvm15`, `libgl1-mesa-dri`, `libz3-4`, `libflite1`, `libmfx1`, x265/aom/svt-av1 codecs, SDL2, PulseAudio, ...)
  and grew the image from ~1.2 GB to ~1.9 GB in 1.5.0.
- Video rendering (HyperFrames, Remotion) therefore needs its own `ffmpeg`/`ffprobe`, for example a static binary
  placed on `PATH` or pointed to by an environment variable of the tool; it is not provided by the image.

### Changed

- The rendering libraries and fonts added in 1.5.0 stay: the shared libraries headless Chromium needs
  (`libnss3`, `libgbm1`, `libasound2`, `libatk*`, `libcups2`, ...) and `fonts-liberation`, `fonts-noto-color-emoji`,
  `fonts-dejavu-core`, about 21 MB in total. They are enough to render jpg/png/pdf from HTML with the Chromium
  already present in `~/.cache/ms-playwright`.
- Re-pull or rebuild the image to get the smaller size.

## [1.5.0] - 2026-11-26

### Added

#### Rendering dependencies in the image

- The image now ships `ffmpeg`, fonts (`fonts-liberation`, `fonts-noto-color-emoji`, `fonts-dejavu-core`) and the
  shared libraries headless Chromium needs (`libnss3`, `libnspr4`, `libgbm1`, `libdbus-1-3`, `libxkbcommon0`,
  `libxcomposite1`, `libxdamage1`, `libxfixes3`, `libxrandr2`, `libxrender1`, `libxi6`, `libdrm2`, `libpango-1.0-0`,
  `libcairo2`, `libx11-6`, `libxext6`, `libxcb1`, plus `libasound2`, `libatk1.0-0`, `libatk-bridge2.0-0`,
  `libatspi2.0-0`, `libglib2.0-0`, `libcups2`).
- Before this, Chromium from `~/.cache/ms-playwright` exited with code 127 inside the container (missing shared
  libraries) and there was no `ffmpeg`, so an agent session could not render images or video (Playwright,
  HyperFrames, Remotion) and the work had to be done on the host.
- The browser itself is not baked in: the Playwright Chromium already present in the mounted home is reused.
- Packages renamed to `*t64` on newer Debian/Ubuntu are resolved by a small loop in the Dockerfile
  (`libasound2t64` or `libasound2`, etc.), so the same Dockerfile builds on both naming schemes.

### Changed

- The image is larger because of `ffmpeg`, fonts and the X/GL libraries. Re-pull or rebuild the image to get them.

## [1.4.22] - 2026-11-13

### Changed

#### "Configure MCP servers" now switches servers on and off

- The menu entry lists every server from the shipped `mcp.json` with its current state: `●` connected (present
  in `~/.claude.json`), `○` off. Previously it showed a plain list and always re-added the whole selection, so
  adding one new server meant picking all the others again.
- Servers marked in the list (Tab, or Enter on the highlighted row) are switched to the opposite state:
  connected ones are removed from `~/.claude.json`, the others are added from the shipped `mcp.json`. Servers
  that are not in the shipped list (added by hand) are never touched, and untouched entries keep any local edits.
- The numeric fallback (no `fzf`) shows `[x]` / `[ ]` and takes the numbers to switch, or `A` to connect all.
- `~/.claude-docker-mcp-managed` is no longer used (the state is read from `~/.claude.json` instead); an existing
  file is simply ignored.

### Removed

#### Telegram MCP server

- The `telegram` entry (`@chaindead/telegram-mcp`) is removed from `claude-defaults/mcp.json`, together with its
  `TG_APP_ID` / `TG_API_HASH` block in `.env.example` and the README mentions. It cannot connect from networks
  where Telegram is blocked: the server has no MTProxy support and only honours a SOCKS5 `ALL_PROXY`.
- An already connected `telegram` entry stays in `~/.claude.json`; remove it with
  `claude mcp remove telegram -s user`.

## [1.4.20] - 2026-11-13

### Added

#### Telegram MCP server

- New `telegram` entry in `claude-defaults/mcp.json`, running
  [`@chaindead/telegram-mcp`](https://github.com/chaindead/telegram-mcp) via `npx`.
- Reads `TG_APP_ID` and `TG_API_HASH` (get them at <https://my.telegram.org/apps>); both are added to
  `.env.example`.
- The server acts as your personal Telegram account and needs a one-time login with a code from Telegram.

### Changed

#### Documentation

- `claude-docker/README.md`: the MCP server table and the configuration reference now list every server
  from `mcp.json` (added Grafana, Outline, Telegram, Yandex Cloud) with their environment
  variables, plus short setup notes for Telegram.

### Internal

- `.prettierrc`: `https` schema URL, Markdown excluded from the formatting overrides, and
  `prettier-plugin-sort-json` limited to `*.json` files other than `tsconfig*.json`.

## [1.4.19] - 2026-11-11

### Fixed

#### Host Playwright MCP failing on Ubuntu 23.10+

- On hosts where AppArmor restricts unprivileged user namespaces
  (`kernel.apparmor_restrict_unprivileged_userns=1`, the default since Ubuntu 23.10), the Chromium
  downloaded by Playwright (or a system Chromium) crashed on start with `No usable sandbox!`, so the
  `playwright` MCP server never came up.
- The launcher now checks that sysctl and, when a browser is started via `--executable-path`, passes
  `--no-sandbox` to `@playwright/mcp`. Google Chrome (`--browser chrome`) is unaffected: it ships its
  own AppArmor profile and keeps its sandbox.
- Works on a clean install with no manual AppArmor or `sysctl` changes.

### Internal

- Added a root `AGENTS.md` that points agents to `.claude/CLAUDE.md` and repeats the per-commit release
  checklist (git state check, one version bump per commit batch, changelog, no commit/push).
