# n8n-automation Specification

## Purpose
TBD - created by archiving change add-n8n-cluster. Update Purpose after archive.
## Requirements
### Requirement: n8n Deployment
The system SHALL deploy n8n as a Kubernetes Deployment within the cluster.

#### Scenario: Successful n8n deployment
- **WHEN** the n8n manifests are applied to the cluster
- **THEN** the n8n pod transitions to a Running state and the service is reachable internally

### Requirement: n8n Data Persistence
The system SHALL persist n8n configuration and workflow data using a PersistentVolumeClaim.

#### Scenario: Data persistence across restarts
- **WHEN** the n8n pod is deleted and recreated
- **THEN** the new pod mounts the existing volume and retains previous workflows and settings

### Requirement: Tailnet Ollama Connectivity
The system SHALL allow n8n to connect to an Ollama backend hosted on the user's tailnet via a Tailscale egress Service — an `ExternalName` Service in the `n8n` namespace annotated with `tailscale.com/tailnet-fqdn` pointing at the `ollama` tailnet node — so n8n can reach Ollama through standard cluster DNS without depending on MagicDNS resolution inside pods.

#### Scenario: Egress proxy provisioned
- **WHEN** the egress Service is applied
- **THEN** the Tailscale operator SHALL provision an egress proxy pod and wire the Service so that traffic to `ollama.n8n.svc.cluster.local` is tunneled to the `ollama` tailnet node

#### Scenario: Successful AI node execution
- **WHEN** an n8n workflow uses an AI node whose Ollama credential is configured with `http://ollama.n8n.svc.cluster.local:11434`
- **THEN** the n8n pod routes traffic through the egress proxy and receives a response from Ollama

