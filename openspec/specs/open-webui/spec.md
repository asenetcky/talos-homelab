# open-webui Specification

## Purpose
TBD - created by archiving change add-open-webui-cluster. Update Purpose after archive.
## Requirements
### Requirement: Open WebUI runs in the cluster
The system SHALL deploy Open WebUI as a Kubernetes Deployment in a dedicated `open-webui` namespace, using a `ghcr.io/open-webui/open-webui` release image pinned by digest, with a `Recreate` rollout strategy and a non-root security context (`runAsUser: 1000`, `fsGroup: 1000`).

#### Scenario: Deployment reaches Running state
- **WHEN** the ArgoCD Application syncs successfully
- **THEN** the Open WebUI pod SHALL reach `Running` status with all containers ready

#### Scenario: Non-root execution
- **WHEN** the pod starts
- **THEN** the main process SHALL run as UID 1000 and the filesystem group SHALL be 1000

### Requirement: Open WebUI data is persisted
The system SHALL attach a 5Gi `local-path` PersistentVolumeClaim mounted at `/app/backend/data` to the Open WebUI Deployment.

#### Scenario: Data survives pod restart
- **WHEN** the Open WebUI pod is deleted and rescheduled
- **THEN** previously saved user data, settings, and the auto-generated session key SHALL still be present

### Requirement: Open WebUI is exposed on the Tailnet
The system SHALL expose Open WebUI via a Kubernetes Service of type `LoadBalancer` with `loadBalancerClass: tailscale` and the annotation `tailscale.com/hostname: open-webui`, making it reachable at `https://open-webui.<tailnet-domain>` on port 443.

#### Scenario: Tailnet access
- **WHEN** a Tailnet-connected device navigates to the Open WebUI Tailscale hostname
- **THEN** the Open WebUI login page SHALL be served

### Requirement: Cluster pods can reach Ollama via a Tailscale egress Service
The system SHALL define a Tailscale egress Service (an `ExternalName` Service annotated with `tailscale.com/tailnet-fqdn` pointing at the `ollama` tailnet node) in the `open-webui` namespace, so that cluster workloads can reach Ollama through standard cluster DNS without depending on MagicDNS resolution inside pods.

#### Scenario: Egress proxy provisioned
- **WHEN** the egress Service is applied
- **THEN** the Tailscale operator SHALL provision an egress proxy pod and wire the Service so that traffic to `ollama.open-webui.svc.cluster.local` is tunneled to the `ollama` tailnet node

### Requirement: Open WebUI connects to Ollama on the Framework server
The system SHALL set the `OLLAMA_BASE_URL` environment variable to `http://ollama.open-webui.svc.cluster.local:11434`, routing through the Tailscale egress Service, so Open WebUI can list and use Ollama models served from the Framework server.

#### Scenario: Ollama models visible in UI
- **WHEN** a user logs into Open WebUI and opens the model selector
- **THEN** the models available on the Ollama instance SHALL be listed

#### Scenario: Ollama unreachable
- **WHEN** the Framework server is offline or the Tailnet connection is interrupted
- **THEN** Open WebUI SHALL start successfully and display an error indicating Ollama is unavailable, rather than crashing

### Requirement: Open WebUI is managed by ArgoCD
The system SHALL include an ArgoCD `Application` manifest at `apps/open-webui-app.yaml` pointing to `manifests/open-webui/` with automated sync, pruning, and self-healing enabled.

#### Scenario: ArgoCD auto-sync
- **WHEN** a manifest change is pushed to the `main` branch
- **THEN** ArgoCD SHALL automatically apply the updated manifests within its sync interval

