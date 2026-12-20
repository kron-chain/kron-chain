#!/usr/bin/env bash
set -euo pipefail

# Generate node P2P key (and validator ECDSA/BLS keys for validators) locally on host.
# Strictly NEVER prints private keys, keystores, or passwords; outputs ONLY public hex IDs.
# Usage: ./node-keygen.sh --role <validator|archive> --image <kron-geth-image>

ROLE=""
IMAGE=""

while [[ $# -gt 0 ]]; do
  case "$1" in
    --role) ROLE="$2"; shift 2 ;;
    --image) IMAGE="$2"; shift 2 ;;
    *) echo "Unknown argument: $1" >&2; exit 1 ;;
  esac
done

if [[ ("${ROLE}" != "validator" && "${ROLE}" != "archive") || -z "${IMAGE}" ]]; then
  echo "Usage: $0 --role <validator|archive> --image <kron-geth-image>" >&2
  exit 1
fi

DATA_DIR="/data/kron/data"
SECRETS_DIR="/data/kron/secrets"
PUBLIC_DIR="/data/kron/public"

mkdir -p "${DATA_DIR}/geth" "${SECRETS_DIR}" "${PUBLIC_DIR}"
chown -R 1000:1000 "${DATA_DIR}" "${SECRETS_DIR}" "${PUBLIC_DIR}"
chmod 700 "${SECRETS_DIR}"

if [[ ! -f "${DATA_DIR}/geth/nodekey" ]]; then
  docker run --rm --user 1000:1000 --entrypoint /usr/local/bin/bootnode \
    -v "${DATA_DIR}/geth:/geth" "${IMAGE}" \
    -genkey /geth/nodekey >/dev/null 2>&1
  chmod 600 "${DATA_DIR}/geth/nodekey"
fi

if [[ ! -s "${PUBLIC_DIR}/enode_pubkey.txt" ]]; then
  docker run --rm --user 1000:1000 --entrypoint /usr/local/bin/bootnode \
    -v "${DATA_DIR}/geth:/geth" "${IMAGE}" \
    -nodekey /geth/nodekey -writeaddress | tr -d '\r\n' > "${PUBLIC_DIR}/enode_pubkey.txt"
  printf '\n' >> "${PUBLIC_DIR}/enode_pubkey.txt"
fi

ENODE_PUB="$(tr -d '\r\n' < "${PUBLIC_DIR}/enode_pubkey.txt")"
if [[ ! "${ENODE_PUB}" =~ ^[0-9a-fA-F]{128}$ ]]; then
  echo "ERROR: invalid enode pubkey length (${#ENODE_PUB})" >&2
  exit 1
fi

ADDR=""
BLS_PUB=""

if [[ "${ROLE}" == "validator" ]]; then
  if [[ ! -s "${PUBLIC_DIR}/address.txt" ]]; then
    (
      umask 077
      if [[ ! -s "${SECRETS_DIR}/password.txt" ]]; then
        openssl rand -hex 24 > "${SECRETS_DIR}/password.txt"
      fi
      if [[ ! -s "${SECRETS_DIR}/blspassword.txt" ]]; then
        openssl rand -hex 24 > "${SECRETS_DIR}/blspassword.txt"
      fi
      chmod 600 "${SECRETS_DIR}/password.txt" "${SECRETS_DIR}/blspassword.txt"
      chown 1000:1000 "${SECRETS_DIR}/password.txt" "${SECRETS_DIR}/blspassword.txt"
    )

    docker run --rm --user 1000:1000 \
      -v "${DATA_DIR}:/data" \
      -v "${SECRETS_DIR}:/secrets:ro" "${IMAGE}" \
      account new --datadir /data --password /secrets/password.txt 2>/dev/null \
      | sed -n 's/.*Public address of the key:[[:space:]]*\(0x[0-9a-fA-F]\{40\}\).*/\1/p' \
      | head -n1 > "${PUBLIC_DIR}/address.txt"

    docker run --rm --user 1000:1000 \
      -v "${DATA_DIR}:/data" \
      -v "${SECRETS_DIR}:/secrets:ro" "${IMAGE}" \
      bls account new --datadir /data --blspassword /secrets/blspassword.txt >/dev/null 2>&1

    docker run --rm --user 1000:1000 \
      -v "${DATA_DIR}:/data" \
      -v "${SECRETS_DIR}:/secrets:ro" "${IMAGE}" \
      bls account list --datadir /data --blspassword /secrets/blspassword.txt 2>&1 \
      | grep -Eo '0x[0-9a-fA-F]{96}' \
      | head -n1 > "${PUBLIC_DIR}/bls_pubkey.txt"
  fi

  ADDR="$(tr -d '\r\n' < "${PUBLIC_DIR}/address.txt")"
  BLS_PUB="$(tr -d '\r\n' < "${PUBLIC_DIR}/bls_pubkey.txt")"

  if [[ ! "${ADDR}" =~ ^0x[0-9a-fA-F]{40}$ || ! "${BLS_PUB}" =~ ^0x[0-9a-fA-F]{96}$ ]]; then
    echo "ERROR: failed to parse public validator address or BLS pubkey" >&2
    exit 1
  fi
fi

jq -cn \
  --arg role "${ROLE}" \
  --arg enode_pubkey "${ENODE_PUB}" \
  --arg address "${ADDR}" \
  --arg bls_pubkey "${BLS_PUB}" \
  '{role: $role, enode_pubkey: $enode_pubkey, address: $address, bls_pubkey: $bls_pubkey}'
