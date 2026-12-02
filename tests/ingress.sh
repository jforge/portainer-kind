#!/usr/bin/env bash
# shellcheck disable=SC2015  # pass, fail and log always return 0, so "A && pass || fail" is safe here.
# Checks the ingress setup:
#   1. Portainer sees the IngressClass "contour" in the kind environment.
#   2. A Portainer stack with the whoami app and an Ingress deploys.
#   3. The Ingress answers on the host port INGRESS_HTTP_PORT.
# Usage: tests/ingress.sh            deploy, check, remove
#        KEEP=1 tests/ingress.sh     keep the example (remove later with: tests/ingress.sh --remove)
. "$(dirname "$0")/../scripts/lib.sh"

FAILS=0
pass() { printf 'PASS: %s\n' "$*"; }
fail() { printf 'FAIL: %s\n' "$*"; FAILS=$((FAILS + 1)); }
NS=demo-ingress
HOST=whoami.localtest.me

login
KUBE_ID=$(endpoint_id "$CLUSTER_NAME")
[ -n "$KUBE_ID" ] || die "Environment '$CLUSTER_NAME' must exist. Run scripts/up.sh first."
K="kubectl --context $KCTX"
stack_id() { api "$API/stacks" | py 'next((s["Id"] for s in d if s["Name"] == a[0]), None)' "$1"; }

remove_all() {
  id=$(stack_id whoami-ingress)
  [ -z "$id" ] || api -X DELETE "$API/stacks/$id?endpointId=$KUBE_ID" >/dev/null
  $K delete namespace "$NS" --ignore-not-found --wait=false >/dev/null
  log "ingress example removed"
}
if [ "${1:-}" = "--remove" ]; then remove_all; exit 0; fi
remove_all >/dev/null
$K wait --for=delete "namespace/$NS" --timeout=120s >/dev/null 2>&1 || true

# 1. IngressClass through Portainer
classes=$(api "$API/endpoints/$KUBE_ID/kubernetes/apis/networking.k8s.io/v1/ingressclasses" | py '" ".join(i["metadata"]["name"] for i in d.get("items", []))')
[[ " $classes " == *" contour "* ]] && pass "Portainer sees IngressClass contour" || fail "IngressClass contour not visible through Portainer (got: '$classes')"

# 2. Portainer stack: app + Ingress
$K create namespace "$NS" >/dev/null
body=$(python3 -c 'import json,sys; print(json.dumps({"StackName": "whoami-ingress", "Namespace": sys.argv[1], "ComposeFormat": False,
  "StackFileContent": open("examples/k8s/whoami.yaml").read() + "\n---\n" + open("examples/k8s/whoami-ingress.yaml").read()}))' "$NS")
printf '%s' "$body" | api -X POST "$API/stacks/create/kubernetes/string?endpointId=$KUBE_ID" -H 'Content-Type: application/json' -d @- >/dev/null
[ -n "$(stack_id whoami-ingress)" ] && pass "Portainer stack whoami-ingress created" || fail "stack whoami-ingress not in /api/stacks"

# 3. HTTP through the ingress host port
url="http://${API_HOST}:${INGRESS_HTTP_PORT}/"
code=""
for _ in $(seq 1 60); do
  code=$(curl -s -o /dev/null -w '%{http_code}' -H "Host: $HOST" "$url" || true)
  [ "$code" = 200 ] && break
  sleep 2
done
[ "$code" = 200 ] && pass "Ingress $HOST answers on $url" || fail "Ingress $HOST on $url: HTTP $code"

[ -n "${KEEP:-}" ] && log "KEEP=1: example stays. Open http://$HOST:$INGRESS_HTTP_PORT/ on this host. Remove: tests/ingress.sh --remove" || remove_all
[ "$FAILS" = 0 ] || die "$FAILS check(s) failed"
log "all ingress checks passed"
