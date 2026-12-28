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
  # refuses to start the gateway on either empty set, so check both instead of waiting it out.
  local n_providers=0 n_favs=0
  if [ -f "$clodex_dir/providers.json" ]; then
    n_providers="$(jq '.providers | length' "$clodex_dir/providers.json" 2>/dev/null)" || n_providers=0
  fi
  if [ -f "$clodex_dir/config.json" ]; then
    n_favs="$(jq '(.favoriteModels // []) | length' "$clodex_dir/config.json" 2>/dev/null)" || n_favs=0
  fi

  if [ "$n_providers" -eq 0 ]; then
    cat >&2 <<'EOF'
  clodex: no OpenAI provider configured yet, so the gateway cannot start.

  Pick "bash in container" below and run:
      clodex providers auth chatgpt   # sign in with your ChatGPT plan (browser opens on the
                                      # HOST — the container uses host networking)
      clodex models                   # pick and save your favorite models
  Then exit and start the launcher again.
EOF
    MENU_SUBTITLE="clodex: setup needed, see above"   # banner hint (menu box allows 31 chars)
    return 0
  fi

  if [ "$n_favs" -eq 0 ]; then
    echo "  clodex: a provider is configured but no favorite models are saved — the gateway would serve nothing." >&2
    echo "  Pick 'bash in container' and run: clodex models   # then restart the launcher." >&2
    MENU_SUBTITLE="clodex: setup needed, see above"
    return 0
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
      echo "  Continuing without clodex: pick 'bash in container' to debug; Claude will use your normal login." >&2
      return 0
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
