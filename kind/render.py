"""Print kind/cluster.yaml ready for "kind create cluster --config".

1. Fills in ${...} from the environment (scripts/lib.sh exports the .env settings).
2. Adds the NodePort block: for each port P from NODEPORT_FIRST to NODEPORT_FIRST + NODEPORT_COUNT - 1
   one TCP and one UDP mapping "host port P -> node port P" on the first worker.

Usage: python3 kind/render.py kind/cluster.yaml
Self-test: python3 kind/render.py --self-test
"""
import os
import sys

AGENT_NODEPORT = 30778  # Portainer agent. Must never be published on the host.
MARKER = "    extraPortMappings:\n"


def render(text, env):
    text = os.path.expandvars(text) if env is os.environ else _expand(text, env)
    first = int(env.get("NODEPORT_FIRST", "30000"))
    count = int(env.get("NODEPORT_COUNT", "0"))
    if count == 0:
        return text
    last = first + count - 1
    if not (30000 <= first <= last <= 32767):
        sys.exit(f"NodePort block {first}-{last} must be inside 30000-32767.")
    if first <= AGENT_NODEPORT <= last:
        sys.exit(f"NodePort block {first}-{last} must not include {AGENT_NODEPORT} (Portainer agent).")
    if MARKER not in text:
        sys.exit("kind/cluster.yaml has no 'extraPortMappings:' on the worker.")
    bind = env.get("PORTAINER_BIND", "0.0.0.0")
    lines = "".join(
        f'      - {{containerPort: {p}, hostPort: {p}, listenAddress: "{bind}", protocol: {proto}}}\n'
        for p in range(first, last + 1)
        for proto in ("TCP", "UDP")
    )
    return text.replace(MARKER, MARKER + lines, 1)


def _expand(text, env):
    for key, value in env.items():
        text = text.replace("${" + key + "}", value)
    return text


def self_test():
    base = 'nodes:\n  - role: worker\n    extraPortMappings:\n      - containerPort: 80\n        hostPort: ${INGRESS_HTTP_PORT}\n'
    out = render(base, {"INGRESS_HTTP_PORT": "80", "NODEPORT_FIRST": "30000", "NODEPORT_COUNT": "2"})
    assert "hostPort: 80\n" in out
    assert out.count("protocol: TCP") == 2 and out.count("protocol: UDP") == 2
    assert "containerPort: 30001, hostPort: 30001" in out
    assert render(base, {"INGRESS_HTTP_PORT": "80"}).count("protocol") == 0
    for bad in ({"NODEPORT_FIRST": "30770", "NODEPORT_COUNT": "10"}, {"NODEPORT_FIRST": "29999", "NODEPORT_COUNT": "1"}):
        try:
            render(base, bad)
        except SystemExit:
            continue
        raise AssertionError(f"block {bad} must be refused")
    print("render.py self-test: OK")


if __name__ == "__main__":
    if sys.argv[1:] == ["--self-test"]:
        self_test()
    else:
        print(render(open(sys.argv[1]).read(), os.environ), end="")
