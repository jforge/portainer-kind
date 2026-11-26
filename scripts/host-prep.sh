#!/usr/bin/env bash
# Prepare a Debian or Ubuntu host: Docker Engine, kind, kubectl, curl, python3, and the inotify limits.
# Safe to run again. Run as a user with sudo rights: sudo scripts/host-prep.sh
set -euo pipefail

KIND_VERSION=v0.33.0
KUBECTL_VERSION=v1.37.3

[ "$(id -u)" = 0 ] || { echo "Run with sudo: sudo $0" >&2; exit 1; }
. /etc/os-release
case "$ID" in debian|ubuntu) ;; *) echo "Only Debian and Ubuntu are supported (found: $ID)." >&2; exit 1 ;; esac
ARCH=$(dpkg --print-architecture)
WARNINGS=()
warn() { echo "WARNING: $*"; WARNINGS+=("$*"); }
grep -qw avx2 /proc/cpuinfo || warn "this CPU has no AVX2. Debian and Ubuntu work. Enterprise Linux 10 would not."

echo "==> base packages"
apt-get update -q
apt-get install -y -q ca-certificates curl python3 gnupg procps

# install_bin NAME VERSION URL SHA256_URL VERSION_CMD...: download, check the checksum, install to /usr/local/bin.
install_bin() {
  local name=$1 version=$2 url=$3 sum_url=$4 tmp
  shift 4
  if command -v "$name" >/dev/null && "$@" 2>/dev/null | grep -q "$version"; then
    echo "==> $name $version already installed"
    return
  fi
  echo "==> $name $version"
  tmp=$(mktemp)
  curl -fsSL -o "$tmp" "$url"
  echo "$(curl -fsSL "$sum_url" | awk '{print $1}')  $tmp" | sha256sum -c --quiet
  install -m 0755 "$tmp" "/usr/local/bin/$name"
  rm -f "$tmp"
}
install_bin kind "$KIND_VERSION" \
  "https://kind.sigs.k8s.io/dl/$KIND_VERSION/kind-linux-$ARCH" \
  "https://kind.sigs.k8s.io/dl/$KIND_VERSION/kind-linux-$ARCH.sha256sum" \
  kind version
install_bin kubectl "$KUBECTL_VERSION" \
  "https://dl.k8s.io/release/$KUBECTL_VERSION/bin/linux/$ARCH/kubectl" \
  "https://dl.k8s.io/release/$KUBECTL_VERSION/bin/linux/$ARCH/kubectl.sha256" \
  kubectl version --client

echo "==> inotify limits (needed for clusters with more than one node)"
mkdir -p /etc/sysctl.d
cat > /etc/sysctl.d/99-kind.conf <<'EOF'
fs.inotify.max_user_watches = 524288
fs.inotify.max_user_instances = 512
EOF
sysctl -q --system || warn "sysctl --system failed. The limits apply after the next reboot."

echo "==> Docker Engine (official Docker repository)"
if ! command -v docker >/dev/null || ! docker compose version >/dev/null 2>&1; then
  if dpkg -s docker.io >/dev/null 2>&1; then
    # Installing docker-ce would remove docker.io and containerd and stop all running containers.
    echo "The distribution package docker.io is installed. Remove it first (see README, section 3), then run this script again." >&2
    exit 1
  fi
  install -m 0755 -d /etc/apt/keyrings
  curl -fsSL "https://download.docker.com/linux/$ID/gpg" -o /etc/apt/keyrings/docker.asc
  chmod a+r /etc/apt/keyrings/docker.asc
  echo "deb [arch=$ARCH signed-by=/etc/apt/keyrings/docker.asc] https://download.docker.com/linux/$ID ${VERSION_CODENAME} stable" \
    > /etc/apt/sources.list.d/docker.list
  apt-get update -q
  apt-get install -y -q docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin
fi
if [ ! -f /etc/docker/daemon.json ]; then
  echo "==> limit container logs to 3 x 50 MB (/etc/docker/daemon.json)"
  mkdir -p /etc/docker
  printf '{\n  "log-driver": "json-file",\n  "log-opts": { "max-size": "50m", "max-file": "3" }\n}\n' > /etc/docker/daemon.json
  systemctl restart docker 2>/dev/null || true
fi
systemctl enable --now docker || warn "could not enable or start the Docker service. scripts/up.sh fails while Docker is not running. Check: systemctl status docker"
if [ -n "${SUDO_USER:-}" ] && ! id -nG "$SUDO_USER" | grep -qw docker; then
  usermod -aG docker "$SUDO_USER"
  echo "    $SUDO_USER was added to the group 'docker'. Log out and log in again."
fi

docker --version || true
kind version
kubectl version --client
if [ ${#WARNINGS[@]} -eq 0 ]; then
  echo "==> done"
else
  echo "==> done, with ${#WARNINGS[@]} warnings:"
  printf '    - %s\n' "${WARNINGS[@]}"
fi
