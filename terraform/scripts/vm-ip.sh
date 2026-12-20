#!/usr/bin/env bash
set -euo pipefail

eval "$(/usr/bin/python3 -c 'import json,sys;q=json.load(sys.stdin);print("NAME=%s CLUSTER_PREFIX=%s" % (q["name"], q["cluster_prefix"]))')"

status="$(limactl list --format '{{.Status}}' "$NAME" 2>/dev/null || true)"
if [ "$status" != "Running" ]; then
  limactl start --tty=false "$NAME" > /dev/null 2>&1
fi

cluster=""
host=""
for _ in $(seq 1 30); do
  addrs="$(limactl shell "$NAME" -- ip -4 -o addr show 2>/dev/null || true)"
  cluster="$(echo "$addrs" | awk '{print $4}' | cut -d/ -f1 | grep "^$CLUSTER_PREFIX" | head -1 || true)"
  host="$(echo "$addrs" | awk '$2 ~ /^lima/ {print $4}' | cut -d/ -f1 | grep -v "^$CLUSTER_PREFIX" | head -1 || true)"
  [ -n "$cluster" ] && [ -n "$host" ] && break
  sleep 2
done
[ -n "$cluster" ] || { echo "no cluster address for $NAME" >&2; exit 1; }

printf '{"cluster_ip":"%s","host_ip":"%s"}\n' "$cluster" "$host"
