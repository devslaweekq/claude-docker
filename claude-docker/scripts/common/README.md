# scripts/common/

Everything in the image that is not specific to one agent. An agent keeps its own files next door in
`scripts/<agent>/` (Claude Code: `scripts/claude/`) and reuses this folder as is.

| File              | Role                                                                                                                                                                                      |
| ----------------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `update-certs.sh` | Image entrypoint: copies custom CA certs from the `certs` mount into the system store, then starts the session launcher as `node`.                                                        |
| `proxy-guard.sh`  | Fail-closed proxy guard (sourced by the agent's `menu.sh`).                                                                                                                               |
| `menu-common.sh`  | The menu (sourced by the agent's `menu.sh`): header box, `/workspace` listing, scratch / new folder / bash, MCP server picker and first-run MCP screen, session picker, numeric fallback. |

`proxy-guard.sh` and `menu-common.sh` hold functions only — nothing runs on source.

## How an agent uses it

The agent's `menu.sh` is the script the image starts (`claude-launch` for Claude). It sources
`proxy-guard.sh` and `menu-common.sh`, calls `menu_init` once and `menu_main "$@"` last, and supplies
everything agent-specific itself. `scripts/claude/menu.sh` is the reference example.

### Variables the agent sets

| Variable                      | Meaning                                                                                          |
| ----------------------------- | ------------------------------------------------------------------------------------------------ |
| `AGENT_NAME`                  | The agent as the texts name it: guard messages ("Claude's …"), numeric menu ("Run claude in …"). |
| `AGENT_API_HOST`              | Proxy guard: the agent's own API host — the default target.                                      |
| `AGENT_API_DOMAIN`            | Proxy guard: a base-URL host under it counts as the agent's own API.                             |
| `AGENT_BASE_URL_VAR`          | Proxy guard: name of the env var holding a custom endpoint.                                      |
| `AGENT_PROFILE_VAR`           | Proxy guard: name of the env var holding the active profile (message prefix only).               |
| `MENU_TITLE`, `MENU_SUBTITLE` | Header box texts, 31 characters at most (the box is 32 wide).                                    |
| `SESSIONS_BIN`                | Session lister: TSV `id<TAB>label`, `--preview <dir> <id>`, `--delete <dir> <id…>`.              |
| `DEF`                         | Dir with the shipped defaults; its `mcp.json` lists the MCP servers.                             |
| `MCP_CONF_FILE`               | Marker file: exists once the first-run MCP screen was shown.                                     |

### Functions the agent defines

| Function                   | Meaning                                                                                                  |
| -------------------------- | -------------------------------------------------------------------------------------------------------- |
| `agent_run "$@"`           | Runs the agent's CLI: no args — new session, `--resume` — pick a saved one, `--resume <id>` — resume it. |
| `mcp_connected_servers`    | Prints the shipped MCP servers that are connected now.                                                   |
| `mcp_apply <add> <remove>` | Connects / disconnects shipped servers; both arguments are array names (see `mcp_select_and_apply`).     |

The launcher started at the end is the one agent-specific line left in `update-certs.sh` (`claude-launch`).
