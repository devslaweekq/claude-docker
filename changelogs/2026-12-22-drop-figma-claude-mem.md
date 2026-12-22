# Changelog — drop figma MCP/plugin and claude-mem plugin from defaults

## [1.7.5] - 2026-12-22

### Removed
- `figma` MCP server removed from `claude-defaults/mcp.json` (was `https://mcp.figma.com/mcp`).
- `figma@claude-plugins-official` plugin disabled (entry removed from `enabledPlugins` in `claude-defaults/settings.json`).
- `claude-mem@thedotmack` plugin dropped from defaults: entry removed from `enabledPlugins` and the `thedotmack` marketplace removed from the plugin repos in `claude-defaults/settings.json`.
- README updated accordingly: `figma` and `claude-mem` rows removed from the MCP server table, `claude-mem` removed from the pre-installed plugins list.

### Changed
- `menu.sh`: the claude-mem zod fix block is commented out instead of deleted (plugin no longer shipped; kept as a note in case it returns).
