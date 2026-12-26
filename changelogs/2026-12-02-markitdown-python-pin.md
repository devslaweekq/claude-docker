# Changelog

## [1.5.3] - 2026-12-02

### Fixed

#### markitdown MCP failed to connect (`CONNECTION_CLOSED`)

- `uvx markitdown-mcp` picked the container's CPython 3.15, for which `onnxruntime` (a dependency of
  `magika` → `markitdown`) has no wheels, so dependency resolution failed and the server exited at once.
- The server is now pinned to Python 3.12 in `claude-defaults/mcp.json` (`uvx --python 3.12 markitdown-mcp`);
  uv downloads 3.12 on first use.
- An already connected `markitdown` entry in `~/.claude.json` keeps the old args: switch it off and on again
  in "Configure MCP servers" (or `claude mcp remove markitdown -s user`) to pick up the fix.
