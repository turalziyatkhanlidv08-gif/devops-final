#!/usr/bin/env bash
. "$(dirname "$0")/lib.sh"

[ "$ON_OPS" -eq 1 ] || die "phase 6 runs on the ops VM"
require kubectl velero helm curl jq ssh
ensure_dirs
load_env
SCENARIO="${1:-deployment}"
STAMP="$(date +%Y%m%d-%H%M%S)"
APP_URL="https://app.$BASE_DOMAIN"
SSH="ssh -i $SECRETS/id_ed25519 -o StrictHostKeyChecking=accept-new devops@$MASTER_IP"

log "Backup storage location"
velero backup-location get
velero schedule get

log "Seed data before the disaster"
for c in Aysel Murad Leyla; do
  curl -fsSk -X POST -H 'Content-Type: application/json' -d "{\"customer\":\"$c\",\"amount\":250.00,\"currency\":\"AZN\"}" "$APP_URL/api/deposits" > /dev/null
done
BEFORE="$(curl -fsSk "$APP_URL/api/deposits" | jq length)"
echo "deposits before: $BEFORE"

log "Kubernetes backup with Velero (resources + PVC data via kopia)"
velero backup create "app-$STAMP" --include-namespaces app --default-volumes-to-fs-backup --wait
velero backup describe "app-$STAMP" --details | sed -n '1,60p'
velero backup create "vault-$STAMP" --include-namespaces vault --default-volumes-to-fs-backup --wait > /dev/null
velero backup get

log "etcd snapshot on the control plane"
$SSH "sudo mkdir -p /var/backups/etcd && sudo ETCDCTL_API=3 /usr/local/bin/etcdctl --endpoints=https://127.0.0.1:2379 --cacert=/etc/ssl/etcd/ssl/ca.pem --cert=/etc/ssl/etcd/ssl/admin-k8s-master.pem --key=/etc/ssl/etcd/ssl/admin-k8s-master-key.pem snapshot save /var/backups/etcd/etcd-$STAMP.db && sudo chmod 644 /var/backups/etcd/etcd-$STAMP.db"
scp -i "$SECRETS/id_ed25519" -o StrictHostKeyChecking=accept-new "devops@$MASTER_IP:/var/backups/etcd/etcd-$STAMP.db" "$BACKUPS/"
$SSH "sudo rm -f /var/backups/etcd/etcd-$STAMP.db"
ls -lh "$BACKUPS"/etcd-*.db | tail -3

log "Terraform state backup"
sudo -u postgres pg_dump -Fc tfstate > "$BACKUPS/tfstate-$STAMP.dump"
ls -lh "$BACKUPS"/tfstate-*.dump | tail -3

log "Disaster simulation: $SCENARIO"
if [ "$SCENARIO" = "namespace" ]; then
  for a in platform-root app-namespace; do
    kubectl -n argocd patch application "$a" --type merge -p '{"spec":{"syncPolicy":{"automated":null}}}'
  done
  kubectl delete namespace app --wait=true --timeout=5m
else
  kubectl -n app delete deployment devops-app
fi
sleep 5
kubectl -n app get deploy,pods 2>&1 | head -10
CODE="$(curl -sk -o /dev/null -w '%{http_code}' --max-time 10 "$APP_URL/api/info" || true)"
echo "application HTTP status after disaster: $CODE"

log "Restore from backup"
velero restore create "restore-$STAMP" --from-backup "app-$STAMP" --wait
velero restore describe "restore-$STAMP" | sed -n '1,40p'
if [ "$SCENARIO" = "namespace" ]; then
  for a in app-namespace platform-root; do
    kubectl -n argocd patch application "$a" --type merge -p '{"spec":{"syncPolicy":{"automated":{"prune":true,"selfHeal":true}}}}'
  done
fi
kubectl -n app rollout status deployment/devops-app --timeout=10m
kubectl -n app rollout status statefulset/devops-app-postgres --timeout=10m

log "Verification"
for i in $(seq 1 30); do
  CODE="$(curl -sk -o /dev/null -w '%{http_code}' --max-time 5 "$APP_URL/api/info" || true)"
  [ "$CODE" = "200" ] && break
  sleep 5
done
echo "application HTTP status after restore: $CODE"
AFTER="$(curl -fsSk "$APP_URL/api/deposits" | jq length)"
echo "deposits before=$BEFORE after=$AFTER"
[ "$AFTER" -ge "$BEFORE" ] && ok "data survived the disaster" || warn "data mismatch"
kubectl -n app get deploy,sts,pods,pvc
helm -n app history devops-app --max 5
set_env LAST_BACKUP "app-$STAMP"
