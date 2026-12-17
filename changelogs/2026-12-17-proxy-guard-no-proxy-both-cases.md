# Changelog

## [1.6.3] - 2026-12-17

### Fixed

- `proxy-guard.sh`: the startup check that `NO_PROXY` does not cover the API host now reads both `NO_PROXY` and `no_proxy` (it used to read `no_proxy` only when `NO_PROXY` was empty), so an API host listed only in the lowercase variable no longer slips past the guard.
