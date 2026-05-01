# 🏡 Homelab: Talos + Tailscale + ArgoCD

This repository contains the GitOps infrastructure-as-code for a bare-metal Kubernetes homelab. It leverages **Talos Linux** for an immutable OS layer, the **Tailscale Operator** for secure networking and access, and **ArgoCD** to automatically synchronize the cluster state from this GitHub repository.

---

## 🌟 Inspiration & Credits

The foundation of this Talos cluster and Tailscale Operator integration was heavily inspired by the phenomenal tutorial:
**[Building a simple Talos Linux Kubernetes Cluster with the Tailscale K8s Operator](https://www.youtube.com/watch?v=3VpOYn_GfAY)** by Alex from Tailscale (also known as IronicBadger).

Massive credit to Alex and the Tailscale team for making bare-metal Kubernetes accessible, secure, and incredibly fun to build.

---

## 🏗️ Architecture Stack

* **Operating System:** [Talos Linux](https://www.talos.dev/) (API-driven, immutable, secure)
* **Networking & Access:** [Tailscale Kubernetes Operator](https://tailscale.com/kb/1236/kubernetes-operator)
  * Eliminates the need for exposed ports or static `kubeconfig` files via API Proxying.
  * Secures the ArgoCD UI behind the private Tailnet.
* **GitOps Continuous Delivery:** [ArgoCD](https://argoproj.github.io/cd/) (App of Apps pattern)
* **Storage:** Rancher Local Path Provisioner (dynamically patched via Kustomize for Talos compatibility)
* **Services:** `golink` (Private Tailscale URL Shortener)

---

## 📂 Repository Structure

This repository uses the **App of Apps** pattern. ArgoCD watches the `apps/` folder to know what applications to deploy, and those definitions point to the actual YAML in the `manifests/` folder.

```text
.
├── apps/                          # ArgoCD Application Definitions
│   ├── golink-app.yaml            # Deploys Golink
│   └── storage-app.yaml           # Deploys Local Path Provisioner
├── manifests/                     # Kubernetes Resource Definitions
│   ├── argocd/
│   │   └── tailscale-service.yaml # Exposes ArgoCD UI to Tailscale
│   ├── golink/
│   │   └── golink.yaml            # Golink Deployment & Tailscale Service
│   └── storage/
│       ├── kustomization.yaml     # Pulls upstream Rancher YAML and patches it
│       └── patch-talos-var.yaml   # Fixes read-only /opt by routing to /var
└── root.yaml                      # The single file to manually apply to start GitOps
```

---

## 🚀 Bootstrap Instructions

If the cluster is ever wiped, these are the exact steps to restore the entire homelab from scratch.

### 1. Initial Talos Preparation

Because Talos runs a strictly locked-down environment (Pod Security Admissions), we must grant privileged labels to the namespaces that require host network/storage access before installing our tools.

```bash
# Create namespaces
kubectl create namespace argocd
kubectl create namespace local-path-storage
kubectl create namespace tailscale
kubectl create namespace golink

# Grant VIP Talos Permissions
for ns in argocd local-path-storage tailscale golink; do
  kubectl label namespace $ns \
    pod-security.kubernetes.io/enforce=privileged \
    pod-security.kubernetes.io/audit=privileged \
    pod-security.kubernetes.io/warn=privileged \
    --overwrite
done
```

### 2. Install Tailscale Operator

Follow the [Tailscale Operator documentation](https://tailscale.com/kb/1236/kubernetes-operator) to install the operator via Helm using your OAuth credentials.

### 3. Install ArgoCD

```bash
# Install ArgoCD engine
kubectl apply -n argocd -f https://raw.githubusercontent.com/argoproj/argo-cd/stable/manifests/install.yaml

# Patch ArgoCD to run without forcing HTTPS (required for Tailscale routing)
kubectl patch configmap argocd-cmd-params-cm -n argocd --type merge -p '{"data":{"server.insecure":"true"}}'
kubectl delete pod -n argocd -l app.kubernetes.io/name=argocd-server

# Expose ArgoCD to the Tailnet
kubectl apply -f manifests/argocd/tailscale-service.yaml
```

### 4. Connect to Git & Ignite the Cluster

1. Retrieve the initial ArgoCD admin password:

   ```bash
   kubectl -n argocd get secret argocd-initial-admin-secret -o jsonpath="{.data.password}" | base64 -d
   ```

2. Log into ArgoCD via its Tailscale IP (e.g., `http://argocd-server/`).
3. Connect this GitHub repository under **Settings > Repositories** using a Personal Access Token.
4. **Deploy the Root App:**

   ```bash
   kubectl apply -f root.yaml
   ```
