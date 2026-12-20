# KRON 主网 4 机生产部署与一键升级指南

本目录存放 KRON 主网（`chainId = 89600`）的生产 Docker 编排、宿主机初始化脚本、节点一键拉镜像部署脚本以及 `kron-archive-1` 的 Caddy 配置。

## 架构概览

| 主机 | 角色 | 网络与端口 | 存储路径 |
| :--- | :--- | :--- | :--- |
| `kron-node-1 / 2 / 3` | 纯内网出块验证者 (`2C4G`) | `network_mode: host`，仅内网 VPC 放行 `30303`（TCP/UDP），**关闭全部 HTTP/WS RPC** | `/data`（100G 数据盘） |
| `kron-archive-1` | 归档 RPC + Nginx 白名单网关 + Caddy (`4C16G`) | 公网 `80/443`（Caddy）-> `127.0.0.1:8545`（Nginx njs 白名单）-> `archive-rpc`；本机 `127.0.0.1:18545/18546` 及 `kron_service_net` 专供同机外部 Blockscout | `/data`（500G 数据盘） |

## 1. GitHub Actions 自动打包

推送到 `kron/*` 分支或打 `kron-v*` 标签（例如 `kron-v1.8.2-1`，避免触发上游 `v*` 发布流）时，[`.github/workflows/kron-docker.yml`](../../.github/workflows/kron-docker.yml) 自动编译 `linux/amd64` 镜像并推送到 `ghcr.io/kron-chain/kron-geth`。

> 首次在 Fork 仓库使用前：确认已在 GitHub 仓库的 **Actions** 页启用工作流，且在 GitHub 组织包设置中将 `kron-geth` 包可见性设为 **Public**，服务器即可免登录直接 `docker pull`。

## 2. 日常一键拉镜像部署 / 滚动升级

每台服务器的 `/data/kron/deploy/deploy.sh` 均支持一键拉取指定版本镜像并重启。升级时**务必按以下顺序逐台滚动**（先归档机，再逐台升级验证者，确保任意时刻至少有 2 台验证者在线出块）：

```bash
# 1. 先升级归档机
ssh kron-archive-1 "cd /data/kron/deploy && sudo ./deploy.sh archive --tag kron-v1.8.2"

# 2. 逐台升级验证者（每台重启后等待 5 秒观察出块正常再升下一台）
ssh kron-node-1 "cd /data/kron/deploy && sudo ./deploy.sh validator --tag kron-v1.8.2"
ssh kron-node-2 "cd /data/kron/deploy && sudo ./deploy.sh validator --tag kron-v1.8.2"
ssh kron-node-3 "cd /data/kron/deploy && sudo ./deploy.sh validator --tag kron-v1.8.2"

# 查看状态与最新敲定高度
ssh kron-archive-1 "cd /data/kron/deploy && sudo ./deploy.sh status"
```

## 3. 绑定域名开启自动 HTTPS（Caddy）

将域名 A 记录解析到 `kron-archive-1` 后，编辑 `/etc/caddy/Caddyfile`，取消注释 `rpc.your-domain.com`（及未来 Blockscout 的 `scan.your-domain.com`）并替换为实际域名，然后热加载：

```bash
ssh kron-archive-1 "sudo caddy validate --config /etc/caddy/Caddyfile && sudo systemctl reload caddy"
```

## 4. 连接未来的独立 Blockscout 项目

在 `kron-archive-1` 上部署独立 Blockscout 仓库时，任选其一即可调用 `debug_traceTransaction`（不经过公网限流网关）：

- **方式 A（推荐，加入共享 Docker 网络）**：在 Blockscout Compose 中声明外部网络 `kron_service_net`，配置 `ETHEREUM_JSONRPC_HTTP_URL=http://kron-archive-rpc:8545`、`ETHEREUM_JSONRPC_WS_URL=ws://kron-archive-rpc:8546`。
- **方式 B（宿主机回环）**：连接 `http://127.0.0.1:18545` / `ws://127.0.0.1:18546`。

## 5. 验证者密钥离线备份（请由管理员本人离线执行）

3 台验证者的加密 keystore 与密码仅保存在各自服务器的 `/data/kron/data/keystore`、`/data/kron/data/bls` 与 `/data/kron/secrets` 中（权限 `0600`）。建议管理员本人在离线可信终端定期加密备份，防止单机云盘误删丢失出块身份与出块奖励。
