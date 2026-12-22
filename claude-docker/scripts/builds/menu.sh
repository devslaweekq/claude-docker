#!/usr/bin/env bash
# Container startup menu: banner + fzf picker (type to filter, ↑↓ to select, Enter)
# over /workspace subdirs (newest first) + scratch / new folder / bash.
# Falls back to numeric menu (read) when fzf is unavailable.
set -euo pipefail

# shellcheck disable=SC1091
source /usr/local/bin/ensure-claude-cli.sh
# shellcheck disable=SC1091
source /usr/local/bin/proxy-guard.sh

WS="${WORKSPACE_DIR:-/workspace}"

# empty proxy vars from .env must not override direct mode
for _p in HTTP_PROXY HTTPS_PROXY http_proxy https_proxy; do
  [ -z "${!_p:-}" ] && unset "$_p"
done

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

# claude-mem plugin requires zod v4 but doesn't bundle it — install if missing.
# Only when the plugin is enabled in settings.json (enabledPlugins); otherwise skip the npm install.
# _cm_dir="$HOME/.claude/plugins/cache/thedotmack/claude-mem"
# if [ -d "$_cm_dir" ] \
#     && jq -e '.enabledPlugins["claude-mem@thedotmack"] == true' "$HOME/.claude/settings.json" >/dev/null 2>&1; then
#   _cm_ver=$(ls -1 "$_cm_dir" 2>/dev/null | sort -V | tail -1)
#   if [ -n "$_cm_ver" ] && [ ! -f "$_cm_dir/$_cm_ver/node_modules/zod/package.json" ]; then
#     echo "==> Fixing claude-mem plugin: installing zod …" >&2
#     (cd "$_cm_dir/$_cm_ver" && npm install zod@'^4.4.3' --no-save --ignore-scripts >/dev/null 2>&1) || true
#   fi
#   unset _cm_ver
# fi
# unset _cm_dir

# workspace subdirs, newest (by mtime) first
mapfile -t dirs < <(find "$WS" -mindepth 1 -maxdepth 1 -type d ! -name '.*' -printf '%T@\t%p\n' 2>/dev/null | sort -rn | cut -f2-)

SCRATCH="•  Temporary session (scratch, not saved)"
NEWDIR="•  Create new folder in /workspace…"
MCPCONF="⚙  Configure MCP servers"
BASHC="•  bash in container"
SCRATCH_DIR="$HOME/scratch"
MCP_CONF_FILE="$HOME/.claude-docker-mcp-configured"

O=$'\033[38;5;208m'; B=$'\033[1m'; D=$'\033[2m'; R=$'\033[0m'   # orange / bold / dim / reset

print_header() {
  printf '\033[3J\033[2J\033[H'
  printf '\033%%G'
  printf '   %s╭────────────────────────────────╮%s\n' "$O" "$R"
  printf '   %s│ %sClaude Docker%s                  │%s\n' "$O" "$B" "$O" "$R"
  printf '   %s│ %sisolated Claude Code in Docker%s%s │%s\n' "$O" "$D" "$R" "$O" "$R"
  printf '   %s│ %st.me/slaweekq%s%s                  │%s\n' "$O" "$D" "$R" "$O" "$R"
  printf '   %s╰────────────────────────────────╯%s\n\n' "$O" "$R"
}

# Shown in the menu when /workspace has no project dirs (PROJECT_DIRS unset, or its parents have no subdirs).
no_projects_hint() {
  [ ${#dirs[@]} -eq 0 ] || return 0
  printf '   %sNo projects in /workspace — set PROJECT_DIRS in .env to mount them.%s\n' "$D" "$R"
  printf '   %sScratch and bash still work below.%s\n\n' "$D" "$R"
}

# full terminal reset before/after claude (RIS — no ncurses/reset dependency)
run_claude() {
  # fail closed: with a proxy configured, never start claude if it could go out directly
  proxy_guard_preflight || exit 1
  proxy_guard_watch_start
  printf '\033[3J\033[2J\033[H'
  printf '\033%%G'
  local rc=0
  claude "$@" || rc=$?
  proxy_guard_watch_stop
  printf '\033[3J\033[2J\033[H'
  printf '\033%%G'
  proxy_guard_report && exit 1   # proxy died mid-session: claude was killed — say why
  exit "$rc"
}

prepare_scratch() {
  [ -d "$SCRATCH_DIR" ] || mkdir -p "$SCRATCH_DIR"
  if [ -z "${SCRATCH_BIND_MOUNT:-}" ]; then
    find "$SCRATCH_DIR" -mindepth 1 -maxdepth 1 ! -name '.*' -exec rm -rf {} + 2>/dev/null || true
  fi
  cd "$SCRATCH_DIR" || { echo "  Scratch dir not available: $SCRATCH_DIR" >&2; exit 1; }
}

make_new_dir() {
  local name
  read -rp "  New folder name: " name
  if [ -z "$name" ] || [[ "$name" == */* ]] || [[ "$name" == .* ]]; then
    echo "  Invalid name." >&2
    return 1
  fi
  [ -d "$WS/$name" ] || mkdir -p "$WS/$name"
  cd "$WS/$name"
  run_claude
}

SESSIONS_BIN="${CLAUDE_SESSIONS_BIN:-claude-sessions}"
NEWSESS="__NEW__"      # special id for the "new session" row in the unified list
CLEANUP="__CLEANUP__"  # special id for the "clean up old sessions" row

# --- MCP server selection ---

# Servers from the shipped mcp.json that are currently present in ~/.claude.json (user scope)
mcp_connected_servers() {
  [ -f "$HOME/.claude.json" ] || return 0
  jq -r --slurpfile d "$DEF/mcp.json" \
     '((.mcpServers // {}) | keys) as $have | $d[0].mcpServers | keys | sort[] | select(IN($have[]))' \
     "$HOME/.claude.json" 2>/dev/null || true
}

# Show fzf/numeric UI listing every shipped server with its current state (● connected, ○ off).
# Servers picked in the UI are switched to the opposite state: connected ones are removed from
# ~/.claude.json, the others are added from the shipped mcp.json. Servers that are not in the
# shipped mcp.json are never touched.
mcp_select_and_apply() {
  local mcp_file="$DEF/mcp.json"
  [ -f "$mcp_file" ] || return 0

  local all_servers connected_servers
  mapfile -t all_servers < <(jq -r '.mcpServers | keys | sort[]' "$mcp_file")
  [ ${#all_servers[@]} -eq 0 ] && return 0
  mapfile -t connected_servers < <(mcp_connected_servers)

  local -A is_on=()
  local s
  for s in "${connected_servers[@]}"; do is_on["$s"]=1; done

  local flip=()

  if command -v fzf >/dev/null 2>&1; then
    local rows=() selected line
    for s in "${all_servers[@]}"; do
      if [ -n "${is_on[$s]:-}" ]; then rows+=("● $s"); else rows+=("○ $s"); fi
    done
    selected="$(printf '%s\n' "${rows[@]}" | \
      fzf --multi --height=80% --reverse --border=rounded \
          --pointer='▶' --marker='✓' \
          --color='pointer:208,prompt:208,marker:208' \
          --prompt='MCP servers ▸ ' \
          --header='● connected · ○ off — Tab marks · Enter switches marked (or highlighted) · Esc — skip' \
          --bind='ctrl-a:toggle-all')" || selected=""
    if [ -n "$selected" ]; then
      while IFS= read -r line; do flip+=("${line#* }"); done <<< "$selected"
    fi
  else
    print_header
    printf '   Configure MCP Servers\n\n'
    local i=1
    for s in "${all_servers[@]}"; do
      printf '  %2d) [%s] %s\n' "$i" "$([ -n "${is_on[$s]:-}" ] && echo x || echo ' ')" "$s"
      i=$((i + 1))
    done
    printf '   A) Connect all\n   Enter — no changes\n\n'
    local choice num
    read -rp '  Switch on/off (space-separated numbers or A): ' choice
    if [ "${choice,,}" = "a" ] || [ "${choice,,}" = "all" ]; then
      for s in "${all_servers[@]}"; do
        [ -n "${is_on[$s]:-}" ] || flip+=("$s")
      done
    else
      for num in $choice; do
        if [[ "$num" =~ ^[0-9]+$ ]] && [ "$num" -ge 1 ] && [ "$num" -le "${#all_servers[@]}" ]; then
          flip+=("${all_servers[$((num - 1))]}")
        fi
      done
    fi
  fi

  local to_add=() to_remove=()
  for s in "${flip[@]}"; do
    if [ -n "${is_on[$s]:-}" ]; then to_remove+=("$s"); else to_add+=("$s"); fi
  done

  if [ ${#to_add[@]} -gt 0 ] || [ ${#to_remove[@]} -gt 0 ]; then
    [ -f "$HOME/.claude.json" ] || echo '{}' > "$HOME/.claude.json"
    local add_json rm_json tmp
    add_json="$(jq -cn '$ARGS.positional' --args "${to_add[@]}")"
    rm_json="$(jq -cn '$ARGS.positional' --args "${to_remove[@]}")"
    tmp="$(mktemp)"
    jq --slurpfile d "$mcp_file" \
       --argjson add "$add_json" \
       --argjson rm "$rm_json" \
       '.mcpServers = ((.mcpServers // {}) | with_entries(select(.key | IN($rm[]) | not)))
        | .mcpServers = (($d[0].mcpServers | with_entries(select(.key | IN($add[])))) + .mcpServers)' \
       "$HOME/.claude.json" > "$tmp" && mv "$tmp" "$HOME/.claude.json"
    if [ ${#to_add[@]} -gt 0 ]; then printf '\n  Connected MCP servers: %s\n' "${to_add[*]}"; fi
    if [ ${#to_remove[@]} -gt 0 ]; then printf '\n  Disconnected MCP servers: %s\n' "${to_remove[*]}"; fi
  else
    printf '\n  No changes.\n'
  fi

  touch "$MCP_CONF_FILE"
  sleep 1.2
}

# First-run MCP onboarding screen
mcp_onboarding() {
  printf '\033[3J\033[2J\033[H'
  printf '\033%%G'
  printf '   %s╭────────────────────────────────────────╮%s\n' "$O" "$R"
  printf '   %s│ %sMCP Server Setup%s                       │%s\n' "$O" "$B" "$O" "$R"
  printf '   %s│ %sChoose which MCP servers to enable%s     │%s\n' "$O" "$D" "$R" "$O" "$R"
  printf '   %s╰────────────────────────────────────────╯%s\n\n' "$O" "$R"
  mcp_select_and_apply
}

# --- end MCP section ---

# Multi-select cleanup of saved sessions for one project dir (fzf --multi, same style as MCP picker).
# Only invoked from the fzf branch of start_in_dir, so fzf is guaranteed present.
cleanup_sessions() {
  local dir="$1" saved selected ids=() count deleted confirm

  saved="$("$SESSIONS_BIN" "$dir" 2>/dev/null | sed 's/\t/\t•  /')"
  if [ -z "$saved" ]; then
    print_header
    printf '  No saved sessions to clean up in %s\n' "$dir"
    sleep 1.2
    return
  fi

  selected="$(printf '%s\n' "$saved" \
    | fzf --multi --height=60% --reverse --border=rounded \
          --pointer='▶' --marker='✓' \
          --color='pointer:208,prompt:208,marker:208' \
          --delimiter='\t' --with-nth=2 \
          --prompt="$(basename "$dir") cleanup ▸ " \
          --header='Tab — mark for deletion · Ctrl+A — all · Enter — confirm · Esc — cancel' \
          --bind='ctrl-a:toggle-all' \
          --preview="$SESSIONS_BIN --preview '$dir' {1}" \
          --preview-window='down:45%:wrap')" || selected=""

  [ -z "$selected" ] && return
  mapfile -t ids < <(printf '%s\n' "$selected" | cut -f1)
  count=${#ids[@]}
  [ "$count" -eq 0 ] && return

  read -rp "  Delete $count session(s)? [y/N] " confirm
  case "${confirm,,}" in
    y|yes) ;;
    *) return ;;
  esac

  deleted="$("$SESSIONS_BIN" --delete "$dir" "${ids[@]}")"
  printf '  Deleted %s of %d session(s).\n' "$deleted" "$count"
  sleep 1
}

# pick folder -> single page: "New session" + saved sessions (resume) + cleanup
# optional --back-on-esc: Esc returns to caller instead of exiting the container
start_in_dir() {
  local back_on_esc=0
  [ "${2:-}" = "--back-on-esc" ] && back_on_esc=1

  cd "$1"
  if ! command -v fzf >/dev/null 2>&1; then
    print_header
    echo
    echo "  1) New session"
    echo "  2) Resume (pick from history)"
    [ "$back_on_esc" -eq 1 ] && echo "  0) Back to main menu"
    read -rp "  Choice [1-2, default 1]: " sub
    case "${sub:-1}" in
      0) [ "$back_on_esc" -eq 1 ] && return 0 || run_claude ;;
      2) run_claude --resume ;;
      *) run_claude ;;
    esac
    return
  fi

  local list line id saved
  while true; do
    print_header
    list="$NEWSESS"$'\t'"•  New session"
    if command -v "$SESSIONS_BIN" >/dev/null 2>&1; then
      saved="$("$SESSIONS_BIN" "$1" | sed 's/\t/\t•  /')"
      if [ -n "$saved" ]; then
        list="$list"$'\n'"$saved"
        list="$list"$'\n'"$CLEANUP"$'\t'"🧹  Clean up old sessions…"
      fi
    fi

    line="$(printf '%s\n' "$list" \
      | fzf --height=60% --reverse --border=rounded --pointer='▶' \
            --color='pointer:208,prompt:208' \
            --delimiter='\t' --with-nth=2 \
            --prompt="$(basename "$1") ▸ " \
            --header='new session or resume · Enter · Esc — back' \
            --preview="[ {1} = $NEWSESS ] && echo '  New session in $1' || [ {1} = $CLEANUP ] && echo '  Clean up saved sessions' || $SESSIONS_BIN --preview '$1' {1}" \
            --preview-window='down:45%:wrap' --no-multi)" || line=""
    if [ -z "$line" ]; then
      [ "$back_on_esc" -eq 1 ] && return 0
      exit 0
    fi
    id="${line%%$'\t'*}"
    case "$id" in
      "$NEWSESS")  run_claude ;;
      "$CLEANUP")  cleanup_sessions "$1" ;;
      *)           run_claude --resume "$id" ;;
    esac
  done
}

# temporary (scratch) session; optional $1 — note shown before start
run_scratch() {
  if [ -n "${1:-}" ]; then
    printf '\033[3J\033[2J\033[H'
    printf '\033%%G'
    printf '  %s\n' "$1"
    sleep 1.5
  fi
  prepare_scratch
  run_claude
}

# --- direct launch (launcher passes target from host cwd) ---
case "${1:-}" in
  --exec)        shift   # passthrough: run `claude …` and exit (no menu, no screen reset), guarded like a session
                 proxy_guard_preflight || exit 1
                 proxy_guard_watch_start
                 _rc=0; claude "$@" || _rc=$?
                 proxy_guard_watch_stop
                 proxy_guard_report && exit 1
                 exit "$_rc" ;;
  --scratch)     run_scratch "${2:-}" ;;
  /workspace/*)
    if [ -d "$1" ]; then
      start_in_dir "$1" --back-on-esc
      # Esc pressed — fall through to main menu
    else
      echo "  Workspace path not found: $1" >&2
      exit 1
    fi
    ;;
esac

# --- numeric fallback without fzf ---
show_numeric_menu() {
  print_header
  no_projects_hint
  echo "  1) Temporary session (scratch, not saved)"
  echo "  2) Create new folder in /workspace"
  local n=2 d choice mcp_opt bash_opt
  for d in "${dirs[@]}"; do
    n=$((n + 1))
    printf "  %d) Run claude in %s\n" "$n" "$d"
  done
  mcp_opt=$((n + 1))
  bash_opt=$((n + 2))
  printf "  %d) Configure MCP servers\n" "$mcp_opt"
  printf "  %d) bash in container\n" "$bash_opt"
  read -rp "  Choice [1-$bash_opt]: " choice
  if [ "$choice" = "1" ]; then
    prepare_scratch; run_claude
  elif [ "$choice" = "2" ]; then
    make_new_dir || true
  elif [ "$choice" = "$mcp_opt" ]; then
    mcp_select_and_apply; show_numeric_menu
  elif [ "$choice" = "$bash_opt" ]; then
    printf '\033[3J\033[2J\033[H'; printf '\033%%G'
    cd "$WS"; exec bash
  elif [[ "$choice" =~ ^[0-9]+$ ]] && [ "$choice" -ge 3 ] && [ "$choice" -le "$n" ]; then
    start_in_dir "${dirs[$((choice - 3))]}"
  else
    echo "  Invalid choice." >&2; exit 1
  fi
}

# --- fzf menu (loops back from session picker on Esc) ---
show_fzf_menu() {
  while true; do
    print_header
    no_projects_hint
    local dir_items=() choice
    for d in "${dirs[@]}"; do dir_items+=("•  $d"); done

    choice="$(printf '%s\n' "$SCRATCH" "$NEWDIR" "$BASHC" "$MCPCONF" "${dir_items[@]}" \
      | fzf --height=60% --reverse --border=rounded --pointer='▶' \
            --color='pointer:208,prompt:208' --prompt='▸ ' \
            --header='type to search · ↑↓ select · Enter · Esc — quit' \
            --no-multi)" || choice=""

    case "$choice" in
      "")           exit 0 ;;
      "$SCRATCH")   run_scratch ;;
      "$BASHC")     printf '\033[3J\033[2J\033[H'; printf '\033%%G'; cd "$WS"; exec bash ;;
      "$NEWDIR")    make_new_dir || continue ;;
      "$MCPCONF")   mcp_select_and_apply; continue ;;
      '•  /'*)      start_in_dir "${choice#•  }" --back-on-esc || continue ;;
      *)            echo "  Invalid choice." >&2; exit 1 ;;
    esac
    break
  done
}

# MCP onboarding: run once on first container start (after all functions are defined)
if [ -f "$DEF/mcp.json" ] && [ ! -f "$MCP_CONF_FILE" ]; then
  mcp_onboarding
fi

if ! command -v fzf >/dev/null 2>&1; then
  show_numeric_menu
else
  show_fzf_menu
fi
