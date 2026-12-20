#!/usr/bin/env bash
. "$(dirname "$0")/lib.sh"

[ "$ON_OPS" -eq 1 ] || die "phase 5 runs on the ops VM"
require kubectl helm gh jq curl tar
ensure_dirs
load_env
OWNER="$(github_owner)"
REPO="$OWNER/$REPO_NAME"

log "GHCR pull secret (read:packages only)"
if [ ! -s "$SECRETS/ghcr_pat" ]; then
  echo "Create a classic token at https://github.com/settings/tokens/new?scopes=read:packages&description=devops-final-ghcr-pull"
  echo "Only the read:packages scope is needed. Paste it below (input is hidden):"
  read -r -s PAT
  echo
  [ -n "$PAT" ] || die "empty token"
  (umask 077 && printf '%s' "$PAT" > "$SECRETS/ghcr_pat")
fi
SCOPES="$(curl -fsSI -H "Authorization: token $(cat "$SECRETS/ghcr_pat")" https://api.github.com/user | tr -d '\r' | awk -F': ' 'tolower($1)=="x-oauth-scopes"{print $2}')"
echo "token scopes: ${SCOPES:-unknown}"
kubectl -n app create secret docker-registry ghcr-pull \
  --docker-server=ghcr.io --docker-username="$OWNER" --docker-password="$(cat "$SECRETS/ghcr_pat")" \
  --dry-run=client -o yaml | kubectl apply -f -

log "Least-privilege kubeconfig for the CI deployer"
kubectl -n app get sa ci-deployer > /dev/null
TOKEN="$(kubectl -n app create token ci-deployer --duration=720h)"
SERVER="$(kubectl config view --raw --minify -o jsonpath='{.clusters[0].cluster.server}')"
CA="$(kubectl config view --raw --minify -o jsonpath='{.clusters[0].cluster.certificate-authority-data}')"
(umask 077 && cat > "$SECRETS/ci-deployer.kubeconfig" <<EOF
apiVersion: v1
kind: Config
clusters:
  - name: devops-lab
    cluster:
      server: $SERVER
      certificate-authority-data: $CA
users:
  - name: ci-deployer
    user:
      token: $TOKEN
contexts:
  - name: ci-deployer@devops-lab
    context:
      cluster: devops-lab
      user: ci-deployer
      namespace: app
current-context: ci-deployer@devops-lab
EOF
)
for check in "create deployments -n app" "create secrets -n app" "delete namespaces" "get secrets -n vault" "create clusterrolebindings" "get pods -n kube-system"; do
  printf '%-34s %s\n' "$check" "$(KUBECONFIG="$SECRETS/ci-deployer.kubeconfig" kubectl auth can-i $check 2>/dev/null || true)"
done

log "GitHub environment, secret and variable"
gh api -X PUT "repos/$REPO/environments/production" > /dev/null
base64 -w0 "$SECRETS/ci-deployer.kubeconfig" | gh secret set KUBECONFIG_B64 --repo "$REPO" --env production
gh variable set BASE_DOMAIN --repo "$REPO" --body "$BASE_DOMAIN"
gh secret list --repo "$REPO" --env production
gh variable list --repo "$REPO"

log "Self-hosted GitHub Actions runner on ops VM"
RUNNER_DIR="$HOME/actions-runner"
if [ ! -f "$RUNNER_DIR/.runner" ]; then
  RV="$(gh api repos/actions/runner/releases/latest -q .tag_name)"
  mkdir -p "$RUNNER_DIR"
  curl -fsSL "https://github.com/actions/runner/releases/download/$RV/actions-runner-linux-arm64-${RV#v}.tar.gz" | tar -xz -C "$RUNNER_DIR"
  printf 'NODE_EXTRA_CA_CERTS=/etc/ssl/certs/ca-certificates.crt\nSSL_CERT_FILE=/etc/ssl/certs/ca-certificates.crt\n' >> "$RUNNER_DIR/.env"
  REG_TOKEN="$(gh api -X POST "repos/$REPO/actions/runners/registration-token" -q .token)"
  (cd "$RUNNER_DIR" && ./config.sh --unattended --replace --url "https://github.com/$REPO" --token "$REG_TOKEN" --name ops-devops-lab --labels devops-lab --work _work)
  (cd "$RUNNER_DIR" && sudo ./svc.sh install "$(id -un)" && sudo ./svc.sh start)
fi
(cd "$RUNNER_DIR" && sudo ./svc.sh status | head -5) || true
gh api "repos/$REPO/actions/runners" -q '.runners[] | "\(.name) \(.status) labels=\([.labels[].name] | join(","))"'

log "Trigger pipeline"
gh workflow enable ci-cd.yaml --repo "$REPO" > /dev/null 2>&1 || true
gh workflow run ci-cd.yaml --repo "$REPO" --ref main
sleep 10
RUN_ID="$(gh run list --repo "$REPO" --workflow ci-cd.yaml --limit 1 --json databaseId -q '.[0].databaseId')"
echo "run: https://github.com/$REPO/actions/runs/$RUN_ID"
set_env LAST_RUN_ID "$RUN_ID"
gh run watch "$RUN_ID" --repo "$REPO" --interval 15 --exit-status || { gh run view "$RUN_ID" --repo "$REPO" --log-failed | tail -80; die "pipeline failed"; }

log "Package visibility"
gh api "users/$OWNER/packages/container/devops-final-app" -q '"\(.name) visibility=\(.visibility)"' || true

log "Application"
kubectl -n app get deploy,sts,hpa,pvc,ingress,pods -o wide
helm -n app history devops-app
curl -fsSk "https://app.$BASE_DOMAIN/api/info" | jq .
curl -fsSk -X POST -H 'Content-Type: application/json' -d '{"customer":"Tural","amount":1500.00,"currency":"AZN"}' "https://app.$BASE_DOMAIN/api/deposits" | jq .
curl -fsSk "https://app.$BASE_DOMAIN/api/deposits" | jq 'length'

log "Next step"
echo "./run.sh 6"
