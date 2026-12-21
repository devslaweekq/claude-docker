#!/usr/bin/env bash
# Claude Code statusline: model | dir | git branch | context %
input=$(cat)

cwd=$(printf '%s' "$input" | jq -r '.workspace.current_dir // .cwd // empty' 2>/dev/null)
model=$(printf '%s' "$input" | jq -r '.model.display_name // empty' 2>/dev/null)

dir_name=$(basename "${cwd:-$PWD}")

branch=""
if [ -n "$cwd" ]; then
  branch=$(git -C "$cwd" branch --show-current 2>/dev/null)
fi

# % контекстного окна: из данных Claude Code, иначе из последнего usage в транскрипте
pct=$(printf '%s' "$input" | jq -r '.context_window.used_percentage // empty' 2>/dev/null)
if [ -z "$pct" ]; then
  tp=$(printf '%s' "$input" | jq -r '.transcript_path // empty' 2>/dev/null)
  if [ -n "$tp" ] && [ -f "$tp" ]; then
    pct=$(jq -r 'select(.message.usage != null) | .message.usage |
      (.input_tokens + (.cache_read_input_tokens // 0) + (.cache_creation_input_tokens // 0))' "$tp" 2>/dev/null \
      | tail -n 1 \
      | awk '{printf "%d", $1/2000}')
  fi
fi

reset=$'\033[0m'
dim=$'\033[90m'
cyan=$'\033[36m'
magenta=$'\033[35m'

if [ -z "$pct" ]; then
  pct_col=$dim
  pct_text="ctx n/a"
else
  pct_int=$(printf '%s' "$pct" | awk '{printf "%d", $1}')
  if [ "$pct_int" -ge 80 ]; then
    pct_col=$'\033[31m'
  elif [ "$pct_int" -ge 50 ]; then
    pct_col=$'\033[33m'
  else
    pct_col=$'\033[32m'
  fi
  pct_text="ctx ${pct_int}%"
fi

out=""
[ -n "$model" ] && out="${cyan}${model}${reset}"
[ -n "$dir_name" ] && out="${out}${dim} │ ${reset}${magenta}${dir_name}${reset}"
[ -n "$branch" ] && out="${out}${dim} │ ${reset}\033[33m${branch}${reset}"
out="${out}${dim} │ ${reset}${pct_col}${pct_text}${reset}"

printf '%b' "$out"
