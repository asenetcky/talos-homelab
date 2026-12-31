# 🏡 Talos Homelab — GitOps on Bare Metal

A three-node, bare-metal Kubernetes homelab built on **Talos Linux**, fronted by a **Tailscale** mesh, and reconciled from this repo via **Argo CD**. Cluster Secrets are rendered at sync time from a self-hosted **1Password Connect** instance via **argocd-vault-plugin** — so manifests in git are placeholders, never plaintext. Zero services exposed to the public internet; everything is identity-gated behind a private tailnet.

This repository is the single source of truth for the cluster's workload + Secret-reference state. If the cluster were wiped tomorrow, this repo + a small bootstrap kit (Talos machine configs, Tailscale OAuth client, 1Password Connect credentials + access token) is enough to rebuild it.

---

## 🎯 What This Project Demonstrates

- **Kubernetes operations on bare metal** — not a managed control plane, not minikube. Real nodes, real cluster lifecycle.
- **Immutable infrastructure** — Talos has no SSH and no package manager; the OS is reconfigured by API, never patched in place.
- **Zero-trust networking** — every workload is reachable only via the tailnet. Public ingress was never wired and is not needed.
- **GitOps reconciliation with App-of-Apps** — Argo CD watches `apps/`, each entry points at `manifests/`, the cluster state matches what's in `main`.
- **Pragmatic architectural decisions** — choosing where Kubernetes adds value vs. where it doesn't. The NAS still runs the data-adjacent services because porting them would be churn for no benefit. (See [Key Decisions](#-key-decisions).)
- **Disciplined image hygiene** — every container image is pinned to a `sha256` digest, not a moving tag.
- **Secrets pipeline that never touches git** — 1Password Connect on adjacent infrastructure + AVP CMP sidecar in `argocd-repo-server`. Cluster manifests reference vault items via `<path:vaults/<vault>/items/<item>#<field>>`; values are fetched and substituted at sync time.
- **Honest milestones** — versioned via annotated git tags (`v0.3.0`, `v0.3.1`, `v0.4.0`) at every cluster-capability checkpoint.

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
        OpenWebUI[Open WebUI<br/>AI chat]
        N8n[n8n<br/>workflow automation]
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

    subgraph FW[Framework Server — Fedora]
        direction TB
        Ollama[Ollama<br/>local AI backend]
        Connect[1Password Connect<br/>op-connect]
    end

    OnePassword[(1Password vault<br/>k8s-secrets)] --> Connect
    Repo[(asenetcky/talos-homelab)] --> ARGO
    ARGO --> APPS
    ARGO -.->|AVP sidecar fetches Secrets| Connect
    Me <-->|tailnet only| TSOP
    TSOP --> APPS
    APPS --> GoLink
    APPS --> Beszel
    APPS --> Argo
    APPS --> OpenWebUI
    APPS --> N8n
    APPS -.->|tailnet egress| Ollama
    BAGENT --> Beszel
    TalosCluster -.->|nightly restic CronJob → NFS| Unraid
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
| MetalLB + reverse proxy, Cloudflare Tunnel, Tailscale Operator | **Tailscale Operator** | Identity-based access via existing tailnet. No public ingress, MagicDNS gives nice hostnames. Two modes are used depending on whether the workload demands HTTPS: `loadBalancerClass: tailscale` for an L4/TCP proxy (plain HTTP over the tailnet — fine for Beszel, golink), and `ingressClassName: tailscale` for L7 with TLS termination by the operator using a `*.ts.net` cert (used by n8n and Open WebUI; n8n in particular refuses to set its session cookie over plain HTTP). |

### Tailnet egress — per-workload egress Service

| Considered | Chosen | Why |
|------------|--------|-----|
| Raw tailnet IP + bare `cluster-egress` Connector, CoreDNS forwarding for `*.ts.net`, per-workload Tailscale **egress Service** | **Egress Service** | Cluster pods can't resolve `*.ts.net` via CoreDNS, and pod-level routing through a hostname-only Connector is undocumented and unverified. Each workload needing a tailnet service declares an `ExternalName` Service annotated with `tailscale.com/tailnet-fqdn`; the operator provisions an egress proxy pod and the workload addresses the target through normal cluster DNS. Open WebUI and n8n both reach Ollama on the Framework server this way. |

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

Every container image is pinned to a `sha256` digest with the release tag alongside it where the project publishes one. Tags lie. Digests don't.

### Secrets management

| Considered | Chosen | Why |
|------------|--------|-----|
| SOPS via Argo CD plugin (one age key shared with talhelper), sealed-secrets (per-cluster RSA controller key), External Secrets Operator + 1Password backend, **argocd-vault-plugin (AVP) + 1Password Connect** | **AVP + 1Password Connect** | 1Password is already the source of truth for the rest of the operator's life; consolidating cluster Secrets there avoids a second key-management discipline. AVP is backend-agnostic at the placeholder level — swappable later without rewriting manifests. Bootstrap kit (`1password-credentials.json` + access token) is the only secret material outside the vault, documented in the disaster-recovery runbook. |

The Connect server runs on the **Framework server** (Fedora) rather than in-cluster, deliberately: a secret backend that lives inside the cluster it bootstraps creates a chicken-and-egg during disaster recovery. Adjacent-but-not-clustered keeps recovery linear.

Cluster manifests reference vault items with placeholders that AVP substitutes at sync time:

```yaml
stringData:
  KEY: <path:vaults/k8s-secrets/items/beszel-agent-key#password>
```

The git copy stays as a placeholder; the rendered Secret in the cluster has the real value. See [`bootstrap/argocd-vault-plugin/README.md`](bootstrap/argocd-vault-plugin/README.md) for the install + smoke-test pattern.

---

## 📦 What's Deployed

### In the cluster

| App | Purpose | Tailnet hostname |
|-----|---------|------------------|
| **Argo CD** | GitOps reconciliation engine | `argocd-server` |
| **golink** | Tailnet-only `go/<name>` URL shortener ([tailscale/golink](https://github.com/tailscale/golink)) | `golink` |
| **Beszel hub** | Lightweight host metrics dashboard ([henrygd/beszel](https://github.com/henrygd/beszel)) | `beszel` |
| **Beszel agent** | DaemonSet — one per node, reports to the hub | (host-network on each node IP, port `45876`) |
| **Open WebUI** | AI chat front-end ([open-webui/open-webui](https://github.com/open-webui/open-webui)); reaches Ollama on the Framework server via a Tailscale egress Service | `open-webui` |
| **n8n** | Workflow automation ([n8n-io/n8n](https://github.com/n8n-io/n8n)); reaches Ollama via the same egress pattern | `n8n` |

Plus cluster-internal infrastructure: the **Tailscale Kubernetes Operator** (handles all tailnet ingress), the **Rancher Local Path Provisioner** (patched for Talos so PVCs land at `/var/local-path-provisioner` instead of the read-only `/opt`), and the **argocd-vault-plugin sidecar** on `argocd-repo-server` (renders Secret placeholders at sync time).

### Adjacent infrastructure

Things on other hosts that the cluster integrates with. Compose definitions live in [`infra/`](infra/).

| Service | Host | Purpose | Exposure |
|---------|------|---------|----------|
| **1Password Connect** (`op-connect`) | Framework server (Fedora) | Secret backend AVP queries at sync time | Tailnet (MagicDNS `op-connect`) + LAN port `8080` |

---

## 💾 Backups

Three-tier strategy. Cluster manifests + Argo CD reconciliation cover the easy case; the two harder cases are worked separately.

| Tier | What | How | Status |
|------|------|-----|--------|
| **Tier 1 — recoverable from source** | Cluster manifests | This repo + Argo CD sync. Survives a full cluster wipe. | ✅ |
| **Tier 1 — recoverable from source** | Talos machine configs | Stored in 1Password. Bootstrap material survives a simultaneous wipe of every node. | ✅ |
| **Tier 2 — speeds recovery** | etcd snapshots | `talosctl etcd snapshot` via Unraid User Scripts (02:30 nightly) → `/mnt/user/backups/talos/etcd/` → rclone → Google Drive (planned). | ⚙️ Unraid script pending |
| **Tier 3 — irreplaceable** | PVC data | Per-namespace restic `CronJob` (03:00 nightly) → shared Unraid NFS export (`/mnt/user/restic-backups/`) → rclone → Google Drive (planned). Password in 1Password `k8s-secrets`. Opt-in via `backup.homelab/include=true` label. | ✅ manifests merged; first sync pending |

Quarterly restore drill procedure: [`docs/runbooks/backup-restore-drill.md`](docs/runbooks/backup-restore-drill.md).

The offsite leg leans on an existing `rclone`-on-Unraid → Google Drive cron. Not a versioned backup — it's a one-way mirror — but it's an off-site copy that costs nothing and was already running. GCS via S3-interop is the upgrade path if/when proper retention semantics are needed.

---

## 🤖 Continuous Integration

Every pull request runs three workflows under `.github/workflows/`. The pipeline is read-only — it lints and validates, it does not deploy. Deployment is Argo CD's job once a PR lands on `main`.

| Workflow | Job | What it checks |
|----------|-----|----------------|
| `ci.yml` | YAML lint | `yamllint`, all `*.yaml` outside ignored dirs |
| `ci.yml` | Action lint | `actionlint`, workflows themselves |
| `ci.yml` | Kubeconform | K8s schema validation incl. CRDs (Argo `Application` via `datreeio/CRDs-catalog`); `manifests/storage/` validated post-`kustomize build` |
| `ci.yml` | OpenSpec validate | `openspec validate --all --strict` against `openspec/changes/` and `openspec/specs/` |
| `ci.yml` | Markdown lint | `markdownlint-cli2`, all repo markdown |
| `ci.yml` | Typos | `crate-ci/typos`, prose typo catcher |
| `security.yml` | Gitleaks | Secret scan; AVP placeholders allowlisted in `.gitleaks.toml`. Also runs weekly on schedule. |
| `pr-title.yml` | Semantic PR title | Enforces Conventional Commits (`feat:`, `fix:`, `docs:`, `ci:`, etc.) |

Dependabot (`.github/dependabot.yml`) opens grouped weekly PRs for `github-actions` version bumps. Everything else is [Renovate](https://docs.renovatebot.com/)'s job (`renovate.json`): it opens PRs on Saturday mornings for images in `manifests/`, the compose stack, the AVP patch, the Argo CD install version and the local-path-provisioner release. Nothing is auto-merged, because a merge to `main` is a deployment. Argo CD, AVP and the compose stack still have to be applied by hand after their PR merges. n8n is held below 3.x and `talosctl` on the nodes' minor version.

Repo-specific gotchas baked into the CI config:

- AVP placeholders (`<path:vaults/k8s-secrets/items/X#field>`) are allowlisted in gitleaks so they don't false-positive as leaked secrets.
- `manifests/storage/` is Kustomize — validated by piping `kustomize build` through kubeconform rather than direct file scan.
- `bootstrap/argocd-vault-plugin/repo-server-patch.yaml` is a strategic merge patch fragment (no `kind:` key) and is excluded from kubeconform.
- yamllint's `indent-sequences: whatever` accepts both K8s compact-sequence style and indented sequences (repo manifests mix both).

---

## 📂 Repository Layout

App-of-Apps pattern. Argo CD's `root-app` watches `apps/`, each Application points at the corresponding directory under `manifests/`. Imperatively-applied bootstrap material (Argo CD itself, the AVP install) lives in `bootstrap/` outside the GitOps reconciliation loop. Adjacent infrastructure (compose stacks on other hosts) lives in `infra/`. Operational runbooks live in `docs/`.

```text
.
├── apps/                                  # Argo CD Application definitions
│   ├── argocd-app.yaml                    # Argo CD's tailnet-exposed Service
│   ├── beszel-agent-app.yaml              # Beszel agents (DaemonSet, all nodes)
│   ├── beszel-app.yaml                    # Beszel monitoring hub
│   ├── golink-app.yaml                    # Tailnet URL shortener
│   ├── n8n-app.yaml                       # n8n workflow automation
│   ├── open-webui-app.yaml                # Open WebUI AI chat front-end
│   └── storage-app.yaml                   # Rancher local-path-provisioner (patched)
├── manifests/                             # Kubernetes resources, GitOps-reconciled
│   ├── argocd/
│   │   └── tailscale-service.yaml         # Exposes Argo CD UI to the tailnet
│   ├── beszel/
│   │   └── beszel.yaml                    # Hub: Namespace, PVC, Deployment, LB Service
│   ├── beszel-agent/
│   │   └── beszel-agent.yaml              # Per-node DaemonSet + AVP-rendered Secret
│   ├── golink/
│   │   └── golink.yaml                    # Namespace, PVC, Deployment, LB Service + restic backup resources (seed namespace)
│   ├── n8n/
│   │   └── n8n.yaml                       # Namespace, Ollama egress Service, PVC, Deployment, ClusterIP + Tailscale Ingress
│   ├── open-webui/
│   │   └── open-webui.yaml                # Namespace, AVP Secret, Ollama egress Service, PVC, Deployment, ClusterIP + Tailscale Ingress
│   ├── storage/
│   │   ├── kustomization.yaml             # Pulls upstream Rancher YAML
│   │   └── patch-talos-var.yaml           # Routes provisioner to /var (Talos-friendly)
│   └── tailscale/
│       └── connector.yaml                 # Tailscale Connector — cluster egress to the tailnet
├── bootstrap/                             # Imperatively applied, NOT GitOps-managed
│   └── argocd-vault-plugin/               # AVP CMP install (ConfigMap + repo-server patch)
│       ├── cmp-plugin.yaml
│       ├── repo-server-patch.yaml
│       └── README.md
├── infra/                                 # Adjacent infra on other hosts
│   └── framework-server/                  # Compose stacks on the Framework server (Fedora)
│       ├── op-connect/                    # 1Password Connect — AVP backend
│       └── README.md                      # Tailscale sidecar pattern, op CLI integration
├── docs/                                  # Runbooks + operational docs
│   └── runbooks/
│       ├── 1password-connect-token-rotation.md   # Every 180 days
│       ├── bring-up-after-idle.md                # Restart after weeks or months off, then upgrade
│       ├── backup-restore-drill.md               # Quarterly drill: etcd snapshot validate + restic PVC restore
│       └── disaster-recovery.md                  # Single-node loss → smoking crater scenarios
├── .github/                               # CI/CD + repo hygiene
│   ├── workflows/
│   │   ├── ci.yml                         # 6 parallel jobs: yamllint, actionlint, kubeconform, openspec, markdown, typos
│   │   ├── security.yml                   # Gitleaks (PR + weekly cron); AVP placeholders allowlisted
│   │   └── pr-title.yml                   # Conventional Commits gate
│   ├── dependabot.yml                     # Weekly github-actions version bumps, grouped
│   ├── CODEOWNERS
│   └── pull_request_template.md
├── renovate.json                          # Image and release update PRs
├── root.yaml                              # Single bootstrap App-of-Apps definition
└── README.md
```

---

## 🚀 Bootstrap (Future Me, Read This)

These are the steps to rebuild the cluster from cold metal. They assume Talos is already installed on each node and `talosctl` + `kubectl` work against the cluster. For full disaster-recovery scenarios (single-node loss, etcd corruption, total cluster wipe), see [`docs/runbooks/disaster-recovery.md`](docs/runbooks/disaster-recovery.md).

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
# Install Argo CD core. Keep the version in step with the AVP sidecar image in
# bootstrap/argocd-vault-plugin/repo-server-patch.yaml. Server-side apply is
# required: some Argo CD CRDs are too large for client-side apply.
kubectl apply -n argocd --server-side --force-conflicts -f https://raw.githubusercontent.com/argoproj/argo-cd/v3.6.7/manifests/install.yaml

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

### 5. Stand up the secrets pipeline (1Password Connect + AVP)

Before the root-app syncs, anything that references a `<path:...>` placeholder needs Connect reachable and AVP installed. Order:

1. **1Password Connect on the Framework server** — see [`infra/framework-server/op-connect/README.md`](infra/framework-server/op-connect/README.md). Bootstrap requires `1password-credentials.json` (downloaded from 1Password.com when the Connect server was created) + a fresh access token. Verify `curl http://<framework-server-lan-ip>:8080/heartbeat` returns `200` before continuing.

2. **Cluster bootstrap Secret** with the Connect host + token:

    ```bash
    kubectl create namespace argocd 2>/dev/null || true
    kubectl -n argocd apply -f - <<EOF
    apiVersion: v1
    kind: Secret
    metadata:
      name: argocd-vault-plugin-credentials
      namespace: argocd
    type: Opaque
    stringData:
      AVP_TYPE: "1passwordconnect"
      OP_CONNECT_HOST: "http://<framework-server-lan-ip>:8080"
      OP_CONNECT_TOKEN: "<paste 180d access token>"
    EOF
    ```

    > **DNS gotcha:** cluster pods can't resolve tailnet `*.ts.net` hostnames (CoreDNS has no MagicDNS knowledge). Use the Framework server's LAN IP for `OP_CONNECT_HOST`, not `op-connect.<tailnet>.ts.net`. Logged as an Open Question in the project journal.

3. **Install AVP** as a CMP sidecar on `argocd-repo-server`:

    ```bash
    kubectl -n argocd apply -f bootstrap/argocd-vault-plugin/cmp-plugin.yaml
    kubectl -n argocd patch deploy argocd-repo-server \
        --patch-file bootstrap/argocd-vault-plugin/repo-server-patch.yaml
    kubectl -n argocd rollout status deploy/argocd-repo-server
    ```

    The sidecar should come up clean — `kubectl -n argocd logs deploy/argocd-repo-server -c avp --tail=50` shows it loaded the plugin config. See [`bootstrap/argocd-vault-plugin/README.md`](bootstrap/argocd-vault-plugin/README.md) for full install + smoke-test details.

### 6. Apply the root App-of-Apps

```bash
kubectl apply -f root.yaml
```

Argo CD picks up everything in `apps/`, each Application syncs the corresponding `manifests/` directory, AVP renders any `<path:...>` placeholders against 1Password Connect, and the cluster state reconciles from this repo + the vault.

### 7. Beszel-specific finishing touch

The agent DaemonSet's Secret references the hub's public SSH key via an AVP placeholder pointing at the `beszel-agent-key` item in the `k8s-secrets` vault. After the hub is up:

1. In the Beszel UI, click **Add System** to view the hub's public key.
2. Update the `beszel-agent-key` item's `password` field in 1Password with the displayed key.
3. Force an Argo refresh: `kubectl -n argocd annotate application beszel-agent argocd.argoproj.io/refresh=hard --overwrite`. AVP re-renders, the Secret updates, agents re-authenticate.
4. In the Beszel UI, add each cluster node by its INTERNAL-IP (`kubectl get nodes -o wide`) on port `45876`.

---

## 🔐 What's *Not* in This Repo

This is a **public** repository. Anything sensitive lives elsewhere by design. If a future workflow needs to reference one of these, it goes through an out-of-band secret store — not a commit.

| Secret | Where it lives |
|--------|----------------|
| Cluster Secrets that workloads consume | 1Password vault `k8s-secrets`. Manifests reference items via `<path:vaults/k8s-secrets/items/<item>#<field>>` placeholders; AVP fetches and substitutes at sync time. |
| Talos machine configs (`controlplane.yaml`, `worker.yaml`) | 1Password. Migration to `talhelper` + SOPS in this repo is a planned follow-up. |
| Tailscale OAuth client (operator install creds) | Tailscale admin console; provided to the operator at install time. |
| Tailscale auth keys for ad-hoc nodes | Tailscale admin console. |
| 1Password Connect bootstrap kit (`1password-credentials.json` + access token) | Creds JSON: on the Framework server at `~/repos/talos-homelab/infra/framework-server/op-connect/` (gitignored), plus a planned mirror in 1Password. Access token: 1Password vault `k8s-secrets`. Token rotation runbook: [`docs/runbooks/1password-connect-token-rotation.md`](docs/runbooks/1password-connect-token-rotation.md). |
| Beszel hub's SSH keypair | The hub manages its own keypair; the public side is stashed in 1Password as `beszel-agent-key`, referenced by the agent DaemonSet's Secret via AVP placeholder. The private side never leaves the hub PVC. |
| Argo CD initial admin password | Generated in-cluster, retrieved via `kubectl` at bootstrap, rotated thereafter. |

---

## 🏷️ Versioning

Annotated git tags mark cluster-capability milestones. `git describe` gives a clean version string off any commit.

| Tag | Milestone |
|-----|-----------|
| `v0.3.0` | Beszel monitoring hub online — first observability service |
| `v0.3.1` | Beszel agents on every cluster node via DaemonSet |
| `v0.4.0` | End-to-end secrets pipeline — 1Password Connect + AVP rendering Secrets at sync time |
| `v0.4.1` | OpenSpec adopted for agentic development workflow |
| `v0.5.0` | CI/CD foundation — GitHub Actions (lint, validate, secret scan), Dependabot for workflow versions |
| `v0.6.0` | AI infrastructure — Open WebUI and n8n on-cluster behind Tailscale Ingress (TLS termination); Tailscale egress Service for cluster → Ollama on the Framework server |
| `v0.7.0` | Cluster backups — per-namespace restic CronJob pattern (golink seed); etcd snapshot runbook; quarterly restore-drill procedure; DR runbook fully concrete |

The minor version maps to the project milestone (`v0` cluster up, `v1` tailnet integration, `v2` GitOps, `v3` core services, `v4` secrets pipeline, `v5` CI/CD foundation, `v6` AI infrastructure). Patches accumulate within a milestone; bumping the minor signals a phase change.

---

## 🌟 Inspiration

The Talos + Tailscale Operator foundation is heavily inspired by **[Building a simple Talos Linux Kubernetes Cluster with the Tailscale K8s Operator](https://www.youtube.com/watch?v=3VpOYn_GfAY)** by Alex (IronicBadger) from Tailscale. Massive credit to Alex and the Tailscale team for making bare-metal Kubernetes accessible.

The wider Talos / k8s homelab community — `onedr0p`, `bjw-s`, `khuedoan`, and others publishing their `home-ops` repos — is the reason this kind of project is even approachable.
