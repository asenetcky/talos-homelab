# Bring-up After Idle

**Purpose:** restart the cluster after weeks or months untouched, then roll the app upgrades out in an order that can be undone.

**Why this exists:** three things go wrong on their own while nobody is looking.

- **Credentials expire.** The 1Password Connect token lasts 180 days. Once it lapses, every Application with an AVP placeholder (`golink`, `open-webui`, `beszel-agent`, `backup-system`) stops rendering, so none of its changes reach the cluster.
- **Moving tags move.** A Deployment on `:latest` or `:main` pulls whatever is current when its pod restarts. Pinning in git does not help until Argo CD has synced, and pods can start first.
- **Some upgrades are one-way.** n8n and Open WebUI migrate their database on start and cannot go back. Neither PVC is in the nightly restic backup, so take a copy by hand first.

---

## 1. Check what state it is in

```bash
kubectl get nodes -o wide
kubectl get pods -A -o wide | grep -v -E 'Running|Completed'
kubectl -n argocd get applications
```

- **The cluster answers:** skip to step 3.
- **The nodes are off:** do step 2 first.

If `kubectl` or `talosctl` reports an expired certificate, the client certificate in the file has passed its one-year life. `talosctl kubeconfig` issues a new kubeconfig as long as the talosconfig still works.

## 2. Power on, control plane first

The cluster has two control-plane nodes. etcd needs both of them: with one missing there is no quorum and the API stays down.

1. Leave the worker off. Power on both control-plane nodes.
2. Wait for the API:

    ```bash
    talosctl -n <cp-1-ip> etcd members
    kubectl get nodes
    ```

3. Do step 3 now, while the worker is still off. That way the old pods never restart and never pull a newer image.
4. Power on the worker and wait for it to report `Ready`.

## 3. Pause Argo CD and the two one-way apps

Argo CD would otherwise scale the apps straight back up.

```bash
kubectl -n argocd scale statefulset argocd-application-controller --replicas=0
```

Before stopping n8n, record when its pod started and, if it is running, which version it is on:

```bash
kubectl -n n8n get pods -o jsonpath='{.items[*].status.containerStatuses[*].state}{"\n"}'
kubectl -n n8n exec deploy/n8n -- n8n --version
```

> [!WARNING]
> If n8n is already on 3.x, its database has been migrated and the 2.x image pinned in git will not run against it. Change the pin to the 3.x version it reports before going on. The `latest` tag moved to 3.x around 1 December 2026, so a pod that started well before then is still on 2.x.

Then stop both apps:

```bash
kubectl -n n8n scale deploy/n8n --replicas=0
kubectl -n open-webui scale deploy/open-webui --replicas=0
```

## 4. Copy the data that has no backup

Needs the worker up. Repeat for `n8n` / `n8n-pvc` and `open-webui` / `open-webui-pvc`:

```bash
NS=n8n; PVC=n8n-pvc

kubectl -n "$NS" apply -f - <<EOF
apiVersion: v1
kind: Pod
metadata: { name: pvc-copy }
spec:
  restartPolicy: Never
  containers:
  - name: copy
    image: busybox:1.38.0-musl
    command: ["sleep", "3600"]
    volumeMounts:
    - { name: data, mountPath: /data, readOnly: true }
  volumes:
  - { name: data, persistentVolumeClaim: { claimName: ${PVC} } }
EOF

kubectl -n "$NS" wait --for=condition=Ready pod/pvc-copy --timeout=2m
kubectl -n "$NS" exec pvc-copy -- tar czf - -C /data . > "${PVC}-$(date +%Y%m%d).tgz"
tar tzf "${PVC}-$(date +%Y%m%d).tgz" | head
kubectl -n "$NS" delete pod pvc-copy
```

The n8n copy contains its encryption key. Store it like a password, and never commit it.

## 5. Renew the credentials

1. **1Password Connect stack** on the Framework server:

    ```bash
    cd ~/repos/talos-homelab/infra/framework-server/op-connect
    git pull && docker compose pull && docker compose up -d
    docker compose ps
    curl -i http://localhost:8080/heartbeat
    ```

    If the Tailscale sidecar keeps restarting, its node was probably removed from the tailnet: the setup guide uses an ephemeral, single-use key. The API container shares the sidecar's network, so the LAN port goes down with it. Put a new `TS_AUTHKEY` in `.env` and run `docker compose up -d` again.

2. **Connect access token:** if it is older than 180 days, follow [token rotation](./1password-connect-token-rotation.md) through step 3. Step 4 there needs Argo CD, which is paused until step 6 here.

3. **Argo CD's access to this repo:** if the repo is private, check that the GitHub token under **Settings → Repositories** has not expired.

## 6. Upgrade Argo CD, then let it sync

1. Merge any pending version bumps to `main`.
2. Apply the pinned Argo CD release and put the AVP sidecar back:

    ```bash
    kubectl apply -n argocd --server-side --force-conflicts \
        -f https://raw.githubusercontent.com/argoproj/argo-cd/v3.6.7/manifests/install.yaml
    kubectl -n argocd patch configmap argocd-cmd-params-cm --type merge \
        -p '{"data":{"server.insecure":"true"}}'
    kubectl -n argocd apply -f bootstrap/argocd-vault-plugin/cmp-plugin.yaml
    kubectl -n argocd patch deploy argocd-repo-server \
        --patch-file bootstrap/argocd-vault-plugin/repo-server-patch.yaml
    kubectl -n argocd rollout restart deploy/argocd-server
    kubectl -n argocd rollout status deploy/argocd-repo-server
    ```

    This also starts the application controller again.

3. Watch the apps converge. Argo CD restores the replica counts from git.

    ```bash
    kubectl -n argocd get applications -w
    ```

## 7. Verify

- Every Application is **Synced** and **Healthy**.
- `beszel`, `go`, `n8n` and `open-webui` load over the tailnet, and the n8n workflows and Open WebUI chats are all there.
- Beszel shows every node reporting.
- Open WebUI can take several minutes on its first start while it converts chat history. If the pod is `OOMKilled`, raise its memory limit in git.
- The backups run. Start both once rather than waiting for the night:

    ```bash
    kubectl -n backup-system create job --from=cronjob/etcd-snapshot etcd-snapshot-manual
    kubectl -n golink create job --from=cronjob/restic-backup restic-backup-manual
    ```

## Rolling back

- **Stateless change:** revert the commit and let Argo CD sync.
- **n8n or Open WebUI:** pause Argo CD and scale the app to 0 as in step 3. Empty the PVC, unpack the copy from step 4 into it, revert the image in git, then scale the application controller back to 1.

---

## References

- [Disaster recovery](./disaster-recovery.md)
- [Backup restore drill](./backup-restore-drill.md)
- [1Password Connect token rotation](./1password-connect-token-rotation.md)
- n8n 3.0 breaking changes: https://docs.n8n.io/changelog/v30-breaking-changes
- Argo CD upgrade notes: https://argo-cd.readthedocs.io/en/stable/operator-manual/upgrading/overview/
