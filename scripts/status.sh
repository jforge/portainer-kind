#!/usr/bin/env bash
# Show the state of Portainer, the kind cluster and the Portainer environments.
. "$(dirname "$0")/lib.sh"

echo "--- Portainer container"
docker compose ps

echo "--- kind cluster $CLUSTER_NAME"
if kind get clusters 2>/dev/null | grep -qx "$CLUSTER_NAME"; then
  kind export kubeconfig --name "$CLUSTER_NAME" >/dev/null
  kubectl --context "$KCTX" get nodes
  kubectl --context "$KCTX" -n portainer get pods
else
  echo "not created (run scripts/up.sh)"
fi

echo "--- Portainer environments (Status 1 = up, 2 = down)"
if [ "$(http_code "$API/system/status")" = 200 ] && [ -f "$ADMIN_PASSWORD_FILE" ]; then
  login
  api "$API/endpoints" | py '"\n".join("%-4s %-24s Status=%s  %s" % (e["Id"], e["Name"], e["Status"], e["URL"]) for e in d)'
else
  echo "Portainer API not reachable at $API"
fi
