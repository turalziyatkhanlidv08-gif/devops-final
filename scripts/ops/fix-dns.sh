#!/usr/bin/env bash
set -u
KEY="$HOME/.devops-final/secrets/id_ed25519"
INV=/work/devops-final/kubespray/inventory/devops/hosts.yaml
CLUSTER_PREFIX="192.168.104."

probe() {
  local start end
  start=$(date +%s%N)
  if dig +time=2 +tries=1 +short "@$1" github.com A 2>/dev/null | grep -qE '^[0-9.]+$'; then
    end=$(date +%s%N)
    echo $(( (end - start) / 1000000 ))
  else
    echo fail
  fi
}

echo "--- DNS servers seen from ops"
CLUSTER_DNS="${CLUSTER_PREFIX}2"
HOST_DNS="$(ip -4 route | awk '/^default/ && $5 ~ /^lima/ {print $3}' | head -1)"
C="$(probe "$CLUSTER_DNS")"
H="$(probe "$HOST_DNS")"
echo "eth0 (user-v2) $CLUSTER_DNS: $C ms"
echo "lima1 (vzNAT)  $HOST_DNS: $H ms"
if [ "$C" != "fail" ]; then
  DROP_DNS="lima1"
else
  DROP_DNS="eth0"
fi
echo "keeping DNS on the other link, disabling DNS on: $DROP_DNS"

read -r -d '' FIX <<EOF
set -e
DROP="$DROP_DNS"
H="\$(hostname)"
IP="\$(ip -4 -o addr show | awk '{print \$4}' | cut -d/ -f1 | grep '^$CLUSTER_PREFIX' | head -1)"
sed -i "/[[:space:]]\$H\$/d" /etc/hosts
echo "\$IP \$H" >> /etc/hosts
mkdir -p /etc/systemd/resolved.conf.d
printf '[Resolve]\nMulticastDNS=no\nLLMNR=no\n' > /etc/systemd/resolved.conf.d/90-lab.conf
for f in /run/systemd/network/*-\$DROP.network; do
  [ -e "\$f" ] || continue
  d="/etc/systemd/network/\$(basename "\$f").d"
  mkdir -p "\$d"
  printf '[Network]\nMulticastDNS=no\nLLMNR=no\nDNSDefaultRoute=no\n\n[DHCPv4]\nUseDNS=false\n\n[IPv6AcceptRA]\nUseDNS=false\n' > "\$d/90-lab.conf"
done
networkctl reload || true
resolvectl dns "\$DROP" "" || true
resolvectl mdns "\$DROP" no || true
systemctl restart systemd-resolved
EOF

echo "--- fixing ops"
echo "$FIX" | sudo bash
echo "--- fixing nodes"
for ip in $(grep ansible_host "$INV" | awk '{print $2}'); do
  echo "$FIX" | ssh -i "$KEY" -o StrictHostKeyChecking=accept-new devops@"$ip" sudo bash && echo "$ip fixed"
done

echo "--- verification"
for ip in $(grep ansible_host "$INV" | awk '{print $2}'); do
  ssh -i "$KEY" devops@"$ip" 'S=$(date +%s%N); sudo true; E=$(date +%s%N); S2=$(date +%s%N); getent hosts github.com > /dev/null; E2=$(date +%s%N); echo "$(hostname): sudo $(( (E-S)/1000000 ))ms, dns $(( (E2-S2)/1000000 ))ms"'
done
S=$(date +%s%N); getent hosts github.com > /dev/null; E=$(date +%s%N); echo "ops: dns $(( (E-S)/1000000 ))ms"
