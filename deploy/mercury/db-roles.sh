#!/usr/bin/env bash
# First-boot init (replaces upstream docker/db-init/roles.sql): give the two service roles the
# same password as the superuser, taken from POSTGRES_PASSWORD, so no credential is hard-coded.
# Runs as supabase_admin: in the Supabase image "postgres" is not a superuser and cannot alter
# privileged roles.
set -euo pipefail
psql -v ON_ERROR_STOP=1 -U supabase_admin -d postgres <<SQL
alter role supabase_auth_admin with login password '${POSTGRES_PASSWORD}';
alter role authenticator with login password '${POSTGRES_PASSWORD}';
SQL
