# Guideline: expose services from the kind cluster

This guideline says how to make a service in the kind cluster reachable from the host and from the LAN.
Follow it for every new service.

Short version:

- **HTTP and HTTPS:** use an Ingress.
- **Any other TCP or UDP port:** use a NodePort Service with a port from the NodePort block.
- **UDP broadcast or multicast, or very many ports:** run the service as a Docker stack in the environment `local`, not in kind.

## Contents

1. [Why there are rules](#1-why-there-are-rules)
2. [Pick the way](#2-pick-the-way)
3. [HTTP and HTTPS: Ingress](#3-http-and-https-ingress)
4. [TCP and UDP: the NodePort block](#4-tcp-and-udp-the-nodeport-block)
5. [Fixed well-known ports](#5-fixed-well-known-ports)
6. [When not to use kind](#6-when-not-to-use-kind)
7. [Ways that do not work for the LAN](#7-ways-that-do-not-work-for-the-lan)
8. [Change the block](#8-change-the-block)
9. [Security](#9-security)
10. [Check](#10-check)

## 1. Why there are rules

- The kind nodes are Docker containers. A port in the cluster is reachable from outside only if Docker publishes it on the host.
- kind publishes ports only with `extraPortMappings` in `kind/cluster.yaml`.
- These mappings are fixed when the cluster is created. kind cannot add a port to a running cluster.
- So the setup opens a fixed set of ports once, and every service must use them.

## 2. Pick the way

| Your service | Way | Client connects to |
|---|---|---|
| Web app, REST API, anything over HTTP or HTTPS | [Ingress](#3-http-and-https-ingress) | `http(s)://<name>` on port 80 or 443 |
| TCP or UDP protocol, one or many ports (for example MQTT, OPC UA, Modbus, Syslog, DNS) | [NodePort block](#4-tcp-and-udp-the-nodeport-block) | `<host>:<port from the block>` |
| Clients that cannot change the port (for example Modbus on 502) | [Fixed well-known port](#5-fixed-well-known-ports) | `<host>:502` |
| UDP broadcast or multicast (for example BACnet discovery), port ranges of hundreds of ports, host network needed | [Docker stack in `local`](#6-when-not-to-use-kind) | `<host>:<port>` |

## 3. HTTP and HTTPS: Ingress

- The ingress controller is Contour. The IngressClass is `contour`, and it is the default.
- Many apps share ports 80 and 443. Envoy routes by host name.
- How to: [User guide, section 4.6](user-guide.md#46-expose-a-service-with-ingress).

Rules:

1. Use an Ingress for every HTTP service. Do not use a NodePort for HTTP.
2. Every Ingress needs its own host name. Use your own DNS records (best: a wildcard record for the host).

## 4. TCP and UDP: the NodePort block

The setup publishes a block of ports for **TCP and UDP** on the host:

- Settings in `.env`: `NODEPORT_FIRST` (default `30000`) and `NODEPORT_COUNT` (default `20`).
- Default block: `30000` to `30019`, each port for TCP and for UDP.
- Host port = node port. A Service with `nodePort: 30005` is reachable at `<host>:30005`.

How a packet reaches your pod:

```
Client --> <host>:30005 --> kind worker node, port 30005 --> kube-proxy --> Service --> Pod, container port
```

Rules:

1. Use a Service of type `NodePort`.
2. **Set `nodePort` explicitly** to a free port from the block.
   - Without it, Kubernetes picks a random port from 30000-32767. That port is usually not published.
3. One Service can have many ports. Mix TCP and UDP as you need.
4. One node port number belongs to one service. Check which ports are in use before you pick one:
   ```
   export KUBECONFIG=$PWD/.kubeconfig
   kubectl get svc -A -o jsonpath='{range .items[*]}{range .spec.ports[*]}{.nodePort}{"/"}{.protocol}{"  "}{end}{"\n"}{end}' | tr -s ' ' '\n' | grep -v '^/' | sort -u
   ```
   The list also shows system ports: `30778` (Portainer agent) and two random ports of the Service `envoy`. They are outside the block.
5. Tell the users of the service the host and the port, for example `192.168.10.22:30005/udp`.

**In Portainer** (application form):

1. Open the environment `<CLUSTER_NAME>` > **Applications** > **Add with form**.
2. Fill in the app (name, image, namespace).
3. Section **Publishing the application** > tab **NodePort services** > **Create service**.
4. For each port: **Container port**, **Service port**, **Nodeport** (a port from the block), and **TCP** or **UDP**.
5. **Add port** adds the next port.
6. Deploy the application.

**With a manifest:** see `examples/k8s/multiport.yaml`. It has 2 TCP ports and 1 UDP port:

| Name | Protocol | Container port | Node port = host port |
|---|---|---|---|
| web | TCP | 8080 | 30000 |
| admin | TCP | 9090 | 30001 |
| udp-echo | UDP | 5000 | 30002 |

Deploy it in Portainer with **Create from code** > **Manifest**, or with `kubectl apply -n <namespace> -f examples/k8s/multiport.yaml`.

## 5. Fixed well-known ports

Some clients cannot change the port, for example a PLC that only talks to port 502.

1. Give the Service a nodePort **outside** the block, for example `30100`. Do not use `30778` (Portainer agent).
2. Add a mapping by hand in `kind/cluster.yaml`, under `extraPortMappings` of the worker:
   ```
   - {containerPort: 30100, hostPort: 502, listenAddress: "${PORTAINER_BIND}", protocol: TCP}
   ```
3. Recreate the cluster (see [section 8](#8-change-the-block)).
4. The host port must be free on the host. Ports below 1024 work, because Docker opens them as root.

## 6. When not to use kind

Use a Docker stack in the environment `local` (see [User guide, section 3](user-guide.md#3-docker-stacks-in-the-environment-local)) when:

- **UDP broadcast or multicast** is needed, for example BACnet "Who-Is" or device discovery.
  - Broadcast and multicast do not pass Docker NAT, the kind node and kube-proxy.
  - In a Docker stack, use `network_mode: host`. The container then uses the network of the host directly.
- **Port ranges** of hundreds of ports are needed (for example RTP media). In a Docker stack: `ports: ["10000-10100:10000-10100/udp"]`.
- The service needs the real client IP address. NodePort traffic goes through NAT, so the pod may see a node IP instead.

## 7. Ways that do not work for the LAN

| Way | Why not |
|---|---|
| `kubectl port-forward` | TCP only, no UDP. Only for one user on the host, and it stops when the command stops. |
| Service type `LoadBalancer` | kind has no load balancer. With `cloud-provider-kind`, the IP is on the Docker network `kind`. The LAN cannot reach it. |
| NodePort outside the block | Not published by Docker. Reachable only from the host itself through the node IP. |
| `hostPort` in a pod | Same limit: only published ports reach the host. The block already covers this. |

## 8. Change the block

1. Edit `NODEPORT_FIRST` and `NODEPORT_COUNT` in `.env`.
   - The block must be inside 30000-32767.
   - Keep it inside **30000-30085**. Kubernetes keeps this lower band for explicit node ports. It gives random node ports (for Services without `nodePort`) from the upper part first. So a random port does not take a port of your block.
   - It must not include 30778 (Portainer agent). `scripts/up.sh` refuses such a block.
   - Every port of the block must be free on the host. On a laptop, JetBrains IDEs use 30000-30003. There, use for example `NODEPORT_FIRST=30040`.
   - `NODEPORT_COUNT=0` means no block.
2. Recreate the cluster:
   ```
   scripts/down.sh
   scripts/up.sh
   ```
   This deletes all workloads in the cluster. The Portainer data stays. Deploy the apps again.
3. Write new kubeconfig files: `scripts/kubeconfig.sh`.

Size of the block:

- Each published port and protocol is one Docker port rule. The default Docker setup starts one small `docker-proxy` process per rule.
- 20 ports x 2 protocols = 40 rules. This is fine.
- Keep the block at 100 ports or less. For more ports, use a Docker stack ([section 6](#6-when-not-to-use-kind)).

## 9. Security

- All ports of the block are open on all interfaces of the host by default, even when no service uses them.
- Set `PORTAINER_BIND` to the LAN IP to keep them off other networks.
- `ufw` does not filter ports that Docker publishes. Use the `DOCKER-USER` rule from the [README](../README.md#limit-access-to-the-ui-port) for the ports of the block, too.
- Expose only what the test needs. Delete the Service when the test is done.

## 10. Check

```
tests/ports.sh               # deploys examples/k8s/multiport.yaml as a Portainer stack, calls 2 TCP ports and 1 UDP port
KEEP=1 tests/ports.sh        # keeps the example
tests/ports.sh --remove
python3 kind/render.py --self-test
```

The test uses the first 3 ports of the block, so `NODEPORT_COUNT` must be 3 or more.
