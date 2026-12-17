# KRON 公链技术规格与实施基线

## 1. 核心目标与代币经济

- **公链名称**：`KRON`
- **原生代币**：`KRON`（18 位精度）
- **创世预挖**：`100,000,000 KRON`（1 亿，主网国库由 Safe 多签托管，禁止单私钥 EOA 持有）
- **出块产出**：`1 KRON / block`（`1s` 出块，约 `86,400 KRON/天`，`31,536,000 KRON/年`，直接结算至当前出块验证者 `coinbase`）
- **硬约束**：独立 EVM L1、初期 Pure PoA + BEP-126 Fast Finality、代码成本最低、零额外付费/分成、安全性优先、不要 Java。

## 2. 已拍板关键参数（Locked Decisions）

1. **客户端与上游基线**：
   - 本仓库直接 Fork 自 `bnb-chain/bsc`，维护分支 `kron/v1.8.2` 固定基于官方稳定版 **`v1.8.2-hotfix`**（Commit `26d60afe34077c39b428c79a51f1e3b4dfb669d7`）。
   - 共识最小改动集中在 `params/config.go`、`consensus/parlia/parlia.go`、`consensus/parlia/snapshot.go`（配套单测 `consensus/parlia/kron_poa_test.go`）：
     - `ParliaConfig` 扩展 `period`、`epoch`、`purePoA`、`blockReward`；
     - 空块与非空块在 `Finalize` / `finalizeAndAssemble` 均精确铸造 `1e18 wei`（`1 KRON`）给 `header.Coinbase`（3 验证者轮流出块各得 1/3），非空块交易小费从 `consensus.SystemAddress` 直接结算给 `header.Coinbase`；
     - `purePoA: true` 跳过 BSC PoSA 系统合约（`StakeHub`/`BSCValidatorSet`/`SlashIndicator`）与 `gasPrice=0` 伪系统交易，杜绝无许可质押夺权与标准 Blockscout Trace 报错，同时完整保留 **BEP-126 BLS Fast Finality**（跨 Epoch 自动沿用创世 Snapshot 的 3 验证者及 48 字节 BLS 公钥）。
2. **`chainId` 与 `shortName`**（已核查 `ethereum-lists/chains` 无冲突）：
   - 主网：`chainId = 89600`，`shortName = "kron"`
   - 测试网 & 本地开发网：`chainId = 89601`（`0x15e01`），`shortName = "tkron"`
3. **出块间隔**：`1s`（`parlia.period = 1`，不开启 BSC `lorentz/maxwell/fermi` 亚秒覆盖分叉）。
4. **跨链稳定币首期范围**：从 **BSC 源链** 通过开源 Hyperlane Warp Route（2-of-3 多签 ISM）跨入 **USDT**（Binance-Peg BSC-USD，18 位精度）。
5. **目标云厂商**：**阿里云 / 腾讯云**（同地域跨可用区内网流量免费，适配 3 验证者跨 AZ 部署）。
6. **仓库职责边界**：本仓库仅维护 KRON 链客户端与节点/创世/RPC 网关运维配置；Blockscout 浏览器在独立仓库构建，并通过本机回环或容器内网连接本链 `archive-rpc` 的 `debug/trace` 接口。

## 3. 初期生产架构：4 台服务器纯内网方案

适用规模：初期极低用户量、以空块为主。4 台位于阿里云/腾讯云同一地域 VPC 内，**仅第 4 台绑定公网 IP**。

| 角色 | 数量 | 配置（极限起步 / 稳态推荐） | 网络与关键参数 |
| :--- | :--- | :--- | :--- |
| **验证者节点 (Validator)** | 3 台 | **2 核 4 GB** / 100–200 GB NVMe（稳态可 4 核 8 GB） | **无公网 IP**，分散在不同可用区（同地域跨 AZ 内网免费）；关闭 HTTP/WS RPC；`--nodiscover` + `static-nodes.json` 内网静态互联；`--cache 512` + `--state.scheme path` 裁剪；绝不兼职 Archive |
| **综合业务机 (Archive RPC + 外部 Blockscout)** | 1 台 | 起步 **4 核 8 GB**（必配 **8 GB Swap**）/ 200–500 GB NVMe；高并发稳态升配 **8 核 32 GB / 1 TB NVMe** | **唯一公网 IP**（前置免费 Cloudflare）；公网仅开 443；同机跑 `kron-geth --state.scheme hash --gcmode archive --cache 512`（仅监听 `127.0.0.1` 提供 `debug/trace` 给同机独立 Blockscout 项目，Nginx njs 白名单仅对外放行 `eth_/net_/web3_` + 限流）+ 独立 Blockscout 栈 + Hyperlane Relayer |

## 4. 创世预置与标准工具合约

- 创世 `genesis.json` `alloc` 预置运行时字节码：
  - Create2 工厂（Nick's Factory）：`0x4e59b44847b379578588920cA78FbF26c0B4956C`
  - Multicall3：`0xcA11bde05977b3631167028862bE2a173976CA11`
  - Safe Singleton Factory：`0x914d7Fec6aaC8cd542e72Bca78B30650d45643d7`
- 启动后部署（阶段 3）：Safe 多签 9 个核心单例、WKRON（`WETH9.sol` 改名）、Hyperlane Warp Route（BSC USDT -> KRON，2-of-3 多签 ISM，两端合约 owner 移交 Safe 多签）。
