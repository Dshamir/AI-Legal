# Mike v2 on MERCURY — runbook

Mike (`open-legal-products/mike` v2.0.0 base) served at **https://ailegal.nexless.cloud** through
the Cloudflare tunnel `mercury`, origin `127.0.0.1:8716`. Compose project `ailegalv2`.

## Layout

| Piece | Role |
|---|---|
| `docker-compose.yml` (upstream) | the whole stack: Supabase Postgres 17, GoTrue, PostgREST, gateway, RustFS, Mailpit, Redis, backend, frontend |
| `deploy/mercury/docker-compose.mercury.yml` | MERCURY layer: no published ports except `edge`, real JWT secret, signup closed, Sentry off |
| `deploy/mercury/edge.conf` | the one listener: `/`→frontend, `/auth/v1/`→gateway, `/mike/`→storage, `/health`→backend |
| `deploy/mercury/mint-env.sh` | writes `./.env`; `mode staging|production` flips the topology lines only |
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

## Day two

```bash
./ailegal.sh health | ps | logs backend
./ailegal.sh db:backup                 # pg_dumpall → backups/mike-v2-<stamp>.sql.gz
./ailegal.sh accounts:list
./ailegal.sh mode staging && ./ailegal.sh up    # fall back to the loopback topology
```

Upgrading to a newer upstream tag: merge the tag into `main`, `./ailegal.sh build`, `./ailegal.sh up`.
`db-init` applies pending files from `backend/migrations/` and records them in
`public.schema_migrations`.

## Known gaps

- **No model-provider key** is set in `.env` (the v1 stack had none either). Chat answers need
  `ANTHROPIC_API_KEY` / `GEMINI_API_KEY` / `OPENAI_API_KEY` in `.env` or a per-user key in Settings.
- **No outbound SMTP.** Mailpit catches auth mail inside the network; nobody receives it by email.
- **Internal credentials are upstream defaults** (`postgres`/`postgres`, `rustfsadmin`). They are
  not published on any host port; hardening them is a follow-up.
- **pgAdmin / GlitchTip paths** (`/pgadmin`, `/glitchtip`, `/rest`) from v1 no longer exist; the
  Cloudflare Access application covering them can be retired.
- **v1 fork-only features** (AI writing assistant) are not in v2; the code stays reachable in git
  history at `cb3925de`.
