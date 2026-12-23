#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

echo "==> Adding Helm repos..."
helm repo add argo https://argoproj.github.io/argo-helm
helm repo add sealed-secrets https://bitnami-labs.github.io/sealed-secrets
helm repo update

echo "==> Installing Argo CD in namespace argocd..."
helm upgrade --install argocd argo/argo-cd \
  --namespace argocd \
  --create-namespace \
  --values "${SCRIPT_DIR}/argocd-values.yaml" \
  --wait

echo "==> Installing Bitnami Sealed Secrets in namespace kube-system..."
helm upgrade --install sealed-secrets sealed-secrets/sealed-secrets \
  --namespace kube-system \
  --set fullnameOverride=sealed-secrets-controller \
  --wait

echo "==> Applying root ApplicationSet..."
kubectl apply -f "${SCRIPT_DIR}/root-appset.yaml"

echo ""
echo "==> Bootstrap complete!"
echo "Initial Argo CD admin password:"
kubectl -n argocd get secret argocd-initial-admin-secret -o jsonpath="{.data.password}" | base64 -d; echo ""
echo ""
echo "IMPORTANT: Back up your Sealed Secrets key to randomnumber03:/var/backups/homelab/k3s-state:"
echo "  kubectl get secret -n kube-system -l sealedsecrets.bitnami.com/sealed-secrets-key -o yaml > sealed-secrets-key.yaml"
