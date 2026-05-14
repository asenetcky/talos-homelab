## 1. Pre-flight

- [x] 1.1 Confirm Ollama runs as its own tailnet node (`ollama.sturgeon-pancake.ts.net`, Tailscale sidecar IP `100.87.100.42`) on port 11434
- [x] 1.2 Verify the tailnet ACLs permit a Tailscale egress proxy to reach the `ollama` node on port 11434

## 2. Manifest Creation

- [x] 2.1 Create `manifests/open-webui/` directory
- [x] 2.2 Create `manifests/open-webui/open-webui.yaml` with: Namespace, Ollama egress Service (`ExternalName` + `tailscale.com/tailnet-fqdn`), PVC (5Gi local-path), Deployment (non-root, Recreate strategy, no `WEBUI_SECRET_KEY`), and Tailscale LoadBalancer Service
- [x] 2.3 Set `OLLAMA_BASE_URL` to `http://ollama.open-webui.svc.cluster.local:11434` (routes via the egress Service)

## 3. ArgoCD Integration

- [x] 3.1 Create `apps/open-webui-app.yaml` pointing to `manifests/open-webui/` with automated sync, prune, and selfHeal enabled
- [ ] 3.2 Commit and push the branch; merge to `main` so the root App-of-Apps discovers `apps/open-webui-app.yaml` (or `kubectl apply -f apps/open-webui-app.yaml` to deploy immediately)

## 4. Verification

- [ ] 4.1 Confirm the Tailscale egress proxy pod for `ollama` is created: `kubectl get pods -n tailscale`
- [ ] 4.2 Confirm the Open WebUI pod reaches `Running` state: `kubectl get pods -n open-webui`
- [ ] 4.3 Check pod logs for Ollama connectivity errors: `kubectl logs -n open-webui deploy/open-webui`
- [ ] 4.4 Access Open WebUI via its Tailscale hostname and verify the login page loads
- [ ] 4.5 Log in and confirm Ollama models from the Framework server appear in the model selector

## 5. Cutover

- [ ] 5.1 Stop the Open WebUI Docker Compose service on the Framework server: `docker compose stop` (in the open-webui service directory)
- [ ] 5.2 Disable Open WebUI autostart on the Framework server (disable the systemd unit or remove it from compose auto-start)
- [ ] 5.3 Verify the cluster-hosted Open WebUI still works after the Docker Compose instance is stopped
