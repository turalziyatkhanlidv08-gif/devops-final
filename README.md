# DevOps Final Project — lokal, admin hüququ olmadan

Cloud (AWS/GCP) əvəzinə bütün infrastruktur macOS (Apple Silicon) üzərində Lima VM-lərində qurulur.

| Tələb | Həll |
|---|---|
| IaC | Terraform → Lima VM-ləri (`terraform/`), state PostgreSQL `pg` backend-də (locking daxil) |
| Kubernetes | Kubespray ilə 1 control-plane + 2 worker, Calico, containerd |
| Helm + ArgoCD | Tətbiq Helm chart-ı (`helm/app`), platforma ArgoCD app-of-apps (`platform/`) |
| CI/CD | GitHub Actions: test → GHCR (private) → `helm upgrade --atomic` (avtomatik rollback) |
| Ingress | Traefik + MetalLB + cert-manager (lab CA ilə TLS) |
| Monitoring | kube-prometheus-stack, tətbiq dashboard-u, PrometheusRule alertləri |
| Logging | ECK: Elasticsearch, Logstash, Kibana, Filebeat |
| Secrets | HashiCorp Vault (Kubernetes auth, Agent Injector, KV v2, audit log) |
| RBAC / least privilege | ci-deployer SA (yalnız `app` namespace), read-only developer qrupu, NetworkPolicy, PSA, ResourceQuota, read-only deploy key, environment secrets |
| DR / scaling | HPA, Velero (kopia fs-backup → S3), etcd snapshot, Terraform state dump |

## Arxitektura

```
macOS (admin yoxdur)
├── limactl, terraform (~/.local/bin)
└── vzNAT 192.168.64.0/24
    ├── ops          PostgreSQL (tfstate) · NFS · SeaweedFS S3 · Ansible/Kubespray · helm/kubectl · GitHub runner
    ├── k8s-master   control-plane + etcd
    ├── k8s-worker1
    └── k8s-worker2
        └── MetalLB 192.168.64.240 → Traefik → app / argocd / grafana / prometheus / alertmanager / kibana / vault
```

## İşə salma

```bash
./run.sh 0        # Mac: terraform CLI, açarlar, ops VM, state DB, NFS, S3
./run.sh github   # ops: GitHub login, private repo, push
./run.sh 1        # Mac: terraform apply → k8s VM-ləri + Kubespray inventory
./run.sh 2        # ops: Kubespray
./run.sh 3        # ops: ArgoCD + bütün platforma (GitOps)
./run.sh 4        # ops: Vault init/unseal/policy/role
./run.sh 5        # ops: GHCR pull secret, CI kubeconfig, self-hosted runner, pipeline
./run.sh 6        # ops: backup + silinmiş deployment-in bərpası
./run.sh demo all # RBAC, NetworkPolicy, Vault, HPA, alertlər, rollback
./run.sh evidence # təqdimat üçün sübutlar və screenshot-lar
```

Loglar `logs/`, sirlər `~/.devops-final/secrets` (repo-dan kənarda) qovluğundadır.
