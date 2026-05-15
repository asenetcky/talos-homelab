# Backup Restore Drill

**Purpose:** verify the cluster's backup chain (etcd snapshots + per-namespace restic PVC backups) actually restores. A drill that hasn't been executed is fiction.

**Cadence:** quarterly (every 90 days). Pick the next sensible quarter boundary; log the run below.

**Scope:**
- etcd snapshot validation only (not a real restore — that's destructive).
- restic restore of one in-scope PVC into a scratch namespace, with diff against live data.

---

## Prerequisites

- Working dev machine with `kubectl`, `talosctl`, and `restic` installed.
- 1Password access to `k8s-secrets` vault for the restic repo password.
- SSH or web access to Unraid for snapshot file retrieval.
- Cluster healthy at drill time (drilling against a broken cluster is a real DR, not a drill).

---

## Part 1 — etcd snapshot validation (~5 min)

### Step 1.1 — Pick the latest snapshot on Unraid

```bash
ssh <user>@<unraid-host>
ls -lt /mnt/user/backups/talos/etcd/ | head
# choose the most recent etcd-YYYYMMDDTHHMMSSZ.snapshot
SNAP=/mnt/user/backups/talos/etcd/etcd-<latest>.snapshot
```

### Step 1.2 — Copy to dev machine

```bash
scp <user>@<unraid-host>:$SNAP /tmp/
```

### Step 1.3 — Validate

```bash
talosctl etcd snapshot --validate /tmp/etcd-<latest>.snapshot
```

Expected: command exits 0 and prints snapshot metadata (member ID, revision, etc.). Failure = chain is broken; investigate the Unraid User Script before recording the drill.

### Step 1.4 — Clean up

```bash
rm /tmp/etcd-<latest>.snapshot
```

---

## Part 2 — restic single-PVC restore (~15 min)

### Step 2.1 — Pick a target PVC

`golink-pvc` is the v1 seed; for future drills, rotate through opt-in PVCs:

```bash
kubectl get pvc -A -l backup.homelab/include=true
```

### Step 2.2 — Create a scratch namespace

```bash
NS=backup-drill-$(date -u +%Y%m%d)
kubectl create namespace "$NS"
```

### Step 2.3 — Run a one-off restore Job

Create a Job in the scratch namespace mirroring the source namespace's backup CronJob — same NFS PV/PVC and Secret, but the command runs `restic restore` instead of `backup`.

Pattern (substitute `<source-ns>`, `<pvc-tag>`, and `<UNRAID_HOST>`):

```bash
# Fetch password from 1Password directly — AVP only runs at ArgoCD sync time.
kubectl -n "$NS" create secret generic restic-repo-password \
  --from-literal=RESTIC_PASSWORD="$(op read 'op://k8s-secrets/restic-repo-password/password')"

kubectl -n "$NS" apply -f - <<EOF
apiVersion: v1
kind: PersistentVolume
metadata:
  name: restic-repo-nfs-${NS}
  labels:
    backup.homelab/role: drill-restore
spec:
  capacity:
    storage: 500Gi
  accessModes: ["ReadWriteMany"]
  persistentVolumeReclaimPolicy: Retain
  storageClassName: ""
  claimRef:
    namespace: ${NS}
    name: restic-repo
  nfs:
    server: 192.168.5.207
    path: /mnt/user/restic-backups
  mountOptions: ["nfsvers=4","hard","timeo=600","retrans=2"]
---
apiVersion: v1
kind: PersistentVolumeClaim
metadata: { name: restic-repo, namespace: ${NS} }
spec:
  accessModes: ["ReadWriteMany"]
  storageClassName: ""
  volumeName: restic-repo-nfs-${NS}
  resources: { requests: { storage: 500Gi } }
---
apiVersion: v1
kind: PersistentVolumeClaim
metadata: { name: restore-target, namespace: ${NS} }
spec:
  storageClassName: local-path
  accessModes: ["ReadWriteOnce"]
  resources: { requests: { storage: 1Gi } }
---
apiVersion: batch/v1
kind: Job
metadata: { name: restic-restore, namespace: ${NS} }
spec:
  backoffLimit: 0
  template:
    spec:
      restartPolicy: Never
      securityContext: { runAsUser: 0 }
      containers:
      - name: restic
        image: restic/restic:0.18.0@sha256:28f29bcc3d38a061e09f825600244cf9854f09dd59443e9cd1dfa038c22b43d2
        command: ["/bin/sh","-c"]
        args:
          - |
            set -eu
            # Find the latest snapshot for the chosen PVC tag and host.
            SNAP_ID=\$(restic snapshots --tag <pvc-tag> --host <source-ns> --json \
              | sed 's/.*"id":"\([^"]*\)".*/\1/' | tail -1)
            echo "Restoring \$SNAP_ID"
            restic restore "\$SNAP_ID" --target /restore
        env:
        - name: RESTIC_REPOSITORY
          value: /repo
        - name: RESTIC_PASSWORD
          valueFrom: { secretKeyRef: { name: restic-repo-password, key: RESTIC_PASSWORD } }
        volumeMounts:
        - { name: repo, mountPath: /repo }
        - { name: target, mountPath: /restore }
      volumes:
      - { name: repo, persistentVolumeClaim: { claimName: restic-repo } }
      - { name: target, persistentVolumeClaim: { claimName: restore-target } }
EOF
```

Wait for completion:

```bash
kubectl -n "$NS" wait --for=condition=complete job/restic-restore --timeout=10m
kubectl -n "$NS" logs job/restic-restore
```

### Step 2.4 — Diff against live PVC

Spin up two ephemeral pods (one per PVC) and `diff -r` the contents:

```bash
kubectl -n "$NS" run cmp --rm -it --restart=Never \
  --image=busybox:1.36 \
  --overrides='{
    "spec": {
      "containers": [{
        "name":"cmp","image":"busybox:1.36",
        "command":["sh","-c","sleep 3600"],
        "volumeMounts":[
          {"name":"restored","mountPath":"/restored"},
          {"name":"live","mountPath":"/live"}
        ]
      }],
      "volumes":[
        {"name":"restored","persistentVolumeClaim":{"claimName":"restore-target"}},
        {"name":"live","persistentVolumeClaim":{"claimName":"<source-pvc>"}}
      ]
    }
  }'
# Inside pod:
diff -r /restored /live
```

Note: if the live PVC is currently mounted RWO, the cmp pod must run on the same node. Easier: copy a known checksum from the live PVC's owning pod (`kubectl exec ... sha256sum`) and compare against the restored data.

Acceptable drill outcome: data byte-for-byte matches at the snapshot point in time. App-level integrity check (e.g. `sqlite3 ... 'PRAGMA integrity_check;'`) also passes.

### Step 2.5 — Tear down

```bash
kubectl delete namespace "$NS"
kubectl delete pv "restic-repo-nfs-${NS}"
```

---

## Drill log

Append a row each quarter. Don't delete history — old rows are evidence the chain works (or doesn't).

| Date (UTC) | Operator | etcd validate | restic restore PVC | Outcome | Notes / gaps |
|---|---|---|---|---|---|
| _YYYY-MM-DD_ | _name_ | pass / fail | _pvc-name_ | pass / fail | _short_ |

### Pending v1 verification

The first run of this drill — required before the `add-cluster-backups` change is considered complete — has not yet been executed. Replace this paragraph with the first row of the drill log when done.

---

## References

- Sibling runbook: [Disaster Recovery](./disaster-recovery.md) — full restore procedures.
- Sibling runbook: [1Password Connect token rotation](./1password-connect-token-rotation.md) — credential plumbing the AVP path depends on.
- Restic docs: https://restic.readthedocs.io/en/stable/050_restore.html
- Talos disaster recovery: https://www.talos.dev/latest/talos-guides/howto/disaster-recovery/
