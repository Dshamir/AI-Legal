#!/usr/bin/env bash
# ailegal.sh — thin operator wrapper for the MERCURY Mike v2 stack.
#
# Upstream (open-legal-products/mike) owns docker-compose.yml. This script only adds the
# MERCURY layer (deploy/mercury/) and the handful of operator verbs the old script had.
#
#   ./ailegal.sh up | down | restart | ps | logs [svc] | build | health | smoke
#   ./ailegal.sh env:init <staging|production>   # mint ./.env (once)
#   ./ailegal.sh mode <staging|production>       # re-point ./.env, then `up` to apply
#   ./ailegal.sh accounts:create <email>         # confirmed user; password from $MIKE_NEW_PW or generated
#   ./ailegal.sh accounts:list
#   ./ailegal.sh accounts:smoke                  # once: dedicated smoke login, kept in ./.env.internal (C4)
#   ./ailegal.sh mail                            # last Mailpit messages (recovery links live here)
#   ./ailegal.sh db:psql [sql] | db:backup | db:restore <file.sql.gz>
#   ./ailegal.sh backup:install-timer            # nightly db:backup + mirror copy, keep 7 (C5)
#   ./ailegal.sh cutover                         # stop the legacy v1 edge on 8716, go production, up
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT="${MIKE_PROJECT:-ailegalv2}"
# Interpolation reads ./.env plus ./.env.internal (Postgres/RustFS credentials, B13). Only the
# former is loaded into containers by upstream's env_file, so the backend never sees PG_*.
# Without .env.internal the auth/rest URLs would interpolate to an empty password, so refuse to
# run any stack verb instead of starting a half-configured stack.
COMPOSE=(docker compose -p "$PROJECT" --env-file "$ROOT/.env" --env-file "$ROOT/.env.internal" -f "$ROOT/docker-compose.yml" -f "$ROOT/deploy/mercury/docker-compose.mercury.yml")
need_internal() { [ -r "$ROOT/.env.internal" ] || die "$ROOT/.env.internal missing — run deploy/mercury/mint-env.sh rotate-internal (see deploy/mercury/README.md)"; }
BACKUP_DIR="${MIKE_BACKUP_DIR:-$ROOT/backups}"
LEGACY_EDGE="${MIKE_LEGACY_EDGE:-ailegal-nginx-1}"

cd "$ROOT"
[ -f .env ] && set -a && . ./.env && set +a
EDGE="http://127.0.0.1:${EDGE_PORT:-8716}"

say()  { printf '\033[1;34m[ailegal]\033[0m %s\n' "$*"; }
pass() { printf '  \033[1;32mPASS\033[0m %s\n' "$*"; }
fail() { printf '  \033[1;31mFAIL\033[0m %s\n' "$*"; }
die()  { echo "ailegal: $*" >&2; exit 1; }
need_env() { [ -f .env ] || die "no ./.env — run: ./ailegal.sh env:init <staging|production>"; need_internal; }

# Run a command inside the compose network (curl image), for admin/auth/mail calls that
# must never leave the host.
innet() { docker run --rm --network "${PROJECT}_default" -e SUPABASE_SECRET_KEY "$@"; }

cmd_up()      { need_env; GIT_SHA="$(git -C "$ROOT" rev-parse --short HEAD 2>/dev/null || true)" "${COMPOSE[@]}" up -d --remove-orphans "$@"; }
cmd_down()    { "${COMPOSE[@]}" down "$@"; }
cmd_restart() { "${COMPOSE[@]}" restart "$@"; }
cmd_ps()      { "${COMPOSE[@]}" ps; }
cmd_logs()    { "${COMPOSE[@]}" logs -f --tail=200 "$@"; }
cmd_build()   { need_env; GIT_SHA="$(git -C "$ROOT" rev-parse --short HEAD 2>/dev/null || true)" "${COMPOSE[@]}" build "$@"; }

cmd_health() {
  need_env
  say "edge $EDGE"
  "${COMPOSE[@]}" ps --format 'table {{.Service}}\t{{.Status}}'
  local code; code="$(curl -s -o /dev/null -w '%{http_code}' --max-time 10 "$EDGE/health" || true)"
  [ "$code" = "200" ] && pass "/health $code" || { fail "/health $code"; return 1; }
}

# The smoke login comes from the caller's environment or, failing that, from the two MIKE_SMOKE_*
# lines in ./.env.internal written by accounts:smoke (C4). Nothing else is read from that file here.
smoke_creds() {
  local k v
  for k in MIKE_SMOKE_EMAIL MIKE_SMOKE_PASSWORD; do
    [ -n "${!k:-}" ] && continue
    v="$(grep -E "^$k=" "$ROOT/.env.internal" 2>/dev/null | tail -1 | cut -d= -f2-)" || true
    if [ -n "$v" ]; then printf -v "$k" '%s' "$v"; export "${k?}"; fi
  done
  return 0
}

cmd_smoke() {
  need_env; smoke_creds
  local rc=0 code body
  say "smoke against $EDGE"
  code="$(curl -s -o /dev/null -w '%{http_code}' --max-time 15 "$EDGE/health" || true)"; [ "$code" = 200 ] && pass "backend /health $code" || { fail "backend /health $code"; rc=1; }
  code="$(curl -s -o /dev/null -w '%{http_code}' --max-time 20 "$EDGE/login" || true)"; [ "$code" = 200 ] && pass "frontend /login $code" || { fail "frontend /login $code"; rc=1; }
  code="$(curl -s -o /dev/null -w '%{http_code}' --max-time 15 "$EDGE/auth/v1/health" || true)"; [ "$code" = 200 ] && pass "gotrue via edge $code" || { fail "gotrue via edge $code"; rc=1; }
  code="$(curl -s -o /dev/null -w '%{http_code}' --max-time 15 -I "$EDGE/mike/" || true)"; case "$code" in 200|400|403|404) pass "storage route via edge $code" ;; *) fail "storage route via edge $code"; rc=1 ;; esac
  body="$(curl -s --max-time 15 -X POST "$EDGE/api/auth/login" -H 'Content-Type: application/json' -H "Origin: ${FRONTEND_URL}" -d '{"email":"smoke@invalid.local","password":"not-a-real-password"}' -o /dev/null -w '%{http_code}' || true)"
  case "$body" in 400|401|422) pass "auth login route answers $body for bad credentials" ;; *) fail "auth login route $body"; rc=1 ;; esac
  smoke_ratelimit_keys || rc=1
  smoke_gotrue_ratelimit || rc=1
  smoke_mail_relay || rc=1
  if [ -n "${MIKE_SMOKE_EMAIL:-}" ] && [ -n "${MIKE_SMOKE_PASSWORD:-}" ]; then
    local jar; jar="$(mktemp)"
    # body on stdin from the printf builtin: the password never appears in a process's arguments (B17)
    code="$(printf '{"email":"%s","password":"%s"}' "$MIKE_SMOKE_EMAIL" "$MIKE_SMOKE_PASSWORD" \
      | curl -s -c "$jar" --max-time 20 -X POST "$EDGE/api/auth/login" -H 'Content-Type: application/json' -H "Origin: ${FRONTEND_URL}" --data-binary @- -o /dev/null -w '%{http_code}' || true)"
    [ "$code" = 200 ] && pass "real login $code" || { fail "real login $code"; rc=1; }
    code="$(curl -s -b "$jar" --max-time 20 "$EDGE/api/auth/session" -H "Origin: ${FRONTEND_URL}" -o /dev/null -w '%{http_code}' || true)"
    [ "$code" = 200 ] && pass "session with cookie $code" || { fail "session with cookie $code"; rc=1; }
    code="$(curl -s -b "$jar" --max-time 20 "$EDGE/api/projects" -H "Origin: ${FRONTEND_URL}" -o /dev/null -w '%{http_code}' || true)"
    [ "$code" = 200 ] && pass "GET /api/projects $code" || { fail "GET /api/projects $code"; rc=1; }
    smoke_upload "$jar" || rc=1
    rm -f "$jar"
  else
    say "set MIKE_SMOKE_EMAIL + MIKE_SMOKE_PASSWORD to add a real login to the smoke"
  fi
  [ $rc -eq 0 ] && say "smoke PASS" || say "smoke FAIL"
  return $rc
}

# Rate limits must key on the client, not on the edge (B18, roaster r7). Cloudflare appends the client
# address to X-Forwarded-For; the edge passes it through untouched and the backend keys on its last
# entry. Two random documentation-range addresses (RFC 5737) are each hit twice: each must count down
# by exactly one, and the second must start fresher than the first ended. A shared bucket fails that
# even with other traffic in between; only a window reset between probes could hide it. Checked on
# /api/projects (via the frontend) and /health (edge straight to the backend).
ratelimit_remaining() {  # <path> <x-forwarded-for>
  curl -s -o /dev/null -D - --max-time 10 "$EDGE$1" -H "X-Forwarded-For: $2" \
    | tr -d '\r' | awk -F': ' 'tolower($1) == "ratelimit-remaining" { print $2 }'
}
# B19: GoTrue limits per client only when GOTRUE_RATE_LIMIT_HEADER is set; the edge derives that
# key from CF-Connecting-IP with IPv6 cut to its /64 (roaster r8). /token allows a burst of 30,
# then 150 per 5 min. One TEST-NET IPv6 address spends its burst on bad logins and must get
# GoTrue's own 429 (over_request_rate_limit); another address in the same /64 must be limited
# too; an IPv4 address must still get exactly 400. Unset header: no 429 at all.
_gotrue_bad_login() {  # <cf-connecting-ip> -> "<code> <body>"
  curl -s -w ' %{http_code}' --max-time 10 -X POST "$EDGE/auth/v1/token?grant_type=password" \
    -H "CF-Connecting-IP: $1" -H 'Content-Type: application/json' \
    -d '{"email":"smoke-ratelimit@invalid.local","password":"not-a-real-password"}' \
    | awk '{ code = $NF; $NF = ""; print code, $0 }'
}
smoke_gotrue_ratelimit() {
  local -; set +e +o pipefail
  local net a a2 b i out hit=0 same other
  net="2001:db8:$(printf '%x' $((RANDOM)))"; a="$net:1::a1"; a2="$net:1:ffff::2"
  b="198.51.100.$((RANDOM % 250 + 1))"
  for i in $(seq 1 40); do
    out="$(_gotrue_bad_login "$a")"
    case "$out" in "429 "*over_request_rate_limit*) hit=$i; break ;; esac
  done
  same="$(_gotrue_bad_login "$a2")"; other="$(_gotrue_bad_login "$b")"
  if [ "$hit" -eq 0 ]; then
    fail "gotrue never limited $a in 40 bad logins (GOTRUE_RATE_LIMIT_HEADER or edge key missing?)"; return 1
  fi
  case "$same" in "429 "*over_request_rate_limit*) ;; *)
    fail "gotrue did not limit $a2, same /64 as $a (${same%% *})"; return 1 ;; esac
  case "$other" in "400 "*) ;; *)
    fail "gotrue limits look shared or broken: $b got ${other%% *}"; return 1 ;; esac
  pass "gotrue limits per client ($a 429 at try $hit, same /64 429, $b 400)"
}

# B5: GoTrue's SMTP relay in the backend greets the auth container and refuses any other
# (MAIL_RELAY_ALLOWED_HOSTS). Only a greeting and QUIT: no message is ever sent.
smoke_mail_relay() {
  local -; set +e +o pipefail
  local ok bad
  ok="$("${COMPOSE[@]}" exec -T auth sh -c '(sleep 2; printf "QUIT\r\n") | nc -w 5 backend 2525' 2>/dev/null | head -1 | tr -d '\r')"
  bad="$("${COMPOSE[@]}" exec -T edge sh -c '(sleep 2; printf "QUIT\r\n") | nc -w 5 backend 2525' 2>/dev/null | head -1 | tr -d '\r')"
  case "$ok" in "220 "*"Mike mail relay"*) ;; *) fail "mail relay greeting to auth: '${ok:-none}'"; return 1 ;; esac
  case "$bad" in
    "554 "*) pass "mail relay greets auth, refuses edge (554)" ;;
    *) fail "mail relay did not refuse edge: '${bad:-none}'"; return 1 ;;
  esac
}

smoke_ratelimit_keys() {
  local -; set +e +o pipefail  # report, never abort, even when called outside `|| rc=1`
  local path a b ra1 ra2 rb1 rb2 v rc=0
  for path in /api/projects /health; do
    a="192.0.2.$((RANDOM % 250 + 1))"; b="198.51.100.$((RANDOM % 250 + 1))"
    ra1="$(ratelimit_remaining "$path" "$a")"; ra2="$(ratelimit_remaining "$path" "$a")"
    rb1="$(ratelimit_remaining "$path" "$b")"; rb2="$(ratelimit_remaining "$path" "$b")"
    for v in "$ra1" "$ra2" "$rb1" "$rb2"; do
      case "$v" in ''|*[!0-9]*) fail "$path rate-limit headers missing or odd ('$ra1' '$ra2' '$rb1' '$rb2')"; rc=1; continue 2 ;; esac
    done
    if [ "$ra2" -eq $((ra1 - 1)) ] && [ "$rb2" -eq $((rb1 - 1)) ] && [ "$rb1" -gt "$ra2" ]; then
      pass "$path rate limits keyed per client ($a $ra1->$ra2, $b $rb1->$rb2)"
    else
      fail "$path rate limits look shared ($a $ra1->$ra2, $b $rb1->$rb2)"; rc=1
    fi
  done
  return $rc
}

# Upload round-trip (C1): create an upload session for a synthetic PDF, PUT it to the presigned
# URL (which goes through the edge's /mike/ route when R2_PUBLIC_ENDPOINT_URL is the edge), seal
# it, wait for processing, then delete the resulting document. Needs an authenticated cookie jar.
smoke_upload() {
  local jar="$1" pdf sid fid url ctype code body status doc
  pdf="$(mktemp --suffix=.pdf)"
  printf '%%PDF-1.4\n1 0 obj<</Type/Catalog/Pages 2 0 R>>endobj\n2 0 obj<</Type/Pages/Kids[3 0 R]/Count 1>>endobj\n3 0 obj<</Type/Page/Parent 2 0 R/MediaBox[0 0 200 200]>>endobj\ntrailer<</Root 1 0 R>>\n%%%%EOF\n' > "$pdf"
  local size; size="$(stat -c%s "$pdf")"
  body="$(curl -s -b "$jar" --max-time 20 -X POST "$EDGE/api/upload-sessions" -H 'Content-Type: application/json' -H "Origin: ${FRONTEND_URL}" \
    -d "{\"purpose\":\"document_create\",\"destination\":{\"scope\":\"standalone\"},\"files\":[{\"client_id\":\"smoke-1\",\"filename\":\"ailegal-smoke.pdf\",\"size_bytes\":$size}]}" || true)"
  sid="$(printf '%s' "$body" | python3 -c 'import json,sys; d=json.load(sys.stdin); print(d.get("session",d).get("id",""))' 2>/dev/null || true)"
  fid="$(printf '%s' "$body" | python3 -c 'import json,sys; d=json.load(sys.stdin); print(d["files"][0]["id"])' 2>/dev/null || true)"
  url="$(printf '%s' "$body" | python3 -c 'import json,sys; d=json.load(sys.stdin); print(d["files"][0]["upload"]["url"])' 2>/dev/null || true)"
  ctype="$(printf '%s' "$body" | python3 -c 'import json,sys; d=json.load(sys.stdin); print(d["files"][0]["upload"]["headers"]["Content-Type"])' 2>/dev/null || true)"
  if [ -z "$sid" ] || [ -z "$url" ]; then fail "upload session create: $(printf '%s' "$body" | head -c 160)"; rm -f "$pdf"; return 1; fi
  pass "upload session created ($sid)"
  code="$(curl -s --max-time 60 -X PUT "$url" -H "Content-Type: $ctype" --data-binary "@$pdf" -o /dev/null -w '%{http_code}' || true)"
  rm -f "$pdf"
  [ "$code" = 200 ] && pass "presigned PUT via $(printf '%s' "$url" | sed -E 's#(https?://[^/]+).*#\1#') $code" || { fail "presigned PUT $code"; return 1; }
  code="$(curl -s -b "$jar" --max-time 30 -X POST "$EDGE/api/upload-sessions/$sid/files/$fid/complete" -H 'Content-Type: application/json' -H "Origin: ${FRONTEND_URL}" -d '{}' -o /dev/null -w '%{http_code}' || true)"
  case "$code" in 200|202) pass "seal $code" ;; *) fail "seal $code"; return 1 ;; esac
  status=""; doc=""
  for _ in $(seq 1 30); do
    body="$(curl -s -b "$jar" --max-time 20 "$EDGE/api/upload-sessions/$sid" -H "Origin: ${FRONTEND_URL}" || true)"
    status="$(printf '%s' "$body" | python3 -c 'import json,sys; d=json.load(sys.stdin); f=d["files"][0]; print(f.get("status","-") or "-", f.get("error_code") or "-", f.get("resource_id") or (f.get("result") or {}).get("document_id") or "-")' 2>/dev/null || true)"
    case "$status" in pending_upload*|uploaded*|verifying*|processing*|queued*|"") sleep 2 ;; *) break ;; esac
  done
  # shellcheck disable=SC2086  # intentional split of "status error_code resource_id"
  set -- $status; status="${1:--}"; local err="${2:--}"; doc="${3:--}"; [ "$doc" = "-" ] && doc=""
  local outcome=0
  if [ "$err" != "-" ] || [ "$status" = "error" ] || [ "$status" = "failed" ]; then fail "upload processing: status=$status error=$err"; outcome=1
  else pass "upload processed: status=$status${doc:+ document=$doc}"; fi
  # Cleanup runs on every exit path once a document id is known (C2). The upload session row
  # itself stays: the API only cancels sessions still in pending_upload (409 otherwise), and a
  # completed session is an ordinary application record.
  if [ -n "$doc" ]; then
    code="$(curl -s -b "$jar" --max-time 20 -X DELETE "$EDGE/api/single-documents/$doc" -H "Origin: ${FRONTEND_URL}" -o /dev/null -w '%{http_code}' || true)"
    case "$code" in 200|202|204) pass "cleanup: document deleted $code" ;; *) fail "cleanup: DELETE /api/single-documents/$doc answered $code (left in place)"; outcome=1 ;; esac
  elif [ "$outcome" = 1 ]; then
    # No document yet: cancel the session if it is still pending so nothing dangles.
    code="$(curl -s -b "$jar" --max-time 20 -X DELETE "$EDGE/api/upload-sessions/$sid" -H "Origin: ${FRONTEND_URL}" -o /dev/null -w '%{http_code}' || true)"
    say "cleanup: upload session cancel answered $code"
  fi
  return $outcome
}

cmd_env_init() { "$ROOT/deploy/mercury/mint-env.sh" init "$@"; }
cmd_mode()     { "$ROOT/deploy/mercury/mint-env.sh" mode "$@"; say "run ./ailegal.sh up to apply"; }

cmd_accounts_create() {
  need_env
  local email="${1:-}"; [ -n "$email" ] || die "accounts:create <email>"
  local pw="${MIKE_NEW_PW:-$(tr -dc 'A-Za-z0-9' </dev/urandom | head -c 16)}"
  local out
  case "$email$pw" in *[\"\\]*) die "email and password must not contain quotes or backslashes" ;; esac
  # The service key and the password travel as a curl config on stdin, written by the printf builtin:
  # neither appears in the arguments of docker or curl, where ps and /proc would show them (B17).
  out="$(printf 'header = "Authorization: Bearer %s"\nheader = "apikey: %s"\nheader = "Content-Type: application/json"\ndata = "{\\"email\\":\\"%s\\",\\"password\\":\\"%s\\",\\"email_confirm\\":true}"\n' \
      "$SUPABASE_SECRET_KEY" "$SUPABASE_SECRET_KEY" "$email" "$pw" \
    | innet -i curlimages/curl:latest -s -X POST -K - http://gateway:8000/auth/v1/admin/users)"
  if echo "$out" | grep -q '"id"'; then
    pass "created $email"
    if [ -z "${MIKE_NEW_PW:-}" ]; then
      umask 077; mkdir -p "$ROOT/.private-notes"; printf '%s\n' "$pw" > "$ROOT/.private-notes/pw-$email.txt"
      say "generated password saved to .private-notes/pw-$email.txt (gitignored) — change it after first login"
    fi
  else
    fail "$out"; return 1
  fi
}

# accounts:smoke — create the dedicated smoke account once. Its password is generated here, written
# only to ./.env.internal (mode 600, never committed) and never printed. The account owns nothing but
# what each smoke run uploads and deletes again.
cmd_accounts_smoke() {
  need_env
  grep -qE '^MIKE_SMOKE_EMAIL=' "$ROOT/.env.internal" && die "smoke account already recorded in .env.internal"
  local email="${MIKE_SMOKE_ACCOUNT:-smoke-mercury@ailegal.nexless.cloud}"
  # `|| true`: with pipefail, tr's SIGPIPE when head closes the pipe would abort the script
  local pw; pw="$(tr -dc 'A-Za-z0-9' </dev/urandom | head -c 40 || true)"
  [ "${#pw}" -eq 40 ] || die "could not generate a password"
  MIKE_NEW_PW="$pw" cmd_accounts_create "$email" >/dev/null || die "could not create $email"
  { echo "# smoke login (C4): dedicated account, used only by ./ailegal.sh smoke"
    echo "MIKE_SMOKE_EMAIL=$email"; echo "MIKE_SMOKE_PASSWORD=$pw"; } >> "$ROOT/.env.internal"
  chmod 600 "$ROOT/.env.internal"
  pass "smoke account $email created; credentials recorded in .env.internal"
}

cmd_accounts_list() {
  need_env
  "${COMPOSE[@]}" exec -T db psql -U postgres -d postgres -Atc "select email, email_confirmed_at::timestamp(0), last_sign_in_at::timestamp(0) from auth.users order by created_at;"
}

cmd_mail() {
  innet curlimages/curl:latest -s http://mailpit:8025/api/v1/messages | python3 -c 'import json,sys; d=json.load(sys.stdin); [print(m["Created"][:19], m["To"][0]["Address"], "|", m["Subject"]) for m in d.get("messages",[])]; print("total:", d.get("total",0))'
}

cmd_db_psql()   { "${COMPOSE[@]}" exec -T db psql -U postgres -d postgres ${1:+-c "$1"}; }
# dump_complete <file.sql.gz>: gzip intact and the pg_dumpall trailer present (C6)
dump_complete() { gzip -t "$1" 2>/dev/null && gunzip -c "$1" | tail -n 5 | grep -q 'PostgreSQL database cluster dump complete'; }
cmd_db_backup() {
  mkdir -p "$BACKUP_DIR"; chmod 700 "$BACKUP_DIR"; local f; f="$BACKUP_DIR/mike-v2-$(date -u +%Y%m%dT%H%M%SZ).sql.gz"
  # MIKE_BACKUP_FILE: the caller names the file (backup-nightly.sh verifies exactly that one, C6).
  # It must be a mike-v2-*.sql.gz inside BACKUP_DIR.
  if [ -n "${MIKE_BACKUP_FILE:-}" ]; then
    case "$MIKE_BACKUP_FILE" in "$BACKUP_DIR"/mike-v2-*.sql.gz) f="$MIKE_BACKUP_FILE" ;; *) die "MIKE_BACKUP_FILE must be $BACKUP_DIR/mike-v2-*.sql.gz" ;; esac
    [ ! -e "$f" ] || die "$f already exists"
  fi
  # pg_dumpall carries role password hashes and every user row: owner-only (B14)
  # written to .part and renamed only when pg_dumpall and gzip both succeed and the dump carries
  # pg_dumpall's completion trailer (C6): no truncated dump survives
  if "${COMPOSE[@]}" exec -T db pg_dumpall -U postgres | (umask 077; gzip > "$f.part") \
     && dump_complete "$f.part"; then
    mv "$f.part" "$f" && say "backup $f ($(du -h "$f" | cut -f1))"
  else
    rm -f "$f.part"; die "db:backup failed; no file written"
  fi
}
# backup:install-timer — (re)install the systemd user timer for deploy/mercury/backup-nightly.sh with
# this checkout's path. Re-run after moving the checkout (F2). Needs `loginctl enable-linger` to run
# while nobody is logged in.
cmd_backup_install_timer() {
  local dir="${XDG_CONFIG_HOME:-$HOME/.config}/systemd/user" u
  mkdir -p "$dir"
  for u in ailegal-backup.service ailegal-backup.timer; do
    sed "s#@ROOT@#$ROOT#g" "$ROOT/deploy/mercury/systemd/$u" > "$dir/$u"
  done
  systemctl --user daemon-reload
  systemctl --user enable --now ailegal-backup.timer >/dev/null
  pass "ailegal-backup.timer installed for $ROOT; next run: $(systemctl --user show ailegal-backup.timer -p NextElapseUSecRealtime --value)"
}
# db:restore — load a db:backup dump into an EMPTY database (B15). Proven procedure (staging drill
# 2026-12-06): on a fresh volume start `db` and `auth` once so GoTrue creates its full auth schema,
# then `up db` alone and run this. It connects as supabase_admin (postgres is not a superuser in the
# Supabase image) with session_replication_role=replica on every connection, because pg_dumpall
# loads tables alphabetically (auth.identities before auth.users) and reconnects per database.
# "already exists" errors are expected; anything else is printed. Refuses a database that already
# has users unless MIKE_RESTORE_FORCE=1.
cmd_db_restore() {
  local f="${1:-}"; [ -r "$f" ] || die "db:restore <file.sql.gz>"
  need_env; gzip -t "$f" || die "$f is not a valid gzip file"
  # The guard must see a real number: a failed query (db down, wrong MIKE_PROJECT, no auth schema)
  # is a refusal, never "0 users" (roaster r6).
  local users
  users="$("${COMPOSE[@]}" exec -T db psql -U supabase_admin -d postgres -Atc 'select count(*) from auth.users' 2>/dev/null)" \
    || die "cannot count auth.users (is db up for project $PROJECT, and has auth run once?)"
  case "$users" in ''|*[!0-9]*) die "unexpected auth.users count: '$users'" ;; esac
  [ "$users" = 0 ] || [ "${MIKE_RESTORE_FORCE:-}" = 1 ] || die "database already has $users user(s); restore targets an empty volume (MIKE_RESTORE_FORCE=1 to override)"
  mkdir -p "$BACKUP_DIR"; chmod 700 "$BACKUP_DIR"
  local log rc; log="$BACKUP_DIR/restore-$(date -u +%Y%m%dT%H%M%SZ).log"
  # ALTER ROLE ... PASSWORD lines are dropped: the target keeps the role passwords that match
  # ./.env.internal (a dump taken before a B12/B14 rotation would otherwise break auth and rest).
  set +e
  ( umask 077
    gunzip -c "$f" | grep -vE "^ALTER ROLE [^ ]+ WITH .*PASSWORD '" \
      | "${COMPOSE[@]}" exec -T -e PGOPTIONS='-c session_replication_role=replica' db \
          psql -v ON_ERROR_STOP=0 -U supabase_admin -d postgres > "$log" 2>&1 )
  rc=$?; set -e
  chmod 600 "$log"
  [ "$rc" = 0 ] || { tail -3 "$log" >&2; die "restore pipeline exited $rc (psql could not run or connect); see $log"; }
  local other; other="$(grep -E '^(ERROR|FATAL|psql: error|PANIC)' "$log" | grep -vE '^ERROR: +(.* already exists( with same argument types)?|multiple primary keys .*|duplicate key value violates unique constraint "schema_migrations_pkey")$' || true)"
  say "restore log $log: $(grep -cE '^(ERROR|FATAL)' "$log" || true) error line(s), expected kinds excluded below"
  if [ -n "$other" ]; then printf '%s\n' "$other" | sort | uniq -c; fail "unexpected restore errors; compare row counts before trusting this restore"; return 1; fi
  local summary
  summary="$("${COMPOSE[@]}" exec -T db psql -U supabase_admin -d postgres -Atc "select count(*)||' users, '||(select count(*) from public.schema_migrations)||' ledger rows' from auth.users")" \
    || die "restore finished but the result cannot be read"
  pass "restored $(basename "$f"): $summary"
}

cmd_cutover() {
  need_env
  say "cutover: legacy edge '$LEGACY_EDGE' -> this stack on 127.0.0.1:${MIKE_PROD_PORT:-8716}"
  if docker ps --format '{{.Names}}' | grep -qx "$LEGACY_EDGE"; then docker stop "$LEGACY_EDGE" >/dev/null && say "stopped $LEGACY_EDGE"; fi
  "$ROOT/deploy/mercury/mint-env.sh" mode production
  set -a; . ./.env; set +a
  GIT_SHA="$(git -C "$ROOT" rev-parse --short HEAD 2>/dev/null || true)" "${COMPOSE[@]}" up -d --remove-orphans
  say "waiting for edge"; for _ in $(seq 1 30); do curl -sf -o /dev/null "http://127.0.0.1:${EDGE_PORT}/health" && break; sleep 2; done
  EDGE="http://127.0.0.1:${EDGE_PORT}" cmd_smoke
}

cmd_help() { sed -n '2,18p' "$0"; }

case "${1:-help}" in
  up) shift; cmd_up "$@" ;;            down) shift; cmd_down "$@" ;;
  restart) shift; cmd_restart "$@" ;;  ps|status) cmd_ps ;;
  logs) shift; cmd_logs "$@" ;;        build) shift; cmd_build "$@" ;;
  health) cmd_health ;;                smoke) cmd_smoke ;;
  env:init) shift; cmd_env_init "$@" ;; mode) shift; cmd_mode "$@" ;;
  accounts:create) shift; cmd_accounts_create "$@" ;;
  accounts:list) cmd_accounts_list ;;  accounts:smoke) cmd_accounts_smoke ;;
  backup:install-timer) cmd_backup_install_timer ;;  mail) cmd_mail ;;
  db:psql) shift; cmd_db_psql "${1:-}" ;; db:backup) cmd_db_backup ;; db:restore) shift; cmd_db_restore "$@" ;;
  cutover) cmd_cutover ;;
  help|-h|--help) cmd_help ;;
  *) die "unknown command '$1' (try help)" ;;
esac
