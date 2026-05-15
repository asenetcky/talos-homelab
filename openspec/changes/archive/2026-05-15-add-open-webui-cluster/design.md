## Context

Open WebUI currently runs via Docker Compose on the Framework server, using a Tailscale sidecar for network exposure. Ollama also runs on the Framework server via Docker Compose with its own Tailscale sidecar, so it appears as a distinct tailnet node (`ollama.sturgeon-pancake.ts.net`). The goal is to move Open WebUI into the Talos Kubernetes cluster (managed by ArgoCD) while leaving Ollama where it is.

Key constraint: cluster pods cannot resolve tailnet MagicDNS names — CoreDNS has no MagicDNS knowledge (documented DNS gotcha in the repo README). Whether the existing bare `cluster-egress` Connector provides pod-level routing to tailnet IPs is unverified. The Tailscale Kubernetes operator's documented mechanism for pod → tailnet egress is a per-target egress Service, which is the approach this change uses.

## Goals / Non-Goals

**Goals:**
- Deploy Open WebUI in a dedicated `open-webui` namespace using the established cluster patterns (n8n, beszel).
- Persist Open WebUI data via `local-path` PVC.
- Expose Open WebUI on the Tailnet via a Tailscale LoadBalancer Service.
- Reach Ollama from cluster pods via a Tailscale egress Service, addressed by standard cluster DNS.
- Manage the deployment via ArgoCD auto-sync.

**Non-Goals:**
- Moving Ollama to the cluster.
- Adding GPU scheduling to the cluster.
- Configuring TLS termination (Tailscale handles this).
- Setting up a Postgres backend for Open WebUI (SQLite default is sufficient at homelab scale).
- Managing a `WEBUI_SECRET_KEY` — see Decisions.

## Decisions

- **Namespace**: Dedicated `open-webui` namespace for isolation, consistent with n8n and beszel.
- **Persistence**: 5Gi `local-path` PVC mounted at `/app/backend/data`, matching the ml-ai-platform Docker volume path.
- **Image**: `ghcr.io/open-webui/open-webui:main` — same image used in the ml-ai-platform Compose setup.
- **Ollama connectivity**: Use a Tailscale egress Service — an `ExternalName` Service annotated with `tailscale.com/tailnet-fqdn: ollama.sturgeon-pancake.ts.net`. The operator provisions an egress proxy pod joined to the tailnet and wires the Service to tunnel through it. Open WebUI sets `OLLAMA_BASE_URL=http://ollama.open-webui.svc.cluster.local:11434`, resolved by standard cluster DNS.
  - Alternative considered: point `OLLAMA_BASE_URL` directly at Ollama's tailnet IP and rely on the bare `cluster-egress` Connector for routing. Rejected — pod-level egress via a hostname-only Connector is undocumented and unverified; the n8n change rests on the same untested assumption and its Ollama connectivity task is still open.
  - Why `tailnet-fqdn` over `tailnet-ip`: the egress proxy pod is itself on the tailnet and resolves MagicDNS, so the stable hostname can be used. This survives Ollama's Tailscale sidecar getting a new IP.
- **Session secret**: No `WEBUI_SECRET_KEY` is set. Open WebUI auto-generates one on first boot and persists it to `.webui_secret_key` in the data directory. With a PVC and `replicas: 1`, that key survives restarts on its own; an explicit secret would only matter for ephemeral or multi-replica deployments.
- **Exposure**: Tailscale `LoadBalancer` Service with `tailscale.com/hostname: open-webui` annotation — identical pattern to n8n. No standard Ingress needed.
- **Security context**: Run as non-root (`runAsUser: 1000`, `runAsNonRoot: true`, `fsGroup: 1000`), matching beszel/n8n patterns.
- **Deployment strategy**: `Recreate` — SQLite cannot tolerate multiple concurrent writers; avoids split-brain on rolling updates.

## Risks / Trade-offs

- **[Risk] Tailscale ACLs may not permit the egress proxy to reach the `ollama` node** → **Mitigation**: Verify the tailnet ACL allows the proxy to reach `ollama:11434` before cutover. Existing device-level access to Ollama suggests ACLs are already permissive.
- **[Risk] Egress proxy adds a moving part (one proxy pod per target)** → **Mitigation**: Resource cost is minimal (a few MB RAM); this is the operator's supported pattern and is deterministic, unlike the Connector guess.
- **[Risk] Loss of the PVC means the auto-generated session key and all data are lost, logging users out** → **Mitigation**: Acceptable — losing the PVC loses all chats and accounts regardless; the key is the least of it. Covered by the planned Tier 3 PVC backup work.
- **[Risk] local-path storage is node-pinned** → **Mitigation**: Acceptable for a small homelab cluster; the pod must be scheduled on the node holding the PVC if multi-node.
- **[Risk] Open WebUI image tag `main` is mutable** → **Mitigation**: Acceptable for homelab; pin to a digest if stability becomes a concern.

## Migration Plan

1. Commit manifests and the ArgoCD Application to the repo; ArgoCD auto-sync deploys.
2. Verify the Tailscale egress proxy pod for `ollama` comes up in the `tailscale` namespace.
3. Verify the Open WebUI pod reaches `Running` and can connect to Ollama via the egress Service.
4. Access Open WebUI via `https://open-webui.<tailnet>.ts.net` and confirm Ollama models are listed.
5. Stop the Open WebUI Docker Compose service on the Framework server once the cluster version is confirmed working.
6. Rollback: re-start the Docker Compose service; delete the ArgoCD Application.
