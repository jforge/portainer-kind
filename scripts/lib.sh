# shellcheck shell=bash disable=SC2034
# Shared helpers. Source this file; do not run it.
# Needs: bash, curl, python3, docker, kind, kubectl.

set -euo pipefail

ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
cd "$ROOT"

[ -f .env ] || cp .env.example .env
# Values already set in the environment win over .env (example: CLUSTER_NAME=pk-test scripts/up.sh).
while IFS='=' read -r key value; do
  case "$key" in ''|\#*) continue ;; esac
  printenv "$key" >/dev/null || export "$key=$value"
done < .env

: "${PORTAINER_VERSION:?}" "${CLUSTER_NAME:?}" "${KIND_NODE_IMAGE:?}"
PORTAINER_HTTPS_PORT=${PORTAINER_HTTPS_PORT:-9443}
ADMIN_PASSWORD_FILE=${ADMIN_PASSWORD_FILE:-secrets/admin-password}
ADMIN_USER=${ADMIN_USER:-admin}
API="https://localhost:${PORTAINER_HTTPS_PORT}/api"
# kind writes the cluster credentials here, not into ~/.kube/config. Other clusters stay untouched.
export KUBECONFIG="$ROOT/.kubeconfig"
KCTX="kind-${CLUSTER_NAME}"

# Random secrets, created once. compose.yaml reads the same file (env_file).
# PORTAINER_SETUP_TOKEN: needed for the first setup and restore (header X-Setup-Token, Portainer >= 2.39.6).
# AGENT_SECRET: shared by the Portainer server and the agent in the cluster.
SECRETS_ENV=secrets/portainer.env
if [ ! -f "$SECRETS_ENV" ]; then
  (umask 077; mkdir -p secrets; python3 -c 'import secrets; print("PORTAINER_SETUP_TOKEN=" + secrets.token_hex(32)); print("AGENT_SECRET=" + secrets.token_hex(32))' > "$SECRETS_ENV")
fi
PORTAINER_SETUP_TOKEN=$(sed -n 's/^PORTAINER_SETUP_TOKEN=//p' "$SECRETS_ENV")
AGENT_SECRET=$(sed -n 's/^AGENT_SECRET=//p' "$SECRETS_ENV")

log() { printf '==> %s\n' "$*"; }
die() { printf 'ERROR: %s\n' "$*" >&2; exit 1; }

for cmd in curl python3 docker kind kubectl; do
  command -v "$cmd" >/dev/null || die "$cmd is missing. Run scripts/host-prep.sh first."
done

# py EXPR [ARGS...]: read JSON from stdin as 'd', extra arguments as list 'a', print the value of EXPR.
py() { python3 -c 'import json,sys; d=json.loads(sys.stdin.read() or "null"); a=sys.argv[2:]; r=eval(sys.argv[1]); print("" if r is None else r)' "$@"; }

# HTTP status code of a request. -k: Portainer uses a self-signed certificate.
http_code() { curl -sk -o /dev/null -w '%{http_code}' "$@"; }

wait_api() {
  for _ in $(seq 1 90); do
    [ "$(http_code "$API/system/status")" = 200 ] && return 0
    sleep 2
  done
  die "Portainer API at $API did not answer within 180 s. See: docker compose logs portainer"
}

auth_body() {
  python3 -c 'import json,sys; print(json.dumps({"username": sys.argv[1], "password": open(sys.argv[2]).read().strip()}))' \
    "$ADMIN_USER" "$ADMIN_PASSWORD_FILE"
}

login() {
  [ -f "$ADMIN_PASSWORD_FILE" ] || die "Password file $ADMIN_PASSWORD_FILE is missing."
  JWT=$(auth_body | curl -sk -X POST "$API/auth" -H 'Content-Type: application/json' -d @- | py 'd.get("jwt")')
  [ -n "$JWT" ] || die "Login as $ADMIN_USER failed. Check $ADMIN_PASSWORD_FILE."
}

api() { curl -sk -H "Authorization: Bearer $JWT" "$@"; }

# endpoint_id NAME: id of the Portainer environment with this exact name, or empty.
endpoint_id() {
  api "$API/endpoints" | py 'next((e["Id"] for e in d if e["Name"] == a[0]), None)' "$1"
}
