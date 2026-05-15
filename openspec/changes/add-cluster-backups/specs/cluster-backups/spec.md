## ADDED Requirements

### Requirement: Scheduled etcd snapshots
The system SHALL produce an etcd snapshot of the Talos control-plane on a daily schedule and persist it to NAS storage.

#### Scenario: Nightly snapshot succeeds
- **WHEN** the Unraid User Script runs at its scheduled time
- **THEN** a new file matching `etcd-*.snapshot` appears under the configured NAS path within 5 minutes
- **AND** the file is non-zero in size
- **AND** `talosctl etcd snapshot --validate` reports the file as valid

#### Scenario: etcd snapshot retention enforced
- **WHEN** more than 14 etcd snapshot files exist in the target directory
- **THEN** the oldest snapshots are deleted by the same script run
- **AND** exactly the 14 most recent snapshots remain

#### Scenario: Snapshot fails when control plane unreachable
- **WHEN** the Unraid host cannot reach the Talos control-plane node
- **THEN** the script exits non-zero
- **AND** the failure is recorded in the script's log file on NAS
- **AND** no partial snapshot file is left behind

### Requirement: Scheduled PVC backups via restic
The system SHALL back up cluster PVCs marked for inclusion to a shared restic repository on NAS, on a daily schedule, via per-namespace `CronJob`s in the same namespace as each PVC.

#### Scenario: Nightly restic backup succeeds
- **WHEN** a per-namespace backup `CronJob` runs at its scheduled time
- **THEN** a new restic snapshot is recorded in the repository for each opted-in PVC in that namespace
- **AND** `restic snapshots` lists the new snapshot tagged with the PVC name and `host` set to the namespace
- **AND** the `CronJob`'s `Job` ends with status `Complete`

#### Scenario: Only opted-in PVCs are backed up
- **WHEN** any per-namespace backup `CronJob` runs
- **THEN** every PVC mounted under `/backup/` in that pod spec corresponds to a PVC in the same namespace carrying label `backup.homelab/include=true`
- **AND** no opted-in PVC (per `kubectl get pvc -A -l backup.homelab/include=true`) is missing from the matching namespace's CronJob pod spec
- **AND** each mounted PVC produces exactly one tagged snapshot per run

#### Scenario: Restic retention enforced
- **WHEN** the primary namespace's backup `CronJob` finishes the backup phase
- **THEN** it executes `restic forget --keep-daily 7 --keep-weekly 4 --keep-monthly 6 --prune`
- **AND** snapshots outside that retention window are removed from the repository

### Requirement: Restic repo credentials sourced from 1Password
The system SHALL source the restic repository password from 1Password via argocd-vault-plugin, with no plaintext password committed to git.

#### Scenario: AVP renders the restic password Secret
- **WHEN** Argo CD syncs the backups Application
- **THEN** the rendered `Secret` contains a `RESTIC_PASSWORD` value resolved from `<path:vaults/k8s-secrets/items/restic-repo-password#password>`
- **AND** the source manifest in git contains only the placeholder, never the literal password

#### Scenario: Missing 1Password item fails sync loudly
- **WHEN** the `restic-repo-password` item does not exist in the `k8s-secrets` vault
- **THEN** the AVP rendering step fails
- **AND** the Argo CD Application reports a sync error referencing the missing path

### Requirement: NFS export for restic repository is access-restricted
The Unraid NFS export hosting the restic repository SHALL be reachable only from the cluster node IPs that run the backup CronJob.

#### Scenario: Allowed source can mount the export
- **WHEN** the cluster node mounts the export with the allowed source IP
- **THEN** the mount succeeds with read+write access

#### Scenario: Disallowed source is refused
- **WHEN** any host outside the allow-list attempts to mount the export
- **THEN** the mount is refused by the NFS server
- **AND** `showmount -e` from that host does not list the export as mountable

### Requirement: Quarterly restore drill
The operator SHALL execute a documented restore drill once per calendar quarter and record its outcome.

#### Scenario: Drill validates etcd snapshot
- **WHEN** the quarterly drill runs the etcd portion
- **THEN** the latest etcd snapshot file is copied to the admin box
- **AND** `talosctl etcd snapshot --validate <file>` reports the snapshot as valid

#### Scenario: Drill restores one PVC into a scratch namespace
- **WHEN** the quarterly drill runs the restic portion
- **THEN** one opted-in PVC is restored into a scratch namespace
- **AND** the restored data matches the source PVC at the snapshot point in time

#### Scenario: Drill outcome is logged in repo
- **WHEN** a drill completes (pass or fail)
- **THEN** `docs/runbooks/backup-restore-drill.md` is updated with the run date and outcome
- **AND** the change is committed before the drill is considered finished

### Requirement: Disaster-recovery runbook reflects working backup chain
`docs/runbooks/disaster-recovery.md` SHALL reference the live backup mechanisms with no TODO markers for etcd snapshots or restic PVC backups.

#### Scenario: DR runbook has no backup TODOs
- **WHEN** a reader views `docs/runbooks/disaster-recovery.md`
- **THEN** sections covering etcd snapshot recovery and PVC restore from restic contain concrete commands and paths
- **AND** no `TODO`, `TBD`, or placeholder markers remain in those sections
