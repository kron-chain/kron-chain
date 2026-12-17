#!/usr/bin/env bash
set -euo pipefail

KRON_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
IMAGE="${KRON_GETH_IMAGE:-kron-geth:dev}"
CHAIN_ID="${KRON_CHAIN_ID:-89601}"
EPOCH="${KRON_DEVNET_EPOCH:-30}"
SECRETS_DIR="${KRON_DIR}/secrets/devnet"
DATA_DIR="${KRON_DIR}/data/devnet"
HOST_UID="$(id -u)"
HOST_GID="$(id -g)"

if [[ "${1:-}" == "--reset" ]]; then
  rm -rf "${SECRETS_DIR}" "${DATA_DIR}"
fi

if [[ -f "${DATA_DIR}/genesis.json" && -f "${SECRETS_DIR}/devnet.env" ]]; then
  echo "Devnet already bootstrapped at ${DATA_DIR} (pass --reset to regenerate)."
  exit 0
fi

mkdir -p "${SECRETS_DIR}" "${DATA_DIR}"
chmod 700 "${SECRETS_DIR}"

declare -a NODES=("validator-1" "validator-2" "validator-3" "archive-rpc")
declare -a IPS=("172.28.10.11" "172.28.10.12" "172.28.10.13" "172.28.10.14")
declare -a ENODES=()
declare -a VAL_JSON_ITEMS=()

for i in "${!NODES[@]}"; do
  node="${NODES[$i]}"
  ip="${IPS[$i]}"
  ndir="${DATA_DIR}/${node}"
  sdir="${SECRETS_DIR}/${node}"
  mkdir -p "${ndir}/geth" "${sdir}"
  chmod 700 "${sdir}"

  docker run --rm --user "${HOST_UID}:${HOST_GID}" --entrypoint /usr/local/bin/bootnode \
    -v "${ndir}/geth:/geth" "${IMAGE}" \
    -genkey /geth/nodekey >/dev/null
  pubkey="$(docker run --rm --user "${HOST_UID}:${HOST_GID}" --entrypoint /usr/local/bin/bootnode \
    -v "${ndir}/geth:/geth" "${IMAGE}" \
    -nodekey /geth/nodekey -writeaddress | tr -d '\r\n')"
  ENODES+=("enode://${pubkey}@${ip}:30303")

  if [[ "${node}" == validator-* ]]; then
    # Each validator receives its own isolated random ECDSA & BLS passwords.
    openssl rand -hex 24 > "${sdir}/password.txt"
    openssl rand -hex 24 > "${sdir}/blspassword.txt"
    chmod 600 "${sdir}/password.txt" "${sdir}/blspassword.txt"

    out_acc="$(docker run --rm --user "${HOST_UID}:${HOST_GID}" \
      -v "${ndir}:/data" \
      -v "${sdir}:/secrets:ro" "${IMAGE}" \
      account new --datadir /data --password /secrets/password.txt)"
    addr="$(printf '%s\n' "${out_acc}" | sed -n 's/.*Public address of the key:[[:space:]]*\(0x[0-9a-fA-F]\{40\}\).*/\1/p' | head -n1)"

    docker run --rm --user "${HOST_UID}:${HOST_GID}" \
      -v "${ndir}:/data" \
      -v "${sdir}:/secrets:ro" "${IMAGE}" \
      bls account new --datadir /data --blspassword /secrets/blspassword.txt >/dev/null 2>&1
    out_bls="$(docker run --rm --user "${HOST_UID}:${HOST_GID}" \
      -v "${ndir}:/data" \
      -v "${sdir}:/secrets:ro" "${IMAGE}" \
      bls account list --datadir /data --blspassword /secrets/blspassword.txt 2>&1)"
    bls_pub="$(printf '%s\n' "${out_bls}" | grep -Eo '0x[0-9a-fA-F]{96}' | head -n1 || true)"

    if [[ -z "${addr}" || ${#bls_pub} -ne 98 ]]; then
      echo "Failed to parse keys for ${node}: addr='${addr}' bls='${bls_pub}'" >&2
      printf '%s\n%s\n' "${out_acc}" "${out_bls}" >&2
      exit 1
    fi

    printf '%s\n' "${addr}" > "${sdir}/address.txt"
    printf '%s\n' "${bls_pub}" > "${sdir}/bls_pubkey.txt"
    chmod 600 "${sdir}/address.txt" "${sdir}/bls_pubkey.txt"
    VAL_JSON_ITEMS+=("{\"name\":\"${node}\",\"address\":\"${addr}\",\"bls_pubkey\":\"${bls_pub}\"}")
  fi
done

# Devnet-only treasury key lives strictly in isolated secrets dir, never mounted into any node container.
TREASURY_DIR="${SECRETS_DIR}/treasury"
mkdir -p "${TREASURY_DIR}"
chmod 700 "${TREASURY_DIR}"
openssl rand -hex 24 > "${TREASURY_DIR}/password.txt"
chmod 600 "${TREASURY_DIR}/password.txt"
out_treasury="$(docker run --rm --user "${HOST_UID}:${HOST_GID}" \
  -v "${TREASURY_DIR}:/data" "${IMAGE}" \
  account new --datadir /data --password /data/password.txt)"
TREASURY_ADDR="$(printf '%s\n' "${out_treasury}" | sed -n 's/.*Public address of the key:[[:space:]]*\(0x[0-9a-fA-F]\{40\}\).*/\1/p' | head -n1)"
if [[ -z "${TREASURY_ADDR}" ]]; then
  echo "Failed to create devnet treasury key" >&2
  exit 1
fi
printf '%s\n' "${TREASURY_ADDR}" > "${SECRETS_DIR}/treasury_address.txt"

printf '[%s]\n' "$(IFS=,; echo "${VAL_JSON_ITEMS[*]}")" > "${SECRETS_DIR}/validators.json"

GENESIS_TS="$(date +%s)"
python3 "${KRON_DIR}/genesis/render_genesis.py" \
  --chain-id "${CHAIN_ID}" \
  --period 1 \
  --epoch "${EPOCH}" \
  --timestamp "${GENESIS_TS}" \
  --treasury "${TREASURY_ADDR}" \
  --validators-file "${SECRETS_DIR}/validators.json" \
  --output "${DATA_DIR}/genesis.json"

STATIC_TOML="$(python3 -c 'import json,sys; print(json.dumps(sys.argv[1:]))' "${ENODES[@]}")"
for node in "${NODES[@]}"; do
  ndir="${DATA_DIR}/${node}"
  cat > "${ndir}/config.toml" <<EOF
[Node.P2P]
NoDiscovery = true
StaticNodes = ${STATIC_TOML}
EOF
  scheme="path"
  if [[ "${node}" == "archive-rpc" ]]; then
    scheme="hash"
  fi
  docker run --rm --user "${HOST_UID}:${HOST_GID}" \
    -v "${ndir}:/data" \
    -v "${DATA_DIR}/genesis.json:/genesis.json:ro" "${IMAGE}" \
    init --datadir /data --state.scheme "${scheme}" /genesis.json >/dev/null
done

cat > "${SECRETS_DIR}/devnet.env" <<EOF
VAL1_ADDR=$(cat "${SECRETS_DIR}/validator-1/address.txt")
VAL2_ADDR=$(cat "${SECRETS_DIR}/validator-2/address.txt")
VAL3_ADDR=$(cat "${SECRETS_DIR}/validator-3/address.txt")
TREASURY_ADDR=${TREASURY_ADDR}
KRON_CHAIN_ID=${CHAIN_ID}
KRON_UID=${HOST_UID}
KRON_GID=${HOST_GID}
EOF

echo "Bootstrapped KRON devnet (chainId=${CHAIN_ID}, epoch=${EPOCH}):"
cat "${SECRETS_DIR}/devnet.env"
