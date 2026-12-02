# User guide: Portainer as the entry point

This guide is for daily work after the setup.
The setup itself is in the [README](../README.md).

Versions in this guide: Portainer CE 2.45.4 (LTS), kind v0.33.0, Kubernetes v1.37.0.

## Contents

1. [Words you need](#1-words-you-need)
2. [Open Portainer and pick an environment](#2-open-portainer-and-pick-an-environment)
3. [Docker stacks in the environment local](#3-docker-stacks-in-the-environment-local)
4. [Kubernetes apps in the kind environment](#4-kubernetes-apps-in-the-kind-environment)
5. [kubeconfig files](#5-kubeconfig-files)
6. [More environments](#6-more-environments)
7. [Automatic check](#7-automatic-check)

## 1. Words you need

- **Environment.** One system that Portainer manages. This setup has two environments:

  | Environment | Type | What it manages |
  |---|---|---|
  | `local` | Docker Standalone (Docker socket) | the Docker Engine of the host |
  | `<CLUSTER_NAME>` (default `portainer-kind`) | Kubernetes (Portainer agent) | the kind cluster |

- **Stack.** A group of containers or Kubernetes objects that you deploy together from one file.
  - In a Docker environment, the file is a compose file.
  - In a Kubernetes environment, the file is a manifest (YAML).
- **Internal stack.** You create it in Portainer.
  - Portainer stores the file.
  - Portainer can edit, redeploy and delete it. Docker stacks can also be stopped and started.
- **External stack.** Somebody started it outside Portainer.
  - Docker: with `docker compose up` on the host.
  - Kubernetes: with `kubectl apply`.
  - Portainer still shows it, but it does not have the file.

| | Internal stack | External stack |
|---|---|---|
| Created with | Portainer UI or Portainer API | `docker compose` CLI or `kubectl` |
| File stored in Portainer | yes | no |
| Shown in Portainer | yes, control "Total" | Docker: yes, control "Limited". Kubernetes: the apps are marked "External" |
| Edit the file in Portainer | yes | no |
| Logs, console, restart of containers | yes | yes |
| Delete | in Portainer | with the same tool that created it |

Rule of thumb:

- Use internal stacks for things that you want to manage in Portainer.
- External stacks are fine for short tests from scripts or CI.

## 2. Open Portainer and pick an environment

1. Open `https://<host>:9443` (on a laptop: `https://localhost:9443`).
2. Accept the certificate warning. Portainer uses a self-signed certificate.
3. Log in as `admin`. The password is in `secrets/admin-password`.
4. The **Home** page lists the environments.
5. Click an environment. The left menu changes to the tools of that environment.

Every environment has its own list of stacks.
A stack always belongs to exactly one environment.

## 3. Docker stacks in the environment local

### 3.1 Create an internal stack

1. Open the environment `local`.
2. Go to **Stacks** > **Add stack**.
3. Name: `whoami-internal`.
4. Build method: **Web editor**.
5. Paste the content of `examples/docker/internal-stack.compose.yaml`.
6. Click **Deploy the stack**.
7. Check: open `http://<host>:18081`. The page shows the container name and its IP addresses.

### 3.2 Change, stop and delete an internal stack

1. Open **Stacks** > `whoami-internal`.
2. Tab **Editor**: change the file, then click **Update the stack**.
3. Buttons **Stop this stack** and **Start this stack**: stop or start all containers of the stack.
4. Button **Delete this stack**: removes the stack and its containers.
   - Named volumes stay. Delete them in **Volumes** if you do not need them.

### 3.3 External stack (docker compose on the host)

1. Start it on the host, in the repo folder:
   ```
   docker compose -p whoami-external -f examples/docker/external-stack.compose.yaml up -d
   ```
2. Open the environment `local` > **Stacks**.
3. `whoami-external` is in the list with the control **Limited**. You cannot select it in the list.
4. What you can do in Portainer:
   - see the containers of the stack,
   - read logs, open a console, restart or stop a container.
5. What you cannot do in Portainer:
   - see or edit the compose file,
   - redeploy the stack.
6. Remove it with the same tool:
   ```
   docker compose -p whoami-external -f examples/docker/external-stack.compose.yaml down
   ```

To move an external stack under full Portainer control:

1. Stop it with `docker compose ... down`.
2. Create it again as an internal stack (section 3.1) with the same compose file.

Notes:

- Each stack needs a unique name. Docker uses the name as the compose project name.
- The kind nodes (`<CLUSTER_NAME>-control-plane`, `<CLUSTER_NAME>-worker`) and Portainer itself are also containers in `local`. Do not stop or delete them there.

## 4. Kubernetes apps in the kind environment

### 4.1 Create an internal app (Kubernetes stack)

1. Open the environment `<CLUSTER_NAME>`.
2. Go to **Namespaces** > **Add with form**. Create the namespace `demo-internal`.
3. Click **Create from code** > **Manifest** (top right).
4. Namespace: `demo-internal`.
5. Stack: `whoami-k8s`. (The row "Name" is not a field. Portainer uses the names in the manifest.)
6. Deploy from: **Web editor**.
7. Paste the content of `examples/k8s/whoami.yaml`.
8. Click **Deploy**.
9. Check:
   - **Applications** shows `whoami` in `demo-internal`.
   - **Applications** > tab **Stacks** shows `whoami-k8s`.

### 4.2 External app (kubectl)

1. On the host, in the repo folder:
   ```
   export KUBECONFIG=$PWD/.kubeconfig
   kubectl create namespace demo-external
   kubectl -n demo-external apply -f examples/k8s/whoami.yaml
   ```
2. In Portainer, **Applications** shows `whoami` in `demo-external`. Portainer marks it as **External**.
3. Remove it with kubectl:
   ```
   kubectl delete namespace demo-external
   ```

### 4.3 Reach an app

For a stable address that other machines can use:

- HTTP and HTTPS: add an Ingress. See [4.6](#46-expose-a-service-with-ingress).
- Any other TCP or UDP port: use a NodePort from the NodePort block. See the [guideline: expose services](exposing-services.md).

For a quick test on the host, use a port forward. kind does not publish NodePorts on the host.

```
export KUBECONFIG=$PWD/.kubeconfig
kubectl -n demo-internal port-forward svc/whoami 8080:80
```

Then open `http://localhost:8080` on the host.

Use the direct kubeconfig (`.kubeconfig`) for port forwards. Portainer 2.45.4 has a known issue: port forwards through the Portainer kubeconfig can fail.

### 4.4 kubectl in the browser

1. Open the environment `<CLUSTER_NAME>`.
2. Click **kubectl shell** at the top of the left menu.
3. A shell with `kubectl` opens. It uses the rights of your Portainer user.

Note: since Portainer 2.45.4 this shell has no `curl`.

### 4.5 Tips for test workloads

- Set small CPU requests (for example `10m` to `200m`). The host has few CPUs.
- Use one namespace per test. Delete the namespace when the test is done.
- The storage class `standard` (kind local-path) stores volumes on the node container. They are lost when the cluster is deleted.

### 4.6 Expose a service with Ingress

The cluster has an ingress controller: Contour with Envoy (`k8s/contour-<version>.yaml`).

How a request reaches your service:

```
Browser --> http://<name>:80 on the host --> kind worker node, port 80 --> Envoy --> Service --> Pods
```

- The IngressClass is `contour`. It is the default class: an Ingress without a class gets `contour`.
- The host ports are `INGRESS_HTTP_PORT` (default 80) and `INGRESS_HTTPS_PORT` (default 443) in `.env`.
- `PORTAINER_BIND` also limits these ports to one host IP.
- Envoy routes by **host name**. Every Ingress needs a name that points to the host.

Ways to get a host name:

| Way | Example | Use it |
|---|---|---|
| Your own DNS record (best) | wildcard `*.k8s.example.lan` -> `192.168.10.22` | for a team. Ask your DNS admin for a wildcard record. |
| `/etc/hosts` on the client | `192.168.10.22 whoami.k8s.lan` (on a laptop in local mode: `127.0.0.1 whoami.localtest.me`) | for one machine. Works without any DNS. |
| Public test names | `whoami.192.168.10.22.nip.io`, `whoami.localtest.me` | only if your DNS allows them (see below) |

Public test names can fail:

- Many routers and company DNS servers block public names that point to private or loopback IPv4 addresses ("DNS rebinding protection").
- Then `nip.io` names do not resolve, and `localtest.me` resolves only to the IPv6 address `::1`.
- The ingress ports listen on IPv4 only. So the browser gets no answer.
- Check a name with `dig +short A <name>`. No IPv4 address in the answer: use `/etc/hosts` or your own DNS record.
- Without any name, test with curl: `curl -H 'Host: whoami.localtest.me' http://127.0.0.1:<INGRESS_HTTP_PORT>/`.

**Create an Ingress in Portainer:**

1. The app needs a Service. The example `examples/k8s/whoami.yaml` has one.
2. Open the environment `<CLUSTER_NAME>` > **Networking** > **Ingresses** > **Add with form**.
3. Namespace: the namespace of the app, for example `demo-internal`.
4. Ingress name: `whoami`.
5. Ingress class: `contour`.
6. Hostname: for example `whoami.localtest.me`.
7. Service: `whoami`. Service port: `80`. Path type: `Prefix`. Path: `/`.
8. Click **Create**.
9. Open `http://whoami.localtest.me` on the host. With a port other than 80: `http://whoami.localtest.me:<INGRESS_HTTP_PORT>`. If the page does not open, read "Public test names can fail" above.

**Or with a manifest:** `examples/k8s/whoami-ingress.yaml` is the same Ingress. Deploy it together with `examples/k8s/whoami.yaml` (**Create from code** > **Manifest**), or with kubectl in the same namespace.

**HTTPS:** Envoy listens on port 443 too.

1. Create a TLS secret in the namespace of the app (Portainer: **ConfigMaps & Secrets**, or `kubectl create secret tls <name> --cert=... --key=...`).
2. Select it in the Ingress form (TLS secret of the host).

This repo does not create certificates.

**Check the ingress setup:**

```
tests/ingress.sh               # deploys whoami + Ingress as a Portainer stack, calls it, removes it
KEEP=1 tests/ingress.sh        # keeps it: open http://whoami.localtest.me:<INGRESS_HTTP_PORT>/
tests/ingress.sh --remove
```

Notes:

- The Service `envoy` in namespace `projectcontour` shows the external IP `<pending>`. This is expected. Traffic does not use it. It uses the host ports.
- Port mappings are set when the cluster is created. To change the ports, or to add ingress to an older cluster: `scripts/down.sh`, then `scripts/up.sh`. This deletes the workloads in the cluster.
- Contour also supports its own `HTTPProxy` resources and the Gateway API. This repo only sets up Ingress.

## 5. kubeconfig files

Write the files:

```
scripts/kubeconfig.sh            # writes into kubeconfig/
scripts/kubeconfig.sh <folder>   # writes into another folder
```

You get two files (mode `600`):

| File | Server | Rights | Use it when |
|---|---|---|---|
| `<CLUSTER_NAME>-direct.yaml` | kind API server, `https://127.0.0.1:<port>` | cluster-admin certificate | you work on the host and need full admin rights |
| `<CLUSTER_NAME>-portainer.yaml` | Portainer, `https://<host>:9443/api/endpoints/<id>/kubernetes` | the Portainer user (admin) | you want Portainer as the single entry point |

Use a file:

```
kubectl --kubeconfig kubeconfig/<CLUSTER_NAME>-portainer.yaml get nodes
```

Details:

- The direct file works only on the host. The kind API server listens on `127.0.0.1`.
- The Portainer file uses the address that you used to reach Portainer.
  - If `PORTAINER_BIND` is the LAN IP, the file contains the LAN IP. Then it also works from other machines.
  - The file skips the TLS check, because Portainer uses a self-signed certificate.
- The token in the Portainer file does **not expire** by default.
  - The setting is in **Administration** > **Settings** > **General**, panel **Kubernetes settings**, field **Kubeconfig expiry** (1 day, 7 days, 30 days, 1 year, No expiry).
  - Set an expiry if other people get the file.
  - Portainer reads the expiry only when it creates the token. After a change, run `scripts/kubeconfig.sh` again. Old files keep a token that never expires.
- You can also download a kubeconfig in the Portainer UI: **Home** > **Kubeconfig**. The button works only over HTTPS (port 9443).
- Both files are passwords. Do not commit them. `.gitignore` excludes `kubeconfig/`.
- After `scripts/down.sh` and `scripts/up.sh` the cluster is new. Run `scripts/kubeconfig.sh` again.

## 6. More environments

You can add more environments to the same Portainer, for example another Docker host.
This repo does not automate it and did not test it. The steps follow the Portainer docs.

1. In Portainer: **Administration** > **Environments** > **Add environment**.
2. Select **Docker Standalone**, click **Start Wizard**, open the tab **Agent**.
3. Portainer shows a `docker run` command for the agent. Run it on the other host.
   - The command already has the agent version of the server (`portainer/agent:2.45.4`).
   - The command already has `-e AGENT_SECRET=...`. Check that it is there. The agent accepts only a Portainer server with the same secret.
4. Enter a **Name** and the **Environment address** `<other host>:9001`, then click **Connect**.

Stacks never move between environments by themselves. To move a stack:

1. Copy its file (tab **Editor** of the stack).
2. Create a new stack with this file in the other environment.
3. Delete the old stack.

## 7. Automatic check

`tests/stacks.sh` checks the four cases of this guide through the Portainer API:

1. internal Docker stack in `local`,
2. external Docker stack in `local`,
3. internal Kubernetes app in the kind environment,
4. external Kubernetes app in the kind environment.

```
tests/stacks.sh                 # deploy, check, remove
KEEP=1 tests/stacks.sh          # deploy, check, keep (to look at them in the UI)
tests/stacks.sh --remove        # remove the kept examples
```

Each line starts with `PASS` or `FAIL`. The exit code is 0 only when all checks pass.
