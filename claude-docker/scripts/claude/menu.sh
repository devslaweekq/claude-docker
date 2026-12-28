#!/usr/bin/env bash
# Container startup menu: banner + fzf picker (type to filter, ↑↓ to select, Enter)
# over /workspace subdirs (newest first) + scratch / new folder / bash.
# Falls back to numeric menu (read) when fzf is unavailable.
set -euo pipefail

# shellcheck disable=SC1091
source /usr/local/bin/ensure-claude-cli.sh

# --- this agent, as the shared scripts see it (scripts/common/README.md) ---
AGENT_NAME="Claude"                          # proxy-guard messages; "Run claude in …" in the numeric menu
AGENT_API_HOST="api.anthropic.com"           # proxy guard: the host it protects by default
AGENT_API_DOMAIN="anthropic.com"             # proxy guard: a base-URL host under it is the agent's own API
AGENT_BASE_URL_VAR=ANTHROPIC_BASE_URL        # proxy guard: env var with a custom endpoint
AGENT_PROFILE_VAR=CLAUDE_PROFILE             # proxy guard: env var with the active profile (message prefix)
MENU_TITLE="Claude Docker"                   # menu-common.sh: header box
MENU_SUBTITLE="isolated Claude Code in Docker "
# shellcheck disable=SC1091
source /usr/local/bin/proxy-guard.sh

# clodex profile: start the local OpenAI-model gateway and point Claude Code at it
# (scripts/claude/clodex.sh -> /usr/local/bin/clodex-start). Sourced before menu_init so its
# messages land above the banner and every menu path launches `claude` with the env already set.
if [ "${CLAUDE_PROFILE:-}" = "clodex" ]; then
  # shellcheck disable=SC1091
  source /usr/local/bin/clodex-start
fi

# The menu itself (banner, pickers, MCP screen, session list) — shared with every other agent in the image.
# shellcheck disable=SC1091
source /usr/local/bin/menu-common.sh

menu_init   # /workspace listing, menu texts, colors (scripts/common/menu-common.sh)

# --- seed shared defaults: settings (once), mcpServers (sync from repo) ---
DEF="${CLAUDE_DEFAULTS:-/opt/claude-defaults}"
[ -d "$HOME/.claude" ] || mkdir -p "$HOME/.claude"

# Plugin marketplaces clone via git@github.com — container has no SSH keys; use HTTPS.
if ! git config --global --get-all url.https://github.com/.insteadof 2>/dev/null \
     | grep -qF 'git@github.com:'; then
  git config --global url."https://github.com/".insteadOf "git@github.com:"
fi

if [ -f "$DEF/settings.json" ]; then
  if [ ! -f "$HOME/.claude/settings.json" ]; then
    cp "$DEF/settings.json" "$HOME/.claude/settings.json"
  else
    # Existing users never get any key they already have touched or overwritten — but
    # any key that's new in the shipped defaults (a whole top-level setting, or a key
    # nested inside one that already partially exists, e.g. a new hooks.* event) gets
    # filled in automatically. `defaults * user` is jq's recursive merge with the right
    # side winning on any conflict: wherever the user's file already defines a key (at
    # any depth), that value is kept untouched; only genuinely missing keys are pulled
    # in from defaults. This is the general mechanism for every future settings.json
    # addition, not something hardcoded per key.
    _settings_tmp="$(mktemp)"
    if jq -s '.[0] * .[1]' "$DEF/settings.json" "$HOME/.claude/settings.json" > "$_settings_tmp" \
        2>/dev/null && [ -s "$_settings_tmp" ] && jq -e . "$_settings_tmp" >/dev/null 2>&1; then
      mv "$_settings_tmp" "$HOME/.claude/settings.json"
    else
      rm -f "$_settings_tmp"
    fi
    unset _settings_tmp
  fi
fi

# Playwright MCP moved from an in-container stdio server (no browser in the image → always failed) to an HTTP
# server the host launcher starts. Migrate only the untouched old shipped entry; customized entries stay as-is.
if [ -f "$HOME/.claude.json" ] && [ -f "$DEF/mcp.json" ]; then
  _pw_tmp="$(mktemp)"
  if jq --slurpfile d "$DEF/mcp.json" \
       'if (.mcpServers.playwright.command? == "npx")
           and ((.mcpServers.playwright.args // []) | (. == ["-y","@playwright/mcp@latest"]
                or . == ["-y","@playwright/mcp@latest","--headless","--no-sandbox"]))
        then .mcpServers.playwright = $d[0].mcpServers.playwright else . end' \
       "$HOME/.claude.json" > "$_pw_tmp" 2>/dev/null && [ -s "$_pw_tmp" ]; then
    mv "$_pw_tmp" "$HOME/.claude.json"
  else
    rm -f "$_pw_tmp"
  fi
  unset _pw_tmp
fi

# Default-on MCP servers: connected automatically (also for existing installs after an update), once per
# server — the name is recorded in $MCP_DEFAULT_ON_FILE, so switching one off in the MCP menu sticks.
MCP_DEFAULT_ON_FILE="$HOME/.claude-docker-mcp-default-on"
MCP_DEFAULT_ON=(playwright markitdown)
if [ -f "$DEF/mcp.json" ]; then
  for _s in "${MCP_DEFAULT_ON[@]}"; do
    grep -qxF "$_s" "$MCP_DEFAULT_ON_FILE" 2>/dev/null && continue
    [ -f "$HOME/.claude.json" ] || echo '{}' > "$HOME/.claude.json"
    _mcp_tmp="$(mktemp)"
    if jq --slurpfile d "$DEF/mcp.json" --arg s "$_s" \
         'if (.mcpServers // {} | has($s)) or ($d[0].mcpServers | has($s) | not) then .
          else .mcpServers = ((.mcpServers // {}) + {($s): $d[0].mcpServers[$s]}) end' \
         "$HOME/.claude.json" > "$_mcp_tmp" 2>/dev/null && [ -s "$_mcp_tmp" ]; then
      mv "$_mcp_tmp" "$HOME/.claude.json"
      echo "$_s" >> "$MCP_DEFAULT_ON_FILE"
    else
      rm -f "$_mcp_tmp"
    fi
  done
  unset _s _mcp_tmp
fi

# user-level CLAUDE.md (standing rules across all projects) — seed once, never overwrite user edits
if [ ! -f "$HOME/.claude/CLAUDE.md" ] && [ -f "$DEF/CLAUDE.md" ]; then
  cp "$DEF/CLAUDE.md" "$HOME/.claude/CLAUDE.md"
fi

# statusline script referenced by the shipped settings.json statusLine.command — seed once, never overwrite user edits
if [ ! -f "$HOME/.claude/statusline.sh" ] && [ -f "$DEF/statusline.sh" ]; then
  cp "$DEF/statusline.sh" "$HOME/.claude/statusline.sh"
  chmod +x "$HOME/.claude/statusline.sh"
fi

# slash commands: copy any shipped command not already present (never clobber user edits)
if [ -d "$DEF/commands" ]; then
[ -d "$HOME/.claude/commands" ] || mkdir -p "$HOME/.claude/commands"
  cp -n "$DEF/commands/"*.md "$HOME/.claude/commands/" 2>/dev/null || true
fi

# OAuth token or API key/auth token in .env: skip first-run login wizard (Claude Code ignores env credentials in onboarding)
if [ -n "${CLAUDE_CODE_OAUTH_TOKEN:-}" ] || [ -n "${ANTHROPIC_API_KEY:-}" ] || [ -n "${ANTHROPIC_AUTH_TOKEN:-}" ]; then
  [ -f "$HOME/.claude.json" ] || echo '{}' > "$HOME/.claude.json"
  tmp="$(mktemp)"
  jq '.hasCompletedOnboarding = true' "$HOME/.claude.json" > "$tmp" && mv "$tmp" "$HOME/.claude.json"
fi

MCP_CONF_FILE="$HOME/.claude-docker-mcp-configured"

SESSIONS_BIN="${CLAUDE_SESSIONS_BIN:-claude-sessions}"

# --- MCP server selection ---

# Servers from the shipped mcp.json that are currently present in ~/.claude.json (user scope)
mcp_connected_servers() {
  [ -f "$HOME/.claude.json" ] || return 0
  jq -r --slurpfile d "$DEF/mcp.json" \
     '((.mcpServers // {}) | keys) as $have | $d[0].mcpServers | keys | sort[] | select(IN($have[]))' \
     "$HOME/.claude.json" 2>/dev/null || true
}

# Claude side of the shared MCP picker (mcp_select_and_apply in menu-common.sh): connects the servers of
# array $1 and disconnects the ones of $2 in ~/.claude.json (added entries come from the shipped mcp.json).
mcp_apply() {
  local -n add="$1" remove="$2"
  [ -f "$HOME/.claude.json" ] || echo '{}' > "$HOME/.claude.json"
  local add_json rm_json tmp
  add_json="$(jq -cn '$ARGS.positional' --args "${add[@]}")"
  rm_json="$(jq -cn '$ARGS.positional' --args "${remove[@]}")"
  tmp="$(mktemp)"
  jq --slurpfile d "$DEF/mcp.json" \
     --argjson add "$add_json" \
     --argjson rm "$rm_json" \
     '.mcpServers = ((.mcpServers // {}) | with_entries(select(.key | IN($rm[]) | not)))
      | .mcpServers = (($d[0].mcpServers | with_entries(select(.key | IN($add[])))) + .mcpServers)' \
     "$HOME/.claude.json" > "$tmp" && mv "$tmp" "$HOME/.claude.json"
  return 0
}

# --- end MCP section ---

# Runs the Claude Code CLI with the menu's session args (no args — new session, --resume [id] — resume).
agent_run() { claude "$@"; }

menu_main "$@"
