#!/usr/bin/env bash
# The menu of a session agent without the agent itself: everything that is the same for every agent in the
# image. Sourced by the agent's menu.sh (scripts/claude/, …) right after proxy-guard.sh.
# Functions only — no `set` changes, nothing runs on source: the agent's menu.sh calls menu_init, then menu_main.
#
# From the agent's menu.sh it needs (see scripts/claude/menu.sh and README.md next to this file):
#   MENU_TITLE, MENU_SUBTITLE   header box texts (the box adapts to the longer one; classic width 31)
#   AGENT_NAME                  the agent, as the numeric menu names it ("Run claude in …")
#   SESSIONS_BIN                session lister: TSV "id<TAB>label", `--preview <dir> <id>`, `--delete <dir> <id…>`
#   DEF                         dir with the shipped defaults; its mcp.json lists the MCP servers
#   MCP_CONF_FILE               marker: exists once the first-run MCP screen was shown
#   agent_run "$@" …            runs the agent's CLI: no args — new session, --resume [id] — resume
#   mcp_connected_servers       prints the shipped servers that are connected now
#   mcp_apply <add> <remove>    connects / disconnects shipped servers (array names, see mcp_select_and_apply)

# Workspace, proxy vars, menu texts and colors — the agent's menu.sh calls it once, before anything else here.
menu_init() {
  WS="${WORKSPACE_DIR:-/workspace}"

  # empty proxy vars from .env must not override direct mode
  for _p in HTTP_PROXY HTTPS_PROXY http_proxy https_proxy; do
    [ -z "${!_p:-}" ] && unset "$_p"
  done

  # workspace subdirs, newest (by mtime) first
  mapfile -t dirs < <(find "$WS" -mindepth 1 -maxdepth 1 -type d ! -name '.*' -printf '%T@\t%p\n' 2>/dev/null | sort -rn | cut -f2-)

  SCRATCH="•  Temporary session (scratch, not saved)"
  NEWDIR="•  Create new folder in /workspace…"
  MCPCONF="⚙  Configure MCP servers"
  BASHC="•  bash in container"
  SCRATCH_DIR="$HOME/scratch"

  O=$'\033[38;5;208m'; B=$'\033[1m'; D=$'\033[2m'; R=$'\033[0m'   # orange / bold / dim / reset

  NEWSESS="__NEW__"      # special id for the "new session" row in the unified list
  CLEANUP="__CLEANUP__"  # special id for the "clean up old sessions" row
}

# Header box; the texts come from the agent (MENU_TITLE / MENU_SUBTITLE). The box adapts to the
# longer of the two — never narrower than the classic 31 — and always keeps one space between the
# longest text and the right border, so a hint that fills the width never touches the frame.
print_header() {
  local w=$(( ${#MENU_TITLE} > ${#MENU_SUBTITLE} ? ${#MENU_TITLE} : ${#MENU_SUBTITLE} ))
  if (( w < 31 )); then w=31; fi
  local _dashes
  printf -v _dashes '%*s' "$((w + 2))" ''
  _dashes=${_dashes// /─}
  printf '\033[3J\033[2J\033[H'
  printf '\033%%G'
  printf '   %s╭%s╮%s\n' "$O" "$_dashes" "$R"
  printf '   %s│ %s%s%s%*s│%s\n' "$O" "$B" "$MENU_TITLE" "$O" "$((w + 1 - ${#MENU_TITLE}))" '' "$R"
  printf '   %s│ %s%s%s%s%*s│%s\n' "$O" "$D" "$MENU_SUBTITLE" "$R" "$O" "$((w + 1 - ${#MENU_SUBTITLE}))" '' "$R"
  printf '   %s│ %st.me/slaweekq%s%*s│%s\n' "$O" "$D" "$R" "$((w - 12))" '' "$R"
  printf '   %s╰%s╯%s\n\n' "$O" "$_dashes" "$R"
}

# Shown in the menu when /workspace has no project dirs (PROJECT_DIRS unset, or its parents have no subdirs).
no_projects_hint() {
  [ ${#dirs[@]} -eq 0 ] || return 0
  printf '   %sNo projects in /workspace — set PROJECT_DIRS in .env to mount them.%s\n' "$D" "$R"
  printf '   %sScratch and bash still work below.%s\n\n' "$D" "$R"
}

# full terminal reset before/after the agent (RIS — no ncurses/reset dependency)
run_agent() {
  # fail closed: with a proxy configured, never start the agent if it could go out directly
  proxy_guard_preflight || exit 1
  proxy_guard_watch_start
  printf '\033[3J\033[2J\033[H'
  printf '\033%%G'
  local rc=0
  agent_run "$@" || rc=$?
  proxy_guard_watch_stop
  printf '\033[3J\033[2J\033[H'
  printf '\033%%G'
  proxy_guard_report && exit 1   # proxy died mid-session: the agent was killed — say why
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
  run_agent
}

# --- MCP server selection ---
# (the agent's side of it: mcp_connected_servers and mcp_apply)

# Show fzf/numeric UI listing every shipped server with its current state (● connected, ○ off).
# Servers picked in the UI are switched to the opposite state: connected ones are removed from
# the agent's MCP config, the others are added from the shipped mcp.json. Servers that are not in the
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
    mcp_apply to_add to_remove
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
      0) [ "$back_on_esc" -eq 1 ] && return 0 || run_agent ;;
      2) run_agent --resume ;;
      *) run_agent ;;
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
      "$NEWSESS")  run_agent ;;
      "$CLEANUP")  cleanup_sessions "$1" ;;
      *)           run_agent --resume "$id" ;;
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
  run_agent
}

# --- numeric fallback without fzf ---
show_numeric_menu() {
  print_header
  no_projects_hint
  echo "  1) Temporary session (scratch, not saved)"
  echo "  2) Create new folder in /workspace"
  local n=2 d choice mcp_opt bash_opt
  for d in "${dirs[@]}"; do
    n=$((n + 1))
    printf "  %d) Run ${AGENT_NAME,,} in %s\n" "$n" "$d"
  done
  mcp_opt=$((n + 1))
  bash_opt=$((n + 2))
  printf "  %d) Configure MCP servers\n" "$mcp_opt"
  printf "  %d) bash in container\n" "$bash_opt"
  read -rp "  Choice [1-$bash_opt]: " choice
  if [ "$choice" = "1" ]; then
    prepare_scratch; run_agent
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

# What the launcher starts: a direct launch target, else the first-run MCP screen (once) and the menu.
menu_main() {
  # --- direct launch (launcher passes target from host cwd) ---
  case "${1:-}" in
    --exec)        shift   # passthrough: run the agent CLI with the given args and exit (no menu, no screen reset), guarded like a session
                   proxy_guard_preflight || exit 1
                   proxy_guard_watch_start
                   _rc=0; agent_run "$@" || _rc=$?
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

  # MCP onboarding: run once on first container start (after all functions are defined)
  if [ -f "$DEF/mcp.json" ] && [ ! -f "$MCP_CONF_FILE" ]; then
    mcp_onboarding
  fi

  if ! command -v fzf >/dev/null 2>&1; then
    show_numeric_menu
  else
    show_fzf_menu
  fi
}
