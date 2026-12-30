# Disaster Recovery

**Purpose:** restore the homelab cluster after partial or total loss.

**Scope:** 3-node Talos Kubernetes cluster, Argo CD GitOps, Tailscale Operator. Supporting infrastructure split across two adjacent hosts: Unraid (NAS, backup storage, rclone → Drive offsite) and the Framework server (Fedora — local AI stack, 1Password Connect for AVP).

> [!WARNING] State of this runbook
> Several pieces referenced below are not yet built. Sections marked **TODO** describe the *intended* path; do not assume they work today. The current sources of truth are:
> - **Cluster manifests:** this git repo (`apps/`, `manifests/`, `root.yaml`)
> - **Talos machine configs:** stored in 1Password (move to `talhelper` + SOPS planned)
> - **Offsite backups:** rclone cron on Unraid → Google Drive (existing, separate from K8s)

---

## Scenarios index

| ID | Scenario | Severity | Built? |
| --- | --- | --- | --- |
| [A](#scenario-a--single-node-loss) | Single node loss | Low | ✅ |
| [B](#scenario-b--total-cluster-loss) | Total cluster loss (smoking crater) | High | ✅ (offsite leg pending) |
| [C](#scenario-c--argo-cd-irrecoverable) | Argo CD irrecoverable but cluster healthy | Low | ✅ |
| [D](#scenario-d--pvc-data-loss) | PVC data loss for single app | Medium | ✅ |
| [E](#scenario-e--etcd-corruption) | etcd corruption | High | ✅ |
| [F](#scenario-f--1password-connect-down) | 1Password Connect / AVP outage | Low | ✅ |
| [G](#scenario-g--bootstrap-secrets-lost) | Bootstrap secrets lost (worst case) | Critical | Partial |

---

## RTO / RPO targets

Aspirational, homelab-scale:

| Tier | What | RTO | RPO |
| --- | --- | --- | --- |
| Tier 1 (config) | Cluster manifests, Talos configs | 2 hours | 0 (git) |
| Tier 2 (state) | etcd | 4 hours | 24 hours (nightly snapshot, see Scenario E) |
| Tier 3 (data) | PVC contents (opt-in via `backup.homelab/include=true`) | 4 hours | 24 hours (nightly restic, see Scenario D) |
| Offsite (rclone) | Backups copy in Drive | 24 hours | 24 hours (existing) |

---

## Inventory — where everything lives

The table you grab in a panic. Keep this current.

| Asset | Primary | Secondary | Offsite |
| --- | --- | --- | --- |
| Cluster manifests | GitHub: `asenetcky/talos-homelab` | Local clone on dev machine | — |
| Talos machine configs (`controlplane.yaml`, `worker.yaml`, `talosconfig`) | 1Password vault | TODO: also in `talhelper`+SOPS in repo | — |
| `kubeconfig` | 1Password vault | Local `~/.kube/config` | — |
| 1Password Connect `1password-credentials.json` | Framework server: `~/repos/talos-homelab/infra/framework-server/op-connect/` (gitignored — never committed) | TODO: copy as document in 1Password vault | TODO: rsync → Unraid → existing rclone leg → Drive |
| 1Password Connect access token | 1Password vault | — | — |
| AVP bootstrap Secret (`argocd-vault-plugin-credentials`) | Manually applied at bootstrap (kubectl) | 1Password vault stores token | — |
| etcd snapshots | Unraid `/mnt/user/restic-backups/talos/etcd/` (nightly via in-cluster CronJob `backup-system/etcd-snapshot`) | rclone → Drive (planned) | Drive (planned) |
| PVC restic snapshots | Unraid NFS export `/mnt/user/restic-backups/` (per-namespace nightly CronJobs) | rclone → Drive (planned) | Drive (planned) |
| restic repo password | 1Password vault `k8s-secrets`, item `restic-repo-password` | — | — |

---

## Prerequisites for any restore

- Working dev machine with `kubectl`, `talosctl`, `argocd` CLI installed
- 1Password account access
- GitHub access (or the local clone)
- Cluster nodes (or replacements) on the LAN, powered on, network reachable
- Tailscale account access (for re-issuing auth keys to the operator if needed)
- Unraid up and reachable (for NAS-hosted backups and rclone offsite leg)
- Framework server up and reachable (for 1Password Connect — AVP depends on this)

---

## Scenario A — Single node loss

A worker or control plane node dies. Cluster remains healthy with degraded capacity.

1. Replace the failed hardware. Confirm BIOS / boot order / network.
2. PXE-boot or USB-boot the Talos installer image.
3. Apply the saved machine config for that node:

    ```bash
    talosctl apply-config --insecure \
        --nodes <new-node-ip> \
        --file <controlplane.yaml | worker.yaml>
    ```

4. Node joins the cluster automatically. Verify:

    ```bash
    kubectl get nodes
    talosctl -n <new-node-ip> health
    ```

5. Argo CD reconciles any DaemonSet pods (e.g. `beszel-agent`) onto the new node within a sync cycle.

No data restore needed: PVCs on local-path that lived on the dead node are gone. If they held important data, jump to [Scenario D](#scenario-d--pvc-data-loss) for the affected PVCs after the node is back.

---

## Scenario B — Total cluster loss

The big one. All three nodes lost or being rebuilt. Roughly 2–4 hours.

### B.1 — Hardware

1. Three machines on LAN, powered on. BIOS configured for PXE / USB boot.
2. Confirm DHCP reservations or static IPs match what the Talos machine configs expect.

### B.2 — Talos bootstrap

1. Retrieve from 1Password vault:
    - `controlplane.yaml`
    - `worker.yaml`
    - `talosconfig`
2. PXE/USB-boot the Talos image on each node.
3. Apply machine config to each node:

    ```bash
    talosctl apply-config --insecure --nodes <ip> --file <controlplane|worker>.yaml
    ```

4. Bootstrap etcd on the first control plane node:

    ```bash
    talosctl --talosconfig talosconfig --nodes <cp-1-ip> bootstrap
    ```

5. Wait for the cluster to come up, fetch kubeconfig:

    ```bash
    talosctl --talosconfig talosconfig --nodes <cp-1-ip> kubeconfig ./kubeconfig
    export KUBECONFIG=$(pwd)/kubeconfig
    kubectl get nodes  # all three should report Ready within ~3 min
    ```

> [!INFO] If etcd snapshot exists
> If you have a recent etcd snapshot from [Scenario E](#scenario-e--etcd-corruption) backups, restore it before continuing — saves re-creating cluster state by replay. Otherwise, GitOps replay is the path: continue below.

### B.3 — Restore secrets backbone

> [!WARNING] TODO once AVP / 1Password Connect is wired up
> The steps below assume the AVP path is in place. Until then, secrets that AVP would render are applied manually from 1Password.

1. Confirm 1Password Connect on the Framework server is reachable:

    ```bash
    curl http://op-connect:8080/heartbeat                 # tailnet path
    # or, if tailnet egress from cluster bootstrap context isn't ready:
    curl http://<framework-server-ip>:8080/heartbeat      # LAN path
    ```

    If Connect is down, see [Scenario F](#scenario-f--1password-connect-down).

2. Retrieve the AVP bootstrap Secret values from 1Password and apply:

    ```bash
    kubectl create namespace argocd
    kubectl -n argocd apply -f - <<EOF
    apiVersion: v1
    kind: Secret
    metadata:
      name: argocd-vault-plugin-credentials
      namespace: argocd
    type: Opaque
    stringData:
      AVP_TYPE: "1passwordconnect"
      OP_CONNECT_HOST: "http://op-connect:8080"   # or http://<framework-server-ip>:8080 during bootstrap
      OP_CONNECT_TOKEN: "<paste from 1Password>"
    EOF
    ```

### B.4 — Bootstrap Argo CD

1. Install Argo CD core manifests:

    ```bash
    kubectl apply -n argocd --server-side --force-conflicts -f https://raw.githubusercontent.com/argoproj/argo-cd/v3.6.7/manifests/install.yaml
    ```

2. Install AVP — CMP plugin ConfigMap + sidecar patch on `argocd-repo-server`:

    ```bash
    kubectl -n argocd apply -f bootstrap/argocd-vault-plugin/cmp-plugin.yaml
    kubectl -n argocd patch deploy argocd-repo-server \
        --patch-file bootstrap/argocd-vault-plugin/repo-server-patch.yaml
    kubectl -n argocd rollout status deploy/argocd-repo-server
    ```

    See [`bootstrap/argocd-vault-plugin/README.md`](../../bootstrap/argocd-vault-plugin/README.md) for full details and verification.

3. Apply the root-app:

    ```bash
    kubectl apply -f root.yaml
    ```

4. Watch reconciliation:

    ```bash
    argocd app list
    kubectl -n argocd get applications -w
    ```

All apps in `apps/` should sync within a few minutes.

### B.5 — Restore PVC data

For each opted-in PVC (`kubectl get pvc -A -l backup.homelab/include=true`), run the per-namespace restore flow described in [Scenario D](#scenario-d--pvc-data-loss). Order: golink first (smallest, fastest sanity check), then any larger PVCs.

After all restores complete:

1. Scale each restored workload back to its desired replica count.
2. Confirm each app loads with the expected data (UI smoke + any app-level integrity check, e.g. SQLite `PRAGMA integrity_check`).
3. Confirm the nightly restic `CronJob` in each namespace runs cleanly the night after restore — that proves the chain is healthy going forward.

If the restic repo on Unraid is also lost: restore is unrecoverable until the offsite (Drive) leg is built.

### B.6 — Verify

- All Argo Applications **Synced** and **Healthy**
- Tailscale ingress hostnames resolve (e.g. `golink`, `beszel`)
- Beszel agents on all three nodes report to the hub
- Spot-check one workload UI

---

## Scenario C — Argo CD irrecoverable

Cluster healthy, Argo CD itself broken (corrupt config, failed upgrade, accidental delete).

1. Delete the `argocd` namespace:

    ```bash
    kubectl delete namespace argocd
    ```

2. Reapply per [B.3](#b3--restore-secrets-backbone) and [B.4](#b4--bootstrap-argo-cd).
3. Argo reconverges all Applications without touching workload state. App-of-apps re-creates Application CRDs, which re-attach to the existing workload Deployments / DaemonSets / PVCs.

Workloads stay running throughout. No data loss.

---

## Scenario D — PVC data loss

Single app's PVC corrupted, accidentally deleted, or lost with a node.

Per-namespace restic CronJobs write to a shared NFS-backed restic repo on Unraid (`/mnt/user/restic-backups/`). Restore runs as a one-off Job in the same namespace. The detailed restore flow lives in [`backup-restore-drill.md`](./backup-restore-drill.md) — that runbook is the source of truth; the steps below are the abbreviated DR variant.

1. Identify the latest good snapshot. Run restic directly on Unraid (ephemeral `kubectl debug` containers cannot mount Secrets as volumes):

    ```bash
    ssh <user>@192.168.5.207
    RESTIC_PASSWORD=$(op read 'op://k8s-secrets/restic-repo-password/password') \
      restic -r /mnt/user/restic-backups snapshots --tag <pvc-name> --host <ns>
    ```

2. Scale the workload to 0 to release the PVC:

    ```bash
    kubectl -n <ns> scale deploy/<app> --replicas=0
    ```

3. Wipe and recreate the PVC if the existing one is corrupt; otherwise keep it.

4. Run restore as a one-off `Job` in the same namespace. See `backup-restore-drill.md` Step 2.3 for the full Job manifest pattern. The key fields to substitute:
    - `RESTIC_HOST` (defaults to namespace name)
    - `--tag <pvc-name>` to identify the source snapshot
    - `--target /data` to land contents back into the live PVC mount

5. Scale back up. Verify the app loads correctly.

For SQLite-backed apps (Beszel hub, golink), confirm the restored DB passes integrity check before relying on it:

```bash
kubectl -n beszel exec -it deploy/beszel -- sqlite3 /data/data.db 'PRAGMA integrity_check;'
# expect: ok
```

---

## Scenario E — etcd corruption

Nightly etcd snapshots run from an in-cluster CronJob (`backup-system/etcd-snapshot`) at 02:30 UTC. Files land in `/mnt/user/restic-backups/talos/etcd/etcd-YYYYMMDDTHHMMSSZ.snapshot` on Unraid. Rolling retention keeps the latest 14.

1. Pick the latest snapshot on Unraid:

    ```bash
    ssh <user>@<unraid-host>
    ls -lt /mnt/user/restic-backups/talos/etcd/ | head
    ```

2. Copy the snapshot to the machine running `talosctl` — `--recover-from` reads a local path, not the node's or Unraid's filesystem:

    ```bash
    scp <user>@192.168.5.207:/mnt/user/restic-backups/talos/etcd/etcd-<latest>.snapshot /tmp/
    ```

3. Validate before relying on it:

    ```bash
    etcdutl snapshot status /tmp/etcd-<latest>.snapshot
    ```

4. Restore from the snapshot. Talos handles the API-server stop / etcd-restore / restart sequence:

    ```bash
    talosctl --talosconfig <talosconfig> --nodes <cp-1-ip> bootstrap \
        --recover-from /tmp/etcd-<latest>.snapshot
    ```

    (Confirm exact flag against the installed `talosctl` version — `bootstrap --recover-from` is current as of Talos 1.7+.)

5. Cluster reconverges. Check `kubectl get nodes` and `argocd app list`.

6. If the snapshot is too stale, fall back to GitOps replay: delete `argocd` namespace per [Scenario C](#scenario-c--argo-cd-irrecoverable), let app-of-apps re-create everything from git. PVC data still recoverable per [Scenario D](#scenario-d--pvc-data-loss).

---

## Scenario F — 1Password Connect down

AVP can't render manifests during sync. **Already-applied Secrets stay in place** — workloads continue running. Only new syncs of AVP-using Apps fail.

1. Triage on the Framework server (compose definition lives in `infra/framework-server/op-connect/`):

    ```bash
    ssh <user>@<framework-server>
    cd ~/repos/talos-homelab/infra/framework-server/op-connect
    docker compose ps
    docker compose logs --tail=100
    ```

2. Common fixes:
    - Container crashed → `docker compose restart`
    - Disk full → free space on Framework server
    - Token expired → see [Connect token rotation runbook](./1password-connect-token-rotation.md)
3. Once Connect is back, trigger an Argo sync to confirm AVP works.

If the Framework server itself is down: AVP outage continues until it recovers. Cluster workloads keep running on existing Secrets, so this is not an emergency for already-running services. Note that AI-dependent cluster apps will also fail during this window — the Framework server is a shared dependency.

---

## Scenario G — Bootstrap secrets lost

Worst case: `1password-credentials.json` gone from the Framework server AND all Connect access tokens revoked or expired AND no offsite copy. Vault contents in 1Password.com are still safe.

1. Sign in to 1Password.com. Vault data is intact.
2. Re-create the Connect server in **Settings → Developer → Infrastructure Secrets**.
3. Download the new `1password-credentials.json`, place at `~/repos/talos-homelab/infra/framework-server/op-connect/` on the Framework server.
4. Generate a fresh access token (180-day expiry).
5. Bring Connect back up via `docker compose up -d`.
6. Reapply the cluster bootstrap Secret per [B.3](#b3--restore-secrets-backbone) with the new token.
7. Argo CD reconciles; AVP fetches all Secrets fresh.

If 1Password account access itself is lost: secrets are unrecoverable. Mitigation: emergency kit (recovery codes + family-organizer) stored offline.

---

## Drills

> [!TIP] Schedule
> Quarterly (every 90d) — pick **one** scenario, run it on a test or scratch cluster, time it, note gaps in this runbook.
>
> Last drill: _YYYY-MM-DD — Scenario X, took N minutes, gaps: ..._

A runbook that hasn't been exercised is fiction. Pick the smallest viable drill if time is tight (Scenario A or C are quickest).

The backup-specific drill (validate latest etcd snapshot + restore one PVC into a scratch namespace) has its own runbook with a per-quarter log: [`backup-restore-drill.md`](./backup-restore-drill.md). Run it every quarter alongside whichever broader DR scenario you're rotating through.

---

## Appendix — useful commands

### Talos

```bash
# Generate a fresh config bundle from scratch (only if configs lost)
talosctl gen config <cluster-name> https://<vip>:6443

# Bootstrap etcd on first control plane (one-time)
talosctl --nodes <cp-ip> bootstrap

# Pull kubeconfig
talosctl --nodes <cp-ip> kubeconfig ./kubeconfig

# Health check
talosctl --nodes <node-ip> health

# Service status
talosctl --nodes <node-ip> services
```

### Argo CD

```bash
# Force-refresh / sync everything
argocd app list
argocd app sync <name>
argocd app sync -l app.kubernetes.io/instance=root-app  # cascade

# Reset Argo state (Scenario C)
kubectl delete namespace argocd
```

### Inspection

```bash
# Pod / event triage
kubectl get events -A --sort-by=.lastTimestamp | tail -30
kubectl -n argocd logs deploy/argocd-repo-server -c avp --tail=100

# AVP placeholder rendering test
argocd app manifests <name>  # shows rendered YAML
```

---

## References

- Talos disaster recovery: https://www.talos.dev/latest/talos-guides/howto/disaster-recovery/
- Argo CD disaster recovery: https://argo-cd.readthedocs.io/en/stable/operator-manual/disaster_recovery/
- Sibling runbook: [1Password Connect token rotation](./1password-connect-token-rotation.md)
