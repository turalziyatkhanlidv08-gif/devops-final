#!/usr/bin/env bash
. "$(dirname "$0")/lib.sh"

[ "$ON_OPS" -eq 1 ] || die "phase 3 runs on the ops VM"
require kubectl helm gh git yq jq python3 argocd ssh-keygen curl weed
ensure_dirs
load_env
kubectl get nodes > /dev/null || die "cluster is not reachable, run phase 2 first"

OWNER="$(github_owner)"
export REPO_URL="$(repo_ssh_url)"

log "Lab DNS names ($DNS_MODE)"
if [ "$DNS_MODE" = "hosts" ]; then
  sudo sed -i '/# devops-lab$/d' /etc/hosts
  for h in app argocd grafana prometheus alertmanager kibana vault; do
    echo "$INGRESS_IP $h.$BASE_DOMAIN # devops-lab" | sudo tee -a /etc/hosts > /dev/null
  done
fi
getent hosts "app.$BASE_DOMAIN"

log "Velero bucket on S3 service $S3_HOST"
echo "s3.bucket.create -name velero" | weed shell -master="$S3_HOST:9333" > /dev/null 2>&1 || true
echo "s3.bucket.list" | weed shell -master="$S3_HOST:9333" 2>&1 | grep -i velero || warn "velero bucket not listed"

log "Helm repositories"
helm repo add argo https://argoproj.github.io/argo-helm --force-update > /dev/null
helm repo add metallb https://metallb.github.io/metallb --force-update > /dev/null
helm repo add jetstack https://charts.jetstack.io --force-update > /dev/null
helm repo add nfs-subdir-external-provisioner https://kubernetes-sigs.github.io/nfs-subdir-external-provisioner --force-update > /dev/null
helm repo add traefik https://traefik.github.io/charts --force-update > /dev/null
helm repo add prometheus-community https://prometheus-community.github.io/helm-charts --force-update > /dev/null
helm repo add elastic https://helm.elastic.co --force-update > /dev/null
helm repo add hashicorp https://helm.releases.hashicorp.com --force-update > /dev/null
helm repo add vmware-tanzu https://vmware-tanzu.github.io/helm-charts --force-update > /dev/null
helm repo update > /dev/null

VERSIONS_JSON="$WORK/chart-versions.json"
: > "$WORK/chart-versions.txt"
echo "{" > "$VERSIONS_JSON"
first=1
for ref in argo/argo-cd metallb/metallb jetstack/cert-manager nfs-subdir-external-provisioner/nfs-subdir-external-provisioner traefik/traefik prometheus-community/kube-prometheus-stack elastic/eck-operator hashicorp/vault vmware-tanzu/velero; do
  v="$(helm search repo "$ref" -o json | jq -r --arg n "$ref" '.[] | select(.name==$n) | .version')"
  a="$(helm search repo "$ref" -o json | jq -r --arg n "$ref" '.[] | select(.name==$n) | .app_version')"
  [ -n "$v" ] || die "chart $ref not found"
  printf '%-60s chart=%-10s app=%s\n' "$ref" "$v" "$a" | tee -a "$WORK/chart-versions.txt"
  [ $first -eq 1 ] || echo "," >> "$VERSIONS_JSON"
  first=0
  printf '"%s": "%s"' "${ref#*/}" "$v" >> "$VERSIONS_JSON"
done
echo "}" >> "$VERSIONS_JSON"
cp "$WORK/chart-versions.txt" "$ROOT/docs/chart-versions.txt"

VELERO_APP="$(helm search repo vmware-tanzu/velero -o json | jq -r '.[] | select(.name=="vmware-tanzu/velero") | .app_version')"
VELERO_MINOR="$(echo "$VELERO_APP" | sed -E 's/^v?1\.([0-9]+).*/\1/')"
export VELERO_AWS_PLUGIN="v1.$((VELERO_MINOR - 4)).0"
ok "velero $VELERO_APP -> velero-plugin-for-aws $VELERO_AWS_PLUGIN"

log "Rendering GitOps manifests"
python3 "$ROOT/scripts/render.py" "$ROOT" "$VERSIONS_JSON"
git_commit_push "platform: render GitOps manifests for $BASE_DOMAIN [skip ci]" "$ROOT/platform" "$ROOT/docs/chart-versions.txt"

log "Namespaces and bootstrap secrets"
for ns in argocd monitoring velero app; do
  kubectl create namespace "$ns" --dry-run=client -o yaml | kubectl apply -f - > /dev/null
done
GRAFANA_PASS="$(gen_secret grafana_admin_password 16)"
kubectl -n monitoring create secret generic grafana-admin \
  --from-literal=admin-user=admin --from-literal=admin-password="$GRAFANA_PASS" \
  --dry-run=client -o yaml | kubectl apply -f - > /dev/null
umask 077
printf '[default]\naws_access_key_id=%s\naws_secret_access_key=%s\n' \
  "$(cat "$SECRETS/s3_velero_access_key")" "$(cat "$SECRETS/s3_velero_secret_key")" > "$SECRETS/velero-credentials"
umask 022
kubectl -n velero create secret generic velero-s3 --from-file=cloud="$SECRETS/velero-credentials" \
  --dry-run=client -o yaml | kubectl apply -f - > /dev/null
MON_PASS="$(gen_secret monitoring_password 12)"
kubectl -n monitoring create secret generic monitoring-basic-auth \
  --from-literal=users="admin:$(openssl passwd -apr1 "$MON_PASS")" \
  --dry-run=client -o yaml | kubectl apply -f - > /dev/null
kubectl -n argocd create configmap corp-ca-bundle --from-file=ca-certificates.crt=/etc/ssl/certs/ca-certificates.crt \
  --dry-run=client -o yaml | kubectl apply -f - > /dev/null
ok "grafana-admin, monitoring-basic-auth and velero-s3 secrets created"

log "Read-only deploy key for ArgoCD"
if [ ! -f "$SECRETS/argocd_deploy_key" ]; then
  ssh-keygen -t ed25519 -f "$SECRETS/argocd_deploy_key" -N "" -C "argocd-readonly" > /dev/null
  gh repo deploy-key add "$SECRETS/argocd_deploy_key.pub" --repo "$OWNER/$REPO_NAME" --title "argocd-readonly"
fi
gh repo deploy-key list --repo "$OWNER/$REPO_NAME"
kubectl -n argocd create secret generic repo-devops-final \
  --from-literal=type=git \
  --from-literal=url="$REPO_URL" \
  --from-file=sshPrivateKey="$SECRETS/argocd_deploy_key" \
  --dry-run=client -o yaml \
  | kubectl label --local -f - argocd.argoproj.io/secret-type=repository -o yaml \
  | kubectl apply -f - > /dev/null
ok "repository credentials registered"

log "Installing ArgoCD"
ARGO_VERSION="$(jq -r '."argo-cd"' "$VERSIONS_JSON")"
helm upgrade --install argocd argo/argo-cd --version "$ARGO_VERSION" -n argocd \
  -f "$ROOT/platform/bootstrap/argocd-values.yaml" --wait --timeout 10m
kubectl -n argocd get pods

log "Applying app-of-apps root"
kubectl apply -f "$ROOT/platform/bootstrap/root.yaml"

log "Waiting for platform applications"
deadline=$(( $(date +%s) + 2400 ))
while true; do
  kubectl -n argocd get applications -o custom-columns=NAME:.metadata.name,SYNC:.status.sync.status,HEALTH:.status.health.status --no-headers 2>/dev/null > "$WORK/apps.txt" || true
  clear_line="$(date +%H:%M:%S)"
  echo "--- $clear_line"
  cat "$WORK/apps.txt"
  total=$(grep -c . "$WORK/apps.txt" || true)
  good=$(awk '$2=="Synced" && $3=="Healthy"' "$WORK/apps.txt" | wc -l | tr -d ' ')
  pending=$(awk '!($2=="Synced" && $3=="Healthy") && $1!="vault"' "$WORK/apps.txt" | wc -l | tr -d ' ')
  if [ "$total" -ge 14 ] && [ "$pending" -eq 0 ]; then
    ok "$good/$total applications Synced and Healthy (vault waits for unseal in phase 4)"
    break
  fi
  if [ "$(date +%s)" -gt "$deadline" ]; then
    warn "not all applications are healthy yet"
    kubectl get pods -A | grep -Ev 'Running|Completed' || true
    break
  fi
  sleep 30
done

log "Ingress and load balancer"
kubectl -n traefik get svc traefik -o wide
kubectl get ingress -A

log "Lab root CA"
kubectl -n cert-manager get secret lab-root-ca -o jsonpath='{.data.ca\.crt}' | base64 --decode > "$STATE_DIR/lab-root-ca.crt"
openssl x509 -in "$STATE_DIR/lab-root-ca.crt" -noout -subject -enddate

log "ArgoCD accounts"
ARGO_ADMIN="$(kubectl -n argocd get secret argocd-initial-admin-secret -o jsonpath='{.data.password}' | base64 --decode)"
umask 077
printf '%s' "$ARGO_ADMIN" > "$SECRETS/argocd_admin_password"
umask 022
VIEWER_PASS="$(gen_secret argocd_viewer_password 12)"
if argocd login "argocd.$BASE_DOMAIN" --username admin --password "$ARGO_ADMIN" --grpc-web --insecure > /dev/null; then
  argocd account update-password --account viewer --current-password "$ARGO_ADMIN" --new-password "$VIEWER_PASS" --grpc-web --insecure > /dev/null || warn "viewer password not updated"
  argocd account list --grpc-web --insecure || true
  argocd app list --grpc-web --insecure || true
fi

log "Kibana data view"
ES_PASS="$(kubectl -n logging get secret logs-es-elastic-user -o jsonpath='{.data.elastic}' 2>/dev/null | base64 --decode || true)"
if [ -n "$ES_PASS" ]; then
  umask 077
  printf '%s' "$ES_PASS" > "$SECRETS/elastic_password"
  umask 022
  for i in $(seq 1 30); do
    code=$(curl -sk -o /dev/null -w '%{http_code}' -u "elastic:$ES_PASS" "https://kibana.$BASE_DOMAIN/api/status" || true)
    [ "$code" = "200" ] && break
    sleep 10
  done
  curl -sk -u "elastic:$ES_PASS" -H 'kbn-xsrf: true' -H 'Content-Type: application/json' \
    -X POST "https://kibana.$BASE_DOMAIN/api/data_views/data_view" \
    -d '{"override":true,"data_view":{"id":"k8s-logs","title":"k8s-logs-*","name":"Kubernetes logs","timeFieldName":"@timestamp"}}' \
    | jq -r '.data_view.title // .message // .' || true
else
  warn "Elasticsearch is not ready yet; rerun phase 3 later to create the Kibana data view"
fi

log "Endpoints"
for h in argocd grafana prometheus alertmanager kibana vault; do
  printf '%-14s https://%s.%s\n' "$h" "$h" "$BASE_DOMAIN"
done
echo "credentials are stored in $SECRETS"
