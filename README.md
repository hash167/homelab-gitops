# homelab-gitops

GitOps repository for the 3-node k3s homelab (`randomnumber01`–`randomnumber03`) using **Argo CD**, **Bitnami Sealed Secrets**, and **Ansible**.

## Structure

- `bootstrap/` — Argo CD Helm values, root `ApplicationSet`, and `bootstrap.sh`
- `cluster/` — Cluster-wide infrastructure (`namespaces`, `sealed-secrets`, `system-upgrade-controller`, `otel-collector`, `temporal`, `cloudflared`)
- `apps/` — Kustomize manifests per app (`fpl`, `agent-gateway`, `movie-api`, `baby-tracker`, `agentic`)
- `ansible/` — Host/OS configuration for `randomnumber01`–`randomnumber03` (Ubuntu packages, Tailscale, Ollama, nightly backup cron)

## Phase 1: Bootstrap (run on `randomnumber01`)

1. Install Argo CD & Sealed Secrets:
   ```bash
   ./bootstrap/bootstrap.sh
   ```
2. Back up the Sealed Secrets sealing key to `randomnumber03:/var/backups/homelab/k3s-state`:
   ```bash
   kubectl get secret -n kube-system -l sealedsecrets.bitnami.com/sealed-secrets-key -o yaml > sealed-secrets-key.yaml
   ```
3. Access Argo CD UI via Tailscale NodePort (`http://randomnumber01:30080` or `kubectl port-forward svc/argocd-server -n argocd 8080:443`).

## Ansible (Host Layer)

Run from your control machine over Tailscale:
```bash
cd ansible
ansible-playbook -i inventory.ini playbook.yml
```
