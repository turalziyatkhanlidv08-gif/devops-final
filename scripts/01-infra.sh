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

MASTER_IP="$(terraform output -raw master_ip)"
INGRESS_NODE="k8s-worker1"
INGRESS_NODE_IP="$(terraform output -json node_ips | /usr/bin/python3 -c "import json,sys;print(json.load(sys.stdin)['$INGRESS_NODE'])")"
INGRESS_HOST_IP="$(terraform output -json host_ips | /usr/bin/python3 -c "import json,sys;print(json.load(sys.stdin)['$INGRESS_NODE'])")"
CPREFIX="${MASTER_IP%.*}"

log "Choosing lab domain"
if /usr/bin/python3 -c "import socket,sys;sys.exit(0 if socket.gethostbyname('app.$INGRESS_HOST_IP.sslip.io')=='$INGRESS_HOST_IP' else 1)" 2>/dev/null; then
  BASE_DOMAIN="$INGRESS_HOST_IP.sslip.io"
else
  BASE_DOMAIN="devops.lab"
fi
ok "BASE_DOMAIN=$BASE_DOMAIN (Mac -> $INGRESS_NODE $INGRESS_HOST_IP:443, VMs -> $INGRESS_NODE_IP:443)"

set_env MASTER_IP "$MASTER_IP"
set_env SUBNET "$(terraform output -raw subnet)"
set_env INGRESS_NODE "$INGRESS_NODE"
set_env INGRESS_NODE_IP "$INGRESS_NODE_IP"
set_env INGRESS_HOST_IP "$INGRESS_HOST_IP"
set_env INGRESS_IP "$CPREFIX.240"
set_env LB_RANGE "$CPREFIX.240-$CPREFIX.250"
set_env BASE_DOMAIN "$BASE_DOMAIN"
set_env NFS_SERVER "$OPS_CLUSTER_IP"
set_env NFS_PATH "/srv/nfs/k8s"
set_env S3_HOST "$OPS_CLUSTER_IP"
cat "$LAB_ENV"
limactl copy "$LAB_ENV" "$OPS_VM:$OPS_HOME/.devops-final/lab.env"

log "Virtual machines"
limactl list

log "Connectivity from ops VM to the nodes"
limactl shell "$OPS_VM" -- bash -c '
for ip in $(grep ansible_host /work/devops-final/kubespray/inventory/devops/hosts.yaml | awk "{print \$2}"); do
  ssh -i ~/.devops-final/secrets/id_ed25519 -o StrictHostKeyChecking=accept-new -o ConnectTimeout=10 devops@$ip "echo \$(hostname) \$(hostname -I | tr \" \" \"\n\" | grep 192.168.104) ok; showmount -e '"$OPS_CLUSTER_IP"' | tail -1"
done'

log "Next step"
echo "./run.sh 2"
