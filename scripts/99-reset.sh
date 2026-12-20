#!/usr/bin/env bash
. "$(dirname "$0")/lib.sh"

[ "$ON_OPS" -eq 0 ] || die "reset runs on the Mac"
require terraform limactl
load_env
export PG_CONN_STR="$(pg_conn)"

log "Terraform destroy (Kubernetes VMs)"
cd "$ROOT/terraform"
terraform init -input=false > /dev/null
terraform destroy -input=false -auto-approve

log "Delete ops VM"
limactl delete --force "$OPS_VM" || true
rm -f "$LAB_ENV"
limactl list
ok "lab removed; secrets kept in $SECRETS"
