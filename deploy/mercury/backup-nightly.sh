#!/usr/bin/env bash
# Nightly Mike v2 database backup (C5). Run by the ailegal-backup systemd user timer
# (`./ailegal.sh backup:install-timer`), or by hand.
#
#   1. ./ailegal.sh db:backup            -> $ROOT/backups/mike-v2-<UTC>.sql.gz (600, atomic)
#   2. copy it to $MIKE_BACKUP_MIRROR     (default ~/backups/ailegal-v2, ideally another disk)
#   3. keep the newest $MIKE_BACKUP_KEEP  (default 7) in each place; older dumps are removed
#
# Pruning only ever touches files named mike-v2-*.sql.gz in those two directories, and only
# after tonight's dump (named here, C6) passed `gzip -t` and carries pg_dumpall's completion
# trailer in both places. Order is by the UTC stamp in the name, not by mtime.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
SRC="${MIKE_BACKUP_DIR:-$ROOT/backups}"
MIRROR="${MIKE_BACKUP_MIRROR:-$HOME/backups/ailegal-v2}"
KEEP="${MIKE_BACKUP_KEEP:-7}"
case "$KEEP" in ''|*[!0-9]*) echo "backup-nightly: MIKE_BACKUP_KEEP must be a number" >&2; exit 2 ;; esac
[ "$KEEP" -ge 1 ] || { echo "backup-nightly: MIKE_BACKUP_KEEP must be >= 1" >&2; exit 2; }

log() { printf '%s backup-nightly: %s\n' "$(date -u +%FT%TZ)" "$*"; }

complete() { gzip -t "$1" 2>/dev/null && gunzip -c "$1" | tail -n 5 | grep -q 'PostgreSQL database cluster dump complete'; }

# Name the file here and hand it to db:backup, so exactly that file is checked, copied and kept (C6);
# a stray newer mtime on an old dump can no longer stand in for tonight's.
latest="$SRC/mike-v2-$(date -u +%Y%m%dT%H%M%SZ).sql.gz"
MIKE_BACKUP_DIR="$SRC" MIKE_BACKUP_FILE="$latest" "$ROOT/ailegal.sh" db:backup
complete "$latest" || { echo "backup-nightly: $latest missing or incomplete; nothing pruned" >&2; exit 1; }
umask 077; mkdir -p "$MIRROR"; chmod 700 "$MIRROR"
cp -p "$latest" "$MIRROR/.$(basename "$latest").part"
mv "$MIRROR/.$(basename "$latest").part" "$MIRROR/$(basename "$latest")"
complete "$MIRROR/$(basename "$latest")" || { echo "backup-nightly: mirror copy incomplete; nothing pruned" >&2; exit 1; }
log "wrote $(basename "$latest") ($(du -h "$latest" | cut -f1)) to $SRC and $MIRROR"

prune() { # prune <dir>: keep the newest $KEEP mike-v2-<UTC stamp>.sql.gz, ordered by the stamp in the name
  local dir="$1" f n=0
  while IFS= read -r f; do
    n=$((n + 1)); [ "$n" -le "$KEEP" ] && continue
    rm -f -- "$f" && log "pruned $f"
  done < <(find "$dir" -maxdepth 1 -type f -name 'mike-v2-*.sql.gz' -printf '%f\n' | sort -r | sed "s#^#$dir/#")
}
prune "$SRC"; prune "$MIRROR"
log "kept $(ls -1 "$SRC"/mike-v2-*.sql.gz | wc -l) in $SRC, $(ls -1 "$MIRROR"/mike-v2-*.sql.gz | wc -l) in $MIRROR"
