#!/usr/bin/env bash
# clodex credential helper — file-backed store for containers without an OS keyring.
# Protocol (clodex docs/credential-helpers.md): <helper> get|set|delete <service> <account>,
# no shell; set: credential on stdin, no stdout, exit 0; get: exact bytes out (no newline added),
# exit 2 = not found; delete: exit 0 / 2; anything else = failure. Output cap (1 MiB) and the
# 10 s timeout are enforced by clodex itself; stderr is drained and discarded by clodex.
# Storage: one 0600 file per service+account digest under ~/.clodex/credentials (dir 0700) —
# plain files on the user's own disk instead of a keyring. set writes to a temp file in the same
# directory and renames over the target, so concurrent server+CLI access never reads a torn value.
set -euo pipefail

umask 077

if [ "$#" -ne 3 ]; then
  echo "usage: $0 get|set|delete <service> <account>" >&2
  exit 1
fi

op="$1"
service="$2"
account="$3"

# One file per service+account pair, keyed by digest: account names are user-chosen
# ("--account work", clodex's "::credential::v1:<hash>" instance suffixes) and must never reach
# a filesystem path unchecked.
store="${CLODEX_HOME:-$HOME/.clodex}/credentials"
file="$store/$(printf '%s\n' "$service" "$account" | sha256sum | cut -d' ' -f1).cred"

case "$op" in
  get)
    [ -f "$file" ] || exit 2
    exec cat "$file"   # exact bytes out, nothing appended; exec so clodex's kill hits the reader
    ;;
  set)
    mkdir -p "$store"
    chmod 700 "$store"
    tmp="$(mktemp "$store/.tmp.XXXXXX")"
    cat > "$tmp"
    chmod 600 "$tmp"   # never briefly readable-by-group across the rename
    mv -f "$tmp" "$file"
    ;;
  delete)
    if [ -f "$file" ]; then rm -f "$file"; else exit 2; fi
    ;;
  *)
    echo "unknown operation: $op" >&2
    exit 1
    ;;
esac
