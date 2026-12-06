#!/usr/bin/env bash
# Nightly Mike v2 database backup (C5). Run by the ailegal-backup systemd user timer
# (`./ailegal.sh backup:install-timer`), or by hand.
#
#   1. ./ailegal.sh db:backup            -> $ROOT/backups/mike-v2-<UTC>.sql.gz (600, atomic)
#   2. copy it to $MIKE_BACKUP_MIRROR     (default ~/backups/ailegal-v2, ideally another disk)
#   3. keep the newest $MIKE_BACKUP_KEEP  (default 7) in each place; older dumps are removed
#
# Pruning only ever touches files named mike-v2-*.sql.gz in those two directories, and only
# after today's dump exists and passed `gzip -t` in both places.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
SRC="${MIKE_BACKUP_DIR:-$ROOT/backups}"
MIRROR="${MIKE_BACKUP_MIRROR:-$HOME/backups/ailegal-v2}"
KEEP="${MIKE_BACKUP_KEEP:-7}"
case "$KEEP" in ''|*[!0-9]*) echo "backup-nightly: MIKE_BACKUP_KEEP must be a number" >&2; exit 2 ;; esac
[ "$KEEP" -ge 1 ] || { echo "backup-nightly: MIKE_BACKUP_KEEP must be >= 1" >&2; exit 2; }

log() { printf '%s backup-nightly: %s\n' "$(date -u +%FT%TZ)" "$*"; }

"$ROOT/ailegal.sh" db:backup
latest="$(ls -1t "$SRC"/mike-v2-*.sql.gz 2>/dev/null | head -1 || true)"
[ -n "$latest" ] || { echo "backup-nightly: no dump found in $SRC" >&2; exit 1; }
gzip -t "$latest"
umask 077; mkdir -p "$MIRROR"; chmod 700 "$MIRROR"
cp -p "$latest" "$MIRROR/.$(basename "$latest").part"
mv "$MIRROR/.$(basename "$latest").part" "$MIRROR/$(basename "$latest")"
gzip -t "$MIRROR/$(basename "$latest")"
log "wrote $(basename "$latest") ($(du -h "$latest" | cut -f1)) to $SRC and $MIRROR"

prune() { # prune <dir>: keep the newest $KEEP mike-v2-*.sql.gz
  local dir="$1" f n=0
  while IFS= read -r f; do
    n=$((n + 1)); [ "$n" -le "$KEEP" ] && continue
    rm -f -- "$f" && log "pruned $f"
  done < <(ls -1t "$dir"/mike-v2-*.sql.gz 2>/dev/null)
}
prune "$SRC"; prune "$MIRROR"
log "kept $(ls -1 "$SRC"/mike-v2-*.sql.gz | wc -l) in $SRC, $(ls -1 "$MIRROR"/mike-v2-*.sql.gz | wc -l) in $MIRROR"
