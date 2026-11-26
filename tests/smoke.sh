#!/usr/bin/env bash
# Smoke test: the kind environment is up in Portainer, and Portainer sees all nodes of kind/cluster.yaml (3 by default) through the agent.
. "$(dirname "$0")/../scripts/lib.sh"

login
id=$(endpoint_id "$CLUSTER_NAME")
[ -n "$id" ] || die "FAIL: no Portainer environment named $CLUSTER_NAME"

# The agent status can need some seconds after registration.
for _ in $(seq 1 30); do
  status=$(api "$API/endpoints/$id" | py 'd.get("Status")')
  [ "$status" = 1 ] && break
  sleep 2
done
[ "$status" = 1 ] || die "FAIL: environment $CLUSTER_NAME (id $id) has Status=$status, expected 1"
echo "PASS: environment $CLUSTER_NAME (id $id) Status=1"

nodes=$(api "$API/endpoints/$id/kubernetes/api/v1/nodes" | py '" ".join(n["metadata"]["name"] for n in d["items"])')
count=$(echo "$nodes" | wc -w | tr -d ' ')
want=$(grep -c -- '- role:' kind/cluster.yaml)
[ "$count" = "$want" ] || die "FAIL: expected $want nodes (kind/cluster.yaml), got $count: $nodes"
echo "PASS: $count nodes through Portainer: $nodes"
