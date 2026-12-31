# argocd-vault-plugin (AVP) install

Adds AVP to the cluster's Argo CD as a ConfigManagementPlugin (CMP) sidecar on `argocd-repo-server`. AVP fetches secret values from 1Password Connect at sync time and substitutes them into manifests with `<path:...>` placeholders.

**Why under `bootstrap/` and not `manifests/`:**
- `repo-server-patch.yaml` is a strategic merge patch (no `kind:` field), not a standalone manifest — Argo CD can't reconcile it as-is, only `kubectl patch` can apply it
- `cmp-plugin.yaml` defines AVP's own discovery regex which contains the literal string `<path` — putting it inside an Argo Application's source path causes AVP to claim its own definition file, then fail to render the patch file alongside it
- "Argo manages Argo" (with kustomize wrapping) is a future state — see project journal TODO. For now, AVP install is imperative bootstrap.

## Prerequisites

- 1Password Connect alive and reachable from the cluster (`curl http://op-connect:8080/heartbeat` returns HTTP 200 with body `.`)
- Bootstrap Secret applied: `kubectl -n argocd get secret argocd-vault-plugin-credentials` shows the three keys (`AVP_TYPE`, `OP_CONNECT_HOST`, `OP_CONNECT_TOKEN`)

## Files

| File | Purpose |
| --- | --- |
| `cmp-plugin.yaml` | ConfigMap defining the AVP plugin (discovery + generate commands) |
| `repo-server-patch.yaml` | Strategic merge patch — adds initContainer (binary download) + sidecar (CMP server) to `argocd-repo-server` |

## Apply

From the repo root:

```bash
# 1. Apply the CMP plugin ConfigMap
kubectl -n argocd apply -f bootstrap/argocd-vault-plugin/cmp-plugin.yaml

# 2. Patch argocd-repo-server (adds the AVP sidecar + binary download init)
kubectl -n argocd patch deploy argocd-repo-server \
    --patch-file bootstrap/argocd-vault-plugin/repo-server-patch.yaml

# 3. Wait for rollout
kubectl -n argocd rollout status deploy/argocd-repo-server

# 4. Verify the sidecar started cleanly
kubectl -n argocd get pods -l app.kubernetes.io/name=argocd-repo-server
kubectl -n argocd logs -l app.kubernetes.io/name=argocd-repo-server -c avp --tail=50
```

A clean AVP log shows it loaded the plugin config and is listening on the CMP socket. No errors, no Connect-unreachable warnings.

## Smoke test

After install, a Secret-bearing Application can opt into AVP:

```yaml
spec:
  source:
    plugin:
      name: argocd-vault-plugin
```

Manifests in that source can use:

```yaml
apiVersion: v1
kind: Secret
metadata:
  name: example
  annotations:
    avp.kubernetes.io/path: "vaults/k8s-secrets/items/example-item"
type: Opaque
stringData:
  KEY: <field-name>
```

AVP fetches the item at sync time and substitutes the field value. The git copy stays as a placeholder.

Beszel-agent-key is the natural first-real-Secret to migrate (public SSH key — low blast radius).

## When something goes wrong

- **Sidecar CrashLoopBackOff** — `kubectl -n argocd logs ... -c avp` will show why. Common: bootstrap Secret missing, image tag mismatch, plugin.yaml malformed.
- **Sync renders unchanged YAML (placeholders not substituted)** — AVP didn't claim the source. Check the discovery command (`find . | grep '<path...'`) finds your file. Confirm the Application has `plugin: { name: argocd-vault-plugin }`.
- **`unable to authenticate to 1password connect`** — token in bootstrap Secret is invalid/revoked, or `OP_CONNECT_HOST` unreachable from the sidecar pod. Test reachability with a debug pod: `kubectl -n argocd run curl-test --image=curlimages/curl --rm -it -- curl http://op-connect:8080/heartbeat`. If LAN IP works but tailnet hostname doesn't: the cluster doesn't resolve MagicDNS for tailnet hosts → swap `OP_CONNECT_HOST` to the Framework server's LAN IP in the bootstrap Secret.

## Reapplying after Argo CD upgrade

Bump the `avp` sidecar image in `repo-server-patch.yaml` to the new Argo CD version, apply the matching `install.yaml` (command in the root README, bootstrap step 3), then reapply step 2 above (Argo doesn't manage itself). The CMP ConfigMap survives because it's a separate object, not part of the Argo install.

## References

- AVP install docs: https://argocd-vault-plugin.readthedocs.io/en/stable/installation/
- Argo CD CMP docs: https://argo-cd.readthedocs.io/en/stable/operator-manual/config-management-plugins/
- AVP releases: https://github.com/argoproj-labs/argocd-vault-plugin/releases
