#!/usr/bin/env bash
# Idempotent Phase 1 bootstrap for Argo CD and External Secrets Operator
# on randomnumber01. ESO is installed with Helm first so CRDs exist before
# the ClusterSecretStore Application is applied.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

ARGOCD_NAMESPACE="${ARGOCD_NAMESPACE:-argocd}"
ARGOCD_RELEASE="${ARGOCD_RELEASE:-argocd}"
ARGOCD_CHART_VERSION="${ARGOCD_CHART_VERSION:-10.20.13}"
ARGOCD_VALUES="${SCRIPT_DIR}/argocd-values.yaml"
ROOT_APPSET="${SCRIPT_DIR}/root-appset.yaml"

ESO_NAMESPACE="${ESO_NAMESPACE:-external-secrets}"
ESO_RELEASE="${ESO_RELEASE:-external-secrets}"
ESO_CHART_VERSION="${ESO_CHART_VERSION:-3.0.0}"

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
helm repo add external-secrets https://charts.external-secrets.io --force-update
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

echo "==> Installing External Secrets Operator ${ESO_CHART_VERSION} in namespace ${ESO_NAMESPACE}..."
helm upgrade --install "${ESO_RELEASE}" external-secrets/external-secrets \
  --namespace "${ESO_NAMESPACE}" \
  --create-namespace \
  --version "${ESO_CHART_VERSION}" \
  --set installCRDs=true \
  --wait \
  --timeout 10m

echo "==> Waiting for External Secrets CRDs..."
kubectl wait --for=condition=Established \
  crd/clustersecretstores.external-secrets.io \
  crd/externalsecrets.external-secrets.io \
  --timeout=120s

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
echo "Create the out-of-band AWS credentials Secret before syncing cluster/external-secrets:"
echo "  kubectl create secret generic aws-sm-credentials -n ${ESO_NAMESPACE} \\"
echo "    --from-literal=access-key-id=\"\${AWS_ACCESS_KEY_ID}\" \\"
echo "    --from-literal=secret-access-key=\"\${AWS_SECRET_ACCESS_KEY}\""
echo "Do not commit AWS keys, GHCR tokens, or other credentials to this public repository."
echo ""
echo "Next: inspect each Application with 'argocd app diff <name>' before enabling automated sync."
