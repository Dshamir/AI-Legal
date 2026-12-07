# Changelog — Dshamir/AI-Legal (fork of open-legal-products/mike)

Upstream keeps its release notes on GitHub Releases. This file records only what the fork
adds on top of each upstream tag.

## [2.1.0-mercury.1] — 2026-12-06

Base: **upstream v2.1.0** (43 commits over v2.0.0: chat-list performance migration, settings and onboarding UI, observability, one backend image for db-init, workflow-sync and backend). Fork PRs #17–#26; merge order #1 … #12, #14, #15, #16, #17, #18, #19, #20, #21, #22, #23, #24, #25, #26, #13. Live since 2026-12-06 21:34Z; chat answering since 23:22Z.

### What's new
- Upstream v2.1.0 adopted; fork dependency pins kept; images are fork-local (`mike-backend:mercury`, `mike-frontend:mercury`) and never pulled from upstream's registry (U6, PR #19).
- `smoke` runs unattended as a dedicated account whose password lives only in `.env.internal` (C4, PR #17).
- Nightly database backup at 03:30 local with a copy on a second disk, newest 7 kept (C5, PR #18).
- `db:restore` works on the Supabase image: `supabase_admin`, deferred foreign keys, empty-volume guard, error report (B15, PR #20).
- Presigned uploads work on non-default ports such as staging 8721 (B16, PR #21).
- The nightly checks the exact file it asked for, requires pg_dumpall's completion trailer, and prunes by the date in the name (C6, PR #22).
- Passwords and the service key no longer appear in process arguments (B17, PR #23).
- `db:restore` refuses when it cannot count users, fails on connection errors, and keeps the target's role passwords (B15 follow-up).
- Chat answers: the Anthropic key is set in `.env` and the backend loaded it at 23:22Z. A real chat through the public edge answered (A3).
- The edge passes Cloudflare's X-Forwarded-For through on every route instead of appending to it, so rate limits key on each client, including `/health` and `/healthz`, which shared one bucket before. `smoke` checks both limiters (B18 + roaster r7, PR #24).

- GoTrue limits sign-in, recovery, verification and OTP per client again: `GOTRUE_RATE_LIMIT_HEADER` was unset, which turned those limits off. The key is the edge's `X-Mike-Ratelimit-Key` (Cloudflare's client address, IPv6 cut to /64) (B19, PR #25).
- Settings → Mail: instance admins (`MIKE_ADMIN_EMAILS`) set the SMTP server at runtime; GoTrue sends through a relay in the backend, which falls back to Mailpit when nothing is saved (B5, PR #26).

### What's next
- Save the SMTP server in Settings → Mail and press Send test (the Admiral).
- F2: merge the stack, then move production to the main checkout.

### Known issues
- Only Anthropic models answer. The Gemini and OpenAI key lines are empty, so those models return a provider error.
- Staging leaves no state behind (`down -v` on its own project), so each rehearsal restores the latest dump.

### Best practices
- Rehearse every upstream upgrade on a staging project restored from the latest dump, then cut over.
- Recreate `edge` after changing `edge.conf`; a single-file bind mount keeps the old inode.

## [2.0.0-mercury.3] — 2026-12-06

Base unchanged (upstream v2.0.0). PRs #14–#16 on top of #12; merge order #1 … #12, #14, #15, #16, #13.

### What's new
- `ailegal.sh` is shellcheck-clean (C3, PR #14).
- Storage access key is 20 characters (`mike` + 16 random mixed-case); new `mint-env.sh rotate-storage` re-keys RustFS without touching Postgres; production re-keyed 2026-12-06 21:05Z (B14, PR #15).
- `db:backup` writes owner-only dumps into an owner-only `backups/` (B14, PR #15).
- word-addin dependency-audit leg: upstream's own cure ported unchanged, plus one new dev-only node-tar advisory allowlisted with upstream's exact scope; all four audit legs pass locally (B11, PR #16).
- The Cloudflare Access app for the retired v1 admin paths is gone; those paths answer 404 (E3).

### What's next
- A3: one model-provider key so chat answers (blocked: the key is not visible to the session).
- U6: upstream v2.1.0 is tagged; adopting it is a new adopt-cycle.
- B5: choose an outbound mail relay.

### Known issues
- Until A3, chat and drafting features return a provider error; documents, projects and upload work.
- No scheduled database backup; one manual dump is kept (`backups/`, 600).

### Best practices
- Rotate storage keys with `rotate-storage`, verify with smoke, then shred `.env.internal.old`.
- Never hand-edit the audit allowlist without an exact scope; copy the scope of an existing entry for the same package copy.

## [2.0.0-mercury.2] — 2026-12-05

Base unchanged (upstream v2.0.0). Fork-only hardening after the cutover (PRs #5–#9).

### What's new
- cross-spawn pinned ≥ 7.1.2 in all three workspaces; frontend DOMPurify 3.5.1, ws 8.23.1, decode-uri-component 0.5.1; the dependency-audit gate passes for backend and frontend (B4).
- Internal Postgres and RustFS credentials come from `.env`, not upstream defaults; first-boot
  `db-roles.sh`; `mint-env.sh rotate-internal` (B7).
- Edge `/healthz` proves edge + frontend + backend in one hop; yulior probes it (B8).
- `./ailegal.sh smoke` performs a full upload round-trip through the public edge (C1).
- 10 inherited CodeQL alerts dismissed on the fork with an audit comment (B9).
- One Postgres password per role (`PG_PASSWORD`, `PG_AUTH_PASSWORD`, `PG_AUTHENTICATOR_PASSWORD`); PostgREST's login role no longer shares the superuser secret (B12).
- Internal credentials move to `.env.internal`, interpolated by compose but never loaded into the app containers (B13).
- Smoke upload cleanup runs on every exit path and removes the upload session (C2).
- `ailegal.sh` is shellcheck-clean (C3, PR #14): no behaviour change.

### What's next
- U6: catch up to upstream main (734 commits past v2.0.0 at 2026-12-04; carries the cross-spawn
  bump natively and touches 4 of the 5 CodeQL-flagged files) — a separate decision.
- B5: outbound SMTP relay (🔒). U3: writing assistant re-port (HOLD).

### Known issues
- Four-minute outage 2026-12-05 01:50–01:54Z while rotating credentials (ALTER ROLE must run as
  `supabase_admin` before `up`); documented in the README and the deploy record.
- Chat is silent until a model-provider key is set (A3 🔒).
- The word-addin dependency-audit leg is red (31 dev-only advisories in Office add-in tooling, not deployed here) — B11.

### Best practices
- Rotate internal credentials in this order: `db:backup` → `rotate-internal` → ALTER ROLE as `supabase_admin` with psql variables → `up` → `smoke`.
- Run `./ailegal.sh smoke` with the smoke credentials after every `up`; it now covers uploads.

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
