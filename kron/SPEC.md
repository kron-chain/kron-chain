# KRON Protocol Specification

KRON is an EVM-compatible Layer 1 chain built on a fork of `bnb-chain/bsc` (`v1.8.2-hotfix`, commit `26d60afe34077c39b428c79a51f1e3b4dfb669d7`). It runs permissioned Parlia PoA consensus with 1-second blocks, fixed block rewards, and BEP-126 BLS fast finality.

## Chain Parameters

| Parameter | Mainnet | Testnet / Devnet |
| --- | --- | --- |
| Chain ID | `89600` | `89601` (`0x15e01`) |
| Short name | `kron` | `tkron` |
| Native currency | `KRON` (18 decimals) | `KRON` (18 decimals) |
| Block time | `1s` (`parlia.period = 1`) | `1s` (`parlia.period = 1`) |
| EVM fork | Cancun from genesis | Cancun from genesis |

All standard Ethereum forks through Cancun (`shanghaiTime = 0`, `cancunTime = 0`) are active from block 0. BSC sub-second override forks (`lorentz`, `maxwell`, `fermi`) are not enabled.

## Consensus and Block Rewards

`ParliaConfig` in `params/config.go` adds four fields: `period`, `epoch`, `purePoA`, and `blockReward`.

When `purePoA` is true:

- Parlia skips BSC PoSA system contracts (`StakeHub`, `BSCValidatorSet`, `SlashIndicator`) and zero-gas system transactions.
- Each block (empty or non-empty) mints `blockReward` (`1000000000000000000` wei, i.e. `1 KRON`) to `header.Coinbase` during `Finalize` and `finalizeAndAssemble`.
- Collected transaction priority fees accumulated on `consensus.SystemAddress` are transferred to `header.Coinbase`.
- The validator addresses and 48-byte BLS public keys encoded in genesis `extraData` carry forward across epoch boundaries, preserving BEP-126 fast finality.

Implementation and tests live in:

- `params/config.go`
- `consensus/parlia/parlia.go`
- `consensus/parlia/snapshot.go`
- `consensus/parlia/kron_poa_test.go`

## Supply

- Genesis allocation: `100,000,000 KRON`
- Block issuance: `1 KRON` per block (`86,400 KRON/day` at 1-second block intervals)

## Genesis Predeploys

The genesis block pre-populates runtime bytecode at the following canonical addresses:

| Contract | Address |
| --- | --- |
| Deterministic Deployment Proxy (`CREATE2`) | `0x4e59b44847b379578588920cA78FbF26c0B4956C` |
| `Multicall3` | `0xcA11bde05977b3631167028862bE2a173976CA11` |
| `Safe Singleton Factory` | `0x914d7Fec6aaC8cd542e72Bca78B30650d45643d7` |
