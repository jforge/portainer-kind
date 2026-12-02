#!/usr/bin/env bash
# Write two kubeconfig files for the kind cluster (mode 600).
# Usage: scripts/kubeconfig.sh [OUT_DIR]      (default: kubeconfig/)
#   <cluster>-direct.yaml     goes straight to the kind API server with the cluster-admin certificate.
#                             It works on this host only (127.0.0.1).
#   <cluster>-portainer.yaml  goes through Portainer with a token of the Portainer admin user.
#                             Portainer is the entry point: its user rights apply and it logs the access.
. "$(dirname "$0")/lib.sh"

OUT=${1:-kubeconfig}
kind get clusters 2>/dev/null | grep -qx "$CLUSTER_NAME" || die "kind cluster $CLUSTER_NAME does not exist. Run scripts/up.sh first."
(umask 077; mkdir -p "$OUT")

DIRECT="$OUT/$CLUSTER_NAME-direct.yaml"
(umask 077; kind get kubeconfig --name "$CLUSTER_NAME" > "$DIRECT")
log "written: $DIRECT"

login
id=$(endpoint_id "$CLUSTER_NAME")
[ -n "$id" ] || die "Portainer has no environment $CLUSTER_NAME. Run scripts/up.sh first."
VIA="$OUT/$CLUSTER_NAME-portainer.yaml"
(umask 077; api -G "$API/kubernetes/config" --data-urlencode "ids=[$id]" > "$VIA")
grep -q 'clusters' "$VIA" || die "Portainer did not return a kubeconfig: $(head -c 300 "$VIA")"
log "written: $VIA"
log "test: kubectl --kubeconfig $VIA get nodes"
