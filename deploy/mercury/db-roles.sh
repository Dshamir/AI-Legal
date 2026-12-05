#!/usr/bin/env bash
# First-boot init (replaces upstream docker/db-init/roles.sql): set the two service-role passwords
# from POSTGRES_AUTH_PASSWORD / POSTGRES_AUTHENTICATOR_PASSWORD (B12: one password per role);
# each falls back to POSTGRES_PASSWORD so an older .env still boots.
# Runs as supabase_admin: in the Supabase image "postgres" is not a superuser and cannot alter
# privileged roles.
set -euo pipefail
# The password is passed as a psql variable and quoted with :'pw', never spliced into the SQL text.
psql -v ON_ERROR_STOP=1 \
  -v auth_pw="${POSTGRES_AUTH_PASSWORD:-$POSTGRES_PASSWORD}" \
  -v authenticator_pw="${POSTGRES_AUTHENTICATOR_PASSWORD:-$POSTGRES_PASSWORD}" \
  -U supabase_admin -d postgres <<'SQL'
alter role supabase_auth_admin with login password :'auth_pw';
alter role authenticator with login password :'authenticator_pw';
SQL
