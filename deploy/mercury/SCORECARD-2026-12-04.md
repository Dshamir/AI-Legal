# Scorecard — Mike v2 adoption and cutover · session MERCURY-Mike-AI-Leagl-DEC03 · 2026-12-04/05

Markdown twin of the Word evidence report (`.private-notes/SCORECARD-2026-12-04.docx`, not in git).
Values marked **M** were re-measured at 2026-12-07 02:30Z (rev 12, eleven answer rounds, eight roaster rounds); values marked **R** come from records (logs, git, CI).

## Evidence boundary

Smoke logins used the two operator accounts from a shell on MERCURY against the loopback edge and then
the public hostname; no password was typed into a browser and none appears in any file in git. Admin-side
facts (users, migrations, tables) are proven by `psql` output inside the stack, not by screenshots.

## Work codes

| Code | Item | State | Evidence |
|---|---|---|---|
| U2 | Adopt upstream v2.0.0 as new base (upstream wins) | DELIVERED | PR #1 · `a6e76c99`, tree == v2.0.0 (empty diff) **M** |
| U1 | MERCURY deployment layer | DELIVERED | PR #2 · `dbaaacc3` · compose config 1 published port, 0 demo secrets **M** |
| U5 | ailegal.sh thin wrapper | DELIVERED | PR #3 · `a24e1b4f` · smoke 8/8 PASS **M** |
| U4 🔒 | Production cutover to 8716 | DELIVERED | deploy record PW5 · public /health 200, 2 logins 200 **M** |
| B4 | cross-spawn + newer frontend advisories (dependency-audit) | DELIVERED (backend ✅ frontend ✅) · word-addin leg → B11 | PR #5 · gate exit 0 in backend/frontend · frontend image redeployed 02:10Z **M** |
| B7 | rotate internal Postgres/RustFS creds | DELIVERED (1 incident) | PR #6 · env masked `mike***`, no `:postgres@` in auth URL **M** |
| B8 | composite `/healthz` | DELIVERED | PR #7 · public /healthz 200 · yulior probes it **M** |
| B9 | inherited CodeQL alerts | DELIVERED | 10/10 dismissed with audit comment; 0 open **M** |
| C1 | upload round-trip in smoke | DELIVERED | PR #8 · PUT 200 · completed · cleanup 204 **M** |
| B12 | one Postgres password per role | DELIVERED | PR #10 · auth/rest URLs carry distinct values, old shared password refused **M** |
| B13 | DB credentials out of the app containers | DELIVERED | PR #11 · backend/workflow-sync env: 0 PG_/STORAGE_ keys **M** |
| C2 | smoke cleanup on every path | DELIVERED | PR #12 · 0 live documents after run **M** |
| F4 | prune dangling images | DELIVERED | 94 → 0, disk 85 % → 81 % **M** |
| B14 | 20-char storage key, rotate-storage, owner-only atomic backups | DELIVERED | PR #15 · re-keyed live 21:05Z · old key refused · 6 objects intact · smoke 13/13 ×2 **M** |
| B11 | word-addin audit leg | DELIVERED | PR #16 · upstream cure + 1 scoped entry · 4/4 gates pass locally, gate tests 50/50 **M** |
| E3 | retire Access app for v1 admin paths | DELIVERED | app deleted 21:04Z · paths 404 · backup kept **M** |
| F6 | shred `.env.internal.old` | DELIVERED | after re-key verified **M** |
| F7 | delete three old backups | DELIVERED | newer backup kept, plus a copy on the other disk **M** |
| F1 | shred generated-password files | DELIVERED | both passwords were shown to the Admiral 12-03 **M** |
| U6 | Adopt upstream v2.1.0 | DELIVERED | PR #19 · staging rehearsal from the production dump · prod cutover 21:34Z in 9 s · migration ledger 166 → 167 · smoke 13/13 **M** |
| C4 | Dedicated smoke account | DELIVERED | PR #17 · password only in `.env.internal` · smoke unattended **M** |
| C5 | Nightly backup to two disks | DELIVERED | PR #18 · timer next 2026-12-07 03:31 EST · 4 dumps on each disk **M** |
| B15 | `db:restore` that works on the Supabase image | DELIVERED | PR #20 · drill: full parity on users/identities/sessions/ledger · fails closed (roaster r6 cure) **M** |
| B16 | Edge forwards port for presigned uploads | DELIVERED | PR #21 · staging PUT 403 → 200 **M** |
| C6 | Nightly verifies the exact file | DELIVERED | PR #22 · trailer check, name-ordered prune, 4 drills **M** |
| B17 | Secrets out of process arguments | DELIVERED | PR #23 · ps sniffer 0 hits (control 5) **M** |
| B18 | Edge forwarding headers | DELIVERED | PR #24 · `/` premise refuted; roaster r7 found `/health`+`/healthz` sharing one bucket → edge now passes XFF through everywhere · smoke checks both limiters, proven on old vs new conf **M** |
| G1 | Google Drive connector | DELIVERED | OAuth client from the Admiral's JSON · dshamir@nexless.io connected 23:49:11Z (refresh token held, scope drive.file) · Picker skipped by the Admiral, so Mike sees only the Drive files it creates **M** |
| B19 | GoTrue per-client rate limits | DELIVERED | PR #25 · `GOTRUE_RATE_LIMIT_HEADER` was unset (no per-address limits at all) · edge /64-aware key (roaster r8) · smoke: IPv6 429 at try 31, same /64 429, IPv4 400 · public key arrives, forged copy stripped **M** |
| B5 | Settings → Mail (runtime SMTP) | DELIVERED | PR #26 · GoTrue → backend relay → saved server or Mailpit · staging end to end (10 cases) · prod relay greets auth, refuses edge · nothing saved yet; first real mail = Admiral's Send test **M** |
| G2 | Google AI (Gemini) models | OPEN | needs `GEMINI_API_KEY` or Vertex service account; the Drive OAuth client cannot provide it |
| A3 | model-provider key | DELIVERED | Anthropic key len 106 in backend · real chat via edge answered `pong`, chat deleted **M** |
| C3 | shellcheck-clean wrapper | DELIVERED | PR #14 · `bb6416a2` · 0 warnings across 3 scripts · smoke 13/13 ×2 · db:backup exercised **M** |
| F5 | session scratchpad cleanup | DELIVERED | 16 files removed on 2026-12-06 02:33Z, 4 shredded (rendered compose configs, login output) **M** |
| B10 | 01:50Z incident record | ACKNOWLEDGED | ALL REC 03:1xZ |
| U3 | Re-port AI writing assistant | HOLD (by recommendation) | code at `rollback-pre-v2` |
| B1 | Password recovery + SMTP | READY | recovery exists in v2; delivery starts when the Admiral saves an SMTP server in Settings → Mail (B5) |
| B2 | v1 backend outage windows | CLOSED | v1 retired |
| B3 | v1 nginx log gap | CLOSED | v1 retired |
| A1 | Admiral replaces generated passwords | OPEN | awaiting `exported` |
| A2 | Locate Nexless/McGill work | OPEN | not in Mike (proven 12-03) |

## Gates

| Gate | Graph | Status | Provenance | Calibrated | Evidence | Summary | Gap | Cure |
|---|---|---|---|---|---|---|---|---|
| Work/commit | U2→U1→U5→record | PASS | git **R** | yes | 4 commits, 3 PRs + record PR | all codes committed | — | — |
| Lint/typecheck | own files only + word-addin | PASS | `bash -n`, `nginx -t`, `compose config`, shellcheck 0.11.0 **M** | yes | 0 errors · shellcheck -S warning: 0 findings across ailegal.sh, db-roles.sh, mint-env.sh (was 4, all ailegal.sh) | upstream code untouched | — | — |
| Test (upstream CI) | PR #1–#9 | PARTIAL | GitHub Actions **R** | yes | #5 before follow-up: pass 13 · fail 2 (audit frontend, word-addin) · pending 7; re-run after `a89e48ce` pending at write time | frontend audit cured locally (exit 0); word-addin stays red (B11, dev-only, not deployed) | advisory feed is live — the gate is a moving target | B11; U6 catch-up |
| Review | roaster (independent agent) ×8 | PASS | live probes **M** | yes | r1 10 held · r2 9 held + 1 refute cured · r3 14 held · r4 9 held · r8 5 important (4 held, 1 refuted in part) + 6 nits, all held ones cured · r5 13 held, 7 risks → 6 cured, 1 merge-order note · r6 10 held + 2 part-refutes cured, 6 risks → 5 cured, 1 open (B18) | 0 open refutes | — | — |
| Smoke | staging 8721 → prod 8716 → public | PASS | curl **M** | yes | 17/17 (incl. upload round-trip, per-client rate limits on /api, /health and GoTrue /token incl. IPv6 /64, mail relay boundary) + real chat turn | real cookie login + presigned PUT via public edge | — | — |
| Live gates | /health, /healthz, edge health, 13 containers | PASS | docker **M** | yes | 10 up, 3 one-shots exit 0 | 4-min outage 01:50–01:54Z during B7 (recorded) | order-of-operations | README rotation section |
| Docs | runbook, deploy record, changelog, CLAUDE.md, memory | PASS | files **M** | yes | 5 files | — | — | — |
| Durable state | memory, OUTSTANDING, RESUME-POINTER | PASS | files **M** | yes | 3 files | — | — | — |
| Data writes | PW1–PW57 | PASS | deploy record **R** | yes | 57 writes, undo named for each (3 deletions have none by design) | incl. two credential rotations, alert dismissals, prune | — | — |

## Counts (never percentages)

| Delivered | Blocked on Admiral | Found, open | Evidence pending | Drafts unsent | Deferred |
|---|---|---|---|---|---|
| 33 (U2 U1 U5 U4 B4 B7 B8 B9 C1 B12 B13 C2 F4 F5 C3 B14 B11 E3 F6 F7 F1 U6 C4 C5 B15 B16 C6 B17 A3 B18 G1 B19 B5) | 3 (A1 A2 G2) | 0 | 0 | 0 | 1 (U3) |

## Measured progress

Mission (eleven answer rounds): 30 of 30 fireable codes delivered (B4 B7 B8 B9 C1 · B12 B13 C2 F4 · F5 · C3 · B14 B11 E3 F6 F7 F1 · U6 C4 C5 B15 B16 C6 B17 · A3 B18 · G1 · B19 B5). F2 waits on your merge; G2 waits on a Google AI key.
Whole app, by phase: v2.1.0 base adopted · deployed · operated with nightly backups and a drilled restore · chat answering. Remaining: mail relay, merge to main, and the feature re-port.
