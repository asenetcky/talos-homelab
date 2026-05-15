# ai-workflow-integration Specification

## Purpose
TBD - created by archiving change add-n8n-cluster. Update Purpose after archive.
## Requirements
### Requirement: Ollama API Integration
The system SHALL support n8n's Ollama node for interacting with the AI backend.

#### Scenario: Inference request via n8n
- **WHEN** n8n sends a chat completion request to the Ollama API
- **THEN** the API returns a generated response based on the selected model

### Requirement: Secure Tailnet Communication
The system SHALL ensure that communication between n8n and Ollama is encrypted and restricted to the tailnet.

#### Scenario: Unauthorized access prevention
- **WHEN** a request is made to the Ollama host from outside the tailnet
- **THEN** the request is blocked or refused by the host's firewall or Tailscale configuration

