# Changelog

## [1.6.1] - 2026-12-14

### Fixed

- `menu.sh`: the claude-mem `zod` auto-install now runs only when `claude-mem@thedotmack` is enabled in `enabledPlugins` of `~/.claude/settings.json`, so no needless `npm install` on startup while the plugin is disabled.
