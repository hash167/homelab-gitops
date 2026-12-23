#!/usr/bin/env bash
# Idempotent Phase 1 bootstrap for Argo CD on randomnumber01.
# Secrets controller install is optional until a secrets approach is chosen.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

ARGOCD_NAMESPACE="${ARGOCD_NAMESPACE:-argocd}"
ARGOCD_RELEASE="${ARGOCD_RELEASE:-argocd}"
ARGOCD_CHART_VERSION="${ARGOCD_CHART_VERSION:-10.20.13}"
ARGOCD_VALUES="${SCRIPT_DIR}/argocd-values.yaml"
ROOT_APPSET="${SCRIPT_DIR}/root-appset.yaml"

# Secrets controller is intentionally optional. This public repo must not
# hard-require Bitnami Sealed Secrets (or any other controller) until that
# decision is made. Enable with:
#   ENABLE_SEALED_SECRETS=true ./bootstrap/bootstrap.sh
ENABLE_SEALED_SECRETS="${ENABLE_SEALED_SECRETS:-false}"
SEALED_SECRETS_NAMESPACE="${SEALED_SECRETS_NAMESPACE:-kube-system}"
SEALED_SECRETS_RELEASE="${SEALED_SECRETS_RELEASE:-sealed-secrets}"

require_cmd() {
  if ! command -v "$1" >/dev/null 2>&1; then
    echo "error: required command not found: $1" >&2
    exit 1
  fi
}

require_cmd helm
require_cmd kubectl

if ! kubectl cluster-info >/dev/null 2>&1; then
  echo "error: kubectl cannot reach a cluster; run this on randomnumber01 with a working kubeconfig" >&2
  exit 1
fi

if [[ ! -f "${ARGOCD_VALUES}" ]]; then
  echo "error: missing Helm values file: ${ARGOCD_VALUES}" >&2
  exit 1
fi

if [[ ! -f "${ROOT_APPSET}" ]]; then
  echo "error: missing ApplicationSet manifest: ${ROOT_APPSET}" >&2
  exit 1
fi

echo "==> Adding Helm repos..."
helm repo add argo https://argoproj.github.io/argo-helm --force-update
if [[ "${ENABLE_SEALED_SECRETS}" == "true" ]]; then
  helm repo add sealed-secrets https://bitnami-labs.github.io/sealed-secrets --force-update
fi
helm repo update

echo "==> Installing Argo CD ${ARGOCD_CHART_VERSION} in namespace ${ARGOCD_NAMESPACE}..."
helm upgrade --install "${ARGOCD_RELEASE}" argo/argo-cd \
  --namespace "${ARGOCD_NAMESPACE}" \
  --create-namespace \
  --version "${ARGOCD_CHART_VERSION}" \
  --values "${ARGOCD_VALUES}" \
  --wait \
  --timeout 10m

echo "==> Waiting for Argo CD ApplicationSet CRD..."
kubectl wait --for=condition=Established \
  crd/applicationsets.argoproj.io \
  --timeout=120s

if [[ "${ENABLE_SEALED_SECRETS}" == "true" ]]; then
  echo "==> Installing Bitnami Sealed Secrets in namespace ${SEALED_SECRETS_NAMESPACE}..."
  helm upgrade --install "${SEALED_SECRETS_RELEASE}" sealed-secrets/sealed-secrets \
    --namespace "${SEALED_SECRETS_NAMESPACE}" \
    --set fullnameOverride=sealed-secrets-controller \
    --wait \
    --timeout 5m
else
  echo "==> Skipping secrets controller install (ENABLE_SEALED_SECRETS=${ENABLE_SEALED_SECRETS})."
  echo "    TODO: choose a secrets approach before storing credentials in Git."
  echo "    Optional: ENABLE_SEALED_SECRETS=true $0"
fi

echo "==> Applying root ApplicationSets..."
kubectl apply -f "${ROOT_APPSET}"

echo ""
echo "==> Bootstrap complete."
echo "Argo CD UI (Tailscale NodePort): http://randomnumber01:30080"
echo "Or: kubectl port-forward svc/argocd-server -n ${ARGOCD_NAMESPACE} 8080:80"
echo ""
if kubectl -n "${ARGOCD_NAMESPACE}" get secret argocd-initial-admin-secret >/dev/null 2>&1; then
  echo "Initial Argo CD admin password:"
  kubectl -n "${ARGOCD_NAMESPACE}" get secret argocd-initial-admin-secret \
    -o jsonpath="{.data.password}" | base64 -d
  echo ""
else
  echo "Initial admin secret not found (password may already have been rotated)."
fi
echo ""
echo "Next: inspect each Application with 'argocd app diff <name>' before enabling automated sync."
if [[ "${ENABLE_SEALED_SECRETS}" == "true" ]]; then
  echo ""
  echo "Back up the Sealed Secrets sealing key to randomnumber03:/var/backups/homelab/k3s-state."
  echo "Do not commit the key to this public repository."
fi
