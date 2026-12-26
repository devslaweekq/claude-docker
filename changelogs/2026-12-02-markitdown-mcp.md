# Changelog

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
