@AGENTS.md

## Fork: MERCURY deployment (Dshamir/AI-Legal)

This fork tracks upstream `open-legal-products/mike` and adds only a deployment layer; do not
edit upstream files to deploy. Everything MERCURY-specific lives in `deploy/mercury/` and
`ailegal.sh`:

- `deploy/mercury/docker-compose.mercury.yml` — second compose file; resets every published
  port, swaps the demo JWT secret for `${JWT_SECRET}`, closes signup, adds the `edge` nginx on
  `127.0.0.1:${EDGE_PORT}` (8716 = the Cloudflare tunnel origin for ailegal.nexless.cloud).
- `deploy/mercury/edge.conf` — routes `/` → frontend, `/auth/v1/` → gateway, `/mike/` → storage
  (path-style presigned uploads), `/health` → backend.
- `deploy/mercury/mint-env.sh` — writes the root `.env` (secrets minted once; `mode` flips
  staging ↔ production). Never commit `.env`.
- `./ailegal.sh` — `up`, `smoke`, `accounts:create`, `mail`, `db:backup`, `cutover`.

Compose project name is `ailegalv2` (volumes `ailegalv2_*`). The legacy v1 stack (`ailegal_*`
volumes, Prisma schema) is retired; its data was empty apart from two auth users.
