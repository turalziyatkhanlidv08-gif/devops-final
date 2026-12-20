#!/usr/bin/env bash
. "$(dirname "$0")/lib.sh"

[ "$ON_OPS" -eq 1 ] || die "phase 2 runs on the ops VM"
require git python3 kubectl ssh
ensure_dirs
load_env

KS="$WORK/kubespray"
INV="$WORK/inventory-devops"

log "Commit Terraform-generated inventory"
git_commit_push "terraform: lima VMs and generated kubespray inventory [skip ci]" kubespray terraform

log "Fetching Kubespray"
if [ ! -d "$KS/.git" ]; then
  git clone -q https://github.com/kubernetes-sigs/kubespray.git "$KS"
fi
git -C "$KS" fetch -q --tags
KS_TAG="${KUBESPRAY_VERSION:-$(git -C "$KS" tag -l 'v2.*' --sort=-v:refname | grep -Ev -- '-(rc|alpha|beta)' | head -1)}"
git -C "$KS" checkout -q "$KS_TAG"
ok "kubespray $KS_TAG"
set_env KUBESPRAY_VERSION "$KS_TAG"

log "Python virtualenv with Ansible"
if [ ! -x "$WORK/venv/bin/ansible-playbook" ] || [ "$(cat "$WORK/venv/.kubespray-tag" 2>/dev/null)" != "$KS_TAG" ]; then
  python3 -m venv "$WORK/venv"
  "$WORK/venv/bin/pip" install -q --upgrade pip
  "$WORK/venv/bin/pip" install -q -r "$KS/requirements.txt"
  echo "$KS_TAG" > "$WORK/venv/.kubespray-tag"
fi
"$WORK/venv/bin/ansible" --version | head -1

log "Preparing inventory"
rm -rf "$INV"
cp -R "$KS/inventory/sample" "$INV"
rm -f "$INV/inventory.ini"
cp "$ROOT/kubespray/inventory/devops/hosts.yaml" "$INV/hosts.yaml"
cp "$ROOT/kubespray/inventory/devops/group_vars/k8s_cluster/zz-lab.yml" "$INV/group_vars/k8s_cluster/zz-lab.yml"
cp "$ROOT/kubespray/inventory/devops/group_vars/all/zz-lab.yml" "$INV/group_vars/all/zz-lab.yml"
cat "$INV/hosts.yaml"

export ANSIBLE_CONFIG="$KS/ansible.cfg"
export ANSIBLE_FORCE_COLOR=1
cd "$KS"

log "Connectivity check"
"$WORK/venv/bin/ansible" -i "$INV/hosts.yaml" all -m ping

log "Running Kubespray cluster.yml (20-40 minutes)"
"$WORK/venv/bin/ansible-playbook" -i "$INV/hosts.yaml" --become cluster.yml

log "Kubeconfig"
install -m 600 "$INV/artifacts/admin.conf" "$KUBECONFIG"
kubectl config view --minify -o jsonpath='{.clusters[0].cluster.server}'
echo
grep -q "KUBECONFIG=" ~/.bashrc || echo "export KUBECONFIG=$KUBECONFIG" >> ~/.bashrc

log "Cluster status"
kubectl get nodes -o wide
kubectl get pods -A -o wide
for i in $(seq 1 12); do kubectl top nodes 2>/dev/null && break; sleep 10; done

log "Next step"
echo "./run.sh 3"
