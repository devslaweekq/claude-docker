#!/usr/bin/env bash
# Fail-closed proxy guard. Sourced by menu.sh (functions only — no `set` changes, nothing runs on source).
#
# Why: when HTTP_PROXY/HTTPS_PROXY are configured, the proxy is what keeps the agent's traffic off the host's
# direct (blockable) egress IP. If the proxy is down, or the proxy vars are incomplete, requests can go out
# directly and risk an account ban. So with a proxy configured we refuse to start the agent, and kill a running
# one, instead of letting it carry on without the proxy. No proxy configured = direct mode, guard is a no-op.
#
# Agent knobs — set by the agent's own menu.sh before sourcing this file (see scripts/claude/menu.sh):
#   AGENT_NAME          the agent, as the messages below name it ("Claude")
#   AGENT_API_HOST      the agent's own API host, the default target (api.anthropic.com)
#   AGENT_API_DOMAIN    a base-URL host under it counts as the agent's own API (anthropic.com)
#   AGENT_BASE_URL_VAR  env var holding the agent's custom endpoint (ANTHROPIC_BASE_URL)
#   AGENT_PROFILE_VAR   env var holding the active profile — message prefix only (CLAUDE_PROFILE)
#
# Env knobs (all optional, can live in .env):
#   PROXY_GUARD=off            disable the guard (off|0|false|no)
#   PROXY_GUARD_TARGET=host    host the preflight tunnels to through the proxy (default: AGENT_API_HOST).
#                              Wins over the agent's base-URL env (e.g. api.openai.com behind a local LiteLLM router).
#   PROXY_GUARD_INTERVAL=5     seconds between in-session proxy checks
#   PROXY_GUARD_FAILS=2        consecutive failed checks before the running session is killed
#
# Target resolution (profile/URL aware; see _pg_resolve_target):
#   PROXY_GUARD_TARGET set                                  -> that host is guarded (active)
#   no base URL, or a host under the agent's own domain     -> the agent's API host (default scenario)
#   base-URL host is loopback / NO_PROXY-covered            -> the agent bypasses the proxy by design: guard inactive
#   base-URL host is external                               -> that host is guarded
# The profile env (AGENT_PROFILE_VAR, exported by the launcher for --profile) only changes the message prefix.

PG_WATCH_PID=""
PG_FLAG=""
PG_TARGET=""

_pg_err() {
  local tag="Proxy guard"
  [ -n "${!AGENT_PROFILE_VAR:-}" ] && tag="Proxy guard [profile ${!AGENT_PROFILE_VAR}]"
  printf '\n  \033[1;31m%s:\033[0m %s\n' "$tag" "$*" >&2
}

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

# Guard applies only when at least one proxy variable is set, the guard is not switched off and there is
# something to guard (see _pg_resolve_target). Sets PG_TARGET as a side effect (call it unsubshelled).
proxy_guard_active() {
  PG_TARGET=""
  _pg_disabled && return 1
  [ -n "$(_pg_proxies)" ] || return 1
  _pg_resolve_target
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

# Is $1 covered by a NO_PROXY entry (exact host, .suffix / *.suffix, "*", or an IPv4 CIDR for IPv4 hosts)?
_pg_no_proxy_covers() {
  local host="$1" e entries
  # both spellings: tools differ in which they honor. read -a (not an unquoted expansion) so a bare "*" is not glob-expanded.
  IFS="," read -ra entries <<< "${NO_PROXY:-},${no_proxy:-}"
  for e in "${entries[@]}"; do
    e="${e//[[:space:]]/}"
    [ "$e" = "*" ] && return 0   # bare "*" = everything bypasses the proxy (must be checked before stripping the star)
    e="${e#\*}"; e="${e#.}"
    [ -z "$e" ] && continue
    [ "$host" = "$e" ] && return 0
    [[ "$host" == *".$e" ]] && return 0
  done
  _pg_no_proxy_cidr_covers "$host" && return 0   # plain IPv4 inside an a.b.c.d/len entry
  return 1
}

# Host of a URL (scheme://[user[:pass]@]host[:port][/…]), lowercased; handles [ipv6] and '@' in passwords.
_pg_url_host() {
  local u="${1#*://}" host
  u="${u##*@}"; u="${u%%/*}"
  if [[ "$u" == \[* ]]; then host="${u%%]*}"; host="${host#[}"; else host="${u%%:*}"; fi
  printf '%s\n' "${host,,}"
}

# Dotted IPv4 -> 32-bit integer on stdout; non-zero if $1 is not a valid IPv4 address.
_pg_ip4_int() {
  local a b c d
  [[ "$1" =~ ^([0-9]{1,3})\.([0-9]{1,3})\.([0-9]{1,3})\.([0-9]{1,3})$ ]] || return 1
  a=$((10#${BASH_REMATCH[1]})); b=$((10#${BASH_REMATCH[2]})); c=$((10#${BASH_REMATCH[3]})); d=$((10#${BASH_REMATCH[4]}))
  [ "$a" -le 255 ] && [ "$b" -le 255 ] && [ "$c" -le 255 ] && [ "$d" -le 255 ] || return 1
  printf '%s\n' "$(( (a << 24) | (b << 16) | (c << 8) | d ))"
}

# Is IPv4 $1 inside any a.b.c.d/len entry of NO_PROXY/no_proxy?
_pg_no_proxy_cidr_covers() {
  local n e net len nn mask list="${NO_PROXY:-},${no_proxy:-}"
  n="$(_pg_ip4_int "$1")" || return 1
  local IFS=','
  for e in $list; do
    e="${e//[[:space:]]/}"
    [[ "$e" == */* ]] || continue
    net="${e%%/*}"; len="${e##*/}"
    [[ "$len" =~ ^[0-9]+$ ]] && [ "$len" -le 32 ] || continue
    nn="$(_pg_ip4_int "$net")" || continue
    mask=$(( len == 0 ? 0 : (0xFFFFFFFF << (32 - len)) & 0xFFFFFFFF ))
    [ $((n & mask)) -eq $((nn & mask)) ] && return 0
  done
  return 1
}

# Loopback / localhost: traffic to it never leaves the machine.
_pg_is_loopback() {
  case "$1" in localhost | *.localhost | ::1 | 0.0.0.0 | 127.*) return 0 ;; esac
  return 1
}

# Decide what the guard protects; sets PG_TARGET. Returns 1 when the agent's own traffic never uses the proxy
# (local / NO_PROXY-covered base URL and no explicit PROXY_GUARD_TARGET): nothing to guard.
_pg_resolve_target() {
  PG_TARGET="$AGENT_API_HOST"
  if [ -n "${PROXY_GUARD_TARGET:-}" ]; then PG_TARGET="$PROXY_GUARD_TARGET"; return 0; fi
  [ -n "${!AGENT_BASE_URL_VAR:-}" ] || return 0
  local h
  h="$(_pg_url_host "${!AGENT_BASE_URL_VAR}")"
  [ -n "$h" ] || return 0
  case "$h" in "$AGENT_API_DOMAIN" | *."$AGENT_API_DOMAIN") return 0 ;; esac
  _pg_is_loopback "$h" && return 1
  _pg_no_proxy_covers "$h" && return 1
  PG_TARGET="$h"
  return 0
}

# Pre-start check. Returns 0 = safe to start; non-zero after printing why not.
proxy_guard_preflight() {
  proxy_guard_active || return 0

  local target="$PG_TARGET" p host port code rc via=""
  [ "$target" != "$AGENT_API_HOST" ] && via=" (needed to reach $target)"
  local https_p="${HTTPS_PROXY:-${https_proxy:-}}"

  if [ -z "$https_p" ]; then
    _pg_err "HTTP_PROXY is set but HTTPS_PROXY is not — ${AGENT_NAME}'s HTTPS traffic would go out DIRECT."
    _pg_err "Set HTTPS_PROXY in .env (or remove HTTP_PROXY for direct mode). Not starting."
    return 1
  fi

  if _pg_no_proxy_covers "$target"; then
    _pg_err "NO_PROXY covers $target — ${AGENT_NAME}'s traffic would bypass the proxy and go out DIRECT."
    _pg_err "Remove it from NO_PROXY/no_proxy in .env. Not starting."
    return 1
  fi

  while IFS= read -r p; do
    read -r host port < <(_pg_hostport "$p")
    if [ -z "$host" ] || ! _pg_tcp "$host" "$port"; then
      _pg_err "proxy $host:$port is unreachable$via — refusing to start without it (direct requests risk a ban)."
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

# Start the in-session watcher: if the proxy stops accepting connections, kill the running agent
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
