## Why

Deploy n8n workflow automation to enable self-hosted, cluster-integrated automation. Connecting to Ollama on tailnet enables private AI workflows without exposing services to the internet.

## What Changes

- Add n8n deployment to Kubernetes cluster.
- Add a Tailscale egress Service so n8n can reach the `ollama` tailnet node via cluster DNS.
- Expose n8n via ArgoCD/Kustomize manifests.
- Persist n8n data using storage manifests.

## Capabilities

### New Capabilities
- `n8n-automation`: Deploy and configure n8n for cluster-internal and external automation.
- `ai-workflow-integration`: Secure connection between n8n and Ollama backend over tailnet.

### Modified Capabilities
- None.

## Impact

- `manifests/`: New manifests for n8n.
- `apps/`: New ArgoCD application definition.
- `storage`: PVC/StorageClass usage for n8n persistence.
- Network: The Tailscale operator creates an egress proxy pod for the `ollama` tailnet node; n8n reaches Ollama through the in-cluster Service `ollama.n8n.svc.cluster.local:11434`.
