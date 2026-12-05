# tools/wrangler: the locked wrangler toolchain (vendored copy)

A byte-for-byte copy of `tools/wrangler/` in the MortonApps monorepo (gregmortonapps/MortonApps,
fleet plan 17t-f4, 2026-12-05): `package.json`, `package-lock.json` and `wr.sh`. Keep them identical
to the monorepo's; re-lock THERE (its README has the cooldown steps), then copy the three files here.

    tools/wrangler/wr.sh --as <none|biz> -- <wrangler args>

- `--as none`: no Cloudflare credentials (`--version`, `deploy --dry-run`).
- `--as biz`: the business Cloudflare token (read by name from `~/.mortoncc-onboarding/credentials`,
  never sourced, never on a command line) and the business account id. Nothing else.

It hashes `package-lock.json`, installs that exact tree once into `~/.cache/mortonapps-wrangler/<hash>/`
with `npm ci --ignore-scripts` (shared with the monorepo while the locks match), and runs wrangler from an
empty environment with a throwaway HOME. No npx and no version override in any deploy path.
