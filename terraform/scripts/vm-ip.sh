#!/usr/bin/env bash
set -euo pipefail

eval "$(/usr/bin/python3 -c 'import json,sys;q=json.load(sys.stdin);print("NAME=%s IFACE=%s" % (q["name"], q["iface"]))')"

status="$(limactl list --format '{{.Status}}' "$NAME" 2>/dev/null || true)"
if [ "$status" != "Running" ]; then
  limactl start --tty=false "$NAME" > /dev/null 2>&1
fi

ip=""
for _ in $(seq 1 30); do
  ip="$(limactl shell "$NAME" -- ip -4 -o addr show "$IFACE" 2>/dev/null | awk '{print $4}' | cut -d/ -f1 | head -1)"
  [ -n "$ip" ] && break
  sleep 2
done
[ -n "$ip" ] || { echo "no IPv4 address on $IFACE for $NAME" >&2; exit 1; }

printf '{"ip":"%s"}\n' "$ip"
