#!/usr/bin/env bash
# Start everything. Safe to run again: each step is skipped when it is already done.
# Usage: scripts/up.sh [--restore BACKUP_FILE]
#   --restore: restore a Portainer backup into a NEW (empty) Portainer instead of creating the admin user.
#              Set BACKUP_PASSWORD if the backup has a password.
#              Write the admin password of the backup into ADMIN_PASSWORD_FILE first.
. "$(dirname "$0")/lib.sh"

RESTORE=""
if [ "${1:-}" = "--restore" ]; then
  RESTORE=${2:?--restore needs a backup file}
  [ -f "$RESTORE" ] || die "Backup file $RESTORE not found."
  [ -f "$ADMIN_PASSWORD_FILE" ] || die "Write the admin password of the backup into $ADMIN_PASSWORD_FILE first."
fi

MANIFEST="k8s/portainer-agent-${PORTAINER_VERSION}-nodeport.yaml"
[ -f "$MANIFEST" ] || die "$MANIFEST is missing. The agent must match PORTAINER_VERSION. See README, section 'Update Portainer'."
CONTOUR="k8s/contour-${CONTOUR_VERSION}.yaml"
[ -f "$CONTOUR" ] || die "$CONTOUR is missing. Check CONTOUR_VERSION in .env."

# 1. kind cluster
if kind get clusters 2>/dev/null | grep -qx "$CLUSTER_NAME"; then
  log "kind cluster $CLUSTER_NAME exists"
  stopped=$(docker ps -aq --filter "label=io.x-k8s.kind.cluster=$CLUSTER_NAME" --filter status=exited)
  # shellcheck disable=SC2086
  [ -z "$stopped" ] || { log "starting stopped kind nodes"; docker start $stopped >/dev/null; }
  kind export kubeconfig --name "$CLUSTER_NAME" >/dev/null
  [ -n "$(docker port "${CLUSTER_NAME}-worker" 80/tcp 2>/dev/null)" ] ||
    log "WARNING: this cluster has no ingress port mappings. To add them: scripts/down.sh, then scripts/up.sh (deletes the cluster workloads)."
  [ "$NODEPORT_COUNT" = 0 ] || [ -n "$(docker port "${CLUSTER_NAME}-worker" "${NODEPORT_FIRST}/udp" 2>/dev/null)" ] ||
    log "WARNING: this cluster has no NodePort block ${NODEPORT_FIRST}+${NODEPORT_COUNT}. To add it: scripts/down.sh, then scripts/up.sh (deletes the cluster workloads)."
else
  log "creating kind cluster $CLUSTER_NAME (ingress on host ports $INGRESS_HTTP_PORT/$INGRESS_HTTPS_PORT, NodePort block $NODEPORT_FIRST+$NODEPORT_COUNT TCP and UDP)"
  # kind/render.py fills in ${...} and adds the NodePort block mappings.
  python3 -I kind/render.py kind/cluster.yaml >/dev/null || die "kind/cluster.yaml: invalid settings (see the message above)."
  kind create cluster --name "$CLUSTER_NAME" --image "$KIND_NODE_IMAGE" --wait 180s \
    --config <(python3 -I kind/render.py kind/cluster.yaml)
fi

# 2. Portainer agent in the cluster
log "applying $MANIFEST"
kubectl --context "$KCTX" apply -f "$MANIFEST" >/dev/null
# The vendored manifest stays unchanged. The agent gets AGENT_SECRET from a Secret.
kubectl --context "$KCTX" -n portainer create secret generic portainer-agent-secret \
  --from-env-file=<(grep '^AGENT_SECRET=' "$SECRETS_ENV") --dry-run=client -o yaml | kubectl --context "$KCTX" apply -f - >/dev/null
kubectl --context "$KCTX" -n portainer set env deploy/portainer-agent --from=secret/portainer-agent-secret >/dev/null
kubectl --context "$KCTX" -n portainer rollout status deploy/portainer-agent --timeout=300s

# 2b. Ingress controller (Contour + Envoy) and the default IngressClass "contour"
log "applying $CONTOUR and the IngressClass contour"
# Server-side apply: the Contour CRDs are too large for the annotation of a client-side apply.
kubectl --context "$KCTX" apply --server-side --force-conflicts -f "$CONTOUR" >/dev/null
kubectl --context "$KCTX" apply -f k8s/ingressclass-contour.yaml >/dev/null
kubectl --context "$KCTX" -n projectcontour rollout status deploy/contour --timeout=300s
kubectl --context "$KCTX" -n projectcontour rollout status ds/envoy --timeout=300s

# 3. Admin password file
if [ ! -f "$ADMIN_PASSWORD_FILE" ]; then
  log "creating random admin password in $ADMIN_PASSWORD_FILE"
  mkdir -p "$(dirname "$ADMIN_PASSWORD_FILE")"
  (umask 077; python3 -c 'import secrets; print(secrets.token_urlsafe(18))' > "$ADMIN_PASSWORD_FILE")
fi
# Only for a new admin. A restored admin (from the old Portainer) may have a shorter password.
[ -n "$RESTORE" ] || [ "$(tr -d '\n' < "$ADMIN_PASSWORD_FILE" | wc -c)" -ge 12 ] || die "The password in $ADMIN_PASSWORD_FILE must have at least 12 characters."

# 4. Portainer server
log "starting Portainer $PORTAINER_VERSION"
docker compose up -d
wait_api

# 5. Admin user (or restore). 204 = admin exists, 404 = new instance.
# setup_call URL CURL_ARGS...: POST with the setup token. Sets CODE and BODY.
setup_call() {
  local url=$1; shift
  BODY=$(curl -sk -w '\n%{http_code}' -X POST "$url" -H @<(printf 'X-Setup-Token: %s\n' "$PORTAINER_SETUP_TOKEN") "$@") \
    || die "Portainer API not reachable at $API"
  CODE=${BODY##*$'\n'}
  BODY=${BODY%$'\n'*}
}
if [ "$(http_code "$API/users/admin/check")" = 204 ]; then
  [ -z "$RESTORE" ] || die "Portainer already has data. Restore needs an empty volume: run scripts/down.sh --purge first."
  log "admin user exists"
else
  # A new Portainer refuses the first setup 5 minutes after its start. A restart opens the window again.
  started=$(docker inspect -f '{{.State.StartedAt}}' "$(docker compose ps -q portainer)")
  age=$(python3 -c 'import sys,datetime as d; t=d.datetime.fromisoformat(sys.argv[1][:19]+"+00:00"); print(int((d.datetime.now(d.timezone.utc)-t).total_seconds()))' "$started")
  if [ "$age" -gt 240 ]; then
    log "Portainer runs for ${age} s without setup. Restarting it to open the 5-minute setup window."
    docker compose restart portainer >/dev/null
    wait_api
  fi
  if [ -n "$RESTORE" ]; then
    setup_call "$API/restore" -F "file=@$RESTORE" -F "password=<"<(printf '%s' "${BACKUP_PASSWORD:-}")
    log "restore: HTTP $CODE $BODY"
    [ "$CODE" = 200 ] || die "restore refused: wrong BACKUP_PASSWORD, bad file, or the 5-minute setup window. See: docker compose logs portainer"
    log "backup restored. Waiting for Portainer to restart."
    sleep 10
    wait_api
  else
    setup_call "$API/users/admin/init" -H 'Content-Type: application/json' -d @<(auth_body)
    [ "$CODE" = 200 ] || die "admin init refused: HTTP $CODE $BODY. See: docker compose logs portainer"
    log "admin user '$ADMIN_USER' created"
  fi
fi
login

# 6. Environments: host Docker ("local") and the kind cluster
if [ -z "$(endpoint_id local)" ]; then
  log "registering host Docker as environment 'local'"
  api -X POST "$API/endpoints" --form-string Name=local --form-string EndpointCreationType=1 >/dev/null
fi
if [ -z "$(endpoint_id "$CLUSTER_NAME")" ]; then
  log "registering kind cluster as environment '$CLUSTER_NAME'"
  api -X POST "$API/endpoints" \
    --form-string "Name=$CLUSTER_NAME" \
    --form-string EndpointCreationType=2 \
    --form-string "URL=tcp://${CLUSTER_NAME}-control-plane:30778" \
    --form-string TLS=true --form-string TLSSkipVerify=true --form-string TLSSkipClientVerify=true >/dev/null
  [ -n "$(endpoint_id "$CLUSTER_NAME")" ] || die "Could not register environment $CLUSTER_NAME."
fi

log "ready: ${API%/api}  (user: $ADMIN_USER, password: $ADMIN_PASSWORD_FILE)"
