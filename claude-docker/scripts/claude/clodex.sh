#!/usr/bin/env bash
# clodex profile bootstrap (Dockerfile: scripts/claude/clodex.sh -> /usr/local/bin/clodex-start).
# Sourced by claude-launch when CLAUDE_PROFILE=clodex: starts the local clodex Anthropic-format
# gateway ("clodex server --endpoint", port 17645 is fixed) and points Claude Code at it. Every
# failure path is non-fatal — the menu must stay usable — so this is one always-0 function.
# Proxy vars stay intact (clodex honors them upstream; 127.0.0.1 is in the default NO_PROXY);
# credentials go through the file-based helper (container has no OS keyring); state persists
# on the host via the ${CLAUDE_HOME}:/home/node mount (~/.clodex).
set -euo pipefail

# Same pin as the Dockerfile bake; a matching runtime fallback avoids version drift.
CLODEX_NPM_VERSION="2.25.3"

# clodex's own readiness endpoint (src/server/router.ts): 200 {"ok":true} before auth.
# --noproxy '*': the probe must reach the loopback gateway even if NO_PROXY was misconfigured.
_clodex_gateway_health() {
  curl -s -o /dev/null -w '%{http_code}' --noproxy '*' --max-time 2 \
    http://127.0.0.1:17645/health 2>/dev/null
}

# Count providers / favorites the way clodex's needsFirstRunSetup does; 0 on any read failure.
_clodex_count() {  # $1=file, $2=jq filter
  if [ -f "$1" ] && [ -s "$1" ]; then
    jq "$2" "$1" 2>/dev/null || echo 0
  else
    echo 0
  fi
}

# Leave the user in an interactive shell inside the container to debug; 'exit' comes back here.
_clodex_debug_shell() {
  echo "==> Dropping into a debug shell (fix things, then type 'exit' to return) …" >&2
  bash -i || true
  echo "==> Debug shell closed — re-checking clodex state …" >&2
}

clodex_start() {
  # --- clodex on PATH — runtime fallback install, same prefix scheme as ensure-claude-cli.sh
  # (users pull prebuilt images from Docker Hub that may predate the build-time clodex install).
  # The helper export comes first: it is needed by the gateway AND by the first-run
  # "clodex providers auth chatgpt" the user runs from the bash menu option (exec bash inherits it).
  export CLODEX_CREDENTIAL_HELPER=/usr/local/bin/clodex-credential-helper
  export NPM_CONFIG_PREFIX="${NPM_CONFIG_PREFIX:-$HOME/.npm-global}"
  [ -d "$NPM_CONFIG_PREFIX" ] || mkdir -p "$NPM_CONFIG_PREFIX" 2>/dev/null || true
  export PATH="$NPM_CONFIG_PREFIX/bin${PATH:+:$PATH}"
  if ! command -v clodex >/dev/null 2>&1; then
    echo "==> Installing clodex ${CLODEX_NPM_VERSION} into $NPM_CONFIG_PREFIX …" >&2
    if ! npm install -g "@bman654/clodex@${CLODEX_NPM_VERSION}" >&2; then
      echo "  clodex install failed — pick 'bash in container' from the menu to investigate." >&2
      return 0
    fi
  fi

  # --- clodex state dir, resolved the way clodex resolves it (CLODEX_HOME override, else ~/.clodex)
  local clodex_dir="${CLODEX_HOME:-$HOME/.clodex}"

  # --- first-run / setup detection, mirroring clodex's needsFirstRunSetup (src/first-run.ts):
  # a provider means a non-empty providers.json; favorites live in config.json. clodex itself
  # refuses to start the gateway on either empty set, so run the missing setup step here —
  # automatically when a TTY is present (the interactive menu always has one), otherwise print
  # instructions and leave the menu usable.
  local n_providers n_favs
  n_providers=$(_clodex_count "$clodex_dir/providers.json" '.providers | length')

  if [ "$n_providers" -eq 0 ]; then
    if [ -t 0 ]; then
      echo "==> clodex: no OpenAI provider yet — running 'clodex providers auth chatgpt'" >&2
      echo "    (Sign in with ChatGPT: the browser opens on the HOST — the container uses host networking)" >&2
      clodex providers auth chatgpt || true
      n_providers=$(_clodex_count "$clodex_dir/providers.json" '.providers | length')
    fi
    if [ "$n_providers" -eq 0 ]; then
      if [ -t 0 ]; then
        cat >&2 <<'EOF'
  clodex: no OpenAI provider configured yet, so the gateway cannot start.

  In the shell below you can retry / debug:
      clodex providers auth chatgpt                      # retry (browser opens on the HOST)
      clodex providers auth chatgpt --new-registration   # remedy for repeated sign-in failures
      timeout 1 bash -c '</dev/tcp/127.0.0.1/1455' && echo "1455 BUSY" || echo "1455 free"
                                                         # is the OAuth callback port held?
EOF
        _clodex_debug_shell
        n_providers=$(_clodex_count "$clodex_dir/providers.json" '.providers | length')
      else
        echo "  clodex: no OpenAI provider configured yet — pick 'bash in container' and run 'clodex providers auth chatgpt' (browser opens on the HOST), then 'clodex models'." >&2
      fi
      if [ "$n_providers" -eq 0 ]; then
        [ -t 0 ] && echo "  Still no provider — pick 'bash in container' from the menu to try again later." >&2
        MENU_SUBTITLE="clodex: setup needed, see above"   # banner hint (the header box adapts to it)
        return 0
      fi
    fi
  fi

  n_favs=$(_clodex_count "$clodex_dir/config.json" '(.favoriteModels // []) | length')
  if [ "$n_favs" -eq 0 ]; then
    if [ -t 0 ]; then
      echo "==> clodex: no favorite models yet — running 'clodex models' (save at least one) …" >&2
      clodex models || true
      n_favs=$(_clodex_count "$clodex_dir/config.json" '(.favoriteModels // []) | length')
    fi
    if [ "$n_favs" -eq 0 ]; then
      if [ -t 0 ]; then
        echo "  clodex: a provider is configured but no favorite models are saved — the gateway would serve nothing." >&2
        _clodex_debug_shell
        n_favs=$(_clodex_count "$clodex_dir/config.json" '(.favoriteModels // []) | length')
      else
        echo "  clodex: a provider is configured but no favorite models are saved — pick 'bash in container' and run 'clodex models'." >&2
      fi
      if [ "$n_favs" -eq 0 ]; then
        [ -t 0 ] && echo "  Still no favorites — pick 'bash in container' from the menu to try again later." >&2
        MENU_SUBTITLE="clodex: setup needed, see above"
        return 0
      fi
    fi
  fi

  # --- start the gateway unless one is already listening on the fixed port
  # (a gateway started by an earlier launcher session keeps running: it is disowned).
  local code
  code="$(_clodex_gateway_health)" || code=000
  if [ "$code" != "200" ] && [ "$code" != "000" ]; then
    # Something answers on 17645 but it is not clodex (clodex /health is always 200).
    echo "  clodex: another HTTP service already occupies 127.0.0.1:17645 (health returned $code) — not starting." >&2
    echo "  The port is fixed for the clodex profile; stop that service and restart the launcher." >&2
    return 0
  fi
  if [ "$code" != "200" ]; then
    mkdir -p "$clodex_dir" 2>/dev/null || true
    echo "==> Starting clodex gateway: clodex server --endpoint --quick --providers favorites …" >&2
    nohup clodex server --endpoint --quick --providers favorites \
      >>"$clodex_dir/server.log" 2>&1 </dev/null &
    local gateway_pid=$!
    disown "$gateway_pid" 2>/dev/null || true

    # Wait up to ~30 s for /health to answer 200; bail out early if the process died.
    local dots=""
    local deadline=$((SECONDS + 30))
    while [ "$SECONDS" -lt "$deadline" ]; do
      code="$(_clodex_gateway_health)" || code=000
      if [ "$code" = "200" ]; then break; fi
      if ! kill -0 "$gateway_pid" 2>/dev/null; then code="dead"; break; fi
      dots="."
      printf '.' >&2
      sleep 1
    done
    if [ -n "$dots" ]; then echo "" >&2; fi

    if [ "$code" != "200" ]; then
      echo "  clodex gateway did not come up on 127.0.0.1:17645 (process died or /health stayed silent for 30 s)." >&2
      echo "  --- tail of $clodex_dir/server.log ---" >&2
      tail -n 20 "$clodex_dir/server.log" >&2 2>/dev/null || true
      echo "  --- end ---" >&2
      if [ -t 0 ]; then
        _clodex_debug_shell
        code="$(_clodex_gateway_health)" || code=000
      fi
      if [ "$code" != "200" ]; then
        echo "  Gateway still down — continuing without clodex: Claude will use your normal login." >&2
        MENU_SUBTITLE="clodex: setup needed, see above"
        return 0
      fi
      echo "  clodex gateway is healthy now — continuing." >&2
    fi
  fi

  # --- point Claude Code at the gateway. The URL and the dummy key are fixed by design:
  # local listen mode requires no auth, and Claude plan credentials must never ride along.
  export ANTHROPIC_BASE_URL="http://127.0.0.1:17645/anthropic"
  export ANTHROPIC_API_KEY="clodex-local"   # dummy — the gateway accepts any key in local mode
  unset CLAUDE_CODE_OAUTH_TOKEN ANTHROPIC_AUTH_TOKEN
  echo 'clodex gateway is up on 127.0.0.1:17645, serving profile "clodex" (OpenAI models via clodex).'
  return 0
}

# || true: a sourced failure under menu.sh's set -e would kill the menu; the function already
# reports everything itself and is written to always return 0.
clodex_start || true
