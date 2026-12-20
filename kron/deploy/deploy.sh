#!/usr/bin/env bash
set -euo pipefail

# One-click pull & deploy script installed at /data/kron/deploy/deploy.sh on every host.
# Usage:
#   ./deploy.sh validator [--tag <image-tag>] [--init] [--no-pull]
#   ./deploy.sh archive   [--tag <image-tag>] [--init] [--no-pull]
#   ./deploy.sh status

DEPLOY_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ENV_FILE="${DEPLOY_DIR}/.env"

ACTION="${1:-}"
if [[ -z "${ACTION}" ]]; then
  echo "Usage: $0 <validator|archive|status> [--tag <tag>] [--init] [--no-pull]" >&2
  exit 1
fi
shift || true

NEW_TAG=""
DO_INIT="false"
NO_PULL="false"

while [[ $# -gt 0 ]]; do
  case "$1" in
    --tag) NEW_TAG="$2"; shift 2 ;;
    --init) DO_INIT="true"; shift ;;
    --no-pull) NO_PULL="true"; shift ;;
    *) echo "Unknown argument: $1" >&2; exit 1 ;;
  esac
done

if [[ ! -f "${ENV_FILE}" ]]; then
  echo "ERROR: ${ENV_FILE} not found." >&2
  exit 1
fi

set -a
# shellcheck disable=SC1090
source "${ENV_FILE}"
set +a

if [[ "${ACTION}" == "status" ]]; then
  ROLE="${KRON_ROLE:?KRON_ROLE missing in .env}"
  COMPOSE_FILE="${DEPLOY_DIR}/compose.${ROLE}.yml"
  docker compose --env-file "${ENV_FILE}" -f "${COMPOSE_FILE}" ps
  if [[ "${ROLE}" == "archive" ]]; then
    echo "--- RPC Health (127.0.0.1:18545) ---"
    curl -sS -X POST http://127.0.0.1:18545 -H 'Content-Type: application/json' \
      -d '[{"jsonrpc":"2.0","id":1,"method":"eth_chainId","params":[]},{"jsonrpc":"2.0","id":2,"method":"net_peerCount","params":[]},{"jsonrpc":"2.0","id":3,"method":"eth_blockNumber","params":[]},{"jsonrpc":"2.0","id":4,"method":"eth_getBlockByNumber","params":["finalized",false]}]' \
      | jq '{chainId: .[0].result, peers: .[1].result, latest: .[2].result, finalized: .[3].result.number}'
  fi
  exit 0
fi

if [[ "${ACTION}" != "validator" && "${ACTION}" != "archive" ]]; then
  echo "Usage: $0 <validator|archive|status> [--tag <tag>] [--init] [--no-pull]" >&2
  exit 1
fi

if [[ -n "${NEW_TAG}" ]]; then
  if grep -q '^KRON_IMAGE_TAG=' "${ENV_FILE}"; then
    sed -i.bak "s|^KRON_IMAGE_TAG=.*|KRON_IMAGE_TAG=${NEW_TAG}|" "${ENV_FILE}" && rm -f "${ENV_FILE}.bak"
  else
    echo "KRON_IMAGE_TAG=${NEW_TAG}" >> "${ENV_FILE}"
  fi
  export KRON_IMAGE_TAG="${NEW_TAG}"
fi

IMAGE_REPO="${KRON_IMAGE_REPO:-ghcr.io/kron-chain/kron-geth}"
IMAGE_TAG="${KRON_IMAGE_TAG:-kron-v1.8.2}"
FULL_IMAGE="${IMAGE_REPO}:${IMAGE_TAG}"
COMPOSE_FILE="${DEPLOY_DIR}/compose.${ACTION}.yml"

if [[ "${NO_PULL}" != "true" ]]; then
  echo "Pulling ${FULL_IMAGE}..."
  docker compose --env-file "${ENV_FILE}" -f "${COMPOSE_FILE}" pull
fi

if [[ "${DO_INIT}" == "true" ]]; then
  if [[ ! -f /data/kron/data/genesis.json || ! -f /data/kron/data/config.toml ]]; then
    echo "ERROR: /data/kron/data/genesis.json or config.toml missing." >&2
    exit 1
  fi
  if [[ ! -d /data/kron/data/geth/chaindata ]]; then
    SCHEME="path"
    if [[ "${ACTION}" == "archive" ]]; then
      SCHEME="hash"
    fi
    echo "Initializing genesis (state.scheme=${SCHEME})..."
    docker run --rm --user 1000:1000 \
      -v /data/kron/data:/data \
      "${FULL_IMAGE}" \
      init --datadir /data --state.scheme "${SCHEME}" /data/genesis.json
  else
    echo "Chaindata already initialized; skipping geth init."
  fi
fi

echo "Starting ${ACTION} stack with ${FULL_IMAGE}..."
docker compose --env-file "${ENV_FILE}" -f "${COMPOSE_FILE}" up -d --remove-orphans
docker compose --env-file "${ENV_FILE}" -f "${COMPOSE_FILE}" ps
