#!/usr/bin/env bash
# Fail-closed proxy guard. Sourced by menu.sh (functions only — no `set` changes, nothing runs on source).
#
# Why: when HTTP_PROXY/HTTPS_PROXY are configured, the proxy is what keeps Claude's traffic off the host's
# direct (blockable) egress IP. If the proxy is down, or the proxy vars are incomplete, requests can go out
# directly and risk an account ban. So with a proxy configured we refuse to start claude, and kill a running
# one, instead of letting it carry on without the proxy. No proxy configured = direct mode, guard is a no-op.
#
# Env knobs (all optional, can live in .env):
#   PROXY_GUARD=off            disable the guard (off|0|false|no)
#   PROXY_GUARD_TARGET=host    host the preflight tunnels to through the proxy (default: api.anthropic.com)
#   PROXY_GUARD_INTERVAL=5     seconds between in-session proxy checks
#   PROXY_GUARD_FAILS=2        consecutive failed checks before the running session is killed

PG_WATCH_PID=""
PG_FLAG=""

_pg_err() { printf '\n  \033[1;31mProxy guard:\033[0m %s\n' "$*" >&2; }

_pg_disabled() {
  case "${PROXY_GUARD:-on}" in off | OFF | 0 | false | FALSE | no | NO) return 0 ;; esac
  return 1
}

# Unique non-empty proxy URLs from the four standard variables, one per line.
_pg_proxies() {
  local v
  for v in "${HTTPS_PROXY:-}" "${https_proxy:-}" "${HTTP_PROXY:-}" "${http_proxy:-}"; do
    [ -n "$v" ] && printf '%s\n' "$v"
  done | awk '!seen[$0]++'
}

# Guard applies only when at least one proxy variable is set and the guard is not switched off.
proxy_guard_active() {
  _pg_disabled && return 1
  [ -n "$(_pg_proxies)" ]
}

# "host port" from a proxy URL (scheme://[user:pass@]host[:port][/…]); handles [ipv6] and '@' in passwords.
_pg_hostport() {
  local url="$1" scheme="" u host port rest
  [[ "$url" == *://* ]] && scheme="${url%%://*}"
  u="${url#*://}"; u="${u##*@}"; u="${u%%/*}"
  if [[ "$u" == \[* ]]; then
    host="${u%%]*}"; host="${host#[}"; rest="${u#*]}"; port="${rest#:}"
  elif [[ "$u" == *:* ]]; then
    host="${u%:*}"; port="${u##*:}"
  else
    host="$u"; port=""
  fi
  if [ -z "$port" ]; then
    case "$scheme" in https) port=443 ;; socks* ) port=1080 ;; *) port=80 ;; esac
  fi
  printf '%s %s\n' "$host" "$port"
}

# Plain TCP connect, 5 s cap.
_pg_tcp() { timeout 5 bash -c 'exec 3<>"/dev/tcp/$0/$1"' "$1" "$2" 2>/dev/null; }

# Is $1 covered by a NO_PROXY entry (exact host, .suffix / *.suffix, or "*")?
_pg_no_proxy_covers() {
  local host="$1" e
  local IFS=','
  for e in ${NO_PROXY:-},${no_proxy:-}; do   # both spellings: tools differ in which they honor
    e="${e//[[:space:]]/}"; e="${e#\*}"; e="${e#.}"
    [ -z "$e" ] && continue
    [ "$e" = "*" ] && return 0
    [ "$host" = "$e" ] && return 0
    [[ "$host" == *".$e" ]] && return 0
  done
  return 1
}

# Pre-start check. Returns 0 = safe to start; non-zero after printing why not.
proxy_guard_preflight() {
  proxy_guard_active || return 0

  local target="${PROXY_GUARD_TARGET:-api.anthropic.com}" p host port code rc
  local https_p="${HTTPS_PROXY:-${https_proxy:-}}"

  if [ -z "$https_p" ]; then
    _pg_err "HTTP_PROXY is set but HTTPS_PROXY is not — Claude's HTTPS traffic would go out DIRECT."
    _pg_err "Set HTTPS_PROXY in .env (or remove HTTP_PROXY for direct mode). Not starting."
    return 1
  fi

  if _pg_no_proxy_covers "$target"; then
    _pg_err "NO_PROXY covers $target — Claude's traffic would bypass the proxy and go out DIRECT."
    _pg_err "Remove it from NO_PROXY/no_proxy in .env. Not starting."
    return 1
  fi

  while IFS= read -r p; do
    read -r host port < <(_pg_hostport "$p")
    if [ -z "$host" ] || ! _pg_tcp "$host" "$port"; then
      _pg_err "proxy $host:$port is unreachable — refusing to start without it (direct requests risk a ban)."
      _pg_err "Fix the proxy/network, or set PROXY_GUARD=off in .env to bypass this check."
      return 1
    fi
  done < <(_pg_proxies)

  # Real tunnel through the HTTPS proxy. Any HTTP status counts (401/404 are fine); only "no tunnel" fails.
  # -k: this probe sends no secrets, and a TLS-inspecting proxy's CA must not cause a false alarm.
  # Credentials go via env, not argv; --noproxy '' stops NO_PROXY from skipping the proxy for this probe.
  rc=0
  code="$(https_proxy="$https_p" HTTPS_PROXY="$https_p" curl -ks -o /dev/null -w '%{http_code}' \
            --noproxy '' --max-time 10 "https://$target/" 2>/dev/null)" || rc=$?
  if [ "$rc" -ne 0 ] || [ "${code:-000}" = "000" ]; then
    _pg_err "cannot reach $target through the proxy (curl exit $rc) — refusing to start."
    _pg_err "The proxy answers but does not tunnel to $target. Fix it, or set PROXY_GUARD=off to bypass."
    return 1
  fi
  return 0
}

# PIDs whose parent is $1, skipping $2 (pure /proc: the image has no procps).
_pg_children_of() {
  local ppid="$1" skip="$2" d pid rest
  for d in /proc/[0-9]*; do
    pid="${d#/proc/}"
    [ "$pid" = "$skip" ] && continue
    rest="$(cat "$d/stat" 2>/dev/null)" || continue
    rest="${rest##*) }"
    set -- $rest
    [ "${2:-}" = "$ppid" ] && printf '%s\n' "$pid"
  done
}

# Start the in-session watcher: if the proxy stops accepting connections, kill the running claude
# (this shell's child) and leave the reason in a flag file for proxy_guard_report.
proxy_guard_watch_start() {
  PG_WATCH_PID=""; PG_FLAG=""
  proxy_guard_active || return 0

  local interval="${PROXY_GUARD_INTERVAL:-5}" max_fails="${PROXY_GUARD_FAILS:-2}"
  PG_FLAG="$(mktemp)"
  local main_pid=$$ flag="$PG_FLAG"

  (
    fails=0
    self=$BASHPID   # expand before any process substitution (it would see the substitution's own PID)
    while sleep "$interval"; do
      bad=""
      while IFS= read -r p; do
        read -r host port < <(_pg_hostport "$p")
        _pg_tcp "$host" "$port" || bad="$host:$port"
      done < <(_pg_proxies)
      if [ -n "$bad" ]; then fails=$((fails + 1)); else fails=0; fi
      if [ "$fails" -ge "$max_fails" ]; then
        printf 'proxy %s stopped responding — session killed so requests cannot go out directly.\n' "$bad" > "$flag"
        mapfile -t victims < <(_pg_children_of "$main_pid" "$self")
        [ ${#victims[@]} -gt 0 ] && kill -TERM "${victims[@]}" 2>/dev/null
        sleep 3
        [ ${#victims[@]} -gt 0 ] && kill -KILL "${victims[@]}" 2>/dev/null
        exit 0
      fi
    done
  ) &
  PG_WATCH_PID=$!
  disown "$PG_WATCH_PID" 2>/dev/null || true
}

proxy_guard_watch_stop() {
  [ -n "$PG_WATCH_PID" ] && kill "$PG_WATCH_PID" 2>/dev/null
  PG_WATCH_PID=""
  return 0
}

# 0 = the watcher killed the session (reason printed); 1 = it did not trip.
proxy_guard_report() {
  local tripped=1
  if [ -n "$PG_FLAG" ] && [ -s "$PG_FLAG" ]; then
    _pg_err "$(cat "$PG_FLAG")"
    _pg_err "Restore the proxy and start again. (PROXY_GUARD=off in .env disables this check.)"
    tripped=0
  fi
  [ -n "$PG_FLAG" ] && rm -f "$PG_FLAG"
  PG_FLAG=""
  return "$tripped"
}
