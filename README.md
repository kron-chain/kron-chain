# KRON Chain (`kron-geth`)

Execution client for KRON, an EVM Layer 1 network forked from `bnb-chain/bsc` (`v1.8.2-hotfix`). KRON runs permissioned Parlia PoA consensus with 1-second blocks, a fixed `1 KRON` per-block reward, and BEP-126 BLS fast finality.

## Networks

| Network | Chain ID | Currency | HTTP RPC | WebSocket | Explorer |
| --- | --- | --- | --- | --- | --- |
| KRON Mainnet | `89600` | `KRON` (18 decimals) | `https://rpc.kron.homes` | `wss://rpc.kron.homes` | `https://scan.kron.homes` |
| Local Devnet | `89601` | `KRON` (18 decimals) | `http://127.0.0.1:8545` | `ws://127.0.0.1:18546` | - |

## Core Addresses

Genesis predeploys active from block 0 on mainnet and devnet:

| Contract | Address |
| --- | --- |
| Deterministic Deployment Proxy (`CREATE2`) | `0x4e59b44847b379578588920cA78FbF26c0B4956C` |
| `Multicall3` | `0xcA11bde05977b3631167028862bE2a173976CA11` |
| `Safe Singleton Factory` | `0x914d7Fec6aaC8cd542e72Bca78B30650d45643d7` |

Mainnet `WKRON` and `KronSwap` contract addresses and ABIs are published in [`kron-chain/kron-hub`](https://github.com/kron-chain/kron-hub). The Blockscout explorer compose stack is maintained in [`kron-chain/kron-explorer`](https://github.com/kron-chain/kron-explorer).

## Public RPC Policy

`https://rpc.kron.homes` allows stateless `eth_*`, `net_*`, and `web3_*` JSON-RPC methods with a maximum batch size of 20 requests. Stateful filter methods (`eth_newFilter`, `eth_newBlockFilter`, `eth_newPendingTransactionFilter`, `eth_getFilterChanges`, `eth_getFilterLogs`), node-managed signing methods, and `debug_*` / `trace_*` / `admin_*` namespaces are blocked on the public HTTP gateway. Use `eth_getLogs` or WebSocket subscriptions via `wss://rpc.kron.homes` instead.

## Building from Source

Requires Go 1.24+ and a C compiler (`gcc` / `clang`).

```shell
make geth
```

To build all utilities (`geth`, `bootnode`, `clef`, `evm`, `abigen`, etc.):

```shell
make all
```

If the binary exits with `Caught SIGILL in blst_cgo_init` on CPUs without ADX/BMI2 instructions, rebuild with portable BLST flags:

```shell
export CGO_CFLAGS="-O -D__BLST_PORTABLE__"
export CGO_CFLAGS_ALLOW="-O -D__BLST_PORTABLE__"
make geth
```

## Local Devnet

Start a local 4-node network (3 validators, 1 archive RPC node, 1 Nginx RPC gateway) and run the verification suite:

```shell
make -C kron build
make -C kron up
make -C kron verify
```

See [`kron/README.md`](kron/README.md) for devnet usage and [`kron/SPEC.md`](kron/SPEC.md) for protocol parameters.

## Consensus Changes

KRON's consensus modifications relative to upstream `bnb-chain/bsc` `v1.8.2-hotfix` are contained in:

- `params/config.go` (`ParliaConfig` extensions: `period`, `epoch`, `purePoA`, `blockReward`)
- `consensus/parlia/parlia.go` (pure PoA block reward minting, priority fee settlement, skipping PoSA system contracts)
- `consensus/parlia/snapshot.go` (configurable `EpochLength` and `BlockInterval`)
- `consensus/parlia/kron_poa_test.go` (unit tests for rewards, fee settlement, and epoch transitions)

## Upstream and License

Forked from [`bnb-chain/bsc`](https://github.com/bnb-chain/bsc) (`v1.8.2-hotfix`) and [`ethereum/go-ethereum`](https://github.com/ethereum/go-ethereum). Libraries are licensed under the GNU Lesser General Public License v3.0 ([`COPYING.LESSER`](COPYING.LESSER)) and binaries under the GNU General Public License v3.0 ([`COPYING`](COPYING)).
