#!/usr/bin/env bash
. "$(dirname "$0")/lib.sh"

[ "$ON_OPS" -eq 1 ] || die "evidence collection runs on the ops VM"
require kubectl helm velero gh jq python3
ensure_dirs
load_env
EV="$ROOT/docs/evidence"
SHOTS="$ROOT/docs/screenshots"
mkdir -p "$EV" "$SHOTS"
REPO="$(github_owner)/$REPO_NAME"

capture() {
  local name="$1"
  shift
  {
    echo "\$ $*"
    "$@" 2>&1 || true
  } > "$EV/$name.txt"
  echo "saved $EV/$name.txt"
}

if [ "${1:-}" != "screenshots" ]; then
  log "Text evidence"
  capture nodes kubectl get nodes -o wide
  capture pods-all kubectl get pods -A -o wide
  capture top-nodes kubectl top nodes
  capture argocd-apps kubectl -n argocd get applications -o custom-columns=NAME:.metadata.name,SYNC:.status.sync.status,HEALTH:.status.health.status,REVISION:.status.sync.revision
  capture helm-releases helm list -A
  capture helm-history helm -n app history devops-app
  capture app-resources kubectl -n app get deploy,sts,hpa,pdb,svc,ingress,pvc,networkpolicy,resourcequota,limitrange
  capture hpa kubectl -n app describe hpa devops-app
  capture storage kubectl get storageclass,pv
  capture ingress-all kubectl get ingress -A
  capture lb-service kubectl -n traefik get svc traefik -o wide
  capture certificates kubectl get certificates -A
  capture velero-backups velero backup get
  capture velero-restores velero restore get
  capture velero-schedules velero schedule get
  capture velero-bsl velero backup-location get
  capture vault-status kubectl -n vault exec vault-0 -- vault status
  capture rbac-ci-deployer kubectl auth can-i --list -n app --as=system:serviceaccount:app:ci-deployer
  capture rbac-developers kubectl auth can-i --list -n app --as=dev-user --as-group=app-developers
  capture prometheus-rules kubectl -n monitoring get prometheusrule devops-app-alerts -o yaml
  capture elastic kubectl -n logging get elasticsearch,kibana,logstash,beat
  capture gh-runs gh run list --repo "$REPO" --workflow ci-cd.yaml --limit 15
  capture gh-runner gh api "repos/$REPO/actions/runners" -q '.runners[] | "\(.name) \(.status) \(.os) labels=\([.labels[].name] | join(","))"'
  [ -n "${LAST_RUN_ID:-}" ] && capture gh-run-success gh run view "$LAST_RUN_ID" --repo "$REPO"
  [ -n "${ROLLBACK_RUN_ID:-}" ] && capture gh-run-rollback gh run view "$ROLLBACK_RUN_ID" --repo "$REPO"
  capture cluster-version kubectl version
  cp "$WORK/chart-versions.txt" "$EV/chart-versions.txt" 2>/dev/null || true
fi

log "Browser screenshots (headless Chromium on ops VM)"
if [ ! -x "$WORK/pwvenv/bin/playwright" ]; then
  python3 -m venv "$WORK/pwvenv"
  "$WORK/pwvenv/bin/pip" install -q playwright
  sudo "$WORK/pwvenv/bin/playwright" install-deps chromium > /dev/null
  "$WORK/pwvenv/bin/playwright" install chromium > /dev/null
fi
[ "${1:-}" = "screenshots" ] && shift
BASE_DOMAIN="$BASE_DOMAIN" SECRETS="$SECRETS" "$WORK/pwvenv/bin/python" "$ROOT/scripts/evidence.py" "$SHOTS" "$@"
ls -1 "$SHOTS"
