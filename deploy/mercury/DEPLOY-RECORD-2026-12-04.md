# Deploy record — Mike v2 cutover on MERCURY · 2026-12-04/05

## Live versus merged

| | Live (serving ailegal.nexless.cloud) | Merged to `main` |
|---|---|---|
| Code | branch `upgrade/ailegal-wrapper` @ `a24e1b4f` (= upstream **v2.0.0** `cab1a40e` + deploy layer + wrapper) | `cb3925de` — the v1 fork tree (2026-05-25) |
| Stack | compose project `ailegalv2`, worktree `/mnt/mercury/Software-DEV/AI-Legal.upstream-merge` | n/a |
| Since | 2026-12-05 00:05Z (cutover) | — |

**Merged is not deployed, and here deployed is not merged.** PRs #1 (U2), #2 (U1), #3 (U5) on
Dshamir/AI-Legal carry the live tree; until they merge, the main checkout stays the v1 tree and
must not be started.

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
- v1 runtime: containers stopped not removed; volumes `ailegal_pg-data`, `ailegal_minio-data`, `ailegal_redis-data` intact.

## Version ledger

| Date | Version | Commit | Where | By |
|---|---|---|---|---|
| 2026-10-17 | v1 fork (unreleased) | `cb3925de` | ailegal @ 8716 | setup session |
| 2026-12-05 | upstream v2.0.0 + MERCURY layer | `a24e1b4f` | ailegalv2 @ 8716 | MERCURY-Mike-AI-Leagl-DEC03 |
