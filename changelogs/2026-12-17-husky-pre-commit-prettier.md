# Changelog

## [1.7.1] - 2026-12-17

### Added

- Husky pre-commit hook (`.husky/pre-commit` runs `npx lint-staged`) with `.lintstagedrc.json`: staged files are formatted with `prettier --write --ignore-unknown` and re-staged, so the CI `format:check` step can no longer fail on formatting. `npm install` activates it (`prepare: husky`). `husky` and `lint-staged` are dev dependencies.

### Fixed

- `docker-compose.yml`: quote style of the `litellm` `command` list, which failed the CI Prettier check on 1.7.0.
