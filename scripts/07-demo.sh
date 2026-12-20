#!/usr/bin/env bash
. "$(dirname "$0")/lib.sh"

[ "$ON_OPS" -eq 1 ] || die "demos run on the ops VM"
require kubectl helm curl jq gh
load_env
APP_URL="https://app.$BASE_DOMAIN"
PROM_URL="https://prometheus.$BASE_DOMAIN"
MON_AUTH="admin:$(cat "$SECRETS/monitoring_password")"
REPO="$(github_owner)/$REPO_NAME"

demo_rbac() {
  log "RBAC: ci-deployer service account"
  for check in "create deployments -n app" "update secrets -n app" "delete namespaces" "get secrets -n vault" "create clusterrolebindings" "create roles -n app" "list nodes"; do
    printf '  %-32s %s\n' "$check" "$(kubectl auth can-i $check --as=system:serviceaccount:app:ci-deployer 2>/dev/null || true)"
  done
  log "RBAC: group app-developers (read-only)"
  for check in "get pods -n app" "get pods/log -n app" "delete pods -n app" "get secrets -n app" "create deployments -n app" "get pods -n vault"; do
    printf '  %-32s %s\n' "$check" "$(kubectl auth can-i $check --as=dev-user --as-group=app-developers 2>/dev/null || true)"
  done
  log "Pod Security Admission on namespace app"
  kubectl get ns app --show-labels
  kubectl -n app run psa-test --image=busybox --restart=Never --dry-run=server --overrides='{"spec":{"containers":[{"name":"psa-test","image":"busybox","securityContext":{"privileged":true}}]}}' 2>&1 | tail -2 || true
}

demo_netpol() {
  log "NetworkPolicy: default deny in namespace app"
  kubectl -n app get networkpolicy
  kubectl -n default run np-test --image=curlimages/curl --restart=Never --rm -i --timeout=90s --command -- \
    sh -c 'curl -s -m 5 -o /dev/null -w "default ns -> devops-app: HTTP %{http_code}\n" http://devops-app.app.svc/api/info || echo "default ns -> devops-app: BLOCKED (timeout)"' 2>/dev/null || true
  curl -sk -o /dev/null -w "ingress (traefik) -> devops-app: HTTP %{http_code}\n" "$APP_URL/api/info"
}

demo_vault() {
  log "Vault: secrets injected at runtime, not stored in Kubernetes"
  kubectl -n app get secrets
  POD="$(kubectl -n app get pod -l app.kubernetes.io/component=api -o jsonpath='{.items[0].metadata.name}')"
  kubectl -n app get pod "$POD" -o jsonpath='{range .spec.initContainers[*]}{.name}{"\n"}{end}'
  kubectl -n app get pod "$POD" -o jsonpath='{.metadata.annotations}' | jq 'with_entries(select(.key|startswith("vault.hashicorp.com/agent-inject"))) | keys'
  kubectl -n app exec "$POD" -c app -- sh -c 'ls -l /vault/secrets && cut -d= -f1 /vault/secrets/app.properties'
  curl -fsSk "$APP_URL/api/info" | jq .
  kubectl -n vault exec vault-0 -- vault status | grep -E 'Sealed|Version|Storage'
}

demo_hpa() {
  local duration="${1:-240}"
  log "HPA: CPU load for ${duration}s"
  kubectl -n app get hpa devops-app
  end=$(( $(date +%s) + duration ))
  for w in $(seq 1 12); do
    ( while [ "$(date +%s)" -lt "$end" ]; do curl -sk -o /dev/null --max-time 10 "$APP_URL/api/load?ms=400"; done ) &
  done
  while [ "$(date +%s)" -lt "$end" ]; do
    kubectl -n app get hpa devops-app --no-headers
    sleep 20
  done
  wait
  kubectl -n app get hpa devops-app
  kubectl -n app get pods -l app.kubernetes.io/component=api -o wide
  kubectl -n app describe hpa devops-app | sed -n '/Events/,$p'
}

demo_alerts() {
  local duration="${1:-300}"
  log "Alerts: generating slow responses and 5xx errors for ${duration}s"
  end=$(( $(date +%s) + duration ))
  for w in $(seq 1 4); do
    ( while [ "$(date +%s)" -lt "$end" ]; do
        curl -sk -o /dev/null --max-time 5 "$APP_URL/api/slow?ms=900"
        curl -sk -o /dev/null --max-time 5 "$APP_URL/api/error"
      done ) &
  done
  while [ "$(date +%s)" -lt "$end" ]; do
    curl -sk -u "$MON_AUTH" "$PROM_URL/api/v1/alerts" | jq -r '.data.alerts[] | select(.labels.alertname|startswith("DepositApi")) | "\(.labels.alertname) \(.state)"' | sort -u
    echo "---"
    sleep 30
  done
  wait
  curl -sk -u "$MON_AUTH" "$PROM_URL/api/v1/alerts" | jq -r '.data.alerts[] | select(.labels.alertname|startswith("DepositApi")) | "\(.labels.alertname) \(.state) \(.annotations.summary)"' | sort -u
  curl -sk -u "$MON_AUTH" "https://alertmanager.$BASE_DOMAIN/api/v2/alerts" | jq -r '.[] | select(.labels.alertname|startswith("DepositApi")) | "alertmanager: \(.labels.alertname) \(.status.state)"' | sort -u
}

demo_rollback() {
  log "Automatic rollback: deploying a faulty release through the pipeline"
  helm -n app history devops-app --max 5
  gh workflow run ci-cd.yaml --repo "$REPO" --ref main -f simulate_failure=true
  sleep 10
  RUN_ID="$(gh run list --repo "$REPO" --workflow ci-cd.yaml --limit 1 --json databaseId -q '.[0].databaseId')"
  echo "run: https://github.com/$REPO/actions/runs/$RUN_ID"
  set_env ROLLBACK_RUN_ID "$RUN_ID"
  gh run watch "$RUN_ID" --repo "$REPO" --interval 15 > /dev/null 2>&1 || true
  gh run view "$RUN_ID" --repo "$REPO"
  helm -n app history devops-app --max 6
  curl -fsSk "$APP_URL/api/info" | jq .
  log "Manual rollback with helm"
  PREV="$(helm -n app history devops-app -o json | jq -r '[.[] | select(.status=="superseded")] | last | .revision')"
  helm -n app rollback devops-app "$PREV" --wait --timeout 5m
  helm -n app history devops-app --max 4
}

case "${1:-all}" in
  rbac) demo_rbac ;;
  netpol) demo_netpol ;;
  vault) demo_vault ;;
  hpa) demo_hpa "${2:-240}" ;;
  alerts) demo_alerts "${2:-300}" ;;
  rollback) demo_rollback ;;
  security) demo_rbac; demo_netpol; demo_vault ;;
  all) demo_rbac; demo_netpol; demo_vault; demo_hpa 240; demo_alerts 300; demo_rollback ;;
  *) die "unknown demo: $1" ;;
esac
