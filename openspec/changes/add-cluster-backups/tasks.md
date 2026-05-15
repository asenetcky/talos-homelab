## 1. 1Password + NAS prep

- [x] 1.1 Create `restic-repo-password` item in `k8s-secrets` vault via `op item create` with a 32-char generated password
- [x] 1.2 Verify the item is readable from the cluster path (`op read 'op://k8s-secrets/restic-repo-password/password'` from admin box)
- [x] 1.3 Create Unraid share `restic-backups` with cache=no and a fixed path under `/mnt/user/`
- [ ] 1.4 Configure NFSv4 export with allow-list scoped to cluster node IPs — **deferred: Unraid Secure NFS UI did not surface host-rules field; v1 using Public export (LAN-only). Follow-up tracked in design.md D3.**
- [ ] 1.5 Create Unraid path `/mnt/user/backups/talos/etcd/` for etcd snapshots — **pending etcd User Script (§2)**
- [ ] 1.6 `showmount -e` from non-allowed host — **N/A for v1 Public export; revisit when IP restriction resolved**

## 2. etcd snapshot — Unraid User Script

- [ ] 2.1 Add User Script `talos-etcd-snapshot` with nightly 02:30 cron schedule
- [ ] 2.2 Script writes to `/mnt/user/backups/talos/etcd/etcd-$(date -u +%Y%m%dT%H%M%SZ).snapshot` using existing `talosconfig`
- [ ] 2.3 Script enforces 14-snapshot rolling retention (`ls -t | tail -n +15 | xargs -r rm`)
- [ ] 2.4 Script writes a `last-run.log` line with timestamp + exit code on every run
- [ ] 2.5 Trigger the script manually once and confirm a fresh snapshot file appears
- [ ] 2.6 Validate the snapshot via `talosctl etcd snapshot --validate <file>` from admin box

## 3. Cluster backup manifests (per-namespace, seed = `golink`)

- [x] 3.1 In `manifests/golink/golink.yaml`, add `backup.homelab/include=true` label to `golink-pvc`
- [x] 3.2 In same file, add cluster-scoped `PersistentVolume` `restic-repo-nfs-golink` with `nfs.server`/`nfs.path` pointing at the Unraid `restic-backups` export and `claimRef` pre-bound to `golink/restic-repo`
- [x] 3.3 Add namespaced `PersistentVolumeClaim` `restic-repo` in `golink` ns binding the PV
- [x] 3.4 Add `Secret` `restic-repo-password` in `golink` ns with `<path:vaults/k8s-secrets/items/restic-repo-password#password>` AVP placeholder
- [x] 3.5 Add `ConfigMap` `restic-backup-script` in `golink` ns with `backup.sh` and `check.sh`; backup loop iterates `/backup/*` and runs `restic backup --tag <pvc-name> --host golink`
- [x] 3.6 Add nightly `CronJob` `restic-backup` (03:00 daily) in `golink` ns mounting the NFS PVC at `/repo`, the script ConfigMap at `/scripts`, and `golink-pvc` read-only at `/backup/golink-pvc`. Runs forget+prune after backup
- [x] 3.7 Add weekly `CronJob` `restic-check` (Sunday 04:30) in `golink` ns running `/scripts/check.sh`
- [x] 3.8 Image: `restic/restic:0.18.0` (replace tag with `@sha256:` digest before merging — match repo's image-pinning convention)
- [x] 3.9 Confirm no separate Argo Application is added — backup resources sync via the existing `golink` Application
- [x] 3.10 Verify the file still parses as valid Kubernetes YAML — Python `yaml.safe_load_all` parses cleanly into 10 resources. `kubectl --dry-run=client apply -f manifests/golink/golink.yaml` recommended once cluster context is available.

## 4. Argo sync + first backup

- [x] 4.1 Commit, push, sync the `golink` Argo Application; confirm AVP renders the Secret without leaking placeholders
- [x] 4.2 Manually trigger the CronJob (`kubectl -n golink create job --from=cronjob/restic-backup restic-backup-manual`) and watch logs
- [x] 4.3 First run initializes the restic repo; confirmed `config` + repo structure exists at `/mnt/user/restic-backups/` on Unraid
- [x] 4.4 Snapshot `57245bf6` confirmed — tagged `golink-pvc`, host `golink`, 16 KiB
- [ ] 4.5 Wait one full schedule cycle (24h) and confirm a second snapshot lands; etcd chain pending §2

## 5. Restore drill runbook

- [x] 5.1 Create `docs/runbooks/backup-restore-drill.md` with: scope, prerequisites, etcd dry-run procedure, restic single-PVC restore procedure, drill log table
- [x] 5.2 Add a "Drill log" section with seeded structure (first row populated by §5.4 once the v1 run executes)
- [ ] 5.3 Run the drill end-to-end once: etcd `--validate` + restic restore one PVC into scratch namespace + diff
- [ ] 5.4 Record drill outcome in the runbook; commit
- [ ] 5.5 Add calendar reminder for next drill (90 days out)

## 6. DR runbook cleanup

- [x] 6.1 Update `docs/runbooks/disaster-recovery.md`: replace etcd-snapshot TODOs with concrete commands + Unraid path
- [x] 6.2 Update same runbook: replace restic PVC TODOs with concrete commands + repo path
- [x] 6.3 Grep the runbook for `TODO`/`TBD` in the backup sections and confirm none remain
- [x] 6.4 Cross-link to `backup-restore-drill.md` from the DR runbook

## 7. Validation

- [x] 7.1 Run `openspec validate add-cluster-backups` and resolve any spec/scenario errors
- [x] 7.2 Confirm all spec scenarios have matching evidence (a manifest, a script line, a runbook section, or a drill-log entry)
- [x] 7.3 Open PR; reference the change directory in the PR description — merged as PR #9
