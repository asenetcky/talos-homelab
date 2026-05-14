## 1. Preparation

- [x] 1.1 Create `manifests/n8n/` directory
- [x] 1.2 Identify latest n8n docker image and environment variables

## 2. Manifest Creation

- [x] 2.1 Create `manifests/n8n/n8n.yaml` with Namespace, PVC, Deployment, and Tailscale Service
- [x] 2.2 Configure n8n environment variables for basic setup (timezone, etc.)
- [x] 2.3 Add the Ollama egress Service (`ExternalName` + `tailscale.com/tailnet-fqdn`) to `manifests/n8n/n8n.yaml`

## 3. ArgoCD Integration

- [x] 3.1 Create `apps/n8n-app.yaml` to manage n8n via ArgoCD
- [x] 3.2 Add n8n to `root.yaml` (if applicable for auto-discovery)

## 4. Verification

- [x] 4.1 Apply manifests and wait for pod readiness
- [x] 4.2 Verify n8n accessibility via tailnet
- [ ] 4.3 Verify the Tailscale egress proxy pod for `ollama` is created: `kubectl get pods -n tailscale`
- [ ] 4.4 Configure the n8n Ollama credential to point at `http://ollama.n8n.svc.cluster.local:11434` and test connectivity
