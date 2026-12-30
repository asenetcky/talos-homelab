# 1Password Connect

Self-hosted 1Password Connect server — provides the HTTP API that argocd-vault-plugin (AVP) calls to fetch secret values at sync time. Runs on the Framework server (Fedora) via Docker Compose with a Tailscale sidecar.

**Why not in the cluster:** bootstrap independence. AVP needs Connect reachable *before* it can render Argo Applications. If Connect lived inside the cluster, total cluster loss would create a chicken-and-egg during recovery.

**Why on the Framework server specifically:** the cluster's app layer already depends on this host for AI inference, so Connect colocates with an existing critical-path dependency rather than introducing a new one.

## Architecture

```
┌─ tailscale-op-connect (sidecar)  ── joins tailnet as MagicDNS host "op-connect"
│   shares network namespace with ↓
├─ op-connect-api                  ── HTTP API on :8080 (the thing AVP talks to)
│
└─ op-connect-sync                 ── default bridge, syncs vault data from
                                      1Password.com via shared volume
```

`api` and `sync` communicate via the shared `op-connect-data` volume, not over the network — that's why `sync` doesn't need to be on the same network namespace as the sidecar.

## First-time setup

### 1. Create the Connect server in 1Password

1. 1Password.com → **Settings → Developer → Infrastructure Secrets**
2. **Set up Secrets Automation** (or **Connect Servers** → **New**)
3. Name it (e.g. `homelab-cluster`), scope to the vault you'll store cluster secrets in (this homelab uses `k8s-secrets`)
4. Download `1password-credentials.json` — placed alongside this `docker-compose.yml`
5. Generate an access token, **180-day expiry**, name it `argocd-vault-plugin-YYYY-MM-DD`. Copy the token string immediately (shown once). Stash in 1Password — this is what goes into the `argocd-vault-plugin-credentials` Secret in the cluster, not into Connect itself.

> [!TIP] If `op` CLI is available
> Stash `1password-credentials.json` as a document in 1Password during step 4 and skip the local download. You'll fetch it via `op` in step 2 below.

### 2. Stage files on the Framework server

The repo is cloned at `~/repos/talos-homelab/` on the Framework server (per-machine convention — all repos under `~/repos/`). Operate the stack in-place from there:

```bash
ssh <user>@<framework-server>
mkdir -p ~/repos
cd ~/repos
git clone https://github.com/asenetcky/talos-homelab.git   # if not already cloned
cd ~/repos/talos-homelab/infra/framework-server/op-connect

# Option A — `op` CLI authed on the host (see infra/framework-server/README.md
# for service account setup); credentials and TS_AUTHKEY come straight from
# 1Password without copy/paste:
op document get "k8s-secrets/op-connect-credentials" --output 1password-credentials.json
chmod 644 1password-credentials.json   # must be readable by the container's opuser UID
echo "TS_AUTHKEY=$(op item get 'k8s-secrets/ts-authkey-op-connect' --fields credential --reveal)" > .env
chmod 600 .env                         # .env is read by the docker daemon; 600 is fine

# Option B — manual: scp 1password-credentials.json from your laptop, then
# `cp .env.example .env` and edit TS_AUTHKEY by hand. After scp:
#   chmod 644 1password-credentials.json   (the container runs as a non-root
#                                            UID and needs to read it)
#   chmod 600 .env                          (read by docker daemon, not the
#                                            container — locked-down is fine)
```

### 3. Generate Tailscale auth key (skip if you used `op` in step 2)

1. https://login.tailscale.com/admin/settings/keys → **Generate auth key**
2. Settings:
    - **Reusable:** off (one-shot is fine — state volume persists identity after first start)
    - **Ephemeral:** on (auto-prunes if container is destroyed)
    - **Tags:** `tag:homelab`
3. Paste into `.env` as `TS_AUTHKEY=...`

### 4. Bring it up

```bash
docker compose up -d
docker compose logs -f
```

Wait for `tailscale-op-connect` to log a successful login, then both 1Password containers to settle.

### 5. Verify

```bash
# From Framework server (LAN path)
curl http://localhost:8080/heartbeat

# From a tailnet member (your laptop, a cluster node, etc.) — tailnet path
curl http://op-connect:8080/heartbeat
```

Both should return HTTP 200. If only the LAN path works, MagicDNS isn't resolving — check Tailscale admin console for the `op-connect` device.

### 6. Wire up the cluster side

The cluster needs the access token (not `1password-credentials.json` — that stays on the Framework server). Apply the bootstrap Secret manually:

```bash
# Without `op` CLI — paste-and-pray:
kubectl create namespace argocd  # if not already
kubectl -n argocd apply -f - <<EOF
apiVersion: v1
kind: Secret
metadata:
  name: argocd-vault-plugin-credentials
  namespace: argocd
type: Opaque
stringData:
  AVP_TYPE: "1passwordconnect"
  OP_CONNECT_HOST: "http://op-connect:8080"
  OP_CONNECT_TOKEN: "<paste 180d token>"
EOF

# With `op` CLI — token never enters shell history or clipboard:
TOKEN=$(op item get 'homelab/avp-connect-token' --fields credential --reveal)
kubectl create namespace argocd 2>/dev/null || true
kubectl -n argocd create secret generic argocd-vault-plugin-credentials \
    --from-literal=AVP_TYPE=1passwordconnect \
    --from-literal=OP_CONNECT_HOST=http://op-connect:8080 \
    --from-literal=OP_CONNECT_TOKEN="$TOKEN" \
    --dry-run=client -o yaml | kubectl apply -f -
unset TOKEN
```

> [!NOTE] OP_CONNECT_HOST host choice
> If cluster nodes can resolve tailnet MagicDNS, use `http://op-connect:8080`. If tailnet egress from inside cluster pods isn't wired up yet, use the Framework server's LAN IP: `http://<framework-server-ip>:8080`. Switch to the tailnet hostname later when egress is sorted.

This Secret is the one piece that's `kubectl apply`-ed by hand and never lives in git.

Then continue with the AVP sidecar patch on `argocd-repo-server` (separate task).

## Day 2

### Update images

Images are pinned in `docker-compose.yml`, so bump them there first.

```bash
cd ~/repos/talos-homelab/infra/framework-server/op-connect
git pull
docker compose pull
docker compose up -d
```

The `op-connect-data` volume holds vault cache; surviving the restart is automatic.

### Token rotation (every 180 days)

See: [`docs/runbooks/1password-connect-token-rotation.md`](../../../docs/runbooks/1password-connect-token-rotation.md). The token rotation does not touch this Compose stack — only the cluster-side `argocd-vault-plugin-credentials` Secret.

### Tailscale auth key rotation

`TS_AUTHKEY` is consumed once at first start; the node identity is in the `tailscale-op-connect-state` volume. You **don't** need to rotate the auth key on a regular cadence — it's not a long-lived credential after that first use. Rotate only if:

- The state volume is wiped (forces re-auth)
- You suspect the auth key leaked before consumption

### Going tailnet-only

To remove LAN exposure once cluster pods can reach the tailnet:

1. Remove the `ports: ["8080:8080"]` block from `tailscale-op-connect`
2. Update the cluster Secret's `OP_CONNECT_HOST` to `http://op-connect:8080`
3. `docker compose up -d` to recreate

## Backup checklist

The `op-connect-data` volume is rebuildable from 1Password.com (just slower). The two pieces that matter for restore:

| File | Where it lives | Backup target |
| --- | --- | --- |
| `1password-credentials.json` | `~/repos/talos-homelab/infra/framework-server/op-connect/` on Framework server (gitignored — never committed) | rsync nightly to Unraid NFS share → existing rclone → Drive leg picks it up; **also** stash a copy as a document in 1Password vault |
| Connect access token | 1Password vault | Already covered (1Password.com is the source of truth) |

If you lose `1password-credentials.json` AND don't have a copy: re-create the Connect server in 1Password.com, download fresh creds, redeploy. Vault data itself is safe.

## References

- 1Password Connect docs: https://developer.1password.com/docs/connect/
- 1Password CLI: https://developer.1password.com/docs/cli/
- Tailscale auth keys: https://tailscale.com/kb/1085/auth-keys
- AVP install guide: https://argocd-vault-plugin.readthedocs.io/en/stable/installation/
