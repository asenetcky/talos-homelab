# 1Password Connect Token Rotation

**Purpose:** rotate the 1Password Connect access token used by argocd-vault-plugin (AVP) before the 180-day expiry, or after suspected compromise.

**Frequency:** every 180 days. Calendar reminder set 14 days before expiry.

**Where rotation history lives** — not in this doc. The authoritative records are:

- **1Password.com** — Connect server page shows each token's issue date and expiry
- **Calendar** — your reminder is the next-action trigger

This runbook intentionally doesn't track dates; manual fields rot when forgotten.

---

## Context

argocd-vault-plugin runs as a sidecar in the `argocd-repo-server` pod and uses a 1Password Connect access token to fetch secret values from 1Password at sync time. The token is stored in:

- **Kubernetes Secret:** `argocd-vault-plugin-credentials`
- **Namespace:** `argocd`
- **Field:** `OP_CONNECT_TOKEN`

The token is scoped to a single Connect server in 1Password, with read access to the `k8s-homelab` vault.

If the token expires or is revoked without rotation, AVP can no longer fetch secrets and any Argo CD Application using AVP will fail to sync. The cluster keeps running on already-applied Secrets — no immediate outage — but new syncs and changes to AVP-managed Secrets will fail until rotation completes.

## Prerequisites

- 1Password account access with permission to manage the Connect server
- `kubectl` configured against the homelab cluster, with `argocd` namespace access
- The Connect server still exists in 1Password and is reachable from the cluster

## Procedure

### 1. Generate new token in 1Password

1. 1Password.com → your account
2. **Settings → Developer → Infrastructure Secrets** (or **Connect** depending on UI version)
3. Find the existing Connect server (e.g. `homelab-cluster`)
4. **Issue new token** with these settings:
    - **Name:** `argocd-vault-plugin-YYYY-MM-DD` (date-stamp the token)
    - **Vaults:** same as the old token (e.g. `k8s-homelab`)
    - **Permissions:** read-only (or whatever the old token had — match exactly)
    - **Expires in:** 180 days
5. **Copy the token string immediately.** It is shown once.

Do **not** revoke the old token yet. Keep it active until the new token is confirmed working.

### 2. Update the Kubernetes Secret

Interactive:

```bash
kubectl -n argocd edit secret argocd-vault-plugin-credentials
```

Or scripted (avoids shell history leak):

```bash
read -rs NEW_TOKEN
kubectl -n argocd patch secret argocd-vault-plugin-credentials \
  --type='merge' \
  -p "{\"stringData\":{\"OP_CONNECT_TOKEN\":\"$NEW_TOKEN\"}}"
unset NEW_TOKEN
```

### 3. Restart argocd-repo-server

```bash
kubectl -n argocd rollout restart deploy/argocd-repo-server
kubectl -n argocd rollout status deploy/argocd-repo-server
```

### 4. Verify

Trigger a sync on any Application that uses AVP (e.g. `beszel-agent`):

- Argo CD UI → select Application → **Sync** → **Synchronize**, or
- `argocd app sync beszel-agent`

A successful sync confirms AVP authenticated with the new token. If the sync fails with a render error, check repo-server logs:

```bash
kubectl -n argocd logs -l app.kubernetes.io/component=repo-server -c avp --tail=50
```

### 5. Revoke the old token

Once a sync has succeeded with the new token:

1. 1Password.com → Connect server → token list
2. Find the token from the previous rotation
3. **Revoke**

### 6. Set the next reminder

Update your calendar reminder for `(new token expiry) − 14 days`. 1Password.com retains the issue date and expiry on the Connect server page — that's the source of truth, no doc edit needed.

## Rollback

If verification in step 4 fails:

1. Do **not** revoke the old token (you skipped that step on purpose).
2. Patch the Secret back to the old token value.
3. Restart `argocd-repo-server` again.
4. Investigate: repo-server logs, Connect reachability, vault scope on the new token.

If the old token has already been revoked before verifying, mint a fresh one and start over. Future rotations: do not revoke before verifying.

## Off-cycle rotation (suspected compromise)

If you believe the token has leaked:

1. **Revoke first.** Brief AVP downtime is preferable to continued exposure.
2. Mint a new token (step 1 above).
3. Apply, restart, verify (steps 2–4).
4. Audit 1Password access logs for unexpected reads against the affected vault.
5. Note the incident in the project journal.

## References

- argocd-vault-plugin: https://argocd-vault-plugin.readthedocs.io/
- 1Password Connect: https://developer.1password.com/docs/connect/
- Sibling runbook: [Disaster recovery](./disaster-recovery.md)
