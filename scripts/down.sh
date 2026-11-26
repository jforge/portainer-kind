#!/usr/bin/env bash
# Stop Portainer and delete the kind cluster.
# Usage: scripts/down.sh [--purge]
#   --purge: also delete the Portainer data volume (users, settings, environments). Make a backup first.
. "$(dirname "$0")/lib.sh"

if [ "${1:-}" = "--purge" ]; then
  log "stopping Portainer and deleting its data volume"
  docker compose down -v
else
  log "stopping Portainer (data volume is kept)"
  docker compose down
fi

if kind get clusters 2>/dev/null | grep -qx "$CLUSTER_NAME"; then
  log "deleting kind cluster $CLUSTER_NAME"
  kind delete cluster --name "$CLUSTER_NAME"
fi
