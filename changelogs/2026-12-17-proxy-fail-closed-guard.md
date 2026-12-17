# Changelog

## [1.6.2] - 2026-12-17

### Added

- `proxy-guard.sh`: fail-closed proxy guard, sourced by `menu.sh`. When `HTTP_PROXY`/`HTTPS_PROXY` are set, claude no longer risks falling back to a direct (blockable) connection:
  - startup check refuses to launch when the proxy is unreachable, does not tunnel to `api.anthropic.com`, `HTTPS_PROXY` is missing while `HTTP_PROXY` is set, or `NO_PROXY` covers the API host;
  - an in-session watcher re-checks the proxy every `PROXY_GUARD_INTERVAL` seconds (default 5) and kills claude after `PROXY_GUARD_FAILS` consecutive failures (default 2), then prints the reason.
- `.env` knobs: `PROXY_GUARD=off`, `PROXY_GUARD_TARGET`, `PROXY_GUARD_INTERVAL`, `PROXY_GUARD_FAILS` (documented in `.env.example` and the README "Proxy" section).

### Changed

- `menu.sh`: `--exec` passthrough runs claude as a child instead of `exec`, so the guard can watch it; `run_claude` no longer aborts before the screen reset when claude exits non-zero.
- `docker-publish.yml`: rebuild the image when `proxy-guard.sh` changes.
