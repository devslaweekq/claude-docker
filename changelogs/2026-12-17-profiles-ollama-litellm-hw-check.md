# Changelog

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
