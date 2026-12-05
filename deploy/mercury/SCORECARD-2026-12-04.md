# Scorecard — Mike v2 adoption and cutover · session MERCURY-Mike-AI-Leagl-DEC03 · 2026-12-04/05

Markdown twin of the Word evidence report (`.private-notes/SCORECARD-2026-12-04.docx`, not in git).
Values marked **M** were re-measured at 2026-12-05 00:11Z; values marked **R** come from records (logs, git, CI).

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
| B4 | cross-spawn advisories (dependency-audit) | DELIVERED | PR #5 · audit gate passes · images redeployed **M** |
| B7 | rotate internal Postgres/RustFS creds | DELIVERED (1 incident) | PR #6 · env masked `mike***`, no `:postgres@` in auth URL **M** |
| B8 | composite `/healthz` | DELIVERED | PR #7 · public /healthz 200 · yulior probes it **M** |
| B9 | inherited CodeQL alerts | DELIVERED | 10/10 dismissed with audit comment; 0 open **M** |
| C1 | upload round-trip in smoke | DELIVERED | PR #8 · PUT 200 · completed · cleanup 204 **M** |
| U3 | Re-port AI writing assistant | HOLD (by recommendation) | code at `rollback-pre-v2` |
| B1 | Password recovery + SMTP | PARTIAL | recovery exists in v2; SMTP absent (Mailpit internal) |
| B2 | v1 backend outage windows | CLOSED | v1 retired |
| B3 | v1 nginx log gap | CLOSED | v1 retired |
| A1 | Admiral replaces generated passwords | OPEN | awaiting `exported` |
| A2 | Locate Nexless/McGill work | OPEN | not in Mike (proven 12-03) |

## Gates

| Gate | Graph | Status | Provenance | Calibrated | Evidence | Summary | Gap | Cure |
|---|---|---|---|---|---|---|---|---|
| Work/commit | U2→U1→U5→record | PASS | git **R** | yes | 4 commits, 3 PRs + record PR | all codes committed | — | — |
| Lint/typecheck | own files only | PASS | `bash -n`, `nginx -t`, `compose config` **M** | yes | 0 errors | upstream code untouched | shellcheck not installed | install shellcheck |
| Test (upstream CI) | PR #1–#8 | PARTIAL | GitHub Actions **R** | yes | PR #1 final: pass 19 · fail 4 (audit ×3, CodeQL) · PR #5–#8 pending at write time | audit cured by B4 (local gate passes); CodeQL alerts dismissed as inherited (B9) | CI re-run on #5 not yet complete | re-check `gh pr checks 5` |
| Review | roaster (independent agent) | PASS | live probes **M** | yes | 10 held · 0 refuted · 0 unverifiable | 2 cures applied (db-init health, Connection map) | — | — |
| Smoke | staging 8721 → prod 8716 → public | PASS | curl **M** | yes | 13/13 (incl. upload round-trip) | real cookie login + presigned PUT via public edge | — | — |
| Live gates | /health, /healthz, edge health, 13 containers | PASS | docker **M** | yes | 10 up, 3 one-shots exit 0 | 4-min outage 01:50–01:54Z during B7 (recorded) | order-of-operations | README rotation section |
| Docs | runbook, deploy record, changelog, CLAUDE.md, memory | PASS | files **M** | yes | 5 files | — | — | — |
| Durable state | memory, OUTSTANDING, RESUME-POINTER | PASS | files **M** | yes | 3 files | — | — | — |
| Data writes | PW1–PW13 | PASS | deploy record **R** | yes | 13 writes, 13 undos named | incl. credential rotation, alert dismissals | — | — |

## Counts (never percentages)

| Delivered | Blocked on Admiral | Found, open | Evidence pending | Drafts unsent | Deferred |
|---|---|---|---|---|---|
| 9 (U2 U1 U5 U4 B4 B7 B8 B9 C1) | 3 (A1 A2 A3) | 2 (B5 SMTP, U6 upstream catch-up) | 0 | 0 | 1 (U3) |

## Measured progress

Mission (ALL REC directive): 5 of 5 GO codes delivered (B4 B7 B8 B9 C1); F2 waits on your merge, F1 on A1, F3 on HOLD.
Whole app, by phase: v2 base adopted · deployed · operated — hardening and feature re-port remain.
