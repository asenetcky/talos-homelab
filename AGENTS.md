# Talos Homelab

## Do not apply manifests manually — ArgoCD handles everything

`root.yaml` bootstraps the App of Apps cascade. Edit `apps/` or `manifests/` and commit — ArgoCD syncs automatically.

## Gotchas

- **ArgoCD apps auto-create namespaces.** `golink-app.yaml` and `storage-app.yaml` set `CreateNamespace=true`
- **Talos requires privileged PSA** on namespaces with stateful or host-accessing workloads (`local-path-storage`, `tailscale`, `golink`, `beszel-agent`). Add `pod-security.kubernetes.io/enforce=privileged` before applying.
- `storage-app.yaml` also sets `ManagedNamespaceMetadata=true`
- **`/opt` is read-only on Talos** — storage provisioner is rerouted to `/var/local-path-provisioner` via Kustomize patch in `manifests/storage/`
- **golink image is pinned to an immutable digest** — do not use `:latest` or omit the `@sha256:`
- **ArgoCD patched with `--server.insecure=true`** for Tailscale routing
- **Beszel agent Secret has a placeholder key** — `manifests/beszel-agent/beszel-agent.yaml` line 24 needs the real hub key from the Beszel UI "Add System" screen before the DaemonSet can connect
- `kubeconfig`, `talosconfig`, secrets are in `.gitignore`
