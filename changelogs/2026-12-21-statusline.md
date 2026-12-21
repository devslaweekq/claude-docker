# Changelog — statusline shipped as default (model, dir, git branch, context %)

## [1.7.4] - 2026-12-21

### Added
- Default status line for Claude Code: model name, current directory basename, git branch and context-window usage percentage (green < 50%, yellow 50–79%, red ≥ 80%).
- `claude-docker/claude-defaults/statusline.sh` — the statusline script, baked into the image at `/opt/claude-defaults/`.
- `statusLine` block in the shipped `claude-defaults/settings.json`; existing installs pick it up automatically via the startup settings merge (only keys missing locally are added).
- `menu.sh` seeds `statusline.sh` into `~/.claude/` on startup (seed once, never overwrites user edits), so the shipped `statusLine.command` path always exists.

### Changed
- Ollama profile default model replaced: `qwen3-coder` → `hf.co/DavidAU/Qwen3.8-27B-TURBO-Fable-Cold-Fusion-735-882-Heretic-Uncensored-NEO-CODER-MAX-MTP-GGUF:...Q4_K_M.gguf` in `.env.ollama` (~17 GiB RAM — needs a roomy machine; lighter setups should override via `.env.ollama.local`).
