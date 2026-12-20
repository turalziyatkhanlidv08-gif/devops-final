#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
STATE_DIR="$HOME/.devops-final"
SECRETS="$STATE_DIR/secrets"
WORK="$STATE_DIR/work"
BACKUPS="$STATE_DIR/backups"
LAB_ENV="$STATE_DIR/lab.env"
REPO_NAME="devops-final"
OPS_VM="ops"
export KUBECONFIG="$STATE_DIR/kubeconfig"
export PATH="$HOME/.local/bin:$PATH"

if [ "$(uname -s)" = "Linux" ]; then
  ON_OPS=1
  export REQUESTS_CA_BUNDLE=/etc/ssl/certs/ca-certificates.crt
  export PIP_CERT=/etc/ssl/certs/ca-certificates.crt
  export SSL_CERT_FILE=/etc/ssl/certs/ca-certificates.crt
  export NODE_EXTRA_CA_CERTS=/etc/ssl/certs/ca-certificates.crt
else
  ON_OPS=0
fi

log() { printf '\n\033[1;34m==> %s\033[0m\n' "$*"; }
ok() { printf '\033[1;32m[ok]\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33m[warn]\033[0m %s\n' "$*"; }
die() { printf '\033[1;31m[error]\033[0m %s\n' "$*" >&2; exit 1; }

require() {
  local missing=""
  for c in "$@"; do
    command -v "$c" > /dev/null 2>&1 || missing="$missing $c"
  done
  [ -z "$missing" ] || die "missing commands:$missing"
}

ensure_dirs() {
  mkdir -p "$STATE_DIR" "$WORK" "$BACKUPS"
  mkdir -p "$SECRETS"
  chmod 700 "$SECRETS"
}

gen_secret() {
  local name="$1" len="${2:-24}"
  if [ ! -s "$SECRETS/$name" ]; then
    (umask 077 && openssl rand -hex "$len" | tr -d '\n' > "$SECRETS/$name")
  fi
  cat "$SECRETS/$name"
}

load_env() {
  [ -f "$LAB_ENV" ] || die "$LAB_ENV not found, run the previous phase first"
  set -a
  . "$LAB_ENV"
  set +a
}

set_env() {
  local key="$1" value="$2"
  touch "$LAB_ENV"
  grep -v "^$key=" "$LAB_ENV" > "$LAB_ENV.tmp" || true
  echo "$key=$value" >> "$LAB_ENV.tmp"
  mv "$LAB_ENV.tmp" "$LAB_ENV"
}

ops_shell() {
  limactl shell --workdir /work/devops-final "$OPS_VM" -- "$@"
}

CLUSTER_PREFIX="192.168.104."

lima_addrs() {
  limactl shell "$1" -- ip -4 -o addr show 2>/dev/null | awk '$2 != "lo" {print $2, $4}' | sed 's#/[0-9]*$##' || true
}

ops_ip() {
  local a i
  for i in $(seq 1 30); do
    a="$(lima_addrs "$OPS_VM" | awk '$1 ~ /^lima/ {print $2}' | grep -v "^$CLUSTER_PREFIX" | head -1 || true)"
    [ -n "$a" ] && { echo "$a"; return 0; }
    sleep 3
  done
  return 0
}

ops_cluster_ip() {
  local a i
  for i in $(seq 1 30); do
    a="$(lima_addrs "$OPS_VM" | awk '{print $2}' | grep "^$CLUSTER_PREFIX" | head -1 || true)"
    [ -n "$a" ] && { echo "$a"; return 0; }
    sleep 3
  done
  return 0
}

pg_conn() {
  printf 'postgres://tf_backend:%s@%s:5432/tfstate?sslmode=disable' "$(cat "$SECRETS/pg_password")" "$OPS_IP"
}

github_owner() {
  gh api user -q .login
}

repo_ssh_url() {
  printf 'git@github.com:%s/%s.git' "$(github_owner)" "$REPO_NAME"
}

wait_for() {
  local desc="$1" timeout="$2"
  shift 2
  local start
  start=$(date +%s)
  until "$@" > /dev/null 2>&1; do
    if [ $(( $(date +%s) - start )) -gt "$timeout" ]; then
      die "timeout waiting for: $desc"
    fi
    sleep 10
  done
  ok "$desc"
}

git_commit_push() {
  local msg="$1"
  shift
  cd "$ROOT"
  git add "$@"
  if git diff --cached --quiet; then
    ok "nothing to commit"
  else
    git commit -q -m "$msg"
    git push -q origin main
    ok "pushed: $msg"
  fi
}
