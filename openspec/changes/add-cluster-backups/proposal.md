## Why

Cluster has zero backup coverage today. AVP + 1Password Connect (v0.4.0) just unblocked the secrets pipeline, so the long-deferred backup story is finally actionable: the restic repo password can live in 1Password (`k8s-secrets` vault) and reach the cluster as an AVP-rendered Secret. Without this, a single-node hardware failure or PVC corruption is unrecoverable.

## What Changes

- New scheduled etcd snapshot job on Unraid (User Scripts) running `talosctl etcd snapshot` against the control-plane node and writing to a NAS-local path.
- New per-namespace in-cluster Kubernetes `CronJob`s running `restic backup` against PVC-backed app data and writing to a locked-down Unraid NFS export (single shared restic repo). Seed deployment scoped to `golink` namespace; future stateful apps copy the same pattern in their own namespace.
- New restic repo password item in 1Password `k8s-secrets` vault, exposed to the CronJob as an AVP-rendered Secret using the `<path:vaults/k8s-secrets/items/<item>#<field>>` placeholder syntax already proven by `beszel-agent-key`.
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

- **New on-host work (Unraid):** User Scripts entry that runs `talosctl etcd snapshot` on a schedule; new NFS export for restic repo (v1: Public; IP restriction deferred — see design.md D3).
- **In-cluster manifests:** backup resources (NFS PV cluster-scoped, PVC, Secret-via-AVP, ConfigMap with backup script, CronJob, weekly check CronJob) added directly to the target app's namespace manifest. v1 lands these in `manifests/golink/golink.yaml` next to the seed PVC. No standalone `backups` namespace, no separate Argo Application — backup pieces ride the existing per-app Application.
- **1Password:** new `restic-repo-password` item in `k8s-secrets` vault.
- **AVP placeholder:** `<path:vaults/k8s-secrets/items/restic-repo-password#password>` in the CronJob's Secret manifest.
- **Docs:** `docs/runbooks/backup-restore-drill.md` (new); `docs/runbooks/disaster-recovery.md` updated to drop TODO markers.
- **No code dependency changes** — uses existing talosctl on Unraid + restic image from Docker Hub.
- **Risk surface:** the NFS export is the only new network-exposed surface; v1 is Public/LAN-only (IP restriction deferred).
