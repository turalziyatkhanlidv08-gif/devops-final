#!/usr/bin/env bash
set -uo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"
export PATH="$HOME/.local/bin:$PATH"
phase="${1:-}"
[ -n "$phase" ] || { echo "usage: ./run.sh <0|github|1|2|3|4|5|6|demo|evidence|shell> [args]"; exit 1; }
shift

where="ops"
case "$phase" in
  0) script="00-host.sh"; where="mac" ;;
  github) script="ops/github.sh" ;;
  1) script="01-infra.sh"; where="mac" ;;
  2) script="02-kubernetes.sh" ;;
  3) script="03-platform.sh" ;;
  4) script="04-vault.sh" ;;
  5) script="05-cicd.sh" ;;
  6) script="06-backup-dr.sh" ;;
  demo) script="07-demo.sh" ;;
  evidence) script="08-evidence.sh" ;;
  reset) script="99-reset.sh"; where="mac" ;;
  shell) exec limactl shell --workdir /work/devops-final ops ;;
  *) echo "unknown phase: $phase"; exit 1 ;;
esac

if [ "$phase" = "github" ]; then
  exec limactl shell --workdir /work/devops-final ops -- bash "scripts/$script" "$@"
fi

mkdir -p "$ROOT/logs"
stamp="$(date +%Y%m%d-%H%M%S)"
logfile="$ROOT/logs/phase-$phase-$stamp.log"
ln -sf "phase-$phase-$stamp.log" "$ROOT/logs/phase-$phase-latest.log"

if [ "$where" = "mac" ]; then
  bash "$ROOT/scripts/$script" "$@" 2>&1 | tee "$logfile"
  status=${PIPESTATUS[0]}
else
  limactl shell --workdir /work/devops-final ops -- bash "scripts/$script" "$@" 2>&1 | tee "$logfile"
  status=${PIPESTATUS[0]}
fi

echo "exit=$status" >> "$logfile"
if [ "$status" -eq 0 ]; then
  printf '\n\033[1;32mPhase %s finished successfully.\033[0m\n' "$phase"
else
  printf '\n\033[1;31mPhase %s failed (exit %s). Log: logs/%s\033[0m\n' "$phase" "$status" "$(basename "$logfile")"
fi
exit "$status"
