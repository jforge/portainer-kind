# Portainer with a local kind cluster

This repo sets up Portainer Community Edition (CE) on one Linux host.
Portainer manages two things:

- the Docker Engine of the host (environment `local`), and
- a local Kubernetes cluster made with kind (environment `portainer-kind` by default; the name is `CLUSTER_NAME` in `.env`).

The kind cluster is for Kubernetes test workloads.
This setup replaces the old Portainer on `192.168.10.22`.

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
- The scripts in `scripts/` do all steps. You do not need to click in the UI for the setup.

## 2. Requirements

Host:

- Ubuntu 24.04 LTS, Debian 12 or Debian 13 (x86_64).
  - Do not use Enterprise Linux 10 (RHEL 10, Rocky 10, Alma 10) on an old Xeon.
  - EL10 needs a CPU with AVX2. Many older Xeon CPUs do not have AVX2.
  - Check with: `grep -c avx2 /proc/cpuinfo` (0 means no AVX2).
- 2 CPUs and 64 GB RAM (the planned host).
- Free TCP port 9443, or another port that you set in `.env`.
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

## 3. First setup on the host

1. Get the repo into a folder that your user owns, for example `~/portainer-kind`. Use one of these two ways:
   - With git, on the host:
     ```
     git clone <repo-url> ~/portainer-kind
     ```
   - With scp, from your laptop (run this on the laptop):
     ```
     scp -r <path-on-laptop>/portainer-kind <user>@<host>:~/portainer-kind
     ```
2. Go into the folder:
   ```
   cd ~/portainer-kind
   ```
3. Install Docker, kind and kubectl, and set the inotify limits:
   ```
   sudo scripts/host-prep.sh
   ```
4. Log out and log in again. Now your user is in the group `docker`.
5. Create your settings file:
   ```
   cp .env.example .env
   ```
6. Edit `.env` if you need a different port or cluster name.
7. Optional: set your own admin password.
   - One line, at least 12 characters.
   - If you skip this step, `scripts/up.sh` creates a random password.
   - Commands:
     ```
     mkdir -p secrets
     chmod 700 secrets
     (umask 077; printf '%s\n' '<your-password>' > secrets/admin-password)
     chmod 600 secrets/admin-password
     ```
8. If you migrate from the old Portainer, read [section 6](#6-migration-from-the-old-portainer-on-19216810022) now.
9. Start everything:
   ```
   scripts/up.sh
   ```
   The first start takes 3 to 6 minutes. It downloads the images and creates the cluster.
10. Run the smoke test:
    ```
    tests/smoke.sh
    ```
    Expected result: two `PASS` lines.
11. Open `https://<host>:9443` in a browser.
    - The browser shows a warning, because the certificate is self-signed. Accept it.
    - User: `admin`. Password: `cat secrets/admin-password`.
12. Do the reboot check in [section 8](#8-host-reboot) once.
13. Use kubectl with the cluster:
    ```
    export KUBECONFIG=$PWD/.kubeconfig
    kubectl get nodes
    ```
    - The scripts write the cluster credentials to `.kubeconfig` in the repo folder.
    - See [Get a kubeconfig for kubectl](#get-a-kubeconfig-for-kubectl).
14. Optional: allow port 9443 only from your local network. Example with ufw:
    ```
    sudo ufw allow from 192.168.10.0/24 to any port 9443 proto tcp
    ```
    - Change the network to your LAN.
    - If you changed `PORTAINER_HTTPS_PORT`, use that port.
    - Docker can publish ports past ufw rules. Check from another network that the port is closed.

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

What a backup does **not** contain:

- Workloads in the kind cluster.
- Containers and volumes on the host Docker.

### Backup

```
scripts/backup.sh
```

- The file goes to `backups/portainer-backup-<date>-<time>.tar.gz`.
- To encrypt it, set a password: `BACKUP_PASSWORD='...' scripts/backup.sh`.
- Copy the file to another machine. `backups/` is on the same disk as Portainer.

### Restore

A restore works only on a **new, empty** Portainer, during its first setup.

1. Stop everything and delete the Portainer data:
   ```
   scripts/down.sh --purge
   ```
2. Write the admin password **from the backup** into `secrets/admin-password`.
3. If the admin user in the backup is not `admin`, set `ADMIN_USER=<name>` in `.env`.
4. Restore:
   ```
   BACKUP_PASSWORD='...' scripts/up.sh --restore backups/<file>.tar.gz
   ```
   Leave out `BACKUP_PASSWORD` if the backup has no password.
5. Run `tests/smoke.sh`.

## 6. Migration from the old Portainer on 192.168.10.22

You have two options:

- **Option A: restore the old backup.** You keep users, settings, stacks and registries.
- **Option B: fresh start.** You start with an empty Portainer. You add users and settings again by hand.

The backup holds the Portainer configuration only. It does not move containers, volumes or workloads.
Move those separately, if you need them.

### Before you start

1. Open the old Portainer at `https://192.168.10.22:9443`.
2. Read the version in the footer of the UI (bottom left).
3. Check the version rule:
   - Restore works when the old version is the **same or older** than the new version (2.45.4).
   - A backup from a newer version cannot be restored into an older version.
   - Very old versions (1.x, early 2.x) may need an update of the old Portainer first. Update it to a recent 2.x version, then make the backup.

### Option A: restore the old backup

1. In the old Portainer, go to **Settings** > **General** > **Backup Portainer** (in some versions: **Settings** > **Backup configuration**).
2. Download the backup. Set a password if you want.
3. Copy the file to the new host, for example to `backups/old-22.tar.gz`.
4. Do the steps in [Restore](#restore) with this file. Use the admin password of the **old** Portainer.
5. Log in to the new Portainer.
6. Clean up old environments from `192.168.10.22`:
   - Old environments that point to the old host (for example its local Docker or old agents) are now offline.
   - Remove them in **Environments**, or change their URL.
   - `scripts/up.sh` adds `local` and the `CLUSTER_NAME` environment if they are missing.
7. Stop the old Portainer only after the new one works.

### Option B: fresh start

1. Do the [first setup](#3-first-setup-on-the-host).
2. Add users, teams and registries again in the UI.
3. Stop the old Portainer.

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

Reboot check (run once on the Linux host, after the first setup):

1. Restart Docker. This is the same as a reboot for the containers:
   ```
   sudo systemctl restart docker
   ```
2. Wait 2 minutes.
3. Check the state:
   ```
   scripts/status.sh
   tests/smoke.sh
   ```
4. Expected result:
   - All nodes of `kind/cluster.yaml` are `Ready` (2 nodes by default).
   - The environment with your `CLUSTER_NAME` has `Status=1`.
   - `tests/smoke.sh` prints two `PASS` lines.
5. If it fails, run `scripts/up.sh` and check again. Tell the team about the failure.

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

- **Self-signed certificate.** Portainer creates its own TLS certificate. Browsers show a warning. This setup does not manage certificates.
- **Docker socket = root on the host.** Portainer has the Docker socket (`/var/run/docker.sock`). Every Portainer user who can use the environment `local` has root access to the host. Give `local` only to administrators.
- **Users of `local` can stop the cluster.** The kind nodes are containers on the host Docker. A user of `local` can stop or delete them.
- **Password file.** `secrets/admin-password` holds the admin password in clear text. The file mode is `600`. Do not commit it. `.gitignore` excludes `secrets/`.
- **Setup token.** `secrets/portainer.env` holds `PORTAINER_SETUP_TOKEN`. Without this token nobody can do the first setup or a restore through the network.
- **Agent secret.** `secrets/portainer.env` also holds `AGENT_SECRET`. The agent accepts only a Portainer server with the same secret.
- **Kubernetes API.** The kind API server listens on `127.0.0.1` only. It is not reachable from the network.
- **Agent NodePort.** Port 30778 is open only inside the Docker network `kind`. kind does not publish it on the host.
- **Backups** contain Portainer settings and secrets (for example registry passwords). Use `BACKUP_PASSWORD` and store the files in a safe place.

## 11. Files

| File | Purpose |
|---|---|
| `compose.yaml` | Portainer server container |
| `.env.example` | Settings template (copy to `.env`) |
| `kind/cluster.yaml` | kind cluster: 1 control-plane, 1 worker |
| `k8s/portainer-agent-<version>-nodeport.yaml` | Portainer agent manifest (copied from Portainer, unchanged) |
| `scripts/host-prep.sh` | Host preparation (Docker, kind, kubectl, limits) |
| `scripts/up.sh` | Start and set up everything |
| `scripts/down.sh` | Stop Portainer, delete the cluster |
| `scripts/status.sh` | Show the state |
| `scripts/backup.sh` | Portainer backup to `backups/` |
| `scripts/lib.sh` | Shared functions for the scripts |
| `tests/smoke.sh` | Smoke test |
| `secrets/` | Created by the scripts. Not in git. |
