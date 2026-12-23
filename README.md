# homelab-gitops

GitOps repository for the 3-node k3s homelab (`randomnumber01`–`randomnumber03`) using **Argo CD** and **Ansible**.

This repository is **public**. Do not commit secrets, tokens, private keys, kubeconfigs, or GHCR pull credentials.

Secrets management is still undecided. Bootstrap does **not** install a secrets controller unless you opt in.

## Cluster layout

| Node | Role |
| --- | --- |
| `randomnumber01` | control-plane |
| `randomnumber02` | worker |
| `randomnumber03` | worker; Ollama; nightly backups in `/var/backups/homelab/k3s-state` |

| Path | Destination namespace | Notes |
| --- | --- | --- |
| `cluster/namespaces` | cluster-scoped | Creates live namespaces |
| `cluster/system-upgrade-controller` | `system-upgrade` | Pinned controller + k3s server/agent Plans |
| `cluster/otel-collector` | `agent-gateway` | Collector runs with agent-gateway |
| `cluster/temporal` | `temporal` | `temporal-dev` |
| `cluster/cloudflared` | `movie-api` | Traefik Ingress for movie-api |
| `apps/fpl` | `fpl` | `fpl-web` |
| `apps/agent-gateway` | `agent-gateway` | `agent-gateway`, `orchestrator` |
| `apps/movie-api` | `movie-api` | App, workers, Postgres, MinIO; prune disabled |
| `apps/baby-tracker` | `baby-tracker` | Pinned image `poc-a7008c2`; prune disabled |
| `apps/agentic` | `agentic` | `scorecard` NodePort 30802; ignore `scorecard-html` |

## Structure

- `bootstrap/` — Argo CD Helm values, root ApplicationSets, and `bootstrap.sh`
- `cluster/` — Cluster-wide infrastructure
- `apps/` — Kustomize scaffolds per app
- `ansible/` — Host/OS configuration (packages, Tailscale, Ollama, backup directory)
- `docs/ghcr-gitops-workflow.yml` — Example app-repo workflow that builds `linux/amd64`, pushes GHCR, and updates image tags here

## Phase 1: Bootstrap (run on `randomnumber01`)

1. Install Argo CD (secrets controller skipped by default):

   ```bash
   ./bootstrap/bootstrap.sh
   ```

   Optional, only after you choose Bitnami Sealed Secrets:

   ```bash
   ENABLE_SEALED_SECRETS=true ./bootstrap/bootstrap.sh
   ```

   TODO: decide secrets management before storing credentials in Git. Other options (SOPS, External Secrets, sealed secrets, or out-of-band Secrets) can replace the optional step above.

2. If you enabled Sealed Secrets, back up the sealing key to `randomnumber03:/var/backups/homelab/k3s-state`. Do not commit the key.

3. Access the Argo CD UI via Tailscale NodePort (`http://randomnumber01:30080`) or:

   ```bash
   kubectl port-forward svc/argocd-server -n argocd 8080:80
   ```

4. Review each Application with `argocd app diff <name>` before enabling automated sync. `baby-tracker` and `movie-api` set `Prune=false` so StatefulSets/PVCs are not deleted. When you add those manifests, also annotate the StatefulSets and PVCs:

   ```yaml
   metadata:
     annotations:
       argocd.argoproj.io/sync-options: Prune=false
   ```

5. Leave ConfigMap `scorecard-html` out of Git. The `agentic` Application ignores that object so the daily out-of-band refresh is not overwritten or pruned.

## GHCR images

App images use `ghcr.io/hash167/<app>:<git-sha>`. Current scaffolds:

- `ghcr.io/hash167/fpl`
- `ghcr.io/hash167/agent-gateway`, `ghcr.io/hash167/orchestrator`
- `ghcr.io/hash167/movie-api`, `ghcr.io/hash167/movie-extract-worker`, `ghcr.io/hash167/movie-frontend`
- `ghcr.io/hash167/baby-tracker` (currently `poc-a7008c2`)
- `ghcr.io/hash167/scorecard`

If a GHCR package is private, create a pull secret in each namespace that runs the image. Do this on the cluster; do not commit the token:

```bash
kubectl -n <namespace> create secret docker-registry ghcr-pull-secret \
  --docker-server=ghcr.io \
  --docker-username=<github-user> \
  --docker-password="${GHCR_PULL_TOKEN}"
```

Reference it from Pod specs:

```yaml
spec:
  imagePullSecrets:
    - name: ghcr-pull-secret
```

Copy `docs/ghcr-gitops-workflow.yml` into each **application** repository as `.github/workflows/ghcr-gitops.yml`. In that app repo, add secret `HOMELAB_GITOPS_TOKEN` with permission to push to this repository. The workflow builds `linux/amd64`, pushes `ghcr.io/hash167/<app>:<git-sha>`, and runs `kustomize edit set image` in the matching `apps/*/kustomization.yaml`.

## k3s upgrades

`cluster/system-upgrade-controller` pins system-upgrade-controller `v0.21.1` and defines:

- `k3s-server` for the control-plane node
- `k3s-agent` for workers (`randomnumber02`, `randomnumber03`), waiting on `k3s-server`

Both Plans are pinned to `v1.36.3+k3s1`. Change `version` in `k3s-plan.yaml` to roll the cluster forward.

## Ansible (Host Layer)

Run from your control machine over Tailscale:

```bash
cd ansible
ansible-playbook -i inventory.ini playbook.yml
```
