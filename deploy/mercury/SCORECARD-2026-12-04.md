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
| Test (upstream CI) | PR #1/#2/#3 | PARTIAL | GitHub Actions **R** | yes | pass 9 · fail 3 · pending 10 (PR #1 at 00:11Z) | 4 fails = dependency-audit ×3 (cross-spawn GHSA, Windows-only) + CodeQL (10 inherited upstream alerts) | advisories newer than tag; upstream code | B4 bump to ≥ v2.1.0; B9 triage/dismiss inherited |
| Review | roaster (independent agent) | PASS | live probes **M** | yes | 10 held · 0 refuted · 0 unverifiable | 2 cures applied (db-init health, Connection map) | — | — |
| Smoke | staging 8721 → prod 8716 → public | PASS | curl **M** | yes | 8/8 loopback, 9/9 public | real cookie login both accounts | upload round-trip not exercised | C1 |
| Live gates | /health, edge health, 13 containers | PASS | docker **M** | yes | 10 up, 3 one-shots exit 0, 0 restarts | — | — | — |
| Docs | runbook, deploy record, changelog, CLAUDE.md, memory | PASS | files **M** | yes | 5 files | — | — | — |
| Durable state | memory, OUTSTANDING, RESUME-POINTER | PASS | files **M** | yes | 3 files | — | — | — |
| Data writes | PW1–PW7 | PASS | deploy record **R** | yes | 7 writes, 7 undos named | yulior row + v1 stop | — | — |

## Counts (never percentages)

| Delivered | Blocked on Admiral | Found, open | Evidence pending | Drafts unsent | Deferred |
|---|---|---|---|---|---|
| 4 (U2 U1 U5 U4) | 2 (A1 A2) | 5 (B4 audit, B5 SMTP, B6 LLM key, B7 internal creds, B9 CodeQL inherited) | 1 (C1 upload round-trip) | 0 | 1 (U3) |

## Measured progress

Mission (this directive): 8 of 9 pipeline stages complete — the 9th (PR merge) is the Admiral's.
Whole app, by phase: v2 base adopted · deployed · operated — hardening and feature re-port remain.
