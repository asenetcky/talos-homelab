## Why

Deploy Open WebUI to the Talos Kubernetes cluster so it benefits from cluster-managed lifecycle, persistent storage, and Tailscale exposure, while Ollama continues to run on the dedicated Framework server and remains reachable via the existing Tailnet.

## What Changes

- Add Open WebUI deployment to the Kubernetes cluster in a dedicated namespace.
- Add a Tailscale egress Service so cluster pods can reach the `ollama` tailnet node, and point Open WebUI at it via cluster DNS.
- Expose Open WebUI to the Tailnet via a Tailscale LoadBalancer Service (matching the n8n pattern).
- Persist Open WebUI data using a `local-path` PersistentVolumeClaim.
- Add an ArgoCD Application manifest for automated sync.

## Capabilities

### New Capabilities
- `open-webui`: Deploy and expose Open WebUI on the cluster, backed by persistent storage and connected to the Tailnet-hosted Ollama instance via a Tailscale egress Service.

### Modified Capabilities
- None.

## Impact

- `manifests/`: New `manifests/open-webui/` directory with Namespace, Ollama egress Service, PVC, Deployment, and Tailscale LoadBalancer Service.
- `apps/`: New `apps/open-webui-app.yaml` ArgoCD Application definition.
- Network: The Tailscale operator creates an egress proxy pod for the `ollama` tailnet node. Open WebUI pods reach Ollama through that proxy via the in-cluster Service `ollama.open-webui.svc.cluster.local:11434`.
- Ollama: No changes to Ollama; it continues to run via Docker Compose with its Tailscale sidecar on the Framework server.
