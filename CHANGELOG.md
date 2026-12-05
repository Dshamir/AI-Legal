# Changelog — Dshamir/AI-Legal (fork of open-legal-products/mike)

Upstream keeps its release notes on GitHub Releases. This file records only what the fork
adds on top of each upstream tag.

## [2.0.0-mercury.1] — 2026-12-05

Base: upstream **v2.0.0** (`cab1a40e`, released 2026-10-28), adopted wholesale (PR #1, U2).

### What's new
- `deploy/mercury/` deployment layer: second compose file, edge nginx, env minting with
  staging/production modes, bucket CORS, runbook (PR #2, U1).
- `ailegal.sh` rewritten as a thin wrapper: `up`, `smoke`, `accounts:create`, `mail`,
  `db:backup`, `mode`, `cutover` (PR #3, U5).
- Production cutover of ailegal.nexless.cloud from the v1 fork stack to v2 on 2026-12-05;
  both operator accounts recreated with unchanged passwords.

### What's next
- U3 (HOLD): re-port the v1 AI writing assistant onto v2 as its own PR.
- Hardening: rotate the internal Postgres / RustFS defaults; outbound SMTP for GoTrue.
- After PRs #1–#3 merge: fast-forward the main checkout, retire the worktree, repoint yulior.

### Known issues
- No model-provider key configured → chat needs `ANTHROPIC_API_KEY`/`GEMINI_API_KEY`/
  `OPENAI_API_KEY` in `.env` or a per-user key in Settings.
- No outbound SMTP: recovery mail stays in the internal Mailpit (`./ailegal.sh mail`).
- v1 `/pgadmin`, `/glitchtip`, `/rest` paths are gone; the Cloudflare Access app for them is stale.
- Live tree is not yet on `main` (see deploy record: "merged is not deployed").
- Upstream CI on the fork: `dependency-audit` fails on cross-spawn advisories published after the
  v2.0.0 tag (Windows-only); CodeQL reports 10 alerts in upstream files (inherited, B9).

### Best practices
- Operate only from the worktree's `./ailegal.sh`; never start the v1 compose project.
- Keep secrets in the gitignored `.env`; switch topology with `mode`, never by hand.
- `db:backup` before any `./ailegal.sh down -v` or upstream upgrade; upgrades = merge tag,
  `build`, `up` (db-init applies pending migrations).

## [v1 fork] — 2026-05-18 … 2026-05-25

65 commits on upstream PR #148: Docker first-boot fixes, GoTrue proxying, Prisma adapter,
security back-ports (#76 #79 #81 #111 #112 #145 #155 #157 #158), AI writing assistant,
`ailegal.sh` with dynamic ports. Deployed 2026-10-17 as `ailegal` on 8716; retired 2026-12-05.
Reachable at tag `rollback-pre-v2` (`cb3925de`).
