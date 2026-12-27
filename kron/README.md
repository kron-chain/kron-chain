# KRON Local Devnet

Docker Compose setup for a 4-node KRON local devnet (`chainId = 89601`): three PoA validators, one archive RPC node, and an Nginx njs JSON-RPC allowlist gateway.

## Quick Start

```bash
# Build kron-geth:dev (checks gofmt, runs params + consensus/parlia tests, compiles geth and bootnode)
make -C kron build

# Generate devnet keys and genesis.json, then start all containers
make -C kron up

# Run automated devnet checks (block production, rewards, predeploys, finality, RPC filtering, failover)
make -C kron verify

# Inspect container CPU and memory usage
make -C kron stats

# Stop containers and remove local devnet data/secrets
make -C kron clean
```

## Local Endpoints

| Endpoint | Address | Notes |
| --- | --- | --- |
| Public-style RPC gateway | `http://127.0.0.1:8545` | Nginx njs allowlist (`eth_*`, `net_*`, `web3_*`, batch limit 20); rejects `debug_*`, `trace_*`, `admin_*`, and stateful filters |
| Archive trace RPC (loopback) | `http://127.0.0.1:18545` / `ws://127.0.0.1:18546` | Enables `eth,net,web3,debug,trace,txpool` for local indexers |
| Shared Docker network | `kron_service_net` (`http://kron-archive-rpc:8545`, `ws://kron-archive-rpc:8546`) | Attach external Blockscout containers with `networks.kron_service_net.external: true` |

## Genesis Generator

`kron/genesis/render_genesis.py` renders a `genesis.json` with Luban-formatted validator `extraData`, the `100,000,000 KRON` treasury allocation, and the predeploys in `kron/genesis/predeploy_bytecodes.json`.

```bash
python3 kron/genesis/render_genesis.py \
  --chain-id 89601 \
  --period 1 \
  --epoch 30 \
  --treasury 0x000000000000000000000000000000000000dEaD \
  --validators-file validators.json \
  --output genesis.json
```

`validators.json` is a JSON array of objects containing `address` (20-byte hex) and `bls_pubkey` (48-byte hex). See [`SPEC.md`](SPEC.md) for protocol parameters.
