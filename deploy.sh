#!/usr/bin/env bash
# =============================================================================
# deploy.sh — vyber.mortonapps.com — THE ONLY SUPPORTED WAY TO DEPLOY THIS SITE.
#
# The site is the BUSINESS-account Worker `vyber-website` (static assets from
# web/; config in site-worker/). It moved off the personal account's Pages
# project `vyber` with the mortonapps.com zone move (2026-09-29).
#
#   1. Stamps a fresh ?v=<UTC-timestamp> onto EVERY local css/js reference
#      across every .html page under web/ (strips any prior ?v first).
#   2. Commits, rebases on origin/main.
#   3. Deploys the Worker with a PINNED wrangler and the BUSINESS token read BY
#      NAME from ~/.mortoncc-onboarding/credentials. ⛔ Never the ambient
#      CLOUDFLARE_API_TOKEN: ~/.bashrc exports the PERSONAL token into every
#      shell (memory: feedback_cf_account_isolation).
#   4. Pushes to origin/main for source history. Until the zone cutover the
#      push ALSO rebuilds the old personal Pages project (still live then), so
#      both copies stay identical; after the cutover its git builds are
#      switched off and the push is history only.
# A failed deploy stops before the push.
#
# This repo also holds the desktop app source, so the commit may include app
# changes. Only web/ is published. The app's backend (telemetry, stats,
# downloads, issues) is a different Worker, `vyber-proxy`, in cloudflare-worker/
# (deploy command in its wrangler.toml).
# wrangler: the locked toolchain in tools/wrangler/ (see its README).
# =============================================================================
set -euo pipefail
cd "$(dirname "$0")"
ROOT="web"
# ⛔ LOCKED WRANGLER (fleet plan 17t-f4, 2026-12-05): wrangler runs only through
# tools/wrangler/wr.sh (version from its package-lock.json, npm ci --ignore-scripts,
# empty environment plus the business token and account id; the credentials file is
# never sourced and the token never sits on a command line). No npx, no override.
WR="$(pwd)/tools/wrangler/wr.sh"
CRED="$HOME/.mortoncc-onboarding/credentials"
# Fail before anything is committed if the token line is missing (wr.sh reads the value).
grep -qE '^(export +)?CLOUDFLARE_API_TOKEN=' "$CRED" 2>/dev/null || { echo "✗ no CLOUDFLARE_API_TOKEN line in $CRED (the business token)"; exit 1; }
V="$(date -u +%Y%m%d%H%M%S)"

STAMP_ROOT="$ROOT" STAMP_V="$V" node <<'NODE'
const fs = require('fs'), path = require('path');
const root = process.env.STAMP_ROOT, V = process.env.STAMP_V;
function walk(d){let o=[];for(const e of fs.readdirSync(d,{withFileTypes:true})){const p=path.join(d,e.name);if(e.isDirectory()){if(e.name==='node_modules'||e.name==='.git')continue;o=o.concat(walk(p));}else if(e.name.endsWith('.html'))o.push(p);}return o;}
const re = /(\b(?:href|src)=")((?!https?:\/\/|\/\/)[^"?]+?\.(?:css|js))(?:\?[^"]*)?(")/g;
let n = 0;
for (const f of walk(root)) {
  const s = fs.readFileSync(f, 'utf8');
  const t = s.replace(re, (m, a, p, b) => `${a}${p}?v=${V}${b}`);
  if (t !== s) { fs.writeFileSync(f, t); n++; }
}
console.log('stamped ' + n + ' html file(s) with ?v=' + V);
NODE

# Credential check (2026-11-18): nothing that looks like a live token or private
# key ships. GitHub, AWS, Square, Stripe, Slack and Telegram token shapes plus
# PEM private keys. Prints file names only, never the match. Public-by-design
# keys (IndexNow, Web3Forms, the stats keys) don't match these shapes.
SECRET_RE='github_pat_[A-Za-z0-9_]{60,}|gh[pousr]_[A-Za-z0-9]{36,}|AKIA[0-9A-Z]{16}|EAAA[A-Za-z0-9_-]{40,}|sk_live_[A-Za-z0-9]{20,}|xox[baprs]-[A-Za-z0-9-]{10,}|-----BEGIN [A-Z ]*PRIVATE KEY-----|[0-9]{8,10}:AA[A-Za-z0-9_-]{33}'
LEAKS=$(grep -rIlE "$SECRET_RE" "$ROOT" || true)
if [ -n "$LEAKS" ]; then
  echo "✗ Deploy stopped: these files look like they hold a credential (token or private key). Everything in $ROOT/ is uploaded, tracked or not." >&2
  echo "$LEAKS" >&2
  exit 1
fi
git add -A -- "$ROOT"   # stage only the deployed site (MCC sibling fix 2026-10-06; never a bare add-all)
OTHER=$(git status --porcelain | grep -v "^.. $ROOT/" || true)
[ -n "$OTHER" ] && { echo "Not committed (outside $ROOT/, review by hand):"; echo "$OTHER"; }
if git diff --cached --quiet; then
  echo "No source changes; redeploying the current tree."
else
  git commit -q -m "deploy: stamp assets ?v=${V}"
fi
git pull --rebase --autostash origin main >/dev/null 2>&1 || true

( cd site-worker && "$WR" --as biz -- deploy --env-file /dev/null )

git push origin main
echo "✓ vyber.mortonapps.com deployed to Worker vyber-website (business) and pushed (assets ?v=${V})."
