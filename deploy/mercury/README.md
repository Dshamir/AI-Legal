# Mike v2 on MERCURY — runbook

Mike (`open-legal-products/mike` v2.1.0 base since 2026-12-06) served at **https://ailegal.nexless.cloud** through
the Cloudflare tunnel `mercury`, origin `127.0.0.1:8716`. Compose project `ailegalv2`.

## Layout

| Piece | Role |
|---|---|
| `docker-compose.yml` (upstream) | the whole stack: Supabase Postgres 17, GoTrue, PostgREST, gateway, RustFS, Mailpit, Redis, backend, frontend |
| `deploy/mercury/docker-compose.mercury.yml` | MERCURY layer: no published ports except `edge`, real JWT secret, signup closed, Sentry off |
| `deploy/mercury/edge.conf` | the one listener: `/`→frontend, `/auth/v1/`→gateway, `/mike/`→storage, `/health`→backend |
| `deploy/mercury/mint-env.sh` | writes `./.env` and `./.env.internal`; `mode staging|production` flips the topology lines only; `rotate-internal` re-mints the internal file |
| `deploy/mercury/storage-cors.json` | bucket CORS for presigned browser uploads from the public origin |
| `./ailegal.sh` | operator verbs (see `./ailegal.sh help`) |

## First install

```bash
./ailegal.sh env:init staging          # mints ./.env (secrets once); staging = http://127.0.0.1:8721
./ailegal.sh build                     # backend + frontend images (GIT_SHA baked in)
./ailegal.sh up                        # db-init loads schema.sql + migrations, createbucket, workflow-sync, then app
./ailegal.sh smoke                     # health, login page, GoTrue via edge, storage route, auth route
./ailegal.sh accounts:create you@example.com   # confirmed user; password from $MIKE_NEW_PW or generated
```

Signup is closed (`GOTRUE_DISABLE_SIGNUP=true`), so every account is created with
`accounts:create`. Password-recovery mail lands in the internal Mailpit; read it with
`./ailegal.sh mail` (recovery links point at `SUPABASE_PUBLIC_URL/auth/v1/verify`, which the edge
serves). Real SMTP is not configured; see "Known gaps".

## Cutover from the v1 stack

```bash
./ailegal.sh cutover
```

Stops the legacy `ailegal-nginx-1` (the only v1 container that held 8716), switches `.env` to
production (`https://ailegal.nexless.cloud`, `NODE_ENV=production`), recreates the stack, waits
for `/health`, and runs the smoke. The v1 containers and `ailegal_*` volumes are left in place
for rollback: `docker start ailegal-nginx-1` after `./ailegal.sh down` puts v1 back on 8716.

## Internal credentials (B7, B12, B13, B14)

Postgres and RustFS credentials live in **`./.env.internal`** (mode 600, gitignored), one value per
role: `PG_PASSWORD` (superuser `postgres`), `PG_AUTH_PASSWORD` (`supabase_auth_admin`),
`PG_AUTHENTICATOR_PASSWORD` (`authenticator`), `STORAGE_ACCESS_KEY`, `STORAGE_SECRET_KEY`.
`ailegal.sh` passes the file to compose with `--env-file` for interpolation only; upstream's
`env_file: .env` on backend/workflow-sync never sees it, so the app containers hold no database
password (they get `R2_*` explicitly). A fresh volume sets the role passwords on first boot
(`deploy/mercury/db-roles.sh`). An existing volume must be altered **before** `up`, as
`supabase_admin` — in the Supabase image `postgres` is not a superuser — with psql variables, never
by splicing the value into SQL:

```bash
./ailegal.sh db:backup
mv .env.internal .env.internal.old && deploy/mercury/mint-env.sh rotate-internal   # new values
set -a; . ./.env.internal; set +a
docker exec -i ailegalv2-db-1 psql -v ON_ERROR_STOP=1 -U supabase_admin -d postgres \
  -v su="$PG_PASSWORD" -v au="$PG_AUTH_PASSWORD" -v ar="$PG_AUTHENTICATOR_PASSWORD" <<'SQL'
alter role postgres with password :'su';
alter role supabase_auth_admin with password :'au';
alter role authenticator with password :'ar';
SQL
./ailegal.sh up && ./ailegal.sh smoke
```

Doing `up` first (or running the ALTER as `postgres`) leaves auth/rest restart-looping on the old
password — that was a four-minute outage on 2026-12-05 01:50Z. Changing `PG_PASSWORD` also
recreates the `db` container (its env changes): ~20 s of database restart. RustFS needs no data
change; new keys apply on container recreate.

**Storage keys only (B14).** No database step:

```bash
deploy/mercury/mint-env.sh rotate-storage   # keeps PG_* lines, writes .env.internal.old (600)
./ailegal.sh up && ./ailegal.sh smoke         # recreates storage, createbucket, backend, workflow-sync
shred -u .env.internal.old                    # once smoke passes; rotate-storage refuses while it exists
```

The access key is `mike` + 16 random `[A-Za-z0-9]` (20 characters, the S3-compatible ceiling); the
secret is 40 random characters. First live run 2026-12-06 21:05Z: 8 s recreate, bucket contents
unchanged, the old key answers `InvalidAccessKeyId`.

**By design (B14):** db, auth, rest and storage still receive their own credential as a plain
environment variable, because GoTrue, PostgREST and RustFS read them only that way. The app
containers (backend, workflow-sync) get no database credential at all. `db:backup` writes
owner-only files into an owner-only `backups/`, because `pg_dumpall` carries role password hashes.

## Health

- `/health` — backend only (upstream's endpoint).
- `/healthz` — through the Next.js server to the backend: one 200 proves edge + frontend + backend.
  This is what yulior probes.
- `./ailegal.sh smoke` — adds GoTrue, storage route, auth route, and with `MIKE_SMOKE_EMAIL` /
  `MIKE_SMOKE_PASSWORD` a real login plus a full upload round-trip (synthetic PDF → presigned PUT
  via `/mike/` → seal → processed → deleted).

## Day two

```bash
./ailegal.sh health | ps | logs backend
./ailegal.sh smoke                     # 13 checks; logs in as the dedicated smoke account (C4)
./ailegal.sh db:backup                 # pg_dumpall → backups/mike-v2-<stamp>.sql.gz (600, atomic)
./ailegal.sh accounts:list
./ailegal.sh mode staging && ./ailegal.sh up    # fall back to the loopback topology
```

**Smoke account (C4).** `./ailegal.sh accounts:smoke` once creates `smoke-mercury@ailegal.nexless.cloud`
and records its generated password only in `.env.internal`. `smoke` uses it unless `MIKE_SMOKE_*`
are exported.

**Nightly backup (C5).** `./ailegal.sh backup:install-timer` installs the `ailegal-backup` systemd
user timer (03:30 local): `db:backup`, a copy to `~/backups/ailegal-v2` (other NVMe on MERCURY),
newest 7 kept in each. Re-run the installer after the checkout moves.
`journalctl --user -u ailegal-backup` shows each run.

**Restore (B15)** — onto an empty volume only:

```bash
./ailegal.sh up db auth        # once: GoTrue builds its full auth schema
./ailegal.sh down && ./ailegal.sh up db
./ailegal.sh db:restore backups/mike-v2-<stamp>.sql.gz   # supabase_admin, FK checks deferred, role passwords kept
./ailegal.sh up && ./ailegal.sh smoke
```

Drilled 2026-12-06 on a staging project: users, identities, sessions, profiles, migration ledger,
uploads and workflows all equal to production. The old `psql -U postgres` restore lost every auth user.

**Upgrading to a newer upstream tag (U6, done for v2.1.0).** Merge the tag on a branch; keep the
fork pins in the manifests and regenerate the lockfiles from the tag's; `./ailegal.sh build`. Rehearse
on a staging project before production:

```bash
cp .env .env.internal <scratch worktree>/ && cd <scratch worktree>
export MIKE_PROJECT=ailegalv2stg && ./ailegal.sh mode staging   # 127.0.0.1:8721, own volumes
# restore the latest dump as above, then:
./ailegal.sh up && ./ailegal.sh smoke && ./ailegal.sh down -v   # down -v touches only ailegalv2stg
```

Then in production: `deploy/mercury/backup-nightly.sh`, move the live tree, `./ailegal.sh up`, recreate
`edge` if `edge.conf` changed (a single-file bind mount keeps the old inode), `./ailegal.sh smoke`.
Images are fork-local (`mike-backend:mercury`, `mike-frontend:mercury`, `pull_policy: never`):
upstream's published images lack the fork's dependency pins and are never pulled.
`db-init` applies pending files from `backend/migrations/` and records them in
`public.schema_migrations`.

## Outgoing mail: Settings → Mail (B5)

GoTrue sends every message (sign-up confirmation, password reset, invitation, email change) to a relay inside the backend (`GOTRUE_SMTP_HOST=backend`, port 2525). The relay forwards each message using whatever **Settings → Mail** holds at that moment:

| Saved in Settings → Mail | Where mail goes |
|---|---|
| nothing (default) | Mailpit, inside the Compose network; nothing is delivered |
| host, port, STARTTLS or TLS, username, password, sender | that server; `From` is rewritten to the saved sender |

- **Who can change it:** instance admins listed in `.env` as `MIKE_ADMIN_EMAILS` (comma-separated; confirmed emails only). Everyone else gets 404 and sees no Mail tab.
- **Where it is stored:** `/var/lib/mike-mail/settings.json` on the `ailegalv2_mail_config` volume, mode 600. The password is AES-256-GCM sealed under `USER_API_KEYS_ENCRYPTION_SECRET`. The file is not in the nightly database dump; if the volume is lost, mail falls back to Mailpit until an admin saves the settings again. Rotating `USER_API_KEYS_ENCRYPTION_SECRET` makes the saved password unreadable: re-enter it.
- **Testing:** *Send test to <your address>* sends one message to the signed-in admin only. The first real outbound mail is always this button, pressed by the Admiral.
- **Failure:** if the saved server refuses or is unreachable, the relay answers GoTrue with 451, and GoTrue reports the failure to the user. Mail is never silently diverted to Mailpit while a server is saved. *Remove and use the catcher* goes back to Mailpit.
- **Relay boundaries:** never published; offers no AUTH or STARTTLS (GoTrue sends no credentials, as with Mailpit); accepts connections only from `MAIL_RELAY_ALLOWED_HOSTS` (`auth`); 2 MB and 10 recipients per message. `ailegal.sh smoke` checks that it greets `auth` and refuses `edge` (no message sent).
- **Logs:** `docker logs ailegalv2-backend-1 | grep mail-relay`: one line per message (`sent via settings (host)` or `via fallback`), with recipient counts only.

## Known gaps

- **Google Drive connector** (G1): the OAuth client lives in `.env` (`GOOGLE_DRIVE_OAUTH_CLIENT_ID/SECRET`); users connect in Settings → Connectors. The scope is `drive.file` and the Picker is off (no `GOOGLE_DRIVE_PICKER_API_KEY`), so Mike sees only the Drive files it creates. If the Picker is ever enabled, that key must be a browser API key (`AIza…`), because it is sent to the browser. Never put the OAuth JSON there.
- **Google AI** (G2): Gemini needs `GEMINI_API_KEY`, or Vertex AI needs `GOOGLE_VERTEX_CREDENTIALS_JSON` + `GOOGLE_VERTEX_LOCATION`. The Drive OAuth client does not grant model access.
- **Only the Anthropic key** is set in `.env` (A3, 2026-12-06 23:22Z). Gemini and OpenAI models need
  `GEMINI_API_KEY` / `OPENAI_API_KEY` in `.env` or a per-user key in Settings. After editing `.env`, run
  `./ailegal.sh up --no-deps backend`, which recreates the backend with the new environment.
- **Presigned uploads on a non-default port** failed before B16 (the edge forwarded `Host` without
  the port); fixed, staging uploads now pass.
- **Forwarding headers:** the edge passes Cloudflare's X-Forwarded-For through unchanged on every route and
  never appends to it (B18, roaster r7). Tunnelled requests arrive from the Docker bridge gateway, so
  appending would put every visitor in one rate-limit bucket. `smoke` checks `/api/projects` and `/health`.
  The `/` route also sends `Host: frontend:3000`, which nothing reads.
- **Outbound mail is off until an admin saves a server** in Settings → Mail (B5, see below). Until then Mailpit catches auth mail inside the network.
- **GoTrue rate limits** key on `X-Mike-Ratelimit-Key`, which the edge derives from `CF-Connecting-IP` (IPv6 cut to /64) and always overwrites (B19). Local probes without `CF-Connecting-IP` are not limited by GoTrue; the backend's own limiters still apply on the app's routes.
- **Internal credentials** are per deployment and per role (see above); the upstream defaults are gone.
- **pgAdmin / GlitchTip paths** (`/pgadmin`, `/glitchtip`, `/rest`) from v1 no longer exist and
  answer 404 from the edge. Their Cloudflare Access application ("ailegal admin tools") was deleted
  on 2026-12-06 (E3); its definition is kept privately for re-creation.
- **v1 fork-only features** (AI writing assistant) are not in v2; the code stays reachable in git
  history at `cb3925de`.
