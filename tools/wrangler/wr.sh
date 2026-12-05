#!/usr/bin/env bash
# =============================================================================
# wr.sh: the ONE way a MortonApps script runs wrangler (locked toolchain).
#
#   tools/wrangler/wr.sh --as <none|biz> -- <wrangler args...>
#
#   --as none   no Cloudflare credentials at all (local builds, dry runs, --version).
#   --as biz    the business Cloudflare token + account id, nothing else.
#
# WHY (VL security review 17a8 P2-M1, fleet plan 17t-f4): `npx wrangler@x` resolves a
# fresh, UNLOCKED dependency tree, and that tree runs as the deploy user with the home
# directory in reach. Here wrangler comes from the committed package-lock.json, installed
# with `npm ci --ignore-scripts`, and runs with an EMPTY environment and a throwaway HOME.
#
# Rules this file keeps (ops/check-locked-wrangler.mjs enforces the last one):
#  - The version is whatever tools/wrangler/package-lock.json says. No environment variable
#    or argument chooses the version, the package or the path.
#  - The credentials file is NEVER sourced. The one token is read by NAME, held in a shell
#    variable and handed to wrangler through a pipe (fd 3): never on any command line, so it
#    never shows in /proc/<pid>/cmdline.
#  - The install step runs with no secrets in its environment.
#  - The child's environment is exactly: PATH, HOME (a fresh temp dir), TMPDIR, TERM,
#    WRANGLER_SEND_METRICS and, for --as biz only, CLOUDFLARE_API_TOKEN and
#    CLOUDFLARE_ACCOUNT_ID (plus the _/PWD/SHLVL bash adds itself).
# =============================================================================
set -euo pipefail

CF_ACCOUNT_ID=2188c49e0e996a3542239668d9fcc8e7
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
LOCK="$HERE/package-lock.json"
PKG="$HERE/package.json"

die() { echo "wr.sh: $*" >&2; exit 2; }

# --- arguments: --as <none|biz> -- <wrangler args> ----------------------------
[ "${1:-}" = "--as" ] || die "usage: wr.sh --as <none|biz> -- <wrangler args>"
AS="${2:-}"
case "$AS" in none|biz) ;; *) die "--as must be none or biz (got '$AS')";; esac
[ "${3:-}" = "--" ] || die "usage: wr.sh --as <none|biz> -- <wrangler args>"
shift 3

[ -f "$LOCK" ] && [ -f "$PKG" ] || die "tools/wrangler/package.json or package-lock.json is missing"
NODE_BIN="$(command -v node || true)"
[ -n "$NODE_BIN" ] || die "node was not found on PATH"
NODE_DIR="$(cd "$(dirname "$NODE_BIN")" && pwd -P)"
CLEAN_PATH="$NODE_DIR:/usr/bin:/bin"
[ -n "${HOME:-}" ] || die "HOME is not set"

# --- the store: one folder per lockfile hash ----------------------------------
SHA="$(sha256sum "$LOCK" | cut -d' ' -f1)"
STORE="$HOME/.cache/mortonapps-wrangler/$SHA"
JS_ENTRY="$STORE/node_modules/wrangler/bin/wrangler.js"

installed() { [ -f "$STORE/.ok" ] && [ -f "$JS_ENTRY" ]; }

# Everything this script creates is removed on any exit.
LOCKDIR=""; RUN_HOME=""
cleanup() { if [ -n "$LOCKDIR" ]; then rm -rf "$LOCKDIR"; fi; if [ -n "$RUN_HOME" ]; then rm -rf "$RUN_HOME"; fi; }
trap cleanup EXIT

install_store() {
  local lockdir="$STORE.lock" waited=0 pid
  NPM_BIN="$(command -v npm || true)"
  [ -n "$NPM_BIN" ] || die "npm was not found on PATH (needed once, to install the locked wrangler)"
  mkdir -p "$(dirname "$STORE")"
  # A mkdir lock, so two concurrent deploys do not race one install. A lock whose owner is
  # gone is taken over.
  until mkdir "$lockdir" 2>/dev/null; do
    pid="$(cat "$lockdir/pid" 2>/dev/null || true)"
    if [ -n "$pid" ] && ! kill -0 "$pid" 2>/dev/null; then rm -rf "$lockdir"; continue; fi
    [ "$waited" -lt 300 ] || die "timed out waiting for another install ($lockdir)"
    sleep 1; waited=$((waited + 1))
  done
  LOCKDIR="$lockdir"
  echo "$$" > "$lockdir/pid"
  if installed; then return 0; fi          # the other process finished while we waited
  echo "wr.sh: installing the locked wrangler ($SHA) ..." >&2
  rm -rf "$STORE"
  mkdir -p "$STORE"
  cp "$PKG" "$STORE/package.json"
  cp "$LOCK" "$STORE/package-lock.json"
  # No secrets here: an empty environment plus the basics. --ignore-scripts: esbuild and
  # workerd ship their binaries as optional platform packages, so no install script is needed.
  ( cd "$STORE" && env -i PATH="$CLEAN_PATH" HOME="$STORE" TMPDIR="${TMPDIR:-/tmp}" TERM=dumb \
      npm_config_cache="$STORE/.npm-cache" \
      "$NPM_BIN" ci --ignore-scripts --no-audit --no-fund >&2 ) \
    || die "npm ci failed (nothing was run)"
  [ -f "$JS_ENTRY" ] || die "npm ci finished but $JS_ENTRY is missing"
  : > "$STORE/.ok"                         # the marker is written last
  rm -rf "$lockdir"; LOCKDIR=""
}

if ! installed; then install_store; fi

# --- the token (biz only): read by name, never sourced, never on a command line ---
TOKEN=""
if [ "$AS" = "biz" ]; then
  CREDS_FILE="$HOME/.mortoncc-onboarding/credentials"
  TOKEN="$(grep -E '^(export +)?CLOUDFLARE_API_TOKEN=' "$CREDS_FILE" 2>/dev/null | head -1 | cut -d= -f2- || true)"
  TOKEN="${TOKEN%\"}"; TOKEN="${TOKEN#\"}"; TOKEN="${TOKEN%\'}"; TOKEN="${TOKEN#\'}"
  [ -n "$TOKEN" ] || die "CLOUDFLARE_API_TOKEN not found in $CREDS_FILE"
fi

# --- run -----------------------------------------------------------------------
RUN_HOME="$(mktemp -d)"
rc=0
if [ "$AS" = "none" ]; then
  env -i PATH="$CLEAN_PATH" HOME="$RUN_HOME" TMPDIR="$RUN_HOME" TERM=dumb WRANGLER_SEND_METRICS=false \
    "$NODE_BIN" "$JS_ENTRY" "$@" || rc=$?
else
  # The token rides a pipe on fd 3 into a fresh bash that has an empty environment; that bash
  # exports it, closes fd 3 and execs node. printf is a builtin, so no process ever has the
  # token in its argv.
  env -i PATH="$CLEAN_PATH" HOME="$RUN_HOME" TMPDIR="$RUN_HOME" TERM=dumb WRANGLER_SEND_METRICS=false \
    CLOUDFLARE_ACCOUNT_ID="$CF_ACCOUNT_ID" \
    "$(command -v bash)" --noprofile --norc -c \
      'IFS= read -r CLOUDFLARE_API_TOKEN <&3; export CLOUDFLARE_API_TOKEN; exec 3<&-; exec "$@"' \
      wr-launch "$NODE_BIN" "$JS_ENTRY" "$@" 3< <(printf '%s\n' "$TOKEN") || rc=$?
fi
exit "$rc"
