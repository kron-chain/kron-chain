#!/usr/bin/env bash
set -euo pipefail

# Orchestrate one-time KRON cluster bootstrap over SSH host aliases.
# Strictly handles ONLY public configs & public hex identifiers; never reads or copies secrets.
# Usage:
#   ./cluster-up.sh --treasury 0x... [--chain-id 89600] [--epoch 200] [--tag kron-v1.8.2] [--no-pull]

KRON_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DEPLOY_SRC="${KRON_DIR}/deploy"

TREASURY=""
CHAIN_ID="89600"
PERIOD="1"
EPOCH="200"
VPC_CIDR="172.28.176.0/20"
IMAGE_REPO="ghcr.io/kron-chain/kron-geth"
IMAGE_TAG="kron-v1.8.2"
NO_PULL="false"

VALIDATOR_HOSTS=("kron-node-1" "kron-node-2" "kron-node-3")
ARCHIVE_HOST="kron-archive-1"

while [[ $# -gt 0 ]]; do
  case "$1" in
    --treasury) TREASURY="$2"; shift 2 ;;
    --chain-id) CHAIN_ID="$2"; shift 2 ;;
    --period) PERIOD="$2"; shift 2 ;;
    --epoch) EPOCH="$2"; shift 2 ;;
    --vpc-cidr) VPC_CIDR="$2"; shift 2 ;;
    --image-repo) IMAGE_REPO="$2"; shift 2 ;;
    --tag) IMAGE_TAG="$2"; shift 2 ;;
    --no-pull) NO_PULL="true"; shift ;;
    *) echo "Unknown argument: $1" >&2; exit 1 ;;
  esac
done

if [[ ! "${TREASURY}" =~ ^0x[0-9a-fA-F]{40}$ ]]; then
  echo "Usage: $0 --treasury 0x<40-hex-chars> [--chain-id 89600] [--epoch 200] [--tag kron-v1.8.2]" >&2
  exit 1
fi

ALL_HOSTS=("${VALIDATOR_HOSTS[@]}" "${ARCHIVE_HOST}")
FULL_IMAGE="${IMAGE_REPO}:${IMAGE_TAG}"
TMP_DIR="$(mktemp -d /tmp/kron-cluster-public.XXXXXX)"
trap 'rm -rf "${TMP_DIR}"' EXIT

host_role() {
  if [[ "$1" == "${ARCHIVE_HOST}" ]]; then echo "archive"; else echo "validator"; fi
}

echo "[1/5] Syncing public deploy files and initializing hosts..."
for h in "${ALL_HOSTS[@]}"; do
  role="$(host_role "$h")"
  ssh -o BatchMode=yes "$h" "mkdir -p /tmp/kron-deploy-stage/nginx"
  scp -q "${DEPLOY_SRC}/init-host.sh" "${DEPLOY_SRC}/node-keygen.sh" "${DEPLOY_SRC}/deploy.sh" \
    "${DEPLOY_SRC}/compose.${role}.yml" "${DEPLOY_SRC}/Caddyfile" "$h:/tmp/kron-deploy-stage/"
  if [[ "${role}" == "archive" ]]; then
    scp -q "${KRON_DIR}/nginx/rpc-gateway.conf" "${KRON_DIR}/nginx/rpc_filter.js" "$h:/tmp/kron-deploy-stage/nginx/"
  fi
  ssh -o BatchMode=yes "$h" "chmod +x /tmp/kron-deploy-stage/*.sh && sudo /tmp/kron-deploy-stage/init-host.sh --role ${role} --vpc-cidr ${VPC_CIDR} && cp -r /tmp/kron-deploy-stage/* /data/kron/deploy/ && rm -rf /tmp/kron-deploy-stage"
done

if [[ "${NO_PULL}" != "true" ]]; then
  echo "[2/5] Pulling ${FULL_IMAGE} on all hosts..."
  for h in "${ALL_HOSTS[@]}"; do
    ssh -o BatchMode=yes "$h" "sudo docker pull ${FULL_IMAGE}"
  done
else
  echo "[2/5] Skipping docker pull (--no-pull)."
fi

echo "[3/5] Generating per-host keys locally (collecting ONLY public IDs)..."
declare -a ENODES=()
declare -a VAL_ITEMS=()
declare -a HOST_IPS=()

for h in "${ALL_HOSTS[@]}"; do
  role="$(host_role "$h")"
  priv_ip="$(ssh -o BatchMode=yes "$h" "ip -4 -o addr show scope global | awk '{split(\$4,a,\"/\"); print a[1]; exit}'")"
  HOST_IPS+=("${priv_ip}")
  pub_json="$(ssh -o BatchMode=yes "$h" "sudo /data/kron/deploy/node-keygen.sh --role ${role} --image ${FULL_IMAGE}")"
  enode_pub="$(printf '%s' "${pub_json}" | python3 -c 'import json,sys; print(json.load(sys.stdin)["enode_pubkey"])')"
  ENODES+=("enode://${enode_pub}@${priv_ip}:30303")
  if [[ "${role}" == "validator" ]]; then
    addr="$(printf '%s' "${pub_json}" | python3 -c 'import json,sys; print(json.load(sys.stdin)["address"])')"
    bls="$(printf '%s' "${pub_json}" | python3 -c 'import json,sys; print(json.load(sys.stdin)["bls_pubkey"])')"
    VAL_ITEMS+=("{\"name\":\"${h}\",\"address\":\"${addr}\",\"bls_pubkey\":\"${bls}\"}")
  fi
done

printf '[%s]\n' "$(IFS=,; echo "${VAL_ITEMS[*]}")" > "${TMP_DIR}/validators.json"

echo "[4/5] Rendering genesis.json (chainId=${CHAIN_ID}, epoch=${EPOCH}) and static config.toml..."
GENESIS_TS="$(date +%s)"
python3 "${KRON_DIR}/genesis/render_genesis.py" \
  --chain-id "${CHAIN_ID}" \
  --period "${PERIOD}" \
  --epoch "${EPOCH}" \
  --timestamp "${GENESIS_TS}" \
  --treasury "${TREASURY}" \
  --validators-file "${TMP_DIR}/validators.json" \
  --output "${TMP_DIR}/genesis.json"

STATIC_TOML="$(python3 -c 'import json,sys; print(json.dumps(sys.argv[1:]))' "${ENODES[@]}")"
cat > "${TMP_DIR}/config.toml" <<EOF
[Node.P2P]
NoDiscovery = true
StaticNodes = ${STATIC_TOML}
EOF

echo "[5/5] Distributing public genesis/config/.env and starting nodes..."
DEPLOY_FLAGS="--init"
if [[ "${NO_PULL}" == "true" ]]; then
  DEPLOY_FLAGS="--init --no-pull"
fi

for idx in "${!ALL_HOSTS[@]}"; do
  h="${ALL_HOSTS[$idx]}"
  priv_ip="${HOST_IPS[$idx]}"
  role="$(host_role "$h")"
  cat > "${TMP_DIR}/${h}.env" <<EOF
KRON_ROLE=${role}
KRON_CHAIN_ID=${CHAIN_ID}
KRON_PRIVATE_IP=${priv_ip}
KRON_VPC_CIDR=${VPC_CIDR}
KRON_IMAGE_REPO=${IMAGE_REPO}
KRON_IMAGE_TAG=${IMAGE_TAG}
EOF
  scp -q "${TMP_DIR}/genesis.json" "${TMP_DIR}/config.toml" "$h:/tmp/"
  scp -q "${TMP_DIR}/${h}.env" "$h:/data/kron/deploy/.env"
  ssh -o BatchMode=yes "$h" "sudo mv /tmp/genesis.json /tmp/config.toml /data/kron/data/ && sudo chown 1000:1000 /data/kron/data/genesis.json /data/kron/data/config.toml && sudo /data/kron/deploy/deploy.sh ${role} ${DEPLOY_FLAGS}"
done

echo "Cluster deployment completed. Public validators:"
cat "${TMP_DIR}/validators.json"
