#!/usr/bin/env bash
# Write or re-mode the root .env for the MERCURY Mike v2 stack.
#
#   deploy/mercury/mint-env.sh init <staging|production> [OLD_ENV]
#       Creates ./.env with fresh secrets (never overwrites an existing one). Copies the
#       model-provider keys that are set in OLD_ENV, if given.
#   deploy/mercury/mint-env.sh mode <staging|production>
#       Rewrites only the topology lines of an existing ./.env, keeping every secret.
#   deploy/mercury/mint-env.sh rotate-internal
#       Writes ./.env.internal (PG_PASSWORD, PG_AUTH_PASSWORD, PG_AUTHENTICATOR_PASSWORD,
#       STORAGE_*_KEY) for a deployment that predates it (then follow the README).
#   deploy/mercury/mint-env.sh rotate-storage
#       Re-mints only STORAGE_ACCESS_KEY / STORAGE_SECRET_KEY in ./.env.internal, keeping the
#       previous file as ./.env.internal.old. Apply with `./ailegal.sh up` (no database step).
#
# staging    : http://127.0.0.1:8721, NODE_ENV=development (cookies work over plain http)
# production : https://ailegal.nexless.cloud on 127.0.0.1:8716, NODE_ENV=production
#
# Secrets are printed nowhere. The anon / service_role JWTs are minted from JWT_SECRET
# the same way the Supabase CLI does (HS256, iss=supabase, 10-year expiry).
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
ENV_FILE="$ROOT/.env"
INTERNAL_FILE="$ROOT/.env.internal"   # credentials compose interpolates but never hands to the app containers (B13)
PUBLIC_HOST="${MIKE_PUBLIC_HOST:-ailegal.nexless.cloud}"
STAGING_PORT="${MIKE_STAGING_PORT:-8721}"
PROD_PORT="${MIKE_PROD_PORT:-8716}"

die() { echo "mint-env: $*" >&2; exit 1; }

mint_jwt() { # mint_jwt <secret> <role>
  python3 - "$1" "$2" <<'PY'
import base64, hashlib, hmac, json, sys, time
secret, role = sys.argv[1], sys.argv[2]
b64 = lambda b: base64.urlsafe_b64encode(b).rstrip(b"=").decode()
now = int(time.time())
header = b64(json.dumps({"alg": "HS256", "typ": "JWT"}, separators=(",", ":")).encode())
payload = b64(json.dumps({"iss": "supabase", "role": role, "iat": now, "exp": now + 10 * 365 * 86400}, separators=(",", ":")).encode())
sig = b64(hmac.new(secret.encode(), f"{header}.{payload}".encode(), hashlib.sha256).digest())
print(f"{header}.{payload}.{sig}")
PY
}

mode_block() { # mode_block <staging|production>
  case "$1" in
    staging)
      cat <<EOF
MIKE_MODE=staging
NODE_ENV=development
EDGE_PORT=$STAGING_PORT
FRONTEND_URL=http://127.0.0.1:$STAGING_PORT
API_PUBLIC_URL=http://127.0.0.1:$STAGING_PORT/api
SUPABASE_PUBLIC_URL=http://127.0.0.1:$STAGING_PORT
R2_PUBLIC_ENDPOINT_URL=http://127.0.0.1:$STAGING_PORT
EOF
      ;;
    production)
      cat <<EOF
MIKE_MODE=production
NODE_ENV=production
EDGE_PORT=$PROD_PORT
FRONTEND_URL=https://$PUBLIC_HOST
API_PUBLIC_URL=https://$PUBLIC_HOST/api
SUPABASE_PUBLIC_URL=https://$PUBLIC_HOST
R2_PUBLIC_ENDPOINT_URL=https://$PUBLIC_HOST
EOF
      ;;
    *) die "mode must be staging or production" ;;
  esac
}

# Internal (network-only) credentials replacing the upstream defaults postgres/postgres and
# rustfsadmin/rustfsadmin. Alphanumeric so they are safe inside connection-string URLs.
internal_block() {
  echo "PG_PASSWORD=$(tr -dc 'A-Za-z0-9' </dev/urandom | head -c 40)"
  echo "PG_AUTH_PASSWORD=$(tr -dc 'A-Za-z0-9' </dev/urandom | head -c 40)"
  echo "PG_AUTHENTICATOR_PASSWORD=$(tr -dc 'A-Za-z0-9' </dev/urandom | head -c 40)"
  storage_block
}

# Access key: 20 characters (the S3 / MinIO-compatible ceiling), 16 of them random from
# [A-Za-z0-9] — about 95 bits. Secret: 40 random characters (B14; was 12 random a-z0-9).
storage_block() {
  echo "STORAGE_ACCESS_KEY=mike$(tr -dc 'A-Za-z0-9' </dev/urandom | head -c 16)"
  echo "STORAGE_SECRET_KEY=$(tr -dc 'A-Za-z0-9' </dev/urandom | head -c 40)"
}

# rotate-internal: add the internal credential lines to an existing .env that predates them.
# Does NOT change the running database: apply them with the ALTER ROLE steps in the README.
# rotate-internal: write ./.env.internal. Any PG_*/STORAGE_* lines still in ./.env (a pre-B13
# deployment) are MOVED over unchanged — they match the running database and store — and only the
# keys that are missing get minted. With no such lines everything is minted fresh, which means the
# ALTER ROLE steps in the README (and a RustFS re-key: recreate storage + createbucket) must follow.
cmd_rotate_internal() {
  [ -e "$ENV_FILE" ] || die "$ENV_FILE missing; run init first"
  [ -e "$INTERNAL_FILE" ] && die "$INTERNAL_FILE exists; move it aside to re-mint"
  local carried minted=""
  carried="$(grep -E '^(PG_PASSWORD|PG_AUTH_PASSWORD|PG_AUTHENTICATOR_PASSWORD|STORAGE_ACCESS_KEY|STORAGE_SECRET_KEY)=' "$ENV_FILE" || true)"
  umask 077
  {
    echo "# Mike v2 — internal credentials. Interpolated by compose, never loaded into app containers. Never commit."
    [ -n "$carried" ] && echo "$carried"
    internal_block | while IFS= read -r line; do
      k="${line%%=*}"
      if ! printf '%s\n' "$carried" | grep -qE "^$k="; then echo "$line"; minted="$minted $k"; fi
    done
  } > "$INTERNAL_FILE"
  if [ -n "$carried" ]; then
    local tmp; tmp="$(mktemp)"
    grep -vE '^(PG_PASSWORD|PG_AUTH_PASSWORD|PG_AUTHENTICATOR_PASSWORD|STORAGE_ACCESS_KEY|STORAGE_SECRET_KEY)=|^# --- internal credentials' "$ENV_FILE" > "$tmp"
    cat "$tmp" > "$ENV_FILE"; rm -f "$tmp"
    echo "mint-env: moved $(printf '%s\n' "$carried" | wc -l) existing line(s) from $ENV_FILE into $INTERNAL_FILE; minted the rest"
  else
    echo "mint-env: minted all internal credentials into $INTERNAL_FILE — apply them to the running stack per the README before 'up'"
  fi
}

# rotate-storage: re-key RustFS. Only the two STORAGE_* lines change; the Postgres lines are kept
# byte-for-byte. RustFS takes the new root keys on recreate and keeps its data, so `up` is the whole
# apply step. The previous file stays as .env.internal.old until the rotation is verified (F6).
cmd_rotate_storage() {
  [ -e "$INTERNAL_FILE" ] || die "$INTERNAL_FILE missing; run rotate-internal first"
  [ -e "$INTERNAL_FILE.old" ] && die "$INTERNAL_FILE.old exists; verify and delete the last rotation first"
  grep -qE '^STORAGE_ACCESS_KEY=' "$INTERNAL_FILE" || die "$INTERNAL_FILE has no STORAGE_ACCESS_KEY line"
  umask 077
  cp -p "$INTERNAL_FILE" "$INTERNAL_FILE.old"
  # new file built beside the old one (same filesystem, mode 600 from mktemp), then renamed over it:
  # the swap is atomic and a failure leaves .env.internal untouched
  local tmp; tmp="$(mktemp "$INTERNAL_FILE.XXXXXX")"
  trap 'rm -f "$tmp"' EXIT
  { grep -vE '^STORAGE_(ACCESS|SECRET)_KEY=' "$INTERNAL_FILE"; storage_block; } > "$tmp"
  mv "$tmp" "$INTERNAL_FILE"; trap - EXIT
  chmod 600 "$INTERNAL_FILE" "$INTERNAL_FILE.old"
  echo "mint-env: re-minted STORAGE_ACCESS_KEY and STORAGE_SECRET_KEY in $INTERNAL_FILE (previous kept as $INTERNAL_FILE.old); apply with ./ailegal.sh up"
}

MODE_KEYS='MIKE_MODE|NODE_ENV|EDGE_PORT|FRONTEND_URL|API_PUBLIC_URL|SUPABASE_PUBLIC_URL|R2_PUBLIC_ENDPOINT_URL'

cmd_init() {
  local mode="${1:-}" old="${2:-}"
  [ -n "$mode" ] || die "init needs a mode"
  [ -e "$ENV_FILE" ] && die "$ENV_FILE exists; use 'mode' to switch topology"
  local jwt; jwt="$(openssl rand -hex 32)"
  umask 077
  {
    echo "# Mike v2 — MERCURY root env. Written by deploy/mercury/mint-env.sh on $(date -u +%Y-%m-%dT%H:%MZ)."
    echo "# Never commit. Switch topology with: deploy/mercury/mint-env.sh mode <staging|production>"
    echo
    echo "# --- topology (managed by 'mode') ---"
    mode_block "$mode"
    echo
    echo "# --- auth posture ---"
    echo "GOTRUE_DISABLE_SIGNUP=true"
    echo "GOTRUE_MAILER_AUTOCONFIRM=false"
    echo "GOTRUE_EXTERNAL_GOOGLE_ENABLED=false"
    echo "API_BASE_URL=http://backend:3001"
    echo "SENTRY_DISABLED=true"
    echo
    echo "# --- secrets (minted once) ---"
    echo "JWT_SECRET=$jwt"
    echo "SUPABASE_PUBLISHABLE_KEY=$(mint_jwt "$jwt" anon)"
    echo "SUPABASE_SECRET_KEY=$(mint_jwt "$jwt" service_role)"
    for k in DOWNLOAD_SIGNING_SECRET USER_API_KEYS_ENCRYPTION_SECRET MCP_CONNECTORS_ENCRYPTION_SECRET SPOTLIGHT_NONCE_SECRET AUTH_HANDOFF_ENCRYPTION_SECRET; do
      echo "$k=$(openssl rand -hex 32)"
    done
    echo
    echo "# --- model providers (fill in; the app also accepts per-user keys in Settings) ---"
    for k in ANTHROPIC_API_KEY GEMINI_API_KEY OPENAI_API_KEY OPENROUTER_API_KEY; do
      local v=""
      if [ -n "$old" ] && [ -r "$old" ]; then v="$(grep -E "^$k=" "$old" | head -1 | cut -d= -f2- || true)"; fi
      echo "$k=$v"
    done
  } > "$ENV_FILE"
  { echo "# Mike v2 — internal credentials. Interpolated by compose, never loaded into app containers. Never commit."; internal_block; } > "$INTERNAL_FILE"
  echo "mint-env: wrote $ENV_FILE ($mode) and $INTERNAL_FILE"
}

cmd_mode() {
  local mode="${1:-}"; [ -n "$mode" ] || die "mode needs staging or production"
  [ -e "$ENV_FILE" ] || die "$ENV_FILE missing; run init first"
  local tmp; tmp="$(mktemp)"
  grep -vE "^($MODE_KEYS)=" "$ENV_FILE" | sed '/^# --- topology (managed by .mode.) ---$/,/^$/d' > "$tmp"
  {
    head -3 "$ENV_FILE" | grep -E '^#' || true
    echo "# --- topology (managed by 'mode') ---"
    mode_block "$mode"
    echo
    grep -vE '^# Mike v2 — MERCURY root env|^# Never commit' "$tmp" | sed '1{/^$/d}'
  } > "$tmp.2"
  umask 077; cat "$tmp.2" > "$ENV_FILE"; rm -f "$tmp" "$tmp.2"
  echo "mint-env: $ENV_FILE switched to $mode"
}

case "${1:-}" in
  init) shift; cmd_init "$@" ;;
  mode) shift; cmd_mode "$@" ;;
  rotate-internal) cmd_rotate_internal ;;
  rotate-storage) cmd_rotate_storage ;;
  *) sed -n '2,18p' "$0"; exit 2 ;;
esac
