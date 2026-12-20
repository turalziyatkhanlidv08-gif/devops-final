#!/usr/bin/env bash
. "$(dirname "$0")/lib.sh"

[ "$ON_OPS" -eq 0 ] || die "phase 0 runs on the Mac"
require curl /usr/bin/python3 limactl ssh-keygen unzip openssl
ensure_dirs
mkdir -p "$HOME/.local/bin" "$HOME/.local/tmp"

log "Host"
echo "macOS $(sw_vers -productVersion) $(uname -m), cpus $(sysctl -n hw.ncpu), memory $(( $(sysctl -n hw.memsize) / 1024 / 1024 / 1024 )) GB"
limactl --version

log "Terraform CLI (user-local install, no admin rights needed)"
if ! command -v terraform > /dev/null 2>&1; then
  TV="$(curl -fsSL https://checkpoint-api.hashicorp.com/v1/check/terraform | /usr/bin/python3 -c 'import json,sys;print(json.load(sys.stdin)["current_version"])')"
  curl -fsSL -o "$HOME/.local/tmp/terraform.zip" "https://releases.hashicorp.com/terraform/$TV/terraform_${TV}_darwin_arm64.zip"
  unzip -o -q "$HOME/.local/tmp/terraform.zip" terraform -d "$HOME/.local/bin"
  chmod 755 "$HOME/.local/bin/terraform"
fi
terraform version | head -1

log "Secrets"
if [ ! -f "$SECRETS/id_ed25519" ]; then
  ssh-keygen -q -t ed25519 -f "$SECRETS/id_ed25519" -N "" -C "devops-final-lab"
fi
chmod 600 "$SECRETS/id_ed25519"
gen_secret pg_password 24 > /dev/null
VELERO_KEY="$(gen_secret s3_velero_access_key 10)"
VELERO_SECRET="$(gen_secret s3_velero_secret_key 20)"
ADMIN_KEY="$(gen_secret s3_admin_access_key 10)"
ADMIN_SECRET="$(gen_secret s3_admin_secret_key 20)"
(umask 077 && cat > "$SECRETS/s3.json" <<EOF
{
  "identities": [
    {
      "name": "admin",
      "credentials": [{"accessKey": "$ADMIN_KEY", "secretKey": "$ADMIN_SECRET"}],
      "actions": ["Admin", "Read", "Write", "List", "Tagging"]
    },
    {
      "name": "velero",
      "credentials": [{"accessKey": "$VELERO_KEY", "secretKey": "$VELERO_SECRET"}],
      "actions": ["Read:velero", "Write:velero", "List:velero", "Tagging:velero"]
    }
  ]
}
EOF
)
ls -l "$SECRETS" | awk 'NR>1{print $1, $NF}'

log "Corporate root certificates from the macOS System keychain"
security find-certificate -a -p /Library/Keychains/System.keychain > "$STATE_DIR/corp-ca.pem" 2>/dev/null || true
security find-certificate -a -p "$HOME/Library/Keychains/login.keychain-db" >> "$STATE_DIR/corp-ca.pem" 2>/dev/null || true
echo "certificates exported: $(grep -c 'BEGIN CERTIFICATE' "$STATE_DIR/corp-ca.pem")"
security find-certificate -a /Library/Keychains/System.keychain 2>/dev/null | awk -F'"' '/"labl"/{print "  " $4}' | head -20

log "ops VM (bastion: Terraform state DB, NFS, S3, Ansible, CI runner)"
if ! limactl list --quiet | grep -qx "$OPS_VM"; then
  limactl create --tty=false --name="$OPS_VM" "$ROOT/bootstrap/ops-lima.yaml"
fi
limactl start --tty=false "$OPS_VM"
OPS_USER="$(limactl shell "$OPS_VM" -- id -un)"
OPS_HOME="$(limactl shell "$OPS_VM" -- sh -c 'echo $HOME')"
OPS_IP="$(ops_ip)"
OPS_CLUSTER_IP="$(ops_cluster_ip)"
limactl shell "$OPS_VM" -- ip -4 -br addr
[ -n "$OPS_IP" ] || die "ops VM has no vzNAT address"
[ -n "$OPS_CLUSTER_IP" ] || die "ops VM has no user-v2 address"
ok "ops VM user=$OPS_USER host-ip=$OPS_IP cluster-ip=$OPS_CLUSTER_IP"

log "Copy secrets into ops VM"
limactl shell "$OPS_VM" -- bash -c 'mkdir -p ~/.devops-final/secrets && chmod 700 ~/.devops-final/secrets'
for f in id_ed25519 id_ed25519.pub s3.json s3_velero_access_key s3_velero_secret_key s3_admin_access_key s3_admin_secret_key; do
  limactl copy "$SECRETS/$f" "$OPS_VM:$OPS_HOME/.devops-final/secrets/$f"
done
limactl copy "$SECRETS/pg_password" "$OPS_VM:$OPS_HOME/.devops-final/pg_password.tmp"
limactl copy "$STATE_DIR/corp-ca.pem" "$OPS_VM:$OPS_HOME/.devops-final/corp-ca.pem"
limactl shell "$OPS_VM" -- bash -c 'chmod 600 ~/.devops-final/secrets/* ~/.devops-final/pg_password.tmp'

log "Provision ops VM"
limactl shell "$OPS_VM" -- sudo OPS_USER="$OPS_USER" OPS_HOME="$OPS_HOME" CORP_CA="$OPS_HOME/.devops-final/corp-ca.pem" PG_PASSWORD_FILE="$OPS_HOME/.devops-final/pg_password.tmp" bash /work/devops-final/scripts/ops/provision.sh

log "Start S3 service and create the velero bucket"
limactl shell "$OPS_VM" -- sudo systemctl enable --now seaweedfs
for i in $(seq 1 30); do
  limactl shell "$OPS_VM" -- curl -s -o /dev/null "http://$OPS_CLUSTER_IP:8333" && break
  sleep 3
done
sleep 5
limactl shell "$OPS_VM" -- bash -c "echo 's3.bucket.create -name velero' | weed shell -master=$OPS_CLUSTER_IP:9333 2>&1 | tail -2; echo 's3.bucket.list' | weed shell -master=$OPS_CLUSTER_IP:9333 2>&1 | tail -3" || warn "bucket creation will be retried in phase 3"

log "Lab environment"
set_env OPS_IP "$OPS_IP"
set_env OPS_USER "$OPS_USER"
set_env OPS_CLUSTER_IP "$OPS_CLUSTER_IP"
set_env HOST_GW "$(echo "$OPS_IP" | awk -F. '{print $1"."$2"."$3".1"}')"
cat "$LAB_ENV"
limactl copy "$LAB_ENV" "$OPS_VM:$OPS_HOME/.devops-final/lab.env"

log "Terraform backend reachable from the Mac"
/usr/bin/python3 - "$OPS_IP" <<'EOF'
import socket, sys
s = socket.create_connection((sys.argv[1], 5432), timeout=5)
print("postgres", sys.argv[1] + ":5432", "reachable")
s.close()
EOF

log "DNS check for wildcard domains"
/usr/bin/python3 - <<'EOF'
import socket
try:
    print("sslip.io ->", socket.gethostbyname("app.192.168.64.240.sslip.io"))
except Exception as e:
    print("sslip.io not resolvable:", e)
EOF
limactl shell "$OPS_VM" -- bash -c 'getent hosts app.192.168.64.240.sslip.io || echo "sslip.io not resolvable inside VM"'

log "Next step"
echo "./run.sh github"
