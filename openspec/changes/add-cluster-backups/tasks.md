## 1. 1Password + NAS prep

- [ ] 1.1 Create `restic-repo-password` item in `k8s-secrets` vault via `op item create` with a 32-char generated password
- [ ] 1.2 Verify the item is readable from the cluster path (`op read 'op://k8s-secrets/restic-repo-password/password'` from admin box)
- [ ] 1.3 Create Unraid share `restic-backups` with cache=no and a fixed path under `/mnt/user/`
- [ ] 1.4 Configure NFSv4 export for `restic-backups` with allow-list scoped to cluster node IP(s); disable for any other source
- [ ] 1.5 Create Unraid path `/mnt/user/backups/talos/etcd/` for etcd snapshots
- [ ] 1.6 From a non-allowed host, run `showmount -e <unraid-host>` and confirm `restic-backups` is not listed as mountable

## 2. etcd snapshot — Unraid User Script

- [ ] 2.1 Add User Script `talos-etcd-snapshot` with nightly 02:30 cron schedule
- [ ] 2.2 Script writes to `/mnt/user/backups/talos/etcd/etcd-$(date -u +%Y%m%dT%H%M%SZ).snapshot` using existing `talosconfig`
- [ ] 2.3 Script enforces 14-snapshot rolling retention (`ls -t | tail -n +15 | xargs -r rm`)
- [ ] 2.4 Script writes a `last-run.log` line with timestamp + exit code on every run
- [ ] 2.5 Trigger the script manually once and confirm a fresh snapshot file appears
- [ ] 2.6 Validate the snapshot via `talosctl etcd snapshot --validate <file>` from admin box

## 3. Cluster backup manifests

- [ ] 3.1 Create `manifests/backups/` with kustomization.yaml, namespace `backups`
- [ ] 3.2 Add NFS PV + PVC pointing at the Unraid `restic-backups` export
- [ ] 3.3 Add `Secret` manifest with `<path:k8s-secrets/restic-repo-password/password>` AVP placeholder
- [ ] 3.4 Add `CronJob` manifest running `restic/restic` image; mounts NFS PVC and reads RESTIC_PASSWORD from Secret
- [ ] 3.5 CronJob script: enumerate PVCs labeled `backup.homelab/include=true`, snapshot each via `restic backup --tag <pvc-name>`
- [ ] 3.6 CronJob script: after backup phase, run `restic forget --keep-daily 7 --keep-weekly 4 --keep-monthly 6 --prune`
- [ ] 3.7 Add weekly `restic check --read-data-subset=5%` (decide: same CronJob branch on Sunday vs sibling CronJob)
- [ ] 3.8 Add minimum-required RBAC for the CronJob (read PVCs only)
- [ ] 3.9 Add `apps/backups-app.yaml` Argo CD Application pointing at `manifests/backups/`
- [ ] 3.10 Add `backup.homelab/include=true` label to one low-risk PVC as the seed test target

## 4. Argo sync + first backup

- [ ] 4.1 Commit, push, sync `backups-app` in Argo CD; confirm AVP renders the Secret without leaking placeholders
- [ ] 4.2 Manually trigger the CronJob (`kubectl create job --from=cronjob/...`) and watch logs
- [ ] 4.3 First run initializes the restic repo; confirm by listing `<nfs-path>/config` exists on Unraid
- [ ] 4.4 Confirm `restic snapshots` (run via debug pod) lists the seed PVC's snapshot
- [ ] 4.5 Wait one full schedule cycle (24h) and confirm a second snapshot lands; both etcd + restic chains have artifacts

## 5. Restore drill runbook

- [ ] 5.1 Create `docs/runbooks/backup-restore-drill.md` with: scope, prerequisites, etcd dry-run procedure, restic single-PVC restore procedure, drill log table
- [ ] 5.2 Add a "Drill log" section seeded with the v1 verification run (date + outcome)
- [ ] 5.3 Run the drill end-to-end once: etcd `--validate` + restic restore one PVC into scratch namespace + diff
- [ ] 5.4 Record drill outcome in the runbook; commit
- [ ] 5.5 Add calendar reminder for next drill (90 days out)

## 6. DR runbook cleanup

- [ ] 6.1 Update `docs/runbooks/disaster-recovery.md`: replace etcd-snapshot TODOs with concrete commands + Unraid path
- [ ] 6.2 Update same runbook: replace restic PVC TODOs with concrete commands + repo path
- [ ] 6.3 Grep the runbook for `TODO`/`TBD` in the backup sections and confirm none remain
- [ ] 6.4 Cross-link to `backup-restore-drill.md` from the DR runbook

## 7. Validation

- [ ] 7.1 Run `openspec validate add-cluster-backups` and resolve any spec/scenario errors
- [ ] 7.2 Confirm all spec scenarios have matching evidence (a manifest, a script line, a runbook section, or a drill-log entry)
- [ ] 7.3 Open PR; reference the change directory in the PR description
