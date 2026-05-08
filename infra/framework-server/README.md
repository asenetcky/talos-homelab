# Framework Server Adjacent Infrastructure

Docker Compose stacks that run on the Framework server (rack-mounted Fedora Server, primary purpose: local AI workloads). Adjacent to the Talos cluster, not part of GitOps — these are deployed manually via `docker compose` and tracked here for portability, runbook reference, and disaster recovery.

## Why these aren't in `manifests/`

Some workloads belong on a Linux Docker host adjacent to the cluster rather than inside it:

- **Bootstrap independence** — services the cluster *depends on* (e.g. 1Password Connect for AVP) shouldn't live inside the cluster they bootstrap. Cluster down → Connect still up → recovery is possible.
- **Already a critical-path dependency** — the Framework server hosts the AI stack the cluster's app layer calls into. Putting Connect on the same host doesn't add a new dependency, just consolidates an existing one.
- **Keeping moving parts down** — when Kubernetes adds no value over a single-host docker-compose, don't pay the K8s tax. The AI stack lives here for the same reason once ported.

## Layout

```
infra/framework-server/
├── README.md                  ← this file
└── op-connect/                ← 1Password Connect (AVP backend)
    ├── docker-compose.yml
    ├── .env.example
    ├── .gitignore             ← protects secrets that must not be committed
    └── README.md
```

On-host convention: the talos-homelab repo is cloned to `~/repos/talos-homelab/` on the Framework server (matches the user's per-machine convention — every repo lives under `~/repos/<project>/`). Stacks are operated in-place from `~/repos/talos-homelab/infra/framework-server/<stack>/` — the same directory that's committed to the repo. `git pull && docker compose up -d` is the day-2 update path.

## Deployed

| Stack | Purpose | Tailnet hostname | Status |
| --- | --- | --- | --- |
| `op-connect` | 1Password Connect — secret backend for argocd-vault-plugin | `op-connect` | TODO (in setup) |

## Planned

- [ ] **AI stack** — port AI workloads (llama.cpp / Ollama / web UI, depending on the migration outcome) into `infra/framework-server/ai-stack/`. Already running on this host informally; goal is to commit a compose definition + bootstrap README so the running state matches the repo.
- [ ] **Connect credentials offsite copy** — `1password-credentials.json` mirrored to Unraid via NFS/rsync nightly, so the existing Unraid rclone → Drive leg picks it up. A total Framework-server-disk loss shouldn't strand the bootstrap kit.

## Conventions

Each stack directory follows the same layout:

- `docker-compose.yml` — the stack definition, committed
- `.env.example` — template with placeholder values, committed
- `.env` — real values, **never committed** (covered by per-directory `.gitignore`)
- Any bootstrap files (`1password-credentials.json`, etc.) — **never committed**
- `README.md` — first-time setup, day-2 ops, where bootstrap files come from

## Tailscale sidecar pattern

Stacks that need to be reachable on the tailnet (rather than only on LAN) follow the same sidecar pattern: a `tailscale/tailscale` container that joins the tailnet and shares its network namespace with the workload container via `network_mode: service:<sidecar>`.

The shape, abstracted:

```yaml
services:
  tailscale-<name>:
    image: tailscale/tailscale:latest
    hostname: <name>                 # this becomes the MagicDNS name
    environment:
      - TS_AUTHKEY=${TS_AUTHKEY}     # one-shot or reusable+ephemeral key
      - TS_STATE_DIR=/var/lib/tailscale
      - TS_USERSPACE=false           # use kernel networking — needs /dev/net/tun
      - TS_HOSTNAME=<name>
    volumes:
      - tailscale-<name>-state:/var/lib/tailscale
      - /dev/net/tun:/dev/net/tun
    cap_add:
      - net_admin
      - sys_module
    restart: unless-stopped

  <workload>:
    image: <image>
    network_mode: service:tailscale-<name>   # share namespace with sidecar
    depends_on:
      - tailscale-<name>
    # ... rest of workload config (volumes, env, etc.)
    # NOTE: do not declare `ports:` on the workload — port mapping must be on
    #       the sidecar because they share a network namespace.
    restart: unless-stopped

volumes:
  tailscale-<name>-state:
```

### Notes on the pattern

- **MagicDNS** must be enabled on the tailnet for `<hostname>` resolution to work. (It is, by default.)
- **Auth keys** — generate at `https://login.tailscale.com/admin/settings/keys`. For container infra, **reusable + ephemeral** with a tag (e.g. `tag:homelab`) is the typical choice; one-shot keys are fine but require re-auth if the state volume is wiped. Ephemeral nodes auto-prune from the tailnet when the container is destroyed.
- **State volume is critical** — `/var/lib/tailscale` holds the node identity. Wipe it, and the container re-registers as a new node, dropping any ACL bindings tied to the old node ID. Back it up with the rest of `~/repos/talos-homelab/infra/framework-server/<stack>/`.
- **Multi-container exposure** — only one workload container can `network_mode: service:` a given sidecar. If multiple containers need tailnet exposure on different hostnames, run multiple sidecars.
- **LAN exposure simultaneously** — add `ports: ["<host>:<container>"]` to the *sidecar* (not the workload). The sidecar shares its namespace with the workload, so traffic on the host port reaches the workload.

## 1Password `op` CLI integration

The Framework server has the `op` CLI available, which lets bootstrap and operational steps fetch secret material directly from 1Password instead of routing through copy/paste. This is **separate from** 1Password Connect — `op` CLI is for human/scripted access from the host, Connect is for the cluster's machine-to-machine access. Both can coexist.

### Auth model

`op` CLI on a headless server authenticates via a **1Password Service Account token** (not the desktop-app integration that doesn't exist on Linux servers). Steps:

1. 1Password.com → **Settings → Developer → Service Accounts** → Create
2. Scope to the homelab vault, read-only on the items it needs
3. Copy the token (`ops_...`) — shown once
4. Stash it in the server environment:

    ```bash
    # /etc/profile.d/op.sh   (root-readable; or per-user in ~/.bashrc)
    export OP_SERVICE_ACCOUNT_TOKEN="ops_..."
    ```

5. Verify:

    ```bash
    op vault list   # should show the homelab vault
    ```

### Patterns

**Pull a credentials file into a stack directory:**

```bash
cd ~/repos/talos-homelab/infra/framework-server/op-connect
op document get "homelab/op-connect-credentials" --output 1password-credentials.json
chmod 600 1password-credentials.json
```

**Populate a `.env` field from an item:**

```bash
echo "TS_AUTHKEY=$(op item get 'homelab/ts-authkey-op-connect' --fields credential --reveal)" \
    > ~/repos/talos-homelab/infra/framework-server/op-connect/.env
chmod 600 ~/repos/talos-homelab/infra/framework-server/op-connect/.env
```

**Apply the cluster bootstrap Secret without exposing the token in shell history:**

```bash
# From the Framework server (or any host with op + kubectl)
TOKEN=$(op item get 'homelab/avp-connect-token' --fields credential --reveal)
kubectl create namespace argocd 2>/dev/null || true
kubectl -n argocd create secret generic argocd-vault-plugin-credentials \
    --from-literal=AVP_TYPE=1passwordconnect \
    --from-literal=OP_CONNECT_HOST=http://op-connect:8080 \
    --from-literal=OP_CONNECT_TOKEN="$TOKEN" \
    --dry-run=client -o yaml | kubectl apply -f -
unset TOKEN
```

### Security notes

- Service Account token is the long-lived credential — protect it like an SSH private key. Root-readable env file is the minimum bar; restrict shell access to the server accordingly.
- Scope the service account narrowly. A read-only token for the homelab vault is the right shape; full account-wide write access is overkill and dangerous.
- Token rotation: not on a hard cadence, but rotate if the server is rebuilt or shell access compromised.

## References

- Tailscale on Docker: https://tailscale.com/kb/1282/docker
- 1Password Connect: https://developer.1password.com/docs/connect/
- 1Password Service Accounts: https://developer.1password.com/docs/service-accounts/
- 1Password CLI: https://developer.1password.com/docs/cli/
- Disaster recovery runbook: `../../docs/runbooks/disaster-recovery.md`
