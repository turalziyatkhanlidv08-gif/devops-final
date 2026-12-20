#!/usr/bin/env bash
. "$(dirname "$0")/lib.sh"

[ "$ON_OPS" -eq 0 ] || die "phase 1 runs on the Mac"
require terraform limactl /usr/bin/python3
ensure_dirs
load_env
export PG_CONN_STR="$(pg_conn)"
chmod +x "$ROOT/terraform/scripts/vm-ip.sh"

cd "$ROOT/terraform"

log "Terraform init (remote state in PostgreSQL on ops VM $OPS_IP)"
terraform init -input=false -upgrade
terraform fmt -check -recursive || terraform fmt -recursive
terraform validate

log "Terraform plan"
terraform plan -input=false -out tfplan

log "Terraform apply (Ubuntu image download and VM boot: 5-10 minutes)"
terraform apply -input=false tfplan
rm -f tfplan

log "Terraform outputs"
terraform output

log "Remote state"
terraform state list
OPS_HOME="$(limactl shell "$OPS_VM" -- sh -c 'echo $HOME')"
limactl shell "$OPS_VM" -- sudo -u postgres psql -d tfstate -c "select name, pg_size_pretty(length(data)::bigint) as size from devops_final.states"
limactl shell "$OPS_VM" -- sudo -u postgres psql -d tfstate -c "select locktype, objid from pg_locks where locktype='advisory'"

MASTER_IP="$(terraform output -raw master_ip)"
PREFIX="${MASTER_IP%.*}"
INGRESS_IP="$PREFIX.240"

log "Choosing lab domain"
if /usr/bin/python3 -c "import socket,sys;sys.exit(0 if socket.gethostbyname('app.$INGRESS_IP.sslip.io')=='$INGRESS_IP' else 1)" 2>/dev/null; then
  BASE_DOMAIN="$INGRESS_IP.sslip.io"
  DNS_MODE="sslip"
else
  BASE_DOMAIN="devops.lab"
  DNS_MODE="hosts"
fi
ok "BASE_DOMAIN=$BASE_DOMAIN ($DNS_MODE)"

set_env MASTER_IP "$MASTER_IP"
set_env SUBNET "$(terraform output -raw subnet)"
set_env INGRESS_IP "$INGRESS_IP"
set_env LB_RANGE "$PREFIX.240-$PREFIX.250"
set_env BASE_DOMAIN "$BASE_DOMAIN"
set_env DNS_MODE "$DNS_MODE"
set_env NFS_SERVER "$OPS_IP"
set_env NFS_PATH "/srv/nfs/k8s"
set_env S3_HOST "$OPS_IP"
cat "$LAB_ENV"
limactl copy "$LAB_ENV" "$OPS_VM:$OPS_HOME/.devops-final/lab.env"

log "Virtual machines"
limactl list

log "Connectivity from ops VM to the nodes"
limactl shell "$OPS_VM" -- bash -c '
for ip in $(grep ansible_host /work/devops-final/kubespray/inventory/devops/hosts.yaml | awk "{print \$2}"); do
  ssh -i ~/.devops-final/secrets/id_ed25519 -o StrictHostKeyChecking=accept-new -o ConnectTimeout=10 devops@$ip "echo \$(hostname) \$(hostname -I | tr \" \" \"\n\" | grep 192.168.64) ok; showmount -e '"$OPS_IP"' | tail -1"
done'

log "Next step"
echo "./run.sh 2"
