## Context

Talos homelab cluster has no backups today. Recent v0.4.0 work landed AVP + 1Password Connect, so the prerequisite secret-handling story is done — restic repo password can live in 1Password and reach the cluster as a rendered Secret.

Current infra in play:
- **Cluster:** Talos Linux, single control-plane + worker, GitOps via Argo CD.
- **Secrets:** argocd-vault-plugin CMP sidecar in argocd-repo-server, sourcing from 1Password Connect (running as Docker Compose on Framework server with Tailscale sidecar). `<path:k8s-secrets/<item>/<field>>` placeholder syntax verified end-to-end via beszel-agent-key.
- **NAS:** Unraid, reachable on LAN + tailnet, already used for shared storage. Has User Scripts plugin.
- **talosctl:** installed on Unraid (admin path, used during cluster bring-up).

User-confirmed parameters for this change (from proposal session):
- etcd snapshot host: **Unraid User Scripts** (not admin box, not in-cluster).
- restic retention: **`--keep-daily 7 --keep-weekly 4 --keep-monthly 6`**.
- restore-drill cadence: **quarterly**.
- SOPS bundle: **out of scope**.
- Offsite (rclone → Drive): **out of scope** (separate change later).

## Goals / Non-Goals

**Goals:**
- Two independent backup chains land successfully on Unraid NAS:
  1. etcd snapshots (cluster-state recovery).
  2. PVC data via restic (app-state recovery).
- Restic repo password sourced from 1Password via AVP — no secrets in git.
- Retention enforced automatically; old snapshots prune without manual intervention.
- Quarterly restore-drill runbook exists and has been executed once before this change is considered "done."
- Disaster-recovery runbook TODOs for etcd/restic resolved.

**Non-Goals:**
- Offsite replication (Drive/GCS). Layer on later once on-prem chain proves stable.
- SOPS-bundle migration. AVP path stays as-is.
- Backup of Forgejo/Postgres-style stateful apps that don't yet exist.
- Backing up Tailscale state, 1Password Connect data, or other Framework-host services — those are tracked separately under host-level backups.
- Multi-cluster topology.

## Decisions

### D1. etcd snapshot host = Unraid User Scripts

`talosctl etcd snapshot --output /mnt/user/backups/talos/etcd/etcd-$(date -u +%Y%m%dT%H%M%SZ).snapshot` runs from a User Scripts cron entry on Unraid.

- Snapshots land directly on NAS without an intermediate hop.
- Survives Framework-server reboot or relocation (Framework is workstation, not always-on).
- Talos client config (`talosconfig`) lives at a known on-Unraid path (already used for cluster ops) and is referenced by the script.
- Schedule: nightly at 02:30 local. Retention: keep last 14 snapshots (rolling delete in same script — etcd snapshots are tiny).

**Alternatives considered:**
- Admin-box (Framework) systemd timer — rejected: Framework is laptop-class, can be off/asleep.
- In-cluster CronJob with talosctl-in-pod — rejected: bootstrap-y (cluster snapshots itself); harder to recover when cluster is the broken thing.

### D2. PVC backups = in-cluster restic CronJob → Unraid NFS export

Single Kubernetes `CronJob` in `backups` namespace runs the official `restic/restic` image, mounts an NFS PVC pointing to a locked-down Unraid export, and runs `restic backup` against pre-staged snapshot mounts of each in-scope PVC.

- One repo, multi-tag (`--tag <pvc-name>`) — keeps repo count to 1 for retention sanity.
- Restic password comes from a Secret rendered by AVP from 1Password.
- Job schedule: nightly at 03:00 local (after etcd snapshot completes).
- Retention enforced in same job: `restic forget --keep-daily 7 --keep-weekly 4 --keep-monthly 6 --prune`.

**Alternatives considered:**
- Velero — rejected: heavy for a single-cluster homelab; overlaps with restic; needs object store.
- Per-app sidecar backup containers — rejected: scales poorly, duplicates auth.
- borgbackup — rejected: restic chosen for simpler ops, official container, native S3/REST/local backends.

### D3. NFS over SMB or S3-compatible

Unraid export over NFSv4 to `restic-backups` share. Mounted into the CronJob via a static-provisioned PV or `nfs-subdir-external-provisioner`-class PVC.

- NFS is simpler than running MinIO on Unraid for this use case.
- Locked-down via `/etc/exports`-equivalent: only the cluster node IPs in the allow list, `rw,no_root_squash` only for those, all-squash everywhere else.

**Alternative considered:** S3 (MinIO) on Unraid — rejected for complexity; S3 path stays open as a future migration.

### D4. Restic repo password seeding

One-time bootstrap on the admin box:
```
op item create --category=password \
  --title='restic-repo-password' \
  --vault=k8s-secrets \
  password="$(op item generate-password --recipe=letters,digits,symbols,32)"
```
Manifest reference:
```yaml
stringData:
  RESTIC_PASSWORD: <path:k8s-secrets/restic-repo-password/password>
```

This matches the `beszel-agent-key` pattern already proven in v0.4.0.

### D5. PVC selection — opt-in, not opt-out

Backups annotation drives inclusion:
- PVCs labeled `backup.homelab/include=true` are mounted (read-only) into a sidecar that snapshots them into the restic source path.
- New apps must explicitly opt in; prevents silently growing the backup repo.

**Alternative considered:** label-everything-by-default — rejected: silent storage growth, no review checkpoint.

### D6. Restore drill — quarterly, scripted

`docs/runbooks/backup-restore-drill.md` defines two procedures, both invoked quarterly:
1. **etcd dry-run:** copy latest snapshot to admin box, run `talosctl etcd snapshot --validate <file>`.
2. **restic single-PVC restore:** restore one PVC's latest snapshot into a scratch namespace, diff against live PVC contents.

Drill outcome (pass/fail/notes) logged in the runbook itself with date.

### D7. Bootstrap order

1. Create `restic-repo-password` in 1Password (D4).
2. Create + lock down Unraid NFS export.
3. Land manifests (`manifests/backups/`) + Argo Application; first sync seeds the restic repo.
4. Land Unraid User Script for etcd snapshots; manually trigger once to verify.
5. Wait one full day; verify both chains have a fresh artifact on NAS.
6. Run restore drill once before declaring change complete.

## Risks / Trade-offs

- **NFS export attack surface** → Mitigation: export bound to specific cluster node IPs; no wildcard. Verified with `showmount -e` from a non-allowed host.
- **Restic repo corruption goes unnoticed** → Mitigation: CronJob runs `restic check --read-data-subset=5%` weekly (separate schedule on the same CronJob with a different command, or a sibling CronJob).
- **Single restic repo means a compromised cluster could destroy backups** → Mitigation accepted for v1; future state is `--append-only` REST server or offsite mirror. Documented in runbook.
- **NFS PV uses `no_root_squash`** → Required for restic file ownership preservation on restore. Constrained to specific source IPs as compensating control.
- **User Script on Unraid silently fails (cron-style)** → Mitigation: script writes a `last-run.log` timestamp file; alert path TODO (ntfy backbone is queued separately).
- **Quarterly drill cadence drifts** → Mitigation: calendar reminder + drill log lives in repo, so PR reviews catch missed quarters.

## Migration Plan

No migration — net-new capability. Rollback is `kubectl delete -k manifests/backups/` + remove Unraid User Script + revoke NFS export. Restic repo on NAS is durable and re-attachable later.

## Open Questions

- **NFS provisioner:** static PV vs `nfs-subdir-external-provisioner`? Lean static for one-PVC scope; revisit if backups grow beyond one mount.
- **Weekly `restic check` schedule:** same CronJob with a Sunday-only branch, or a sibling CronJob? Decide during task implementation.
- **Backup-job alerting:** depends on ntfy backbone (queued, not yet built). For v1, accept "log file on NAS + manual quarterly check" until ntfy lands.
