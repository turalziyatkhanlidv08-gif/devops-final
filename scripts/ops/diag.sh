#!/usr/bin/env bash
set -u
KEY="$HOME/.devops-final/secrets/id_ed25519"
INV=/work/devops-final/kubespray/inventory/devops/hosts.yaml
IP="$(grep ansible_host "$INV" | head -1 | awk '{print $2}')"
SSH="ssh -i $KEY -o StrictHostKeyChecking=accept-new -o ControlMaster=no devops@$IP"

echo "--- target $IP"
echo "--- time ssh true"
/usr/bin/time -f "%e s" $SSH true
echo "--- time ssh sudo true"
/usr/bin/time -f "%e s" $SSH sudo true
echo "--- time ssh -o GSSAPIAuthentication=no true"
/usr/bin/time -f "%e s" $SSH -o GSSAPIAuthentication=no true
echo "--- node hostname / hosts / resolv"
$SSH 'hostname; cat /etc/hosts; echo; cat /etc/resolv.conf; resolvectl status 2>/dev/null | head -30'
echo "--- node DNS timing"
$SSH 'time getent hosts $(hostname); time getent hosts github.com; time getent hosts 192.168.104.1'
echo "--- sshd UseDNS"
$SSH 'sudo sshd -T 2>/dev/null | grep -iE "usedns|gssapi"'
echo "--- ops resolv"
cat /etc/resolv.conf
time getent hosts "$IP"
echo "--- ansible ssh args"
grep -E "ssh_args|pipelining|control_path" "$HOME/.devops-final/work/kubespray/ansible.cfg"
