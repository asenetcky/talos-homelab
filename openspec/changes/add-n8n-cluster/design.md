## Context

Deploying n8n to the cluster requires a deployment, persistent storage, and network connectivity to an external Ollama backend. The cluster uses Tailscale for service exposure and inter-node connectivity.

## Goals / Non-Goals

**Goals:**
- Deploy n8n in a dedicated namespace (`n8n`).
- Persist data via `local-path` storage (matching `beszel` pattern).
- Expose n8n to the tailnet via Tailscale Ingress or LoadBalancer.
- Enable connectivity to a specific Ollama instance on the tailnet.

**Non-Goals:**
- Setting up a Postgres database for n8n (use default SQLite for simplicity, unless scale requires it).
- Automating workflow creation via code.

## Decisions

- **Namespace**: Create `n8n` namespace for isolation.
- **Persistence**: Use a 5Gi `PersistentVolumeClaim` with `local-path` storage class.
- **Exposure**: Use Tailscale `Service` with `loadBalancerClass: tailscale` to make it accessible on the tailnet without a standard Ingress.
- **Ollama Connectivity**: n8n reaches Ollama through a Tailscale egress Service — an `ExternalName` Service in the `n8n` namespace annotated with `tailscale.com/tailnet-fqdn: ollama.sturgeon-pancake.ts.net`. The Tailscale operator provisions an egress proxy pod joined to the tailnet and wires the Service to tunnel through it. The n8n Ollama credential is configured (in the n8n UI) to point at `http://ollama.n8n.svc.cluster.local:11434`, resolved by standard cluster DNS.
  - Alternative considered: configure the n8n Ollama credential with Ollama's raw tailnet IP/hostname and rely on the cluster's bare `cluster-egress` Connector. Rejected — cluster pods cannot resolve `*.ts.net` via CoreDNS, and pod-level routing via a hostname-only Connector is undocumented and unverified. The egress Service is the operator's supported pattern.

## Risks / Trade-offs

- **[Risk] SQLite Performance** → **Mitigation**: Use `Recreate` strategy for deployments to prevent multiple writers, suitable for homelab scale.
- **[Risk] Tailnet ACLs may not permit the egress proxy to reach the `ollama` node** → **Mitigation**: Confirm the tailnet ACL allows the egress proxy to reach `ollama:11434`. Existing device-level access to Ollama indicates ACLs are already permissive.
