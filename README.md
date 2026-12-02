# Portainer with a local kind cluster

This repo sets up Portainer Community Edition (CE) on one Linux host, or locally on a laptop.
Portainer is the single entry point. It manages two environments:

- the Docker Engine of the host (environment `local`): Docker stacks, containers, volumes, and
- a local Kubernetes cluster made with kind (environment `portainer-kind` by default; the name is `CLUSTER_NAME` in `.env`).

The kind cluster is for Kubernetes test workloads.
This setup replaces the old Portainer on `192.168.10.22`.

Documents:

- This README: setup and operation of the host.
- [User guide](docs/user-guide.md): environments, internal and external stacks, Kubernetes apps, kubeconfig files.
- [Migration guide](docs/migration-guide.md): replace a running Portainer and keep its stacks.
- [Guideline: expose services](docs/exposing-services.md): HTTP with Ingress, any TCP or UDP port with the NodePort block.
- [Run locally on a laptop](#run-locally-on-a-laptop): the short way on macOS or a Linux desktop.

## Contents

1. [What it is](#1-what-it-is)
2. [Requirements](#2-requirements)
3. [First setup on the host](#3-first-setup-on-the-host)
4. [Daily operation](#4-daily-operation)
5. [Backup and restore](#5-backup-and-restore)
6. [Migration from the old Portainer on 192.168.10.22](#6-migration-from-the-old-portainer-on-19216810022)
7. [Update Portainer](#7-update-portainer)
8. [Host reboot](#8-host-reboot)
9. [Troubleshooting](#9-troubleshooting)
10. [Security notes](#10-security-notes)
11. [Files](#11-files)

## 1. What it is

```
  Browser
     |  https://<host>:9443
     v
+--------------------------------- Linux host -----------------------------------+
|                                                                                |
|  +----------------------+   /var/run/docker.sock   +------------------------+  |
|  | Portainer CE server  |------------------------->| Docker Engine of host  |  |
|  | (container, compose) |                          +------------------------+  |
|  +----------------------+                                                      |
|            |  Docker network "kind"                                            |
|            |  tcp://<cluster>-control-plane:30778                              |
|            v                                                                   |
|  +---------------------------- kind cluster (Docker containers) ------------+  |
|  |  control-plane node            worker node                              |  |
|  |  (Portainer agent, NodePort 30778)                                       |  |
|  +--------------------------------------------------------------------------+  |
|            ^                                                                   |
|            |  kubectl on the host: https://127.0.0.1:<random port>             |
+--------------------------------------------------------------------------------+
```

- The Portainer server runs as one container (`compose.yaml`).
- The kind cluster has 1 control-plane node and 1 worker node (`kind/cluster.yaml`).
- The Portainer agent runs inside the cluster (`k8s/`).
- The server talks to the agent over the Docker network `kind`.
- An ingress controller (Contour, IngressClass `contour`) exposes Kubernetes services on host ports 80 and 443. See [User guide, 4.6](docs/user-guide.md#46-expose-a-service-with-ingress).
- A block of NodePorts (default 30000-30019) is published on the host for TCP and UDP. See the [guideline](docs/exposing-services.md).
- The scripts in `scripts/` do all steps. You do not need to click in the UI for the setup.

## 2. Requirements

Host:

- Ubuntu 24.04 LTS, Debian 12 or Debian 13 (x86_64).
  - Do not use Enterprise Linux 10 (RHEL 10, Rocky 10, Alma 10) on an old Xeon.
  - EL10 needs a CPU with AVX2. Many older Xeon CPUs do not have AVX2.
  - Check with: `grep -c avx2 /proc/cpuinfo` (0 means no AVX2).
- 2 CPUs and 64 GB RAM (the planned host).
- Free TCP port 9443, or another port that you set in `.env`.
- Free TCP ports 80 and 443 for Ingress, or other ports that you set in `.env` (`INGRESS_HTTP_PORT`, `INGRESS_HTTPS_PORT`).
- Free TCP and UDP ports 30000-30019 for the NodePort block, or another block that you set in `.env` (`NODEPORT_FIRST`, `NODEPORT_COUNT`).
- Internet access to Docker Hub, `download.docker.com`, `dl.k8s.io` and `kind.sigs.k8s.io`.
- A user with `sudo` rights.

CPU check (do this before the first start):

1. Run `nproc`.
2. The default is 1 control-plane node and 1 worker node. This is safe on 2 threads.
3. If the result is 8 or more, you may add a second `- role: worker` line to `kind/cluster.yaml`.
   - Each node runs its own Kubernetes components. They all share the same CPUs.
   - More nodes give no more CPU. They use more of it.
   - `tests/smoke.sh` counts the nodes in `kind/cluster.yaml`. It always expects the right number.

Software (`scripts/host-prep.sh` installs all of it):

| Software | Version |
|---|---|
| Docker Engine with Compose plugin | current stable from the official Docker repository |
| kind | v0.33.0 |
| kubectl | v1.37.3 |
| curl, python3 | from the distribution |
| Portainer CE server and agent | 2.45.4 (LTS), set in `.env` |
| Kubernetes in kind | v1.37.0, set in `.env` |
| Contour ingress controller (with Envoy) | v1.33.8, set in `.env` |

### Run locally on a laptop

The same scripts work on macOS with Docker Desktop, and on a Linux desktop. `scripts/host-prep.sh` is for Debian and Ubuntu servers only.

1. Install Docker Desktop. Give it at least 4 CPUs and 6 GB memory (Settings > Resources).
2. Install kind and kubectl. On macOS: `brew install kind kubectl`.
3. Get the repo and go into it:
   ```
   git clone https://github.com/jforge/portainer-kind.git ~/portainer-kind
   cd ~/portainer-kind
   ```
4. Start everything and check it:
   ```
   cp .env.example .env
   scripts/up.sh
   tests/smoke.sh
   tests/stacks.sh
   tests/ingress.sh
   tests/ports.sh
   ```
   If port 80 or 443 is in use on the laptop, set other `INGRESS_HTTP_PORT` and `INGRESS_HTTPS_PORT` in `.env` first.
   JetBrains IDEs (IntelliJ, PyCharm) listen on ports 30000-30003. Then set `NODEPORT_FIRST=30040` in `.env` first.
   Check for busy ports: `for p in $(seq 30000 30019); do nc -z 127.0.0.1 $p && echo busy $p; done`.
5. Write the kubeconfig files: `scripts/kubeconfig.sh` (see [User guide, section 5](docs/user-guide.md#5-kubeconfig-files)).
6. Open `https://localhost:9443`. User `admin`, password in `secrets/admin-password`.

## 3. First setup on the host

1. Get the repo into a folder that your user owns, for example `~/portainer-kind`. Use one of these two ways:
   - With git, on the host. The repo is private, so you need a GitHub login with access (for example `gh auth login`, then `gh repo clone jforge/portainer-kind ~/portainer-kind`):
     ```
     git clone https://github.com/jforge/portainer-kind.git ~/portainer-kind
     ```
   - With scp, from your laptop (run this on the laptop):
     ```
     scp -r <path-on-laptop>/portainer-kind <user>@<host>:~/portainer-kind
     ```
2. Go into the folder:
   ```
   cd ~/portainer-kind
   ```
3. Check if the distribution package `docker.io` is installed:
   ```
   dpkg -s docker.io
   ```
   - If the answer is "is not installed", go to step 4.
   - If it is installed, remove it first: `sudo apt-get remove docker.io`.
   - Warning: apt also removes `containerd`. All running containers on this host stop.
   - `scripts/host-prep.sh` stops with an error while `docker.io` is installed.
4. Install Docker, kind and kubectl, and set the inotify limits:
   ```
   sudo scripts/host-prep.sh
   ```
   - At the end, the script prints `done` and a list of warnings, if there are any.
   - If Docker is not running, `scripts/up.sh` fails. Fix this first.
5. Log out and log in again. Now your user is in the group `docker`.
   - From now on, run all scripts **without** `sudo`.
   - Never run `scripts/up.sh` or `scripts/down.sh` with `sudo`. The files in `secrets/` would belong to root.
6. Create your settings file:
   ```
   cp .env.example .env
   ```
7. Edit `.env` if you need a different port or cluster name.
8. Optional: set your own admin password.
   - One line, at least 12 characters.
   - If you skip this step, `scripts/up.sh` creates a random password.
   - Commands:
     ```
     mkdir -p secrets
     chmod 700 secrets
     (umask 077; printf '%s\n' '<your-password>' > secrets/admin-password)
     chmod 600 secrets/admin-password
     ```
9. If you migrate from the old Portainer, read [section 6](#6-migration-from-the-old-portainer-on-19216810022) now.
10. Start everything:
    ```
    scripts/up.sh
    ```
    The first start takes 3 to 6 minutes. It downloads the images and creates the cluster.
11. Run the smoke test:
    ```
    tests/smoke.sh
    ```
    Expected result: two `PASS` lines.
12. Open `https://<host>:9443` in a browser.
    - The browser shows a warning, because the certificate is self-signed. Accept it.
    - User: `admin`. Password: `cat secrets/admin-password`.
13. Use kubectl with the cluster:
    ```
    export KUBECONFIG=$PWD/.kubeconfig
    kubectl get nodes
    ```
    - The scripts write the cluster credentials to `.kubeconfig` in the repo folder.
    - See [Get a kubeconfig for kubectl](#get-a-kubeconfig-for-kubectl).
14. Optional: limit access to the Portainer port. See [Limit access to the UI port](#limit-access-to-the-ui-port).
15. Reboot the host once and check that everything comes back. See [section 8](#8-host-reboot).

### Limit access to the UI port

`ufw` alone does not protect the Portainer port. Docker writes its own iptables rules for published ports, and they bypass ufw.

Use one of these two ways:

- **Way 1 (simple): listen on the LAN address only.**
  1. Set the LAN IP of the host in `.env`, for example `PORTAINER_BIND=192.168.10.30`. The scripts then use this address too.
  2. Run `scripts/up.sh`. Portainer is then not reachable on other interfaces (for example a public or VPN interface).
- **Way 2: a DOCKER-USER iptables rule.** Docker checks this chain before its own rules. Example: allow only the LAN `192.168.10.0/24` on port 9443:
  ```
  sudo iptables -I DOCKER-USER -p tcp -m conntrack --ctorigdstport 9443 ! -s 192.168.10.0/24 -j DROP
  ```
  - Change the network and the port to your values.
  - This rule is lost after a reboot. Use `iptables-persistent` to keep it.

Check from another machine that the port is closed or open as you expect.

## 4. Daily operation

All commands run in the repo folder.

### Start

```
scripts/up.sh
```

- You can run it at any time.
- It only does the steps that are not done yet.

### Stop

```
scripts/down.sh
```

- This stops Portainer and **deletes the kind cluster**, including all test workloads in it.
- The Portainer data (users, settings) stays in the Docker volume.
- `scripts/down.sh --purge` also deletes the Portainer data. Make a backup first.
- To stop only Portainer and keep the cluster: `docker compose stop`.

### Status

```
scripts/status.sh
```

It shows:

- the Portainer container,
- the cluster nodes and the agent pod,
- the Portainer environments (`Status=1` means up).

### Deploy a test workload

With the Portainer UI:

1. Open the environment with your `CLUSTER_NAME` (default: `portainer-kind`).
2. Go to **Applications** > **Add with form** (or **Create from manifest**).

With kubectl:

```
export KUBECONFIG=$PWD/.kubeconfig
kubectl create deployment hello --image=nginx --replicas=2
kubectl get pods -o wide
kubectl delete deployment hello
```

Set small CPU requests in your workloads (for example `50m` to `200m`). The host has only 2 CPUs.

### Get a kubeconfig for kubectl

- To hand out the kubeconfig as a file, run `scripts/kubeconfig.sh`. It writes two files into `kubeconfig/`: one direct to kind, one through Portainer. See [User guide, section 5](docs/user-guide.md#5-kubeconfig-files).
- The scripts write the cluster credentials to `.kubeconfig` in this folder.
- They do not change `~/.kube/config`.
- The scripts print `Set kubectl context to "kind-<name>"`. This message is about `.kubeconfig` in the repo folder only. Your `~/.kube/config` stays the same.
- Use it in your shell:
  ```
  export KUBECONFIG=$PWD/.kubeconfig
  kubectl get nodes
  ```
- Or add the cluster to `~/.kube/config`:
  ```
  KUBECONFIG=~/.kube/config kind export kubeconfig --name <CLUSTER_NAME>
  ```
  Use the `CLUSTER_NAME` from `.env` (default: `portainer-kind`).
- The API server listens on `127.0.0.1` only. Use kubectl on the host itself, or use an SSH tunnel.

## 5. Backup and restore

What a backup contains:

- Portainer users, teams, settings, environments, stacks and registries.
- The files of the stacks created in Portainer (compose files, Kubernetes manifests).
- The TLS certificate of the UI and the keys of the instance.

What a backup does **not** contain:

- Workloads in the kind cluster.
- Containers, named volumes and bind-mount files on the host Docker.
- External stacks (started with the `docker compose` CLI).

### Backup

```
scripts/backup.sh
```

- The file goes to `backups/portainer-backup-<date>-<time>.tar.gz`.
- To encrypt it, set a password: `BACKUP_PASSWORD='...' scripts/backup.sh`.
- Copy the file to another machine. `backups/` is on the same disk as Portainer.

### Restore

A restore works only on a **new, empty** Portainer, during its first setup.

1. Remove only Portainer and its data. The kind cluster and all other containers keep running:
   ```
   docker compose down -v
   ```
   Do not use `scripts/down.sh --purge` for a restore. It also deletes the kind cluster.
2. Write the admin password **from the backup** into `secrets/admin-password`. The 12-character rule does not apply here.
3. If the admin user in the backup is not `admin`, set `ADMIN_USER=<name>` in `.env`.
4. Restore:
   ```
   BACKUP_PASSWORD='...' scripts/up.sh --restore backups/<file>.tar.gz
   ```
   Leave out `BACKUP_PASSWORD` if the backup has no password.
5. Run `tests/smoke.sh`.

## 6. Migration from the old Portainer on 192.168.10.22

The full process is in the [Migration guide](docs/migration-guide.md). Short version:

- Portainer only manages containers. When you stop Portainer, all stacks keep running.
- A Portainer backup moves users, settings, environments and the stack files. It does not move containers or volume data.
- **Same host (recommended for 192.168.10.22):** stop the old Portainer, restore its backup into the new one. The stacks keep running and keep full control. The old container stays as the way back.
- **New host:** restore the backup, then copy the volume data and start each stack again.
- **Old Portainer without a backup function:** copy its data volume into the new volume (cold copy).
- Always do a dry run on a laptop first. It tests the version jump.

## 7. Update Portainer

- According to the [Portainer lifecycle page](https://docs.portainer.io/start/lifecycle) (November 2026), 2.45 is the last LTS line of Portainer CE. It has support until May 2027.
- Keep a 2.45.x version pinned. Do not use the `latest` tag.

To update to a new 2.45.x version:

1. Make a backup: `scripts/backup.sh`.
2. Download the agent manifest for the new version into `k8s/`:
   ```
   curl -fsSL -o k8s/portainer-agent-<version>-nodeport.yaml \
     https://downloads.portainer.io/ce2-45/portainer-agent-k8s-nodeport.yaml
   ```
3. Check that the image tag in the file is `portainer/agent:<version>`.
4. Set `PORTAINER_VERSION=<version>` in `.env`.
5. Run `scripts/up.sh`.

`scripts/up.sh` stops with an error if the agent manifest for `PORTAINER_VERSION` is missing.
The server and the agent must have the same version.

## 8. Host reboot

What happens after a reboot:

- Docker starts by itself (systemd).
- Portainer starts by itself (`restart: unless-stopped`).
- Docker restarts the kind node containers. kind sets a restart policy on them.
- The cluster is usually ready after 1 to 3 minutes.
- If a node container did not start, `scripts/up.sh` starts it again.

Risk: kind clusters with more than one node do not always survive a reboot. The node containers can get new IP addresses. See [kind issue 1685](https://github.com/kubernetes-sigs/kind/issues/1685).

Reboot check (run once on the Linux host, after the first setup):

1. Reboot the host:
   ```
   sudo reboot
   ```
2. Log in again and wait 2 minutes. Go to the repo folder.
3. Check the state:
   ```
   scripts/status.sh
   tests/smoke.sh
   ```
4. Expected result:
   - All nodes of `kind/cluster.yaml` are `Ready` (2 nodes by default).
   - The environment with your `CLUSTER_NAME` has `Status=1`.
   - `tests/smoke.sh` prints two `PASS` lines.
5. If it fails, run `scripts/up.sh` and check again.
6. If it still fails, create the cluster again. The Portainer data stays:
   ```
   scripts/down.sh
   scripts/up.sh
   ```
   - This deletes the workloads in the cluster.
   - Tell the team about the failure.

## 9. Troubleshooting

| Problem | What to do |
|---|---|
| `up.sh`: port is already in use | Set another `PORTAINER_HTTPS_PORT` in `.env`. Run `scripts/up.sh` again. |
| `up.sh`: "admin init refused" | A new Portainer accepts the first setup only for 5 minutes. `up.sh` restarts Portainer first when it runs longer than 4 minutes without setup. Run `scripts/up.sh` again. If it still fails, check `docker compose logs portainer`. |
| `up.sh`: "restore refused" | Possible causes: 1. Wrong `BACKUP_PASSWORD` (or the backup has a password and you did not set one). 2. The file is not a Portainer backup, or it is damaged. 3. The 5-minute setup window is over. Check the HTTP status and message in the output. Then run `scripts/down.sh --purge` and the restore again. |
| Login failed | The password in `secrets/admin-password` does not match. After a restore, it must be the password from the backup. |
| Environment `<CLUSTER_NAME>` is down (`Status=2`) | 1. `scripts/status.sh`: is the agent pod `Running`? 2. `docker compose logs portainer`. 3. Check that `secrets/portainer.env` has not changed since the first start. |
| Agent pod does not start | `kubectl --context kind-<CLUSTER_NAME> -n portainer describe pod -l app=portainer-agent` (with `KUBECONFIG=$PWD/.kubeconfig`). |
| kind: "too many open files" | The inotify limits are missing. Run `sudo scripts/host-prep.sh` again. |
| Cluster is slow | The host has 2 CPUs. Check `docker stats`. Use fewer workloads or smaller CPU requests (see [section 2](#2-requirements)). |
| Docker logs fill the disk | `host-prep.sh` limits container logs to 3 x 50 MB. It does this only if `/etc/docker/daemon.json` did not exist before. |

Useful commands:

```
docker compose logs -f portainer
export KUBECONFIG=$PWD/.kubeconfig
kubectl get nodes
kubectl -n portainer logs deploy/portainer-agent
```

## 10. Security notes

- **UI port.** By default Portainer listens on all interfaces. ufw does not filter Docker ports. See [Limit access to the UI port](#limit-access-to-the-ui-port).
- **Self-signed certificate.** Portainer creates its own TLS certificate. Browsers show a warning. This setup does not manage certificates.
- **Docker socket = root on the host.** Portainer has the Docker socket (`/var/run/docker.sock`). Every Portainer user who can use the environment `local` has root access to the host. Give `local` only to administrators.
- **Users of `local` can stop the cluster.** The kind nodes are containers on the host Docker. A user of `local` can stop or delete them.
- **Password file.** `secrets/admin-password` holds the admin password in clear text. The file mode is `600`. Do not commit it. `.gitignore` excludes `secrets/`.
- **Setup token.** `secrets/portainer.env` holds `PORTAINER_SETUP_TOKEN`. Without this token nobody can do the first setup or a restore through the network.
- **Agent secret.** `secrets/portainer.env` also holds `AGENT_SECRET`. The agent accepts only a Portainer server with the same secret.
- **Kubernetes API.** The kind API server listens on `127.0.0.1` only. It is not reachable from the network.
- **Agent NodePort.** Port 30778 is open only inside the Docker network `kind`. kind does not publish it on the host.
- **Ingress ports.** Ports 80 and 443 are open on all interfaces by default. Every Ingress in the cluster is reachable from the LAN. Set `PORTAINER_BIND` to limit them, and see [Limit access to the UI port](#limit-access-to-the-ui-port) for the firewall.
- **NodePort block.** Ports 30000-30019 (TCP and UDP) are open on all interfaces by default, even when no service uses them. See the [guideline, section 9](docs/exposing-services.md#9-security).
- **kubeconfig files** in `kubeconfig/` are credentials. The direct file has the cluster-admin certificate. The Portainer file has an admin token that does not expire by default. Mode `600`, not in git.
- **Backups** contain Portainer settings and secrets (for example registry passwords). Use `BACKUP_PASSWORD` and store the files in a safe place.

## 11. Files

| File | Purpose |
|---|---|
| `compose.yaml` | Portainer server container |
| `.env.example` | Settings template (copy to `.env`) |
| `kind/cluster.yaml` | kind cluster: 1 control-plane, 1 worker with the ingress port mappings |
| `kind/render.py` | Fills in `kind/cluster.yaml` from `.env` and adds the NodePort block mappings |
| `k8s/portainer-agent-<version>-nodeport.yaml` | Portainer agent manifest (copied from Portainer, unchanged) |
| `k8s/contour-<version>.yaml` | Contour ingress controller (copied unchanged from `examples/render/contour.yaml` of the Contour release) |
| `k8s/ingressclass-contour.yaml` | IngressClass `contour`, default class |
| `scripts/host-prep.sh` | Host preparation (Docker, kind, kubectl, limits) |
| `scripts/up.sh` | Start and set up everything |
| `scripts/down.sh` | Stop Portainer, delete the cluster |
| `scripts/status.sh` | Show the state |
| `scripts/backup.sh` | Portainer backup to `backups/` |
| `scripts/kubeconfig.sh` | Write kubeconfig files to `kubeconfig/` |
| `scripts/lib.sh` | Shared functions for the scripts |
| `tests/smoke.sh` | Smoke test |
| `tests/stacks.sh` | Stack test: internal and external stacks in both environments |
| `tests/ingress.sh` | Ingress test: IngressClass in Portainer, app + Ingress as Portainer stack, HTTP call |
| `tests/ports.sh` | NodePort block test: 2 TCP ports and 1 UDP port through the host |
| `examples/` | Example Docker compose files and Kubernetes manifest for the user guide |
| `docs/user-guide.md` | User guide |
| `docs/migration-guide.md` | Migration guide: replace a running Portainer |
| `docs/exposing-services.md` | Guideline: expose services (Ingress, NodePort block, TCP, UDP) |
| `secrets/` | Created by the scripts. Not in git. |
| `kubeconfig/` | Created by `scripts/kubeconfig.sh`. Not in git. |
