# 🏡 Talos Homelab — GitOps on Bare Metal

A three-node, bare-metal Kubernetes homelab built on **Talos Linux**, fronted by a **Tailscale** mesh, and reconciled from this repo via **Argo CD**. Zero services exposed to the public internet; everything is identity-gated behind a private tailnet.

This repository is the single source of truth for the cluster's workload state. If the cluster were wiped tomorrow, this repo + a small set of out-of-band secrets (Talos machine configs, Tailscale OAuth client, Beszel hub key) is enough to rebuild it.

---

## 🎯 What This Project Demonstrates

- **Kubernetes operations on bare metal** — not a managed control plane, not minikube. Real nodes, real cluster lifecycle.
- **Immutable infrastructure** — Talos has no SSH and no package manager; the OS is reconfigured by API, never patched in place.
- **Zero-trust networking** — every workload is reachable only via the tailnet. Public ingress was never wired and is not needed.
- **GitOps reconciliation with App-of-Apps** — Argo CD watches `apps/`, each entry points at `manifests/`, the cluster state matches what's in `main`.
- **Pragmatic architectural decisions** — choosing where Kubernetes adds value vs. where it doesn't. The NAS still runs the data-adjacent services because porting them would be churn for no benefit. (See [Key Decisions](#-key-decisions).)
- **Disciplined image hygiene** — every container image is pinned to a `sha256` digest, not a moving tag.
- **Honest milestones** — versioned via annotated git tags (`v0.3.0`, `v0.3.1`) at every cluster-capability checkpoint.

---

## 🏗️ Architecture

```mermaid
flowchart LR
    subgraph Tailnet
        direction LR
        Me[My devices]
        GoLink[golink<br/>go/ short links]
        Beszel[Beszel hub<br/>monitoring]
        Argo[Argo CD UI]
    end

    subgraph TalosCluster[Talos Kubernetes Cluster — 3 nodes]
        direction TB
        N1[EliteDesk 800 G3 Mini<br/>control plane]
        N2[EliteDesk 800 G3 Mini<br/>control plane]
        N3[System76 Meerkat 8<br/>worker]
        TSOP[Tailscale Operator]
        ARGO[Argo CD]
        APPS[Self-hosted apps]
        BAGENT[Beszel agent<br/>DaemonSet]
    end

    subgraph Unraid[Unraid NAS — Beelink Mini Me]
        direction TB
        Mealie[Mealie]
        Stirling[Stirling PDF]
        Paperless[Paperless NGX + Redis]
        Backups[(rclone → Google Drive)]
    end

    Repo[(asenetcky/talos-homelab)] --> ARGO
    ARGO --> APPS
    Me <-->|tailnet only| TSOP
    TSOP --> APPS
    APPS --> GoLink
    APPS --> Beszel
    APPS --> Argo
    BAGENT --> Beszel
    Unraid -.->|future: PVC backup target| TalosCluster
    Unraid --> Backups
```

---

## 🖥️ Hardware

| Role | Machine | Specs | Notes |
|------|---------|-------|-------|
| Cluster control-plane | HP EliteDesk 800 G3 Mini | — | Talos node. |
| Cluster control-plane | HP EliteDesk 800 G3 Mini | — | Talos node. |
| Cluster worker | System76 Meerkat 8 | — | Joined as worker after working through boot issues. |
| NAS / data host | Beelink Mini Me | — | Runs **Unraid**. Hosts data-adjacent services and the rclone → Google Drive backup pipeline. |
| Local AI server | Framework Desktop | 128 GB RAM (96 GB VRAM, ~32 GB system) | Lives in a mini server rack. Strictly dedicated to local AI workloads. **Not part of the cluster.** |
| Dev / daily driver | Framework Desktop | 64 GB RAM (all system, no VRAM allocation) | Used for development and learning. **Not part of the cluster.** |

---

## 🔑 Key Decisions

The interesting parts of this build are the *choices*, not the YAML. Here's what was picked, what was considered, and why.

### Cluster OS — Talos Linux

| Considered | Chosen | Why |
|------------|--------|-----|
| Ubuntu + k3s, Proxmox VMs, Talos | **Talos** | Immutable OS, API-driven, no SSH, smallest attack surface, machine configs are declarative YAML. The cluster is reconfigured the same way it's bootstrapped. |

### Service exposure — Tailscale Operator

| Considered | Chosen | Why |
|------------|--------|-----|
| MetalLB + reverse proxy, Cloudflare Tunnel, Tailscale Operator | **Tailscale Operator** | Identity-based access via existing tailnet. No public ingress, no certs to rotate, MagicDNS gives nice hostnames. Services declare exposure with `loadBalancerClass: tailscale`. |

### GitOps tool — Argo CD

| Considered | Chosen | Why |
|------------|--------|-----|
| Flux, Argo CD, plain `kubectl apply` | **Argo CD** | Strong UI for visualizing sync state, App-of-Apps pattern fits homelab scale, auto-sync + self-heal mean a `git push` is the deployment. |

### Storage — local-path for now, Unraid as a backup target later

| Considered | Chosen | Why |
|------------|--------|-----|
| `csi-driver-nfs` against Unraid, Democratic CSI, static PVs, `local-path` | **`local-path` for now** | Live NFS provisioning was deliberately deferred. Reasons: (1) keep moving parts down while the cluster matures, (2) SQLite-on-NFS is a real corruption risk for current workloads (Beszel, golink), (3) no app yet actually needs RWX. The Unraid array becomes a **backup target** instead — see [Backups](#-backups). Live NFS gets revisited when an app actually needs it. |

> ⚠️ **Note:** `nfs-subdir-external-provisioner` is archived. When live NFS provisioning is eventually needed, `csi-driver-nfs` is the modern equivalent.

### Cluster vs. NAS for data-adjacent services

| Considered | Chosen | Why |
|------------|--------|-----|
| Port everything to K8s vs. keep data-adjacent services on Unraid | **Keep them on Unraid** | Mealie, Stirling PDF, and Paperless NGX all read and write directly to the array. Colocating compute with storage avoids a K8s → NFS round trip. K8s migration would be churn for no architectural benefit. |

The principle: **"everything that benefits from K8s on K8s."** The cluster is where the homelab's identity-managed, GitOps-reconciled, easily-rebuilt services live. The NAS continues to run services whose value is fundamentally data-adjacent.

### Beszel deployment pattern

| Considered | Chosen | Why |
|------------|--------|-----|
| Compose stack with Tailscale sidecar, Argo CD app with Tailscale Operator | **Argo CD app** | The Tailscale Operator already handles tailnet exposure cluster-wide; a sidecar per app is redundant. One Service of `loadBalancerClass: tailscale` per workload mirrors the `golink` pattern. |
| Migrate the historical SQLite DB or start fresh | **Start fresh** | The cost of a loader pod + tarball wrangling exceeded the value of historical Beszel metrics. Re-adding a handful of agents through the new UI was the simpler path. |
| Beszel agents as one shared instance vs. per-node DaemonSet | **DaemonSet** | One agent per node, scheduled automatically as nodes join/leave. Same approach as `node-exporter`. Host-level metrics from every node, control-plane tolerations so all three are monitored. |

### Image pinning

Every container image is pinned to a `sha256` digest with a comment recording when it was pulled from `:latest`. Tags lie. Digests don't.

---

## 📦 What's Deployed

| App | Purpose | Tailnet hostname |
|-----|---------|------------------|
| **Argo CD** | GitOps reconciliation engine | `argocd-server` |
| **golink** | Tailnet-only `go/<name>` URL shortener ([tailscale/golink](https://github.com/tailscale/golink)) | `golink` |
| **Beszel hub** | Lightweight host metrics dashboard ([henrygd/beszel](https://github.com/henrygd/beszel)) | `beszel` |
| **Beszel agent** | DaemonSet — one per node, reports to the hub | (host-network on each node IP, port `45876`) |

Plus the cluster-internal infrastructure: the **Tailscale Kubernetes Operator** (handles all tailnet ingress) and the **Rancher Local Path Provisioner** (patched for Talos so PVCs land at `/var/local-path-provisioner` instead of the read-only `/opt`).

---

## 💾 Backups

Three-tier strategy. Cluster manifests + Argo CD reconciliation cover the easy case; the two harder cases are worked separately.

| Tier | What | How |
|------|------|-----|
| **Tier 1 — recoverable from source** | Cluster manifests | This repo + Argo CD sync. Survives a full cluster wipe. |
| **Tier 1 — recoverable from source** | Talos machine configs | Stored in 1Password. Bootstrap material survives a simultaneous wipe of every node. |
| **Tier 2 — speeds recovery** *(planned)* | etcd snapshots | `talosctl etcd snapshot` cron from an admin box → Unraid path → existing rclone → Google Drive. |
| **Tier 3 — irreplaceable** *(planned)* | PVC data | In-cluster CronJob → locked-down Unraid NFS export → existing rclone → Google Drive. SQLite uses `sqlite3 ".backup"` for consistency, not raw tar. |

The offsite leg leans on an existing `rclone`-on-Unraid → Google Drive cron. Not a versioned backup — it's a one-way mirror — but it's an off-site copy that costs nothing and was already running. GCS via S3-interop is the upgrade path if/when proper retention semantics are needed.

---

## 📂 Repository Layout

App-of-Apps pattern. Argo CD's `root-app` watches `apps/`, each Application points at the corresponding directory under `manifests/`.

```text
.
├── apps/                              # Argo CD Application definitions
│   ├── argocd-app.yaml                # Argo CD's tailnet-exposed Service
│   ├── beszel-agent-app.yaml          # Beszel agents (DaemonSet, all nodes)
│   ├── beszel-app.yaml                # Beszel monitoring hub
│   ├── golink-app.yaml                # Tailnet URL shortener
│   └── storage-app.yaml               # Rancher local-path-provisioner (patched)
├── manifests/                         # Kubernetes resources
│   ├── argocd/
│   │   └── tailscale-service.yaml     # Exposes Argo CD UI to the tailnet
│   ├── beszel/
│   │   └── beszel.yaml                # Hub: Namespace, PVC, Deployment, LB Service
│   ├── beszel-agent/
│   │   └── beszel-agent.yaml          # Per-node DaemonSet + Secret with hub pubkey
│   ├── golink/
│   │   └── golink.yaml                # Namespace, PVC, Deployment, LB Service
│   └── storage/
│       ├── kustomization.yaml         # Pulls upstream Rancher YAML
│       └── patch-talos-var.yaml       # Routes provisioner to /var (Talos-friendly)
├── root.yaml                          # Single bootstrap App-of-Apps definition
└── README.md
```

---

## 🚀 Bootstrap (Future Me, Read This)

These are the steps to rebuild the cluster from cold metal. They assume Talos is already installed on each node and `talosctl` + `kubectl` work against the cluster.

### 1. Pre-create namespaces with the privileged PSA label

Talos enforces the restricted Pod Security Standard by default. Several workloads need privileged-level access (host network, host paths) and their namespaces must be labeled before anything is applied.

```bash
for ns in argocd local-path-storage tailscale golink beszel beszel-agent; do
  kubectl create namespace "$ns" 2>/dev/null || true
  kubectl label namespace "$ns" \
    pod-security.kubernetes.io/enforce=privileged \
    pod-security.kubernetes.io/audit=privileged \
    pod-security.kubernetes.io/warn=privileged \
    --overwrite
done
```

> Argo CD itself doesn't strictly need privileged PSA, but labeling it keeps the bootstrap script uniform.

### 2. Install the Tailscale Kubernetes Operator

Follow [the upstream Helm install](https://tailscale.com/kb/1236/kubernetes-operator) using an OAuth client created in the Tailscale admin console. The operator's auth credentials are **not** in this repo — they're an out-of-band secret.

### 3. Install Argo CD and expose it to the tailnet

```bash
# Install Argo CD core
kubectl apply -n argocd -f https://raw.githubusercontent.com/argoproj/argo-cd/stable/manifests/install.yaml

# Argo CD's server doubles up its TLS, which breaks Tailscale's HTTPS proxy in front of it.
# Disable the inner TLS so the operator can terminate cleanly.
kubectl patch configmap argocd-cmd-params-cm -n argocd --type merge \
  -p '{"data":{"server.insecure":"true"}}'
kubectl delete pod -n argocd -l app.kubernetes.io/name=argocd-server

# Expose Argo CD to the tailnet via the operator
kubectl apply -f manifests/argocd/tailscale-service.yaml
```

### 4. Connect Argo CD to this repo

```bash
# Get the initial admin password
kubectl -n argocd get secret argocd-initial-admin-secret \
  -o jsonpath="{.data.password}" | base64 -d
echo
```

1. Browse to Argo CD via its tailnet hostname.
2. Log in as `admin` with the password above.
3. **Settings → Repositories → Connect Repo** — connect this repo using a GitHub PAT (or SSH key).

### 5. Apply the root App-of-Apps

```bash
kubectl apply -f root.yaml
```

Argo CD will pick up everything in `apps/`, each of those Applications will sync the corresponding `manifests/` directory, and the cluster state will reconcile from this repo.

### 6. Beszel-specific finishing touch

The agent DaemonSet ships with a placeholder for the hub's public SSH key in `manifests/beszel-agent/beszel-agent.yaml`. After the hub is up:

1. In the Beszel UI, click **Add System** to view the hub's public key.
2. Replace the placeholder in the Secret with the real key.
3. Commit and push — Argo CD will roll the DaemonSet.
4. In the Beszel UI, add each cluster node by its INTERNAL-IP (`kubectl get nodes -o wide`) on port `45876`.

---

## 🔐 What's *Not* in This Repo

This is a **public** repository. Anything sensitive lives elsewhere by design. If a future workflow needs to reference one of these, it goes through an out-of-band secret store — not a commit.

| Secret | Where it lives |
|--------|----------------|
| Talos machine configs (`controlplane.yaml`, `worker.yaml`) | 1Password. Migration to `talhelper` + SOPS in this repo is a planned follow-up. |
| Tailscale OAuth client (operator install creds) | Tailscale admin console; provided to the operator at install time. |
| Tailscale auth keys for ad-hoc nodes | Tailscale admin console. |
| Beszel hub's SSH keypair | The hub manages its own keypair; the public side gets pasted into the agent Secret. The private side never leaves the hub PVC. |
| Argo CD initial admin password | Generated in-cluster, retrieved via `kubectl` at bootstrap, rotated thereafter. |
| Future SOPS / sealed-secrets master key | Will live in 1Password (primary) + an encrypted offsite copy on Unraid. Never in git. |

---

## 🏷️ Versioning

Annotated git tags mark cluster-capability milestones. `git describe` gives a clean version string off any commit.

| Tag | Milestone |
|-----|-----------|
| `v0.3.0` | Beszel monitoring hub online — first observability service |
| `v0.3.1` | Beszel agents on every cluster node via DaemonSet |

The minor version maps to the project milestone (`v0` cluster up, `v1` tailnet integration, `v2` GitOps, `v3` core services). Patches accumulate within a milestone; bumping the minor signals a phase change.

---

## 🌟 Inspiration

The Talos + Tailscale Operator foundation is heavily inspired by **[Building a simple Talos Linux Kubernetes Cluster with the Tailscale K8s Operator](https://www.youtube.com/watch?v=3VpOYn_GfAY)** by Alex (IronicBadger) from Tailscale. Massive credit to Alex and the Tailscale team for making bare-metal Kubernetes accessible.

The wider Talos / k8s homelab community — `onedr0p`, `bjw-s`, `khuedoan`, and others publishing their `home-ops` repos — is the reason this kind of project is even approachable.
