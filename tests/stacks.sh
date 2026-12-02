#!/usr/bin/env bash
# shellcheck disable=SC2015  # pass, fail and log always return 0, so "A && pass || fail" is safe here.
# Proves that Portainer is the entry point for stacks in both environments.
# It deploys 4 example stacks, checks each one THROUGH the Portainer API, and removes them again.
#   1. internal Docker stack   (created by Portainer)        in environment "local"
#   2. external Docker stack   (docker compose CLI)          in environment "local"  -> "Limited" in Portainer
#   3. internal Kubernetes app (created by Portainer)        in environment <CLUSTER_NAME>
#   4. external Kubernetes app (kubectl apply)               in environment <CLUSTER_NAME>
# Usage: tests/stacks.sh            deploy, check, remove
#        KEEP=1 tests/stacks.sh     deploy, check, keep them (remove later with: tests/stacks.sh --remove)
. "$(dirname "$0")/../scripts/lib.sh"

FAILS=0
pass() { printf 'PASS: %s\n' "$*"; }
fail() { printf 'FAIL: %s\n' "$*"; FAILS=$((FAILS + 1)); }

login
DOCKER_ID=$(endpoint_id local)
KUBE_ID=$(endpoint_id "$CLUSTER_NAME")
[ -n "$DOCKER_ID" ] && [ -n "$KUBE_ID" ] || die "Environments 'local' and '$CLUSTER_NAME' must exist. Run scripts/up.sh first."
K="kubectl --context $KCTX"

stack_id() { api "$API/stacks" | py 'next((s["Id"] for s in d if s["Name"] == a[0]), None)' "$1"; }

remove_all() {
  for name in whoami-internal whoami-k8s; do
    id=$(stack_id "$name")
    [ -z "$id" ] && continue
    ep=$([ "$name" = whoami-k8s ] && echo "$KUBE_ID" || echo "$DOCKER_ID")
    api -X DELETE "$API/stacks/$id?endpointId=$ep" >/dev/null
  done
  docker compose -p whoami-external -f examples/docker/external-stack.compose.yaml down >/dev/null 2>&1 || true
  $K delete namespace demo-internal demo-external --ignore-not-found --wait=false >/dev/null
  log "example stacks removed"
}
if [ "${1:-}" = "--remove" ]; then remove_all; exit 0; fi

# json_body KEY=VALUE... FILEKEY=@file : JSON body, file content read by python (no secrets involved).
json_body() { python3 -c 'import json,sys; print(json.dumps({k: (open(v[1:]).read() if v.startswith("@") else (v == "true" if v in ("true","false") else v)) for k, v in (x.split("=", 1) for x in sys.argv[1:])}))' "$@"; }

# Running containers of a compose project, seen through Portainer's Docker proxy.
running() {
  api -G "$API/endpoints/$DOCKER_ID/docker/containers/json" \
    --data-urlencode "filters={\"label\":[\"com.docker.compose.project=$1\"],\"status\":[\"running\"]}" | py 'len(d)'
}
# Ready replicas of deployment whoami in a namespace, seen through Portainer's Kubernetes proxy.
ready() {
  api "$API/endpoints/$KUBE_ID/kubernetes/apis/apps/v1/namespaces/$1/deployments/whoami" | py 'd.get("status", {}).get("readyReplicas", 0)'
}
retry() { for _ in $(seq 1 60); do [ "$("$@")" = 1 ] && return 0; sleep 2; done; return 1; }

remove_all >/dev/null
$K wait --for=delete namespace/demo-internal namespace/demo-external --timeout=120s >/dev/null 2>&1 || true

# 1. Internal Docker stack
log "1. internal Docker stack in environment local"
api -X POST "$API/stacks/create/standalone/string?endpointId=$DOCKER_ID" -H 'Content-Type: application/json' \
  -d @<(json_body Name=whoami-internal StackFileContent=@examples/docker/internal-stack.compose.yaml) >/dev/null
[ -n "$(stack_id whoami-internal)" ] && pass "Portainer lists stack whoami-internal" || fail "stack whoami-internal not in /api/stacks"
retry running whoami-internal && pass "whoami-internal container runs (Portainer Docker proxy)" || fail "whoami-internal container not running"
web_ok() { [ "$(curl -s -o /dev/null -w '%{http_code}' "http://${API_HOST}:18081/")" = 200 ] && echo 1; }
retry web_ok && pass "http://${API_HOST}:18081 answers" || fail "http://${API_HOST}:18081 does not answer"

# 2. External Docker stack
log "2. external Docker stack (docker compose CLI) in environment local"
docker compose -p whoami-external -f examples/docker/external-stack.compose.yaml up -d >/dev/null 2>&1
retry running whoami-external && pass "Portainer sees the external stack whoami-external (Limited control)" || fail "external stack not visible through Portainer"
[ -z "$(stack_id whoami-external)" ] && pass "whoami-external is not a Portainer-owned stack, as expected" || fail "whoami-external unexpectedly owned by Portainer"

# 3. Internal Kubernetes app
log "3. internal Kubernetes app in environment $CLUSTER_NAME"
$K create namespace demo-internal >/dev/null
api -X POST "$API/stacks/create/kubernetes/string?endpointId=$KUBE_ID" -H 'Content-Type: application/json' \
  -d @<(json_body StackName=whoami-k8s Namespace=demo-internal ComposeFormat=false StackFileContent=@examples/k8s/whoami.yaml) >/dev/null
[ -n "$(stack_id whoami-k8s)" ] && pass "Portainer lists Kubernetes stack whoami-k8s" || fail "stack whoami-k8s not in /api/stacks"
retry ready demo-internal && pass "deployment demo-internal/whoami ready (Portainer Kubernetes proxy)" || fail "demo-internal/whoami not ready"

# 4. External Kubernetes app
log "4. external Kubernetes app (kubectl) in environment $CLUSTER_NAME"
$K create namespace demo-external >/dev/null
$K -n demo-external apply -f examples/k8s/whoami.yaml >/dev/null
retry ready demo-external && pass "Portainer sees the external app demo-external/whoami" || fail "demo-external/whoami not visible through Portainer"

[ -n "${KEEP:-}" ] && log "KEEP=1: stacks stay. Remove them with: tests/stacks.sh --remove" || remove_all
[ "$FAILS" = 0 ] || die "$FAILS check(s) failed"
log "all stack checks passed"
