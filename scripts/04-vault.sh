#!/usr/bin/env bash
. "$(dirname "$0")/lib.sh"

[ "$ON_OPS" -eq 1 ] || die "phase 4 runs on the ops VM"
require kubectl jq openssl
ensure_dirs
load_env

V="kubectl -n vault exec -i vault-0 -- "

log "Waiting for vault-0 pod"
wait_for "vault-0 container running" 900 sh -c "kubectl -n vault get pod vault-0 -o jsonpath='{.status.containerStatuses[0].started}' | grep -q true"

status_json() {
  $V vault status -format=json 2>/dev/null || true
}

log "Initialize"
if [ "$(status_json | jq -r .initialized)" != "true" ]; then
  umask 077
  $V vault operator init -key-shares=3 -key-threshold=2 -format=json > "$SECRETS/vault-init.json"
  umask 022
  ok "Vault initialized: 3 unseal key shares, threshold 2, stored in $SECRETS/vault-init.json"
else
  ok "Vault already initialized"
fi
[ -s "$SECRETS/vault-init.json" ] || die "missing $SECRETS/vault-init.json"

log "Unseal"
if [ "$(status_json | jq -r .sealed)" = "true" ]; then
  for i in 0 1; do
    KEY="$(jq -r ".unseal_keys_b64[$i]" "$SECRETS/vault-init.json")"
    $V vault operator unseal "$KEY" > /dev/null
  done
fi
status_json | jq '{initialized, sealed, version, storage_type, t, n}'

log "Login with root token for initial configuration"
jq -r .root_token "$SECRETS/vault-init.json" | $V vault login -no-print -

DB_PASS="$(gen_secret app_db_password 20)"
API_KEY="$(gen_secret app_api_key 24)"

log "Configure secrets engine, audit, Kubernetes auth, policies and roles"
$V sh -s <<EOF
set -e
vault secrets list -format=json | grep -q '"secret/"' || vault secrets enable -path=secret -version=2 kv
vault audit list -format=json 2>/dev/null | grep -q '"file/"' || vault audit enable file file_path=/vault/audit/vault-audit.log
vault auth list -format=json | grep -q '"kubernetes/"' || vault auth enable kubernetes
vault write auth/kubernetes/config kubernetes_host="https://kubernetes.default.svc:443" > /dev/null
vault policy write app-read - <<'POLICY'
path "secret/data/app/config" {
  capabilities = ["read"]
}
POLICY
vault policy write ci-readonly - <<'POLICY'
path "secret/metadata/app/*" {
  capabilities = ["list", "read"]
}
POLICY
vault write auth/kubernetes/role/devops-app \
  bound_service_account_names=devops-app \
  bound_service_account_namespaces=app \
  policies=app-read \
  audience=vault \
  ttl=1h max_ttl=4h > /dev/null
if ! vault kv get secret/app/config > /dev/null 2>&1; then
  vault kv put secret/app/config db_password="$DB_PASS" api_key="$API_KEY" > /dev/null
fi
vault kv metadata put -max-versions=5 secret/app/config
EOF

log "Verification"
$V vault secrets list
$V vault auth list
$V vault audit list
$V vault policy read app-read
$V vault read auth/kubernetes/role/devops-app
$V vault kv metadata get secret/app/config | head -20
ok "secret values are not printed; only metadata is shown"

log "Least privilege check: app policy cannot write"
$V sh -s <<'EOF'
T=$(vault token create -policy=app-read -ttl=5m -field=token)
VAULT_TOKEN=$T vault kv get -format=json secret/app/config > /dev/null && echo "app-read: read allowed"
VAULT_TOKEN=$T vault kv put secret/app/config hacked=true > /dev/null 2>&1 && echo "app-read: write ALLOWED (unexpected)" || echo "app-read: write denied (expected)"
VAULT_TOKEN=$T vault kv get secret/other > /dev/null 2>&1 && echo "app-read: other path ALLOWED (unexpected)" || echo "app-read: other path denied (expected)"
vault token revoke "$T" > /dev/null
EOF

log "Remove root token from the pod's token helper"
$V rm -f /home/vault/.vault-token || true
kubectl -n argocd get application vault -o custom-columns=NAME:.metadata.name,SYNC:.status.sync.status,HEALTH:.status.health.status
