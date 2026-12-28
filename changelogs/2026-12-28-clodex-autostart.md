# Changelog — clodex: automatic first-run setup

## [1.8.3] - 2026-12-28

### Fixed

- `clodex` profile first start is no longer a dead end: with no provider configured, the container menu runs `clodex providers auth chatgpt` itself (the browser opens on the host — the container uses host networking), then `clodex models` to pick favorites, then starts the gateway. Without a TTY, or if a step is aborted, it falls back to printing exact instructions and the `clodex: setup needed, see above` banner. Previously it only printed instructions, and a session started without the gateway silently fell back to the saved non-clodex login.
- The same auto-run applies when a provider exists but no favorites are saved (the real gateway refuses to start on an empty favorites list).

Note: this fix lives in the Docker image (`claude-docker/scripts/claude/clodex.sh`); the .deb ships the launcher and templates only, so deb users get it through the `latest` image that docker-publish.yml builds on the same push.
