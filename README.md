# homelab-gitops

GitOps repository for the 3-node k3s homelab (`randomnumber01`–`randomnumber03`) using **Argo CD**, **External Secrets Operator**, and **Ansible**.

This repository is **public**. Do not commit secrets, tokens, private keys, kubeconfigs, AWS account IDs, personal IPs, or GHCR pull credentials.

Secrets are stored in **AWS Secrets Manager** and synced into the cluster by External Secrets Operator (ESO). The AWS access keys stay in an out-of-band Kubernetes Secret.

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
| `cluster/external-secrets` | `external-secrets` | `ClusterSecretStore` `aws-secrets-manager` |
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
- `cluster/` — Cluster-wide infrastructure, including ESO `ClusterSecretStore`
- `apps/` — Kustomize scaffolds per app
- `ansible/` — Host/OS configuration (packages, Tailscale, Ollama, backup directory)
- `docs/ghcr-gitops-workflow.yml` — Example app-repo workflow that builds `linux/amd64`, pushes GHCR, and updates image tags here
- `docs/external-secrets-examples.yaml` — Example `ExternalSecret` manifests for grouped JSON keys and `ghcr-pull-secret`

## Phase 1: Bootstrap (run on `randomnumber01`)

1. Install Argo CD and External Secrets Operator:

   ```bash
   ./bootstrap/bootstrap.sh
   ```

   `bootstrap.sh` installs ESO with Helm into `external-secrets` (`installCRDs=true`, chart `3.0.0`) before applying the root ApplicationSets. That avoids a CRD race with `ClusterSecretStore`.

2. Create a read-only IAM user (or equivalent) whose policy is limited to homelab secrets. Replace `<ACCOUNT_ID>` locally; do not commit the account ID:

   ```json
   {
     "Version": "2012-10-17",
     "Statement": [
       {
         "Effect": "Allow",
         "Action": [
           "secretsmanager:GetSecretValue",
           "secretsmanager:DescribeSecret"
         ],
         "Resource": "arn:aws:secretsmanager:us-west-2:<ACCOUNT_ID>:secret:homelab/*"
       }
     ]
   }
   ```

   `region: us-west-2` in `cluster/external-secrets/cluster-secret-store.yaml` is the default and can be changed there if the secrets live in another region. Update the IAM resource ARN to match.

3. Create the out-of-band credentials Secret. Export the keys in your shell first; do not put them in Git:

   ```bash
   kubectl create secret generic aws-sm-credentials -n external-secrets \
     --from-literal=access-key-id="${AWS_ACCESS_KEY_ID}" \
     --from-literal=secret-access-key="${AWS_SECRET_ACCESS_KEY}"
   ```

4. Store related app credentials as JSON properties in one Secrets Manager secret such as `homelab/apps`. ESO `property:` extraction then pulls individual keys. AWS Secrets Manager bills per secret, so grouping keys keeps cost around $0.40–$0.80/month instead of paying per key. See `docs/external-secrets-examples.yaml`.

5. Access the Argo CD UI via Tailscale NodePort (`http://randomnumber01:30080`) or:

   ```bash
   kubectl port-forward svc/argocd-server -n argocd 8080:80
   ```

   NodePort `30080` listens on every node interface, not only Tailscale. Restrict it with the host firewall. Because Argo CD runs with `server.insecure: true`, NodePort `30443` also serves plain HTTP.

6. Review each Application with `argocd app diff <name>` before enabling automated sync. Sync `external-secrets` after `aws-sm-credentials` exists. Keep `automated.prune` false until that review is done. When you add `baby-tracker` and `movie-api` manifests, annotate the StatefulSets and PVCs so a later prune sync cannot delete persistent data:

   ```yaml
   metadata:
     annotations:
       argocd.argoproj.io/sync-options: Prune=false
   ```

7. Leave ConfigMap `scorecard-html` out of Git and do not add Argo CD tracking labels to it. Untracked objects are not overwritten or pruned.

## GHCR images

App images use `ghcr.io/hash167/<app>:<git-sha>`. Current scaffolds:

- `ghcr.io/hash167/fpl`
- `ghcr.io/hash167/agent-gateway`, `ghcr.io/hash167/orchestrator`
- `ghcr.io/hash167/movie-api`, `ghcr.io/hash167/movie-extract-worker`, `ghcr.io/hash167/movie-frontend`
- `ghcr.io/hash167/baby-tracker` (currently `poc-a7008c2`)
- `ghcr.io/hash167/scorecard`

If a GHCR package is private, put `ghcr-username` and `ghcr-token` in the grouped `homelab/apps` secret and apply the `ghcr-pull-secret` `ExternalSecret` from `docs/external-secrets-examples.yaml` in each namespace that pulls the image. ESO templates a `kubernetes.io/dockerconfigjson` Secret named `ghcr-pull-secret`. Do not commit the token.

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

Copy the example inventory and fill in real Tailscale hostnames and SSH users locally:

```bash
cd ansible
cp inventory.example.ini inventory.local.ini
# edit inventory.local.ini; it is gitignored
ansible-playbook playbook.yml
```
