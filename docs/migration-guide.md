# Migration guide: replace a running Portainer

This guide moves an existing Portainer (for example the one on `192.168.10.22`) to the portainer-kind setup.
Your Portainer stacks, users and settings stay.

Tested in this repo (Portainer CE 2.45.4, same host):

- Restore of a backup: Docker and Kubernetes stacks come back with their files and full control ("Total"). A redeploy works.
- Copy of the old data volume (cold copy): Portainer starts with all data, no restore needed.
- In both cases, the stack containers keep running. Their start time does not change.

Not tested: a restore from an older Portainer version, a move to a new host, the stack function **Migrate**.

## Contents

1. [What moves and what does not](#1-what-moves-and-what-does-not)
2. [Pick a path](#2-pick-a-path)
3. [Before you start (all paths)](#3-before-you-start-all-paths)
4. [Path A: same host](#4-path-a-same-host)
5. [Path B: new host](#5-path-b-new-host)
6. [Path C: fresh start](#6-path-c-fresh-start)
7. [Clean up after a restore](#7-clean-up-after-a-restore)
8. [Hints for old Portainer setups](#8-hints-for-old-portainer-setups)

## 1. What moves and what does not

Portainer only **manages** containers. It does not run them.
When you stop Portainer, all containers and stacks keep running.

A Portainer backup contains:

| Part | File in the backup |
|---|---|
| Users, teams, settings, environments, registries, stack definitions | `portainer.db` |
| Files of the stacks created in Portainer (compose files, Kubernetes manifests) | `compose/<stack id>/...` |
| TLS certificate of the UI | `certs/` |
| Keys of the instance (agents, Edge tunnel) | `portainer.key`, `portainer.pub`, `chisel/` |

A Portainer backup does **not** contain:

- containers,
- named volumes and their data,
- files in bind mounts on the host,
- external stacks (started with the `docker compose` CLI). Portainer never had their files.

## 2. Pick a path

| Path | When | Stacks | Containers and data |
|---|---|---|---|
| **A: same host** | The new setup runs on the same host as the old Portainer. | kept, full control | stay where they are, keep running |
| **B: new host** | The new setup runs on another host. | kept, full control | you copy volumes and start the stacks again |
| **C: fresh start** | You do not need the old data. | lost | not touched |

Path A is the simplest and the safest. It has a way back.

## 3. Before you start (all paths)

### 3.1 Write down the old setup

Run on the old host:

```
docker ps --format 'table {{.Names}}\t{{.Image}}\t{{.Ports}}' | grep -i portainer
docker inspect <old-container> --format '{{range .Mounts}}{{.Type}} {{.Name}}{{.Source}} -> {{.Destination}}{{"\n"}}{{end}}'
docker ps -a --format '{{.Label "com.docker.compose.project"}}' | sort -u
```

Write down:

1. The name of the old Portainer container (often `portainer`). It is `<old-container>` below.
2. Its data volume (often `portainer_data`) or its bind mount for `/data`. It is `<old-volume>` below.
3. Its ports: `9443` (HTTPS UI), `9000` (HTTP UI), `8000` (Edge agents).
4. The Portainer version (UI footer, bottom left).
5. The admin user name and password.
6. The list of compose projects (last command). Compare it with **Stacks** in the old UI:
   - control "Total": Portainer stack, in the backup,
   - control "Limited": external stack, not in the backup.

### 3.2 Check the version rule

- The new version is 2.45.4.
- A restore works when the old version is the **same or older**.
- A backup of a **newer** version cannot be restored.
- Very old versions (1.x, early 2.x): update the old Portainer to a recent 2.x version first. See [section 8](#8-hints-for-old-portainer-setups).

### 3.3 Make two backups

1. **UI backup.** Old UI: **Settings** > **General** > **Backup Portainer** (in some versions: **Settings** > **Backup configuration**). Set a password. Download the file.
2. **Cold copy of the data volume.** This is your way back, and it also works for versions without a backup function. Stop the old Portainer first, so that the copy is consistent:
   ```
   docker stop <old-container>
   docker run --rm -v <old-volume>:/d -v "$PWD":/b alpine:3.22 tar czf /b/portainer-data-old.tgz -C /d .
   docker start <old-container>
   ```
   If the old Portainer uses a bind mount (for example `/opt/portainer:/data`), copy that folder instead.

Keep both files outside the host. They contain secrets.

### 3.4 Dry run on a laptop

Do this before you touch the old host. It tests the version jump.

1. Set up this repo on a laptop. See [README, Run locally on a laptop](../README.md#run-locally-on-a-laptop).
2. Run `docker compose down -v`. This removes only Portainer and its data. The kind cluster stays.
3. Write the old admin password into `secrets/admin-password`. If the admin user is not `admin`, set `ADMIN_USER=<name>` in `.env`.
4. Restore:
   ```
   BACKUP_PASSWORD='...' scripts/up.sh --restore <old-backup>.tar.gz
   ```
5. Log in. Check users, stacks (control "Total", tab **Editor** shows the file) and registries.
6. The stacks have no containers on the laptop. This is expected.
7. When you are done: `docker compose down -v`, then `scripts/up.sh` gives a fresh Portainer again.

## 4. Path A: same host

### 4.1 Prepare

1. Do [section 3](#3-before-you-start-all-paths).
2. Do the [first setup on the host](../README.md#3-first-setup-on-the-host) up to step 8 (`.env` is ready). Do **not** run `scripts/up.sh` yet.
   - If the host has the package `docker.io`, `scripts/host-prep.sh` stops. Changing Docker packages stops all containers. Plan a maintenance window for this, or keep `docker.io` and install the compose plugin of the distribution.
   - If the old Portainer uses port 9443, keep `PORTAINER_HTTPS_PORT=9443`. The port is free after step 4.3.1.
3. Write the old admin password into `secrets/admin-password`. Set `ADMIN_USER` in `.env` if it is not `admin`.
4. Copy the UI backup to `backups/old.tar.gz`.

### 4.2 Take a snapshot of the running containers

```
docker ps -q | xargs docker inspect -f '{{.Name}} {{.State.StartedAt}}' | sort > before.txt
```

### 4.3 Switch

1. Stop the old Portainer. Keep the container for the way back. Stop its automatic start, so that a reboot does not start it again:
   ```
   docker stop <old-container>
   docker update --restart=no <old-container>
   ```
2. Restore the backup into the new Portainer:
   ```
   BACKUP_PASSWORD='...' scripts/up.sh --restore backups/old.tar.gz
   ```
   - Without a UI backup (old versions), use the cold copy instead. See [section 8.1](#81-no-backup-function-cold-copy).
3. Run the checks:
   ```
   tests/smoke.sh
   docker ps -q | xargs docker inspect -f '{{.Name}} {{.State.StartedAt}}' | sort > after.txt
   diff before.txt after.txt
   ```
   - In `diff`, only these lines may change: the old Portainer (stopped), the new Portainer, and the new kind nodes.
   - Every other container must have the same start time.
4. Check in the new UI:
   - **Stacks**: the old stacks have control "Total". Tab **Editor** shows the file.
   - Users, teams and registries are there.
5. Do [section 7: Clean up](#7-clean-up-after-a-restore).

### 4.4 Way back

If something is wrong:

```
docker compose stop                                   # in the repo folder: stops the new Portainer
docker update --restart=unless-stopped <old-container>
docker start <old-container>
```

The old Portainer has its old data. The stacks were never stopped.

### 4.5 Finish

After some days without problems:

```
docker rm <old-container>
docker volume rm <old-volume>      # only after you have the cold copy in a safe place
```

## 5. Path B: new host

The stacks come back with their files. Their containers and data must move by hand.
This path is not tested in this repo.

1. Do [section 3](#3-before-you-start-all-paths) on the old host.
2. Do the full [first setup](../README.md#3-first-setup-on-the-host) on the new host, but restore instead of a fresh admin: follow [Restore](../README.md#restore) with the UI backup.
3. For each stack, move its data:
   1. Stop the stack on the old host (old UI: **Stop this stack**). Its volumes stay.
   2. Copy each named volume. Compose names a volume `<stack name>_<volume name>`. Keep the same stack name, then the name fits again.
      ```
      # old host
      docker run --rm -v <volume>:/d -v "$PWD":/b alpine:3.22 tar czf /b/<volume>.tgz -C /d .
      # new host, after copying the file
      docker volume create <volume>
      docker run --rm -v <volume>:/d -v "$PWD":/b alpine:3.22 tar xzf /b/<volume>.tgz -C /d
      ```
   3. Copy bind-mount folders to the same path on the new host (for example with `rsync -a`).
   4. Check that the host ports of the stack are free on the new host.
   5. New UI: open the stack > tab **Editor** > **Update the stack**. Portainer creates the containers on the new host.
   6. Test the service. Then delete the stack in the old Portainer.
4. External stacks (control "Limited"): copy their compose files and start them on the new host. Or create them as Portainer stacks now.
5. Do [section 7: Clean up](#7-clean-up-after-a-restore).

Another way (not tested): add the old host to the new Portainer as an agent environment (see [User guide, section 6](user-guide.md#6-more-environments)). Then move the stacks one by one with the stack function **Migrate**. Volumes still need the copy from step 3.

## 6. Path C: fresh start

1. Do the [first setup](../README.md#3-first-setup-on-the-host).
2. Add users, teams and registries again in the UI.
3. Old Portainer stacks become external stacks (control "Limited") in the new Portainer, if they run on the same host.
   To get full control again: copy the file from the old UI (tab **Editor**), stop the stack with `docker compose -p <name> down`, and create it as a new stack.
4. Stop and remove the old Portainer.

## 7. Clean up after a restore

- The old local environment (URL `unix:///var/run/docker.sock`) now shows the Docker of **this** host.
- `scripts/up.sh` adds an environment named `local` if no environment has this name.
  If the old local environment had another name (for example `primary`), you now have two environments for the same Docker. Remove the duplicate `local`.
- Old environments that point to other hosts or agents may be offline. Remove them in **Environments**, or change their URL.
- `scripts/up.sh` also adds the kind environment (`CLUSTER_NAME`) if it is missing.
- Edge agents connect on port 8000. `compose.yaml` does not publish port 8000. If you use Edge agents, add `- "8000:8000"` under `ports:` in `compose.yaml`.
- The old HTTP port 9000 is not used any more. Tell the users the new address `https://<host>:9443`.
- Make a new backup of the new setup: `BACKUP_PASSWORD='...' scripts/backup.sh`.

## 8. Hints for old Portainer setups

### 8.1 No backup function: cold copy

Old versions have no **Backup Portainer** in the UI. Use the cold copy from [section 3.3](#33-make-two-backups) instead of a restore:

```
docker compose down -v                                   # repo folder: removes only the new Portainer and its empty data
# The labels make docker compose accept the volume as its own.
docker volume create --label com.docker.compose.project=portainer-kind --label com.docker.compose.volume=portainer_data portainer-kind_portainer_data
docker run --rm -v portainer-kind_portainer_data:/d -v "$PWD":/b alpine:3.22 tar xzf /b/portainer-data-old.tgz -C /d
scripts/up.sh                                            # finds the existing admin, registers missing environments
```

- `secrets/admin-password` must hold the old admin password.
- Portainer updates the database format at the first start. This works only forward (old to new).
- For very old versions (1.x), update the old Portainer to a recent 2.x version first, then make the cold copy.

### 8.2 Other hints

- **Restore needs an empty Portainer.** Run `docker compose down -v` before `scripts/up.sh --restore`. Do not use `scripts/down.sh --purge` for this: it also deletes the kind cluster.
- **5-minute window.** A new Portainer accepts a restore only in the first 5 minutes after its start. `scripts/up.sh` restarts it when needed.
- **Admin password.** The old password may be shorter than 12 characters. A restore accepts it.
- **Backup password.** A wrong `BACKUP_PASSWORD` gives "restore refused". Nothing changes; try again.
- **Agents of the old Portainer.** The backup keeps the keys of the instance. Old agents can connect to the new Portainer, if their address still fits.
- **Git-based stacks.** They keep their repository URL and credentials. Check that the new host can reach the Git server.
