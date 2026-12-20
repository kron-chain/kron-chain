# KRON 本地 4 节点纯链开发网

本目录存放 KRON 独立 EVM L1（Pure PoA + BEP-126 Fast Finality）的规格基线、创世生成脚本、纯链 4 节点 Docker 编排与自动化验收脚本。Blockscout 浏览器在独立仓库构建，本仓库不包含浏览器服务。

## 一键启动与验收

```bash
# 1. 构建 kron-geth:dev（自动执行 gofmt 校验、TestKron 单元测试并编译 geth + bootnode）
make -C kron build

# 2. 生成 3 验证者 ECDSA/BLS 密钥、创世文件并启动 4 节点 + Nginx RPC 网关
make -C kron up

# 3. 运行 8 项纯链全量自动化验收
make -C kron verify

# 4. 查看实时 CPU/内存占用
make -C kron stats
```

## 本地端点与外部 Blockscout 对接方式

| 用途 | 地址 | 权限说明 |
| :--- | :--- | :--- |
| **公网模拟 RPC 网关（钱包/DApp）** | `http://127.0.0.1:8545` | Nginx njs 强制白名单：仅放行 `eth_*` / `net_*` / `web3_*`（含 Batch 校验），拦截 `debug_*` / `trace_*` / `admin_*` |
| **内部归档 Trace RPC（供外部 Blockscout）** | `http://127.0.0.1:18545` / `ws://127.0.0.1:18546` | 仅监听宿主机回环 `127.0.0.1`，开启 `eth,net,web3,debug,trace,txpool` |
| **共享 Docker 网段（外部 Blockscout 容器直连）** | 网络名 `kron_service_net`：`http://kron-archive-rpc:8545` / `ws://kron-archive-rpc:8546` | 在外部 Blockscout 的 Compose 中声明 `networks: kron_service_net: external: true` 即可直连 |

## 生产主网 4 机部署与 GitHub Actions 打包

生产主网（`chainId = 89600`）的 GitHub Actions 镜像构建与 4 台云服务器（3 验证者 + 1 归档/Caddy 网关）一键初始化和滚动升级文档见 [`kron/deploy/README.md`](deploy/README.md)。
