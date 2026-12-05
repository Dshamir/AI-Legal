#!/usr/bin/env bash
# First-boot init (replaces upstream docker/db-init/roles.sql): give the two service roles the
# same password as the superuser, taken from POSTGRES_PASSWORD, so no credential is hard-coded.
# Runs as supabase_admin: in the Supabase image "postgres" is not a superuser and cannot alter
# privileged roles.
set -euo pipefail
# The password is passed as a psql variable and quoted with :'pw', never spliced into the SQL text.
psql -v ON_ERROR_STOP=1 -v pw="$POSTGRES_PASSWORD" -U supabase_admin -d postgres <<'SQL'
alter role supabase_auth_admin with login password :'pw';
alter role authenticator with login password :'pw';
SQL
