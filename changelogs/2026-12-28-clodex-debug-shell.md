# Changelog — clodex: debug shell on first-run failures

## [1.8.4] - 2026-12-28

### Fixed

- A failed `clodex` first-run setup no longer falls through to the menu: on an interactive start, a failed sign-in, missing favorites or a gateway that will not come up drops into a debug shell inside the container, with hints for the retry (`clodex providers auth chatgpt`), the remedy for repeated sign-in failures (`--new-registration`) and checking who holds the OAuth callback port (`ss -ltnp | grep 1455`). On `exit` the setup state is re-checked — a completed setup continues straight into the gateway start; an unchanged state falls back to the `clodex: setup needed, see above` banner as before. Without a TTY the behavior is unchanged (one-line instructions, no shell).
- Menu banner subtitles carry a trailing space so the text does not glue to the box border when a hint fills the full 31-character width (`menu.sh` default and the clodex hints).

Note: this fix lives in the Docker image (`claude-docker/scripts/claude/clodex.sh`, `claude-docker/scripts/claude/menu.sh`); the .deb ships the launcher and templates only, so deb users get it through the `latest` image that docker-publish.yml builds on the same push.
