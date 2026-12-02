#!/usr/bin/env bash
# shellcheck disable=SC2015  # pass, fail and log always return 0, so "A && pass || fail" is safe here.
# Checks the NodePort block: an app with 2 TCP ports and 1 UDP port, deployed as a Portainer stack,
# answers on the host ports NODEPORT_FIRST, +1 (TCP) and +2 (UDP).
# Usage: tests/ports.sh            deploy, check, remove
#        KEEP=1 tests/ports.sh     keep the example (remove later with: tests/ports.sh --remove)
. "$(dirname "$0")/../scripts/lib.sh"

FAILS=0
pass() { printf 'PASS: %s\n' "$*"; }
fail() { printf 'FAIL: %s\n' "$*"; FAILS=$((FAILS + 1)); }
NS=demo-ports

[ "$NODEPORT_COUNT" -ge 3 ] || die "The test needs NODEPORT_COUNT of 3 or more (now $NODEPORT_COUNT)."
login
KUBE_ID=$(endpoint_id "$CLUSTER_NAME")
[ -n "$KUBE_ID" ] || die "Environment '$CLUSTER_NAME' must exist. Run scripts/up.sh first."
K="kubectl --context $KCTX"
stack_id() { api "$API/stacks" | py 'next((s["Id"] for s in d if s["Name"] == a[0]), None)' "$1"; }

remove_all() {
  id=$(stack_id multiport)
  [ -z "$id" ] || api -X DELETE "$API/stacks/$id?endpointId=$KUBE_ID" >/dev/null
  $K delete namespace "$NS" --ignore-not-found --wait=false >/dev/null
  log "ports example removed"
}
if [ "${1:-}" = "--remove" ]; then remove_all; exit 0; fi
remove_all >/dev/null
$K wait --for=delete "namespace/$NS" --timeout=120s >/dev/null 2>&1 || true
P0=$NODEPORT_FIRST; P1=$((NODEPORT_FIRST + 1)); P2=$((NODEPORT_FIRST + 2))

# Deploy the example as a Portainer stack, with the nodePorts moved to the configured block.
$K create namespace "$NS" >/dev/null
body=$(python3 -c 'import json,sys
t = open("examples/k8s/multiport.yaml").read()
for old, new in zip(("30000", "30001", "30002"), sys.argv[2:5]):
    t = t.replace("nodePort: " + old, "nodePort: " + new)
print(json.dumps({"StackName": "multiport", "Namespace": sys.argv[1], "ComposeFormat": False, "StackFileContent": t}))' "$NS" "$P0" "$P1" "$P2")
printf '%s' "$body" | api -X POST "$API/stacks/create/kubernetes/string?endpointId=$KUBE_ID" -H 'Content-Type: application/json' -d @- >/dev/null
[ -n "$(stack_id multiport)" ] && pass "Portainer stack multiport created" || fail "stack multiport not in /api/stacks"
$K -n "$NS" rollout status deploy/multiport --timeout=180s >/dev/null || fail "deployment multiport not ready"

tcp_ok() { [ "$(curl -s -o /dev/null -w '%{http_code}' "http://${API_HOST}:$1/")" = 200 ] && echo 1; }
udp_echo() {
  python3 -c 'import socket,sys
s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM); s.settimeout(2)
s.sendto(b"ping-udp", (sys.argv[1], int(sys.argv[2])))
print(s.recvfrom(64)[0].decode())' "$1" "$2" 2>/dev/null || true
}
retry() { for _ in $(seq 1 30); do [ "$("$@")" = 1 ] && return 0; sleep 2; done; return 1; }
udp_ok() { [ "$(udp_echo "$1" "$2")" = ping-udp ] && echo 1; }
host=$([ "$API_HOST" = localhost ] && echo 127.0.0.1 || echo "$API_HOST")

retry tcp_ok "$P0" && pass "TCP port $P0 answers (container port 8080)" || fail "TCP port $P0 does not answer"
retry tcp_ok "$P1" && pass "TCP port $P1 answers (container port 9090)" || fail "TCP port $P1 does not answer"
retry udp_ok "$host" "$P2" && pass "UDP port $P2 echoes (container port 5000/udp)" || fail "UDP port $P2 gives no echo"

[ -n "${KEEP:-}" ] && log "KEEP=1: example stays. Remove: tests/ports.sh --remove" || remove_all
[ "$FAILS" = 0 ] || die "$FAILS check(s) failed"
log "all port checks passed"
