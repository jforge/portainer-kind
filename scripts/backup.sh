#!/usr/bin/env bash
# Save a Portainer backup (users, settings, environments, stacks) to backups/.
# Set BACKUP_PASSWORD to encrypt the backup. The kind cluster workloads are NOT in this backup.
. "$(dirname "$0")/lib.sh"

login
umask 077  # backups contain secrets (for example registry passwords)
mkdir -p backups
out="backups/portainer-backup-$(date +%Y%m%d-%H%M%S).tar.gz"
export BACKUP_PASSWORD=${BACKUP_PASSWORD:-}
code=$(api -o "$out" -w '%{http_code}' -X POST "$API/backup" -H 'Content-Type: application/json' \
  -d @<(python3 -c 'import json,os; print(json.dumps({"password": os.environ["BACKUP_PASSWORD"]}))'))
[ "$code" = 200 ] || { rm -f "$out"; die "backup failed (HTTP $code)"; }
log "backup written: $out"
