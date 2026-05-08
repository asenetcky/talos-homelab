## Why

Cluster has zero backup coverage today. AVP + 1Password Connect (v0.4.0) just unblocked the secrets pipeline, so the long-deferred backup story is finally actionable: the restic repo password can live in 1Password (`k8s-secrets` vault) and reach the cluster as an AVP-rendered Secret. Without this, a single-node hardware failure or PVC corruption is unrecoverable.

## What Changes

- New scheduled etcd snapshot job on Unraid (User Scripts) running `talosctl etcd snapshot` against the control-plane node and writing to a NAS-local path.
- New in-cluster Kubernetes `CronJob` running `restic backup` against PVC-backed app data, writing to a locked-down Unraid NFS export (restic repo).
- New restic repo password item in 1Password `k8s-secrets` vault, exposed to the CronJob as an AVP-rendered Secret using the `<path:...>` placeholder syntax already proven by `beszel-agent-key`.
- New Unraid NFS export configured for restic repo storage, scoped to the cluster's tailnet/LAN reach with read+write only for the backup CronJob's source IP.
- Retention policy enforced via `restic forget --keep-daily 7 --keep-weekly 4 --keep-monthly 6 --prune`.
- New documented quarterly restore-drill runbook (`docs/runbooks/backup-restore-drill.md`) covering both an etcd snapshot dry-run and a restic single-PVC restore into a scratch namespace.
- Existing `docs/runbooks/disaster-recovery.md` TODO callouts for etcd / restic resolved (linked to live manifests + scripts).
- Offsite (rclone → Drive) is **out of scope** for this change; the on-prem chain (etcd → NAS, PVC → restic-on-NAS) lands first. Offsite layered on later.
- SOPS-bundle migration is **out of scope** — backups land on the AVP+1Password path that already works.

## Capabilities

### New Capabilities
- `cluster-backups`: Scheduled etcd snapshots and PVC backups for the Talos homelab cluster, with retention, restore-drill cadence, and 1Password-sourced credentials.

### Modified Capabilities
<!-- None. No prior specs exist (openspec/specs/ is empty). -->

## Impact

- **New on-host work (Unraid):** User Scripts entry that runs `talosctl etcd snapshot` on a schedule; new NFS export for restic repo with locked-down `exports` config.
- **New in-cluster manifests:** `manifests/backups/` (CronJob, RBAC, Secret-via-AVP, PVC for restic cache if needed) plus an `apps/backups-app.yaml` Argo CD Application.
- **1Password:** new `restic-repo-password` item in `k8s-secrets` vault.
- **AVP placeholder:** `<path:k8s-secrets/restic-repo-password/password>` in the CronJob's Secret manifest.
- **Docs:** `docs/runbooks/backup-restore-drill.md` (new); `docs/runbooks/disaster-recovery.md` updated to drop TODO markers.
- **No code dependency changes** — uses existing talosctl on Unraid + restic image from Docker Hub.
- **Risk surface:** the NFS export is the only new network-exposed surface; locked to specific source IP.
