#!/usr/bin/env bash
set -euo pipefail

# Idempotent host bootstrap for KRON Mainnet servers (Ubuntu 24.04/26.04).
# Usage: sudo ./init-host.sh --role <validator|archive> [--vpc-cidr 172.28.176.0/20]

ROLE=""
VPC_CIDR="172.28.176.0/20"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

while [[ $# -gt 0 ]]; do
  case "$1" in
    --role) ROLE="$2"; shift 2 ;;
    --vpc-cidr) VPC_CIDR="$2"; shift 2 ;;
    *) echo "Unknown argument: $1" >&2; exit 1 ;;
  esac
done

if [[ "${ROLE}" != "validator" && "${ROLE}" != "archive" ]]; then
  echo "Usage: sudo $0 --role <validator|archive> [--vpc-cidr 172.28.176.0/20]" >&2
  exit 1
fi

if [[ "$(id -u)" -ne 0 ]]; then
  echo "Run as root (use sudo)." >&2
  exit 1
fi

export DEBIAN_FRONTEND=noninteractive

find_raw_data_disk() {
  local dev
  for dev in $(lsblk -dnpo NAME,TYPE | awk '$2 == "disk" {print $1}'); do
    # Skip disks that already have child partitions or active mountpoints.
    if [[ "$(lsblk -nrpo TYPE "${dev}" | wc -l)" -gt 1 ]]; then
      continue
    fi
    if [[ -n "$(lsblk -dnpo MOUNTPOINT "${dev}")" ]]; then
      continue
    fi
    echo "${dev}"
    return 0
  done
  return 1
}

echo "[1/6] Ensuring /data disk mount..."
mkdir -p /data
if ! mountpoint -q /data; then
  DATA_DEV="$(find_raw_data_disk || true)"
  if [[ -z "${DATA_DEV}" ]]; then
    echo "ERROR: /data is not mounted and no raw unmounted data disk was found." >&2
    lsblk -o NAME,SIZE,TYPE,FSTYPE,MOUNTPOINTS >&2
    exit 1
  fi
  FSTYPE="$(blkid -s TYPE -o value "${DATA_DEV}" 2>/dev/null || true)"
  if [[ -z "${FSTYPE}" ]]; then
    echo "Formatting raw disk ${DATA_DEV} as ext4 (label: kron-data)..."
    mkfs.ext4 -F -L kron-data "${DATA_DEV}"
  elif [[ "${FSTYPE}" != "ext4" ]]; then
    echo "ERROR: ${DATA_DEV} has unexpected filesystem '${FSTYPE}'." >&2
    exit 1
  fi
  DISK_UUID="$(blkid -s UUID -o value "${DATA_DEV}")"
  if ! grep -q "UUID=${DISK_UUID}" /etc/fstab; then
    echo "UUID=${DISK_UUID} /data ext4 defaults,noatime,nofail 0 2" >> /etc/fstab
  fi
  mount /data
fi
echo "Mounted /data: $(df -hT /data | awk 'NR==2 {print $1, $2, $3, $7}')"

echo "[2/6] Configuring swap..."
SWAP_SIZE="2G"
if [[ "${ROLE}" == "archive" ]]; then
  SWAP_SIZE="4G"
fi
if ! swapon --show | grep -q '/data/swapfile'; then
  if [[ ! -f /data/swapfile ]]; then
    fallocate -l "${SWAP_SIZE}" /data/swapfile || dd if=/dev/zero of=/data/swapfile bs=1M count="$(( ${SWAP_SIZE%G} * 1024 ))"
    chmod 600 /data/swapfile
    mkswap /data/swapfile >/dev/null
  fi
  swapon /data/swapfile
fi
if ! grep -q '^/data/swapfile ' /etc/fstab; then
  echo "/data/swapfile none swap sw 0 0" >> /etc/fstab
fi
cat > /etc/sysctl.d/99-kron.conf <<'EOF'
vm.swappiness=10
EOF
sysctl -q -p /etc/sysctl.d/99-kron.conf

echo "[3/6] Installing Docker and required packages..."
mkdir -p /etc/docker /data/docker
cat > /etc/docker/daemon.json <<'EOF'
{
  "data-root": "/data/docker",
  "log-driver": "json-file",
  "log-opts": {
    "max-size": "50m",
    "max-file": "3"
  }
}
EOF

apt-get update -qq
PKGS=(docker.io docker-compose-v2 openssl curl jq ufw)
if [[ "${ROLE}" == "archive" ]]; then
  PKGS+=(caddy)
fi
apt-get install -y -qq "${PKGS[@]}"
systemctl enable --now docker
if [[ "$(docker info --format '{{.DockerRootDir}}' 2>/dev/null || true)" != "/data/docker" ]]; then
  systemctl restart docker
fi
if [[ -n "${SUDO_USER:-}" && "${SUDO_USER}" != "root" ]]; then
  usermod -aG docker "${SUDO_USER}"
fi

echo "[4/6] Preparing /data/kron directories..."
mkdir -p /data/kron/data /data/kron/secrets /data/kron/public /data/kron/deploy/nginx
chown -R 1000:1000 /data/kron/data /data/kron/secrets /data/kron/public
chmod 700 /data/kron/secrets
if [[ -n "${SUDO_USER:-}" && "${SUDO_USER}" != "root" ]]; then
  chown -R "${SUDO_USER}:${SUDO_USER}" /data/kron/deploy
fi

if [[ "${ROLE}" == "archive" ]]; then
  echo "[5/6] Configuring Caddy on archive host..."
  if [[ -f "${SCRIPT_DIR}/Caddyfile" ]]; then
    install -m 644 "${SCRIPT_DIR}/Caddyfile" /etc/caddy/Caddyfile
  fi
  caddy validate --config /etc/caddy/Caddyfile >/dev/null
  systemctl enable --now caddy
  systemctl reload caddy
else
  echo "[5/6] Skipping Caddy on validator host."
fi

echo "[6/6] Configuring UFW firewall and checking NTP..."
ufw default deny incoming >/dev/null
ufw default allow outgoing >/dev/null
ufw allow 22/tcp comment 'SSH' >/dev/null
ufw allow from "${VPC_CIDR}" to any port 30303 proto tcp comment 'KRON P2P TCP' >/dev/null
ufw allow from "${VPC_CIDR}" to any port 30303 proto udp comment 'KRON P2P UDP' >/dev/null

if [[ "${ROLE}" == "archive" ]]; then
  ufw allow 80/tcp comment 'Caddy HTTP' >/dev/null
  ufw allow 443/tcp comment 'Caddy HTTPS' >/dev/null
  ufw allow 443/udp comment 'Caddy HTTP3' >/dev/null

  # Prevent Docker bridge port forwarding from exposing P2P 30303 outside VPC_CIDR.
  IFACE="$(ip -4 route show default | awk '/default/ {print $5; exit}')"
  IFACE="${IFACE:-eth0}"
  if ! grep -q '# BEGIN KRON DOCKER-USER' /etc/ufw/after.rules; then
    cat >> /etc/ufw/after.rules <<EOF

# BEGIN KRON DOCKER-USER
*filter
:DOCKER-USER - [0:0]
-A DOCKER-USER -i ${IFACE} ! -s ${VPC_CIDR} -p tcp --dport 30303 -j DROP
-A DOCKER-USER -i ${IFACE} ! -s ${VPC_CIDR} -p udp --dport 30303 -j DROP
-A DOCKER-USER -j RETURN
COMMIT
# END KRON DOCKER-USER
EOF
  fi
fi

ufw --force enable >/dev/null
ufw reload >/dev/null

NTP_STATE="$(timedatectl show -p NTPSynchronized --value 2>/dev/null || echo unknown)"
echo "Host initialized: role=${ROLE}, docker_root=$(docker info --format '{{.DockerRootDir}}'), ntp_sync=${NTP_STATE}"
