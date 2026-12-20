#!/usr/bin/env bash
set -euo pipefail

[ "$(id -u)" -eq 0 ] || { echo "run as root"; exit 1; }

OPS_USER="${OPS_USER:?}"
OPS_HOME="${OPS_HOME:?}"
PG_PASSWORD_FILE="${PG_PASSWORD_FILE:?}"
CLUSTER_PREFIX="${CLUSTER_PREFIX:-192.168.104.}"
ADDRS="$(ip -4 -o addr show | awk '$2 != "lo" {print $2, $4}')"
CLUSTER_CIDR="$(echo "$ADDRS" | awk '{print $2}' | grep "^$CLUSTER_PREFIX" | head -1)"
HOST_CIDR="$(echo "$ADDRS" | awk '$1 ~ /^lima/ {print $2}' | grep -v "^$CLUSTER_PREFIX" | head -1)"
[ -n "$CLUSTER_CIDR" ] && [ -n "$HOST_CIDR" ] || { echo "missing lima network addresses: $ADDRS"; exit 1; }
OPS_IP="${HOST_CIDR%/*}"
OPS_CLUSTER_IP="${CLUSTER_CIDR%/*}"
SUBNET="$(python3 -c "import ipaddress;print(ipaddress.ip_interface('$CLUSTER_CIDR').network)")"
HOST_GW="$(echo "$OPS_IP" | awk -F. '{print $1"."$2"."$3".1"}')"
BIN=/usr/local/bin
ARCH=arm64
export DEBIAN_FRONTEND=noninteractive

log() { printf '\n==> %s\n' "$*"; }

log "Corporate root CA certificates"
CORP_CA="${CORP_CA:-}"
if [ -n "$CORP_CA" ] && [ -s "$CORP_CA" ]; then
  mkdir -p /usr/local/share/ca-certificates/corp
  rm -f /usr/local/share/ca-certificates/corp/*.crt
  awk 'BEGIN{n=0} /BEGIN CERTIFICATE/{n++} n>0{print > ("/usr/local/share/ca-certificates/corp/corp-" n ".crt")}' "$CORP_CA"
  update-ca-certificates > /dev/null
  ls /usr/local/share/ca-certificates/corp | wc -l | xargs echo "installed corporate certificates:"
fi
for kv in REQUESTS_CA_BUNDLE PIP_CERT SSL_CERT_FILE NODE_EXTRA_CA_CERTS; do
  grep -q "^$kv=" /etc/environment || echo "$kv=/etc/ssl/certs/ca-certificates.crt" >> /etc/environment
done

gh_latest() {
  curl -fsSL "https://api.github.com/repos/$1/releases/latest" | jq -r .tag_name
}

log "Packages"
apt-get update -q
apt-get install -y -q postgresql nfs-kernel-server git jq curl unzip ca-certificates gnupg openssh-client python3-venv python3-pip rsync bash-completion dnsutils netcat-openbsd

log "kubectl"
if ! command -v kubectl > /dev/null; then
  KV="$(curl -fsSL https://dl.k8s.io/release/stable.txt)"
  curl -fsSL -o "$BIN/kubectl" "https://dl.k8s.io/release/$KV/bin/linux/$ARCH/kubectl"
  chmod 755 "$BIN/kubectl"
fi
kubectl version --client | head -1

log "helm"
if ! command -v helm > /dev/null; then
  HV="$(gh_latest helm/helm)"
  curl -fsSL "https://get.helm.sh/helm-$HV-linux-$ARCH.tar.gz" | tar -xz -C /tmp
  install -m 755 "/tmp/linux-$ARCH/helm" "$BIN/helm"
fi
helm version --short

log "GitHub CLI"
if ! command -v gh > /dev/null; then
  GV="$(gh_latest cli/cli)"
  curl -fsSL "https://github.com/cli/cli/releases/download/$GV/gh_${GV#v}_linux_$ARCH.tar.gz" | tar -xz -C /tmp
  install -m 755 "/tmp/gh_${GV#v}_linux_$ARCH/bin/gh" "$BIN/gh"
fi
gh --version | head -1

log "yq"
if ! command -v yq > /dev/null; then
  curl -fsSL -o "$BIN/yq" "https://github.com/mikefarah/yq/releases/latest/download/yq_linux_$ARCH"
  chmod 755 "$BIN/yq"
fi
yq --version

log "argocd CLI"
if ! command -v argocd > /dev/null; then
  curl -fsSL -o "$BIN/argocd" "https://github.com/argoproj/argo-cd/releases/latest/download/argocd-linux-$ARCH"
  chmod 755 "$BIN/argocd"
fi
argocd version --client --short 2>/dev/null || true

log "velero CLI"
if ! command -v velero > /dev/null; then
  VV="$(gh_latest vmware-tanzu/velero)"
  curl -fsSL "https://github.com/vmware-tanzu/velero/releases/download/$VV/velero-$VV-linux-$ARCH.tar.gz" | tar -xz -C /tmp
  install -m 755 "/tmp/velero-$VV-linux-$ARCH/velero" "$BIN/velero"
fi
velero version --client-only 2>/dev/null | head -2 || true

log "SeaweedFS"
if ! command -v weed > /dev/null; then
  curl -fsSL "https://github.com/seaweedfs/seaweedfs/releases/latest/download/linux_$ARCH.tar.gz" | tar -xz -C /tmp
  install -m 755 /tmp/weed "$BIN/weed"
fi
weed version | head -1

log "PostgreSQL backend for Terraform state"
PG_VER="$(ls /etc/postgresql | sort -n | tail -1)"
PG_CONF="/etc/postgresql/$PG_VER/main"
sed -i -E "s/^#?listen_addresses.*/listen_addresses = 'localhost,$OPS_IP'/" "$PG_CONF/postgresql.conf"
sed -i -E "s/^#?password_encryption.*/password_encryption = scram-sha-256/" "$PG_CONF/postgresql.conf"
grep -q '^host    tfstate    tf_backend' "$PG_CONF/pg_hba.conf" || cat >> "$PG_CONF/pg_hba.conf" <<EOF
host    tfstate    tf_backend    $HOST_GW/32    scram-sha-256
host    tfstate    tf_backend    127.0.0.1/32    scram-sha-256
EOF
systemctl restart postgresql
PG_PASS="$(cat "$PG_PASSWORD_FILE")"
sudo -u postgres psql -v ON_ERROR_STOP=1 -q <<EOF
DO \$\$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'tf_backend') THEN
    CREATE ROLE tf_backend LOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE NOINHERIT;
  END IF;
END
\$\$;
ALTER ROLE tf_backend PASSWORD '$PG_PASS';
EOF
sudo -u postgres psql -tAc "select 1 from pg_database where datname='tfstate'" | grep -q 1 || sudo -u postgres createdb -O tf_backend tfstate
sudo -u postgres psql -q -c "REVOKE ALL ON DATABASE tfstate FROM PUBLIC"
rm -f "$PG_PASSWORD_FILE"
sudo -u postgres psql -tAc "select 'tf_backend superuser=' || rolsuper || ' createdb=' || rolcreatedb || ' createrole=' || rolcreaterole from pg_roles where rolname='tf_backend'"
grep -E '^host +tfstate' "$PG_CONF/pg_hba.conf"

log "NFS server for Kubernetes persistent volumes"
mkdir -p /srv/nfs/k8s
chmod 0755 /srv/nfs/k8s
echo "/srv/nfs/k8s $SUBNET(rw,sync,no_subtree_check,no_root_squash)" > /etc/exports
systemctl enable --now nfs-server
exportfs -ra
exportfs -v

log "SeaweedFS S3 service for Velero backups"
install -d -m 0750 -o "$OPS_USER" /var/lib/seaweedfs
cat > /etc/systemd/system/seaweedfs.service <<EOF
[Unit]
Description=SeaweedFS S3 object storage for Velero
After=network-online.target
Wants=network-online.target

[Service]
User=$OPS_USER
ExecStart=$BIN/weed server -dir=/var/lib/seaweedfs -ip=$OPS_CLUSTER_IP -ip.bind=$OPS_CLUSTER_IP -master.volumeSizeLimitMB=256 -volume.max=40 -s3 -s3.port=8333 -s3.config=$OPS_HOME/.devops-final/secrets/s3.json
Restart=always
RestartSec=5

[Install]
WantedBy=multi-user.target
EOF
systemctl daemon-reload

log "Done"
echo "OPS_IP=$OPS_IP OPS_CLUSTER_IP=$OPS_CLUSTER_IP CLUSTER_SUBNET=$SUBNET HOST_GW=$HOST_GW"
