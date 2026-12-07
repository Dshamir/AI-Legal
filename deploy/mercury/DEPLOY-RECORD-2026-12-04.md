# Deploy record — Mike v2 cutover on MERCURY · 2026-12-04/05

## Live versus merged

| | Live (serving ailegal.nexless.cloud) | Merged to `main` |
|---|---|---|
| Code | branch `fix/c2-smoke-cleanup` @ `ed13d4c2` (= upstream **v2.0.0** + deploy layer + wrapper + B4 B7 B8 C1 B12 B13 C2) — backend image from `923dc253`, frontend image from `a89e48ce` | `cb3925de` — the v1 fork tree (2026-05-25) |
| Stack | compose project `ailegalv2`, worktree `/mnt/mercury/Software-DEV/AI-Legal.upstream-merge` | n/a |
| Since | 2026-12-05 00:05Z (cutover) · 01:54Z (B4/B7/B8 redeploy) · 02:10Z (frontend B4 follow-up) | — |

**Merged is not deployed, and here deployed is not merged.** PRs #1 → #13 on
Dshamir/AI-Legal carry the live tree, stacked in order; until they merge, the main checkout stays
the v1 tree and must not be started.

## Production write log (each with its undo)

| # | Write | When (UTC) | Undo |
|---|---|---|---|
| PW1 | Built images `mike-backend:local`, `ailegalv2-frontend` from `a6e76c99` | 12-04 23:5x | `docker image rm` — no runtime effect |
| PW2 | Created compose project `ailegalv2` + volumes `ailegalv2_{db_data,storage_data,redis_data}` (staging topology, 127.0.0.1:8721) | 12-05 00:01 | `./ailegal.sh down -v` |
| PW3 | Created auth users dshamir@blucap.ca, dshamir@nexless.io in v2 (passwords unchanged from 2026-12-03) | 12-05 00:04 | GoTrue admin DELETE via gateway (`accounts:*` helper pattern) |
| PW4 | pg_dumpall of v1 → `AI-Legal/.private-notes/v1-backup/ailegal-v1-20261205T000430Z.sql.gz` (14 KB) | 12-05 00:04 | delete file |
| PW5 | **Cutover**: `docker stop ailegal-nginx-1`; `.env` → production; `ailegalv2` recreated on 127.0.0.1:8716 | 12-05 00:05 | `./ailegal.sh down && docker start ailegal-nginx-1` (v1 back on 8716) |
| PW6 | yulior `projects` row 43 (`ailegal`): path → worktree, start/stop → `./ailegal.sh up|down` | 12-05 00:06 | restore `ngrok-master/yulior.db.bak-ailegalv2-20261204-190649` |
| PW7 | `docker compose -p ailegal stop` — remaining 11 v1 containers stopped, volumes kept | 12-05 00:07 | `docker compose -p ailegal start` (after `./ailegal.sh down`) |
| PW8 | Rebuilt images from `923dc253` (B4 cross-spawn pin) | 12-05 01:3x | previous images remain as dangling layers; `./ailegal.sh build` from `a24e1b4f` |
| PW9 | `./ailegal.sh db:backup` → `backups/mike-v2-20261205T015021Z.sql.gz` (436 KB) | 12-05 01:50 | delete file |
| PW10 | **B7 rotation**: `.env` += PG_PASSWORD/STORAGE_*; ALTER ROLE postgres, supabase_auth_admin, authenticator (as `supabase_admin`); stack recreated with new creds and new images | 12-05 01:50–01:54 | ALTER ROLE back to `postgres`, revert the 3 `.env` lines, `up` |
| PW11 | Edge recreated with `/healthz` (B8) and Connection map | 12-05 01:54 | previous edge.conf in git (`3a2d7956`) |
| PW12 | yulior row 43 `health_url` → `/healthz` | 12-05 01:56 | restore `ngrok-master/yulior.db.bak-ailegalhealthz-20261204-205605` |
| PW13 | 10 CodeQL alerts on the fork dismissed "won't fix: inherited from upstream v2.0.0" (B9) | 12-05 02:0x | reopen via the code-scanning API |
| PW14 | Frontend image rebuilt from `a89e48ce` (DOMPurify 3.5.1, ws 8.23.1) and recreated; edge untouched | 12-05 02:10 | `./ailegal.sh build frontend` from `923dc253`, `up` |
| PW15 | Stacked branches b4→b7→b8→c1→record rebased and force-pushed (lease on the previous remote shas) | 12-05 02:0x | previous heads 923dc253 b01293ad a3d3f0cf 4731ff8b 93e2ec81 |
| PW16 | `./ailegal.sh db:backup` → `backups/mike-v2-20261205T032204Z.sql.gz` (440 KB) | 12-05 03:22 | delete file |
| PW17 | **B12/B13**: PG_*/STORAGE_* moved from `.env` to `.env.internal`; two new role passwords minted; ALTER ROLE supabase_auth_admin, authenticator (as `supabase_admin`, psql variables); stack recreated (db env changed → db restarted). /healthz back in 19 s, no auth failures logged | 12-05 03:22:05–03:22:24 | ALTER both roles back to PG_PASSWORD; merge the two files back into `.env`; `up` |
| PW18 | `docker image prune -f`: 94 dangling images removed; disk 85 % → 81 % | 12-05 03:2x | none (build caches regenerate on next `build`) |

### Incident 2026-12-05 01:50–01:54Z — four-minute outage during B7

`up` ran before the role passwords had actually changed: the first ALTER ROLE was issued as
`postgres`, which in the Supabase image is **not** a superuser ("Only superusers can alter
privileged roles"), so auth and rest restart-looped on the new password and the gateway, backend
and edge never came up. Redoing the ALTER as `supabase_admin` and a second `up` restored service
at 01:54Z. Cure recorded in the README (alter first, as `supabase_admin`, then `up`) and in
`db-roles.sh` for fresh volumes. Smoke 13/13 afterwards, upload leg included.

### Roaster (independent agent, read-only) — 02:0xZ

10 claims: 9 HELD, 1 refuted on query shape and then confirmed (dismissed CodeQL alerts live on the PR ref: `?pr=1&state=dismissed` → 10). Refuted on substance: "audit gate passes" — the gate reads the live advisory feed and three newer frontend advisories had appeared; cured in `a89e48ce` (frontend gate exit 0). Risks raised and their disposition: SQL splicing in `db-roles.sh` → fixed (`:'pw'`, `e303eabf`); one password for three roles → B12; backend inherits PG_PASSWORD via upstream `env_file` → B13; smoke cleanup skipped on failure path → C2; word-addin gate red (dev-only, not deployed) → B11.

### Roaster round 3 (independent, read-only) — 03:3xZ

14 claims, 14 HELD. Two verification caveats it caught in my own recipe: loopback inside the db
container is `trust` in pg_hba, so password tests must use the container IP (done: each role logs
in only with its own password; the old shared one is refused). Risks and disposition: smoke's
session DELETE always got 409 (completed sessions cannot be cancelled) → removed, documented
(`ed13d4c2`); wrapper would start a half-configured stack without `.env.internal` → now refuses;
`rotate-internal` was unreachable for a pre-B13 `.env` → now migrates existing lines and mints only
missing keys; internal credentials still reach db/auth/rest/storage containers as env (by design;
B13 scope is the app containers) and `STORAGE_ACCESS_KEY` has 12 random chars (the secret key
has 40). Seven completed `upload_sessions` rows from smoke runs remain as ordinary records.

Cloud writes: **none** (Cloudflare tunnel, DNS and Access untouched — the origin port did not change).
Mail: none. Credentials created: 8 random secrets in the worktree `.env` (never printed, never committed).

## Smoke evidence (served build, through Cloudflare)

| Probe | Result |
|---|---|
| GET /health | 200 |
| GET /login | 200 |
| GET /auth/v1/health | 200 |
| GET /mike/ | 403 (storage reached; signature required) |
| POST /api/auth/login bad credentials | 400 |
| POST /api/auth/login dshamir@blucap.ca | 200, cookie `__Host-mike-session` Secure |
| GET /api/auth/session with cookie | 200 |
| GET /api/projects with cookie | 200 |
| POST /api/auth/login dshamir@nexless.io | 200 |
| backend log, production, 5 min | 0 error/warn lines |

Database after init: 77 public tables, 166 rows in `schema_migrations`, 2 users, 2 profiles.

## Rollback tags

- `rollback-pre-v2` → `cb3925de` (v1 tree, pushed with the record PR)
- `mike-backend:rollback-2.1.0-b19` → `5990ba27`, `mike-frontend:rollback-2.1.0-b19` → `1fba1f8a`: the images live before B5 (tagged 2026-12-07 02:0xZ). Roll back: tag them `:mercury`, check out `41cc783c`, `./ailegal.sh up`, force-recreate the edge.
- v1 runtime: containers stopped not removed; volumes `ailegal_pg-data`, `ailegal_minio-data`, `ailegal_redis-data` intact.

## Version ledger

| Date | Version | Commit | Where | By |
|---|---|---|---|---|
| 2026-10-17 | v1 fork (unreleased) | `cb3925de` | ailegal @ 8716 | setup session |
| 2026-12-05 00:05Z | upstream v2.0.0 + MERCURY layer | `a24e1b4f` | ailegalv2 @ 8716 | MERCURY-Mike-AI-Leagl-DEC03 |
| 2026-12-05 01:54Z | + B4 cross-spawn, B7 rotated creds, B8 /healthz, C1 upload smoke | `4731ff8b` (images `923dc253`) | ailegalv2 @ 8716 | MERCURY-Mike-AI-Leagl-DEC03 |
| 2026-12-05 02:10Z | + frontend DOMPurify 3.5.1 / ws 8.23.1 (B4 follow-up), db-roles quoting | `6d4a49cd` (frontend image `a89e48ce`) | ailegalv2 @ 8716 | MERCURY-Mike-AI-Leagl-DEC03 |
| 2026-12-05 03:22Z | + per-role Postgres passwords (B12), `.env.internal` split (B13), smoke cleanup (C2) + roaster cures | `ed13d4c2` (images unchanged) | ailegalv2 @ 8716 | MERCURY-Mike-AI-Leagl-DEC03 |
| 2026-12-06 21:05Z | + 20-char storage key, re-keyed live (B14); word-addin audit cure (B11); shellcheck-clean wrapper (C3) | `c93bbe77` (images unchanged) | ailegalv2 @ 8716 | MERCURY-Mike-AI-Leagl-DEC03 |
| 2026-12-06 21:34Z | **upstream v2.1.0** (U6) + smoke account (C4), nightly backup (C5), working restore (B15), edge Host port (B16) | `d04f7fba` (images `mike-backend:mercury` / `mike-frontend:mercury`) | ailegalv2 @ 8716 | MERCURY-Mike-AI-Leagl-DEC03 |
| 2026-12-06 23:22Z | + Anthropic key (A3); backend recreated on the same image | `f0a2361c` (image `5990ba27`) | ailegalv2 @ 8716 | MERCURY-Mike-AI-Leagl-DEC03 |
| 2026-12-06 23:25Z | + B18 guard (edge comment, rate-limit smoke check); edge recreated | `e340958e` | ailegalv2 @ 8716 | MERCURY-Mike-AI-Leagl-DEC03 |
| 2026-12-07 01:59Z | + B19 GoTrue rate-limit header (CF-Connecting-IP); auth recreated | `41cc783c` (images unchanged) | ailegalv2 @ 8716 | MERCURY-Mike-AI-Leagl-DEC03 |
| 2026-12-07 02:23Z | + B19 /64 key at the edge (roaster r8), B5 Settings → Mail + SMTP relay; backend, frontend, auth, edge recreated | `8a8ddbea` (images backend `f42dc010`, frontend `baf444e0`) | ailegalv2 @ 8716 | MERCURY-Mike-AI-Leagl-DEC03 |

## ALL REC round 3 — 2026-12-06 02:32–02:40Z

No production, cloud or data write. Live re-measured: public `/health` `/healthz` `/login` 200; 10 services up, 3 one-shots exit 0; 0 dangling images; disk 81 %. PRs #1–#13 all still open; CI on #10–#13 green except the word-addin dependency-audit leg (B11).

- F5 delivered: session scratchpad cleared (16 files; the 3 rendered compose configs and the login output were shredded because they carried resolved secrets). Nothing in git or on the stack changed.
- Gate cured: shellcheck 0.11.0 now runs (from the session venv). `ailegal.sh`: 2 cosmetic warnings (SC2155 line 162, SC2034 line 174) → C3; `deploy/mercury/db-roles.sh` and `deploy/mercury/mint-env.sh`: clean.
- Code collision resolved: the old F5 (`.env.internal.old` leftover, none exists) is now F6.

## ALL REC round 4 — 2026-12-06 13:22–13:40Z (C3)

- C3 delivered: `ailegal.sh` shellcheck-clean, commit `bb6416a2`, PR #14 (`fix/c3-shellcheck` → `fix/c2-smoke-cleanup`); PR #13 rebased on top and retargeted. Merge order is now #1 … #12, #14, #13. The live wrapper on disk is the C3 version (one file, 5+/4−, no behaviour change); containers and images untouched.
- Gates: `bash -n` ok · shellcheck 0.11.0 `-S warning` 0 findings on three scripts (was 4) · smoke 13/13 twice via the public hostname · `db:backup` run to exercise the changed line.
- PW19: `backups/mike-v2-20261206T132316Z.sql.gz` (444 KB) written by that `db:backup`. Undo: delete the file.
- Roaster round 4: see below.
- Roaster round 4 (independent, read-only): 9 claims HELD, 0 refuted — diffstat, shellcheck before/after (2 warnings → 0 at `-S warning`; the SC2086 note also cleared), `bash -n`, no reads of `$i`/`$_` anywhere, directive scoped to one line, live wrapper byte-identical to `bb6416a2`, public `/healthz` 200. Risks: R1 `db:backup` now aborts if `date` fails instead of writing `mike-v2-.sql.gz` (failure-path only, the safer behaviour; noted here and in PR #14); R2 the smoke_upload tidy-ups cleared an info-level finding beyond the warning scope (harmless); R3 pre-existing info-level SC2015 ×9 and SC1091 ×2 remain (out of scope, no info gate adopted).

## ALL REC answers round 5 — 2026-12-06 21:02–21:30Z

Answers received: `A3 exported anthropic` · `B5 GO <relay>` · `B11 GO port` · `B14 GO` · `U6 GO <tag>` · `E1 KEEP` · `E2 KEEP` · `E3 DELETE` · `F1 GO` · `F2 GO` · `F3 HOLD` · `F6 DELETE` · `F7 DELETE`.

| Code | Outcome |
|---|---|
| A3 | BLOCKED — `ANTHROPIC_API_KEY` is not in the session environment, the shell profiles, or either `.env` (the variable there is empty). Nothing changed. |
| B5, U6 | NOT FIRED — the answers carried the template placeholders `<relay>` / `<tag>`. Upstream now has `v2.1.0`. |
| B11 | DELIVERED — PR #16 `bb9825d3`; nothing live changes (word-addin is not deployed). |
| B14 | DELIVERED — PR #15 `3e89c334` + `bda1c935`; applied live. |
| E3 | DELIVERED — Access app deleted. |
| F2 | WAITING — 0 of 16 PRs merged. |
| F6, F7 | DELIVERED. |
| F1 | DELIVERED last (see PW27). |

Production writes (each with undo):

| # | Time (Z) | Write | Undo |
|---|---|---|---|
| PW20 | 21:04:18 | Cloudflare Access app "ailegal admin tools" (`130efbc7…`, covered `/pgadmin`, `/glitchtip`, `/rest`) deleted. All three paths answered 404 from the edge before and after. | Re-create from `.private-notes/e3-access-backup/app-130efbc7-….json` |
| PW21 | 21:05:54 | `db:backup` → `backups/mike-v2-20261206T210554Z.sql.gz` (456 KB) — kept as the one retained backup | delete file |
| PW22 | 21:05:57–21:06:05 | `rotate-storage` + `up`: storage, createbucket, backend, workflow-sync recreated (8 s); db/auth/rest untouched. Bucket `mike` 6 objects / 283,124 bytes before and after; old key → `InvalidAccessKeyId`; smoke 13/13 | rotate again (old key is revoked by design) |
| PW23 | 21:06:35 | F6: `.env.internal.old` shredded | none (holds only the revoked storage key) |
| PW24 | 21:06:35 | F7: deleted `mike-v2-20261205T015021Z`, `20261205T032204Z`, `20261206T132316Z` (.sql.gz, each passed `gzip -t` first) | none; PW21 is newer |
| PW25 | 21:06:44 | `backups/` chmod 700, retained dump chmod 600; test dump `20261206T210644Z` written by the new `db:backup` (600) and deleted | chmod back |
| PW26 | 21:10 | `.private-notes/e3-access-backup` chmod 700, its JSON 600 (roaster r5) | chmod back |
| PW27 | 21:14:37 | `db:backup` success-path test dump `20261206T211437Z` written (600) and deleted; failure-path test with a failing `docker` wrote nothing | — |
| PW28 | 21:14 | Retained backup copied to the other NVMe disk: `~/backups/ailegal-v2/mike-v2-20261206T210554Z.sql.gz` (600, dir 700), byte-identical | delete the copy |
| PW29 | 21:14:50 | F1: both generated-password files shredded from the session scratchpad. Both passwords were shown to the Admiral on 2026-12-03, so nobody is locked out. Consequence: `./ailegal.sh smoke` now needs `MIKE_SMOKE_EMAIL` / `MIKE_SMOKE_PASSWORD` exported by the operator (C4). | reset via the GoTrue admin API |

Smoke 13/13 at 21:06Z (after re-key) and 21:14:50Z (after the roaster cures, final wrapper). Public `/health` `/healthz` `/login` 200; `/pgadmin` `/glitchtip` `/rest/v1/` 404.

### Roaster round 5 (independent, read-only)

13 claims, 13 HELD, 0 refuted: rotate-storage semantics; live key length 20 and no `.old`; backend, workflow-sync, storage and createbucket keys all equal the file; 0 PG_/STORAGE_ keys in any of 13 containers; bucket 6 objects / 283,124 bytes, wrong and default keys refused; db/auth/rest not recreated; backup 700/600 and complete; B11 files byte-identical to upstream main plus one entry with identical scope; advisory range `< 8.0.0` and a single dev-only tar copy; B11 touches nothing deployed; PR stack; public 404/200; Access app 404 at the API and no app mentions ailegal (33 apps); backup sufficient to re-create (policy inline); edge exposes nothing, traversal probes included.

Seven risks, six cured the same round:
1. PR stack split (#13 and #15 both on C3) → record branch rebased onto B11 and pushed; #13 base → `fix/b11-word-addin-audit`.
2. #14/#15 red on word-addin until #16 lands → merge #14, #15, #16 together (noted on the PRs).
3. Access backup world-readable → 700/600 (PW26).
4. `db:backup` left a partial file on failure → `.part` + rename, both paths tested (`c93bbe77`, PW27).
5. `rotate-storage` rewrote in place via /tmp → same-dir mktemp, trap, atomic rename (`c93bbe77`), re-tested on a copy.
6. Allowlist reason copied from other advisories → rewritten for GHSA-9239, REMOVE WHEN tar ≥ 8.0.0 (`d92c1b0f`).
7. One backup on the same disk → copy on the other NVMe (PW28).

## Answers round 6 — 2026-12-06 21:18–21:45Z (U6: upstream v2.1.0 live)

Answers: `A3 in-env` · `B5 GO <relay host>` · `U6 GO v2.1.0` · `C4 GO` · `C5 GO` · `E2 KEEP` · `F2 GO` · `F3 HOLD`.

| Code | Outcome |
|---|---|
| A3 | BLOCKED — `.env` key line still empty, file unmodified since 2026-12-04; nothing changed |
| B5 | NOT FIRED — placeholder `<relay host>` |
| F2 | WAITING — 0 of 21 PRs merged |
| C4 | DELIVERED — PR #17; smoke now unattended |
| C5 | DELIVERED — PR #18; timer live |
| U6 | DELIVERED — PR #19; production on v2.1.0 at 21:34Z |
| B15 | FOUND + DELIVERED — PR #20; restore drill showed the old `db:restore` lost every auth user |
| B16 | FOUND + DELIVERED — PR #21; staging uploads 403 from a Host header without port |

Production writes (each with undo):

| # | Time (Z) | Write | Undo |
|---|---|---|---|
| PW30 | 21:21:25 | Smoke account `smoke-mercury@ailegal.nexless.cloud` created (admin API, confirmed); 2 lines appended to `.env.internal` (600). A first attempt aborted silently on a pipefail SIGPIPE before writing anything; fixed in PR #17 | delete the user via the admin API, remove the 2 lines |
| PW31 | 21:21:35 | `ailegal-backup.timer` + `.service` installed in `~/.config/systemd/user`, enabled (linger already on); test run wrote `20261206T212136Z` to both disks | `systemctl --user disable --now ailegal-backup.timer`, remove the units |
| PW32 | 21:22 | Rollback tags `mike-backend:rollback-2.0.0-mercury`, `mike-frontend:rollback-2.0.0-mercury` on the running v2.0.0 images | `docker rmi` the tags |
| PW33 | 21:23–21:27 | Images `mike-backend:mercury` (1.43 GB), `mike-frontend:mercury` (2.64 GB) built from the v2.1.0 merge | `docker rmi` |
| PW34 | 21:27–21:33 | Staging project `ailegalv2stg` (127.0.0.1:8721, own volumes): five restore attempts, v2.1.0 up, smoke; then `down -v` (only `ailegalv2stg_*` removed; production's 3 volumes untouched). Copies of `.env` / `.env.internal` used by staging shredded | — |
| PW35 | 21:33:53 | Pre-cutover `backup-nightly.sh`: `20261206T213353Z` on both disks | delete files |
| PW36 | 21:33:58–21:34:07 | **Cutover**: live tree → `d04f7fba`; backend, frontend, db-init, workflow-sync recreated on v2.1.0 images; db-init applied `20261029_01_chat_overview_candidates` (ledger 166 → 167); edge force-recreated to load B16. 9 s. Smoke 13/13 unattended; public `/health` `/healthz` `/login` `/settings` 200, `/pgadmin` 404; 0 error lines in backend/frontend logs | `git checkout fix/c5-nightly-backup && ./ailegal.sh up` (v2.0.0 compose names `mike-backend:local` / `ailegalv2-frontend`, both still present), recreate edge; the migration only replaces a function with the same signature |

Restore drill (B15), all on staging: `psql -U postgres` → 504 errors, 0 users; as `supabase_admin` → 0 users (GoTrue columns missing on a fresh volume); after `up db auth` → users back, identities/sessions/tokens 0 (FK order); `SET` in-stream → lost on `\connect`; `PGOPTIONS=-c session_replication_role=replica` → full parity. The new `db:restore` encodes the last procedure.

### Roaster r6 (independent, read-only) and cures — 21:36–21:53Z

10 of 12 claims held. Two were refuted in part: B15 "fails on unexpected errors", and the B16 log evidence (the edge `log_format` has no Host). It also raised 6 risks.

| Risk | Cure | Evidence |
|---|---|---|
| 1 `db:restore` prints PASS when psql never connected; a failed count opens the empty-volume guard | B15 follow-up `16436758`: count must succeed and be numeric; pipeline exit checked; FATAL/psql error/PANIC fail | staging: db stopped → refused; fresh volume → parity; non-empty → refused |
| 2 forced restore resets role passwords to the dump's hashes | same commit: `ALTER ROLE … PASSWORD` filtered (4 of 28 role statements) | staging: rest 0 password failures, real login 200 |
| 3 password and service key visible in process arguments | B17 `e3acf681` (PR #23): curl config / body on stdin from the printf builtin | ps sniffer (control 5 hits): accounts:create 0, smoke 0 |
| 4 nightly picks the dump by mtime, gzip -t only | C6 `9be63690` (PR #22): named file, pg_dumpall trailer, prune by name | staging: future-mtime decoy pruned, truncated dump detected, db down → nothing pruned |
| 5 restore log created with default umask | B15 follow-up: umask 077, BACKUP_DIR 700 | log 600, dir 700 |
| 6 edge `location /` drops the forwarding headers (pre-existing) | **open as B18**: changing Host for the frontend can affect Next.js origin checks; needs a staging run first | — |

Cosmetic, not changed: installed unit comment shows the substituted path; edge `log_format` has no Host.

| # | Time (Z) | Write | Undo |
|---|---|---|---|
| PW37 | 21:50 | Live tree → `e365ed46` (B15 follow-up, C6, B17; scripts only, no container restart; edge file unchanged, same inode) | `git checkout fix/b16-edge-host` |
| PW38 | 21:52:06 | `backup-nightly.sh` on the C6 code: `20261206T215206Z` on both disks; all 4 dumps carry the completion trailer; smoke PASS afterwards | delete files |

CI at 21:58Z: #19 22 pass after one re-run (upstream desktop packaged-app e2e timed out once at a 10 s click wait; passed on re-run, no desktop/ change in the merge) · #20–#22 20 pass · #23 18 pass, 2 pending · no failures.

## Answers round 7 — 2026-12-06 23:15–23:35Z (chat live)

Answer: `A3 in-env | B18 GO | F8 KEEP | E2 KEEP | B5 GO smtp.host:587 | F2 GO`

| Code | Outcome |
|---|---|
| A3 | DELIVERED. The Admiral wrote the key with the hidden-prompt one-liner; the first attempt failed harmlessly because the key was not exported in that shell. The `.env` line now has 106 characters and starts `sk-ant-` (only those two facts were read). Backend recreated; in the container the key has length 106. A real chat through the edge as the smoke account, model `claude-sonnet-5-5`, answered `pong` in about 1 s; the chat was then deleted (204). |
| B18 | DELIVERED (premise refuted, guard added), PR #24. Measured on production: four forged documentation addresses each got their own 300-request bucket (299, 298 for a repeat, 299, 299). Cloudflare's X-Forwarded-For passes through `location /` unchanged, and the backend (`trust proxy 1`) keys on its last entry, which is the client. The queued fix (`$proxy_add_x_forwarded_for` in `location /`) would have appended the edge's peer address and created the shared bucket B18 described. Nothing reads Host on the frontend: there is no middleware redirect and no server action, and the backend uses `API_PUBLIC_URL`. No staging run was needed: the change to `edge.conf` is a comment only, and the new smoke check was proven both ways against production (passes as configured; fails when the append is simulated). |
| F8 | KEEP. Rollback images stay until 2026-12-13. |
| E2 | KEEP. v1 volumes stay; the window ends 2026-12-19. |
| B5 | NOT FIRED. `smtp.host:587` is the example placeholder from the answer grammar, and `smtp.host` has no DNS record. Needs a real relay host, plus the relay's login answered as `exported`. |
| F2 | NOT FIRED BY THE SESSION. All 24 PRs are open. The session never merges; the Admiral merges #1…#12, #14…#24, #13. |

| # | Time (Z) | Write | Undo |
|---|---|---|---|
| PW39 | 23:19:44 | Admiral: `ANTHROPIC_API_KEY` written to `.env` (mode 600 kept) | blank the line, then `up --no-deps backend` |
| PW40 | 23:22:04 | Backend recreated (`up --no-deps backend`); `/healthz` 200; no error lines in the log | as PW39 |
| PW41 | 23:22:43 | Chat probe as the smoke account: 1 chat created, then deleted (204). The first attempt was refused with 400 `model_required` and created nothing. Provider spend: one short turn. | none needed |
| PW42 | 23:24–23:26 | Rate-limit probes, 13 requests from documentation-range addresses (RFC 5737), plus 3 from a simulated shared address `10.200.33.77`. The counters expire after 15 min. | none needed |
| PW43 | 23:25:50 | Live tree → `e340958e` (record rebased onto B18); edge force-recreated so it loads the new `edge.conf` (comment only); smoke 14/14 | `git checkout f0a2361c`, recreate edge |
| PW44 | 23:23, 23:26 | Two smoke runs: 2 upload round-trips; documents deleted (204); the upload session rows stay (C2) | none needed |

### Roaster r7 (independent, read-only) and cures: round 8, 23:30–23:41Z

Claims 1–4 and 6 HELD: per-client buckets; the last X-Forwarded-For entry wins over prepended addresses; the append would merge every visitor (shown on a disposable edge); nothing reads Host; the edge is bound to loopback only. Claim 5 (the smoke check is sound) was PARTLY REFUTED: in the broken state, other traffic between probes could make it pass. The roaster also found an uncovered risk: `/health` and `/healthz` used the server-level `$proxy_add_x_forwarded_for`, so the Docker bridge gateway `10.200.33.1` keyed one shared bucket that anyone could spend.

Cures (PR #24 follow-up `73bafee0`):
- The edge now passes X-Forwarded-For through on every route.
- The check hits each address twice, requires a decrement of exactly one, and requires the second address to start fresher than the first ended. It now covers `/api/projects` and `/health`, and is safe when called directly.
- The comment wording is fixed.

Rehearsal: two disposable edges on `ailegalv2_default`, removed afterwards. The old config failed `/health` (284→283, then 282→281, shared); the new config passed both routes, and local probes without the header still got `/healthz` 200.

Open from r7, not cured: the check cannot see the public path (Cloudflare → cloudflared); GoTrue has no `GOTRUE_RATE_LIMIT_HEADER` (B19).

| # | Time (Z) | Write | Undo |
|---|---|---|---|
| PW45 | 23:36 | Two disposable nginx containers (`b18-new`, `b18-old`) on `ailegalv2_default`, 127.0.0.1:18702/18703; 8 probes each; removed | none needed |
| PW46 | 23:40:26 | Live tree → `b3595a5c`; edge force-recreated with pass-through X-Forwarded-For; smoke 15/15; public `/health` keys on the caller | `git checkout 9780fd9a`, recreate edge |

## Round 9 — G1 Google Drive connector, 2026-12-06 23:44–23:52Z

The Admiral handed over the OAuth client file `.private-notes/client_secret_438166678088-….json`, which is gitignored.

Checked without printing the secret:
- It is a `web` client in project `sif-drive-cartographer`, with exactly one redirect URI, `https://ailegal.nexless.cloud/api/user/integrations/google-drive/oauth/callback`, which matches `API_PUBLIC_URL`.
- The secret is 35 characters, in Google's `GOCSPX-` format.
- The file was mode 644 and is now 600.

The scope Mike requests is `drive.file`, which Google treats as non-sensitive, so no app verification is needed.

| # | Time (Z) | Write | Undo |
|---|---|---|---|
| PW47 | 23:41–23:47 | Four `GOOGLE_DRIVE_*` lines appeared in `.env` (consistent with the G1 hidden-prompt one-liner). `GOOGLE_DRIVE_PICKER_API_KEY` held the whole OAuth JSON (468 characters, client secret included). | — |
| PW48 | 23:47:49 | Session: CLIENT_ID (72), CLIENT_SECRET (35) and PICKER_APP_ID (12, the project number) written from the JSON file; backend recreated | delete the lines, `up --no-deps backend` |
| PW49 | 23:48:14 | Session: `GOOGLE_DRIVE_PICKER_API_KEY` blanked, because the Picker session sends the key to the browser; backend recreated. The wrong value was loaded for 25 s, and the edge shows 0 requests to any google-drive route from 23:40 on. | — |
| PW50 | 23:49 | Connector probe as the smoke account: status `configured: true`; OAuth start 200 with an authorize URL carrying the right `client_id` and `redirect_uri`. An OAuth state record was created and expires on its own. | none needed |

Smoke 15/15 after the restart. Still open: the Admiral completes the Google sign-in (the consent screen must list their account as a test user if the app is in Testing). The Picker API key (`AIza…`, 39 characters) is still missing, so "Add files from Google Drive" stays hidden.

### Round 10 — G1 connected; Picker dropped; Google AI scoped (2026-12-06 23:55Z)

The Admiral connected Google Drive through OAuth. Server-side check, with no token values read: `user_google_drive_tokens` has 1 row, for `dshamir@nexless.io`, created 23:49:11Z, holding a refresh token, scope `openid userinfo.email drive.file`.

The Admiral does not want the Picker API key (G1-picker SKIP). Consequence of `drive.file` without the Picker: Mike sees only Drive files it creates, not files already in the Drive. `GOOGLE_DRIVE_PICKER_APP_ID` stays set and is harmless without the key.

Google AI (G2): the Drive OAuth client grants only Drive scopes, so it cannot give Mike access to Gemini. Mike reaches Google models in one of two ways:
- `GEMINI_API_KEY`, from AI Studio or the Generative Language API, as a global key or a per-user key in Settings;
- Vertex AI, through `GOOGLE_VERTEX_CREDENTIALS_JSON` (a service-account key) plus `GOOGLE_VERTEX_LOCATION`.

Either can come from project `sif-drive-cartographer`. `gcloud` is not installed on MERCURY, so the Admiral creates the credential.

## Round 11 — ALL REC: B19 and B5, 2026-12-07 01:55–02:40Z

ALL REC accepted B5 PROCEED, the B5 admin (`dshamir@blucap.ca`, confirmed account) and B19 GO with staging first. G2 is a 🔒 item and was not acted on.

### B19: GoTrue per-client limits (PR #25)

GoTrue v2.189.0's source (`internal/api/middleware.go`, `performRateLimitingWithHeader`) applies its per-address limits only when `GOTRUE_RATE_LIMIT_HEADER` is set. They cover `/token`, `/recover`, `/verify`, `/otp` and MFA, and they key on the header's exact first value. The header was unset, so password guesses sent straight to `/auth/v1/token` were never throttled. That is worse than recorded in r7, which said only that "it cannot see the client". The app's own routes (`/api/auth/login`, signup, password reset, MFA verify) already had the backend's per-client limiters.

- **First commit:** `CF-Connecting-IP`. The new smoke check failed on production before the change (no 429 in 40 bad logins), then passed in staging and production (429 at try 31, exactly the burst of 30).
- **Roaster r8:** a full IPv6 /128 lets anyone with a /64 take a fresh burst per address. Cure: the edge maps `CF-Connecting-IP` to `X-Mike-Ratelimit-Key`. IPv4 passes as-is; IPv6 is cut to its /64, with compressed forms zero-padded and the rare rest falling to a coarser prefix. It is set at server level, so a client copy never reaches GoTrue.
- **Calibration:** the mapping was checked in a disposable nginx against 12 inputs. The rewritten smoke check failed on the first commit's configuration ("did not limit …:ffff::2, same /64").
- **Public path:** a tunnelled request logs no "missing header" warning, so the key arrives. A local request with a forged `X-Mike-Ratelimit-Key` logs one, so the client copy is stripped.

### B5: Settings → Mail (PR #26)

GoTrue reads SMTP settings once, at start. It now sends to a relay in the backend (`backend:2525`). For each message, the relay forwards with the SMTP server saved in Settings → Mail, or to Mailpit when none is saved; GoTrue still builds the messages and links.

- **Design change from the plan:** an SMTP relay replaced the send-email hook, so GoTrue's templates and links are not re-implemented.
- **Storage:** settings live in a file on the `mail_config` volume, not in Postgres. That avoids changing `schema.sql`, the manifest and the ledger, which upstream rewrites.
- **Staging (`ailegalv2stg`):** 17/17, plus:
  - GoTrue recovery mail → relay → Mailpit;
  - bad host/port 400;
  - password not echoed, and not stored in plain text;
  - host or user change without the password refused;
  - test send 422 `ENOTFOUND` (a `.test` host, so nothing could leave);
  - GoTrue 500 and relay 451 while the saved server is unreachable;
  - damaged-file state;
  - DELETE returns to the catcher;
  - non-admin 404 on GET, PUT, DELETE and POST.
- **Production:** the settings volume is empty, so mail still goes to Mailpit. The first real outbound mail will be the Admiral's own **Send test**.

### Roaster r8 (independent, read-only) and cures

| # | Finding | Verdict | Cure |
|---|---|---|---|
| 1 | Saved SMTP password follows a host change (could be sent to a new host) | held | Host or user change needs the password re-entered; clearing the username drops it |
| 2 | IPv6 /128 key gives every address its own GoTrue bucket | held | Edge `/64` key header (above) |
| 3 | Backend → GoTrue calls carry no client key; "MFA verify only has the general limiter" | refuted in part | `authMfaLimiter` (20 per 15 min) covers `/auth/mfa/verify` and `challenge-and-verify`; login, signup and reset have their own limiters. No change |
| 4 | 502 test-send detail replaced by a generic line in the UI | held | 422 `mail_send_failed` |
| 5 | Damaged file → 500, Mail tab hidden | held | `settingsError` state with 200; page explains it and offers removal |
| n | Host/port probe via test send; unbounded buffering past 2 MB; open allowlist when unset; no Message-ID (confirmed: GoTrue sends none, Mailpit was adding it); serial shutdown; relayEnabled ignored a failed listen; smoke `$b` and 429 body unchecked | held | Public dotted host + ports 25/465/587/2525; stop buffering; fail closed; add Message-ID; parallel close, 5 s; real listening flag; smoke requires 400 and `over_request_rate_limit` |

Found during the round, also cured: my relay smoke check sent `QUIT` before the greeting (`421 You talk too soon` in staging); it now waits. The full frontend suite caught `/admin/mail` missing from the Sentry route vocabulary; both mirrored `sentryPrivacy.ts` copies were updated.

| # | Time (Z) | Write | Undo |
|---|---|---|---|
| PW51 | 01:58–02:22 | Staging project `ailegalv2stg` (scratch worktree, `.env` copies, latest dump restored), several runs; `down -v` (only `ailegalv2stg_*` volumes), copies shredded, worktree removed | none needed |
| PW52 | 01:59:10 | Production auth recreated with `GOTRUE_RATE_LIMIT_HEADER=CF-Connecting-IP` | check out `fix/b18-edge-forwarding`, `up --no-deps auth` |
| PW53 | 02:0x | Image tags `mike-{backend,frontend}:rollback-2.1.0-b19` on the images then live | `docker rmi` the tags |
| PW54 | 02:0x | `MIKE_ADMIN_EMAILS=dshamir@blucap.ca` appended to `.env` (not a secret) | delete the line |
| PW55 | 02:23:47 | `db:backup` → `backups/mike-v2-20261207T022347Z.sql.gz` (468K) | delete the file |
| PW56 | 02:23:57 | Production `up` on `8a8ddbea`: backend and frontend on the new images, auth with the relay and `X-Mike-Ratelimit-Key`, edge force-recreated; new volume `ailegalv2_mail_config` (empty) | rollback tags above; `docker volume rm ailegalv2_mail_config` |
| PW57 | 02:2x | Probes: smoke 17/17 (each run spends one TEST-NET IPv6 /64's `/token` burst); one public and one local bad login; smoke account GET `/api/admin/mail` → 404 | none needed |

