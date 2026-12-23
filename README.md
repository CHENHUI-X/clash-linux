# Clash / mihomo 离线安装包

## 安装与验证

```bash
tar -xzf clash-linux.tar.gz
cd clash-linux
sha256sum -c SHA256SUMS
mkdir -p config
chmod 700 config
# 配置来源：Mac 上 Clash 客户端「Profiles/配置」中当前启用的 profile，复制或导出其 YAML/config.yaml。
# 须含 proxies/proxy-groups/rules 等完整配置，不是订阅 URL 文本；用 scp/U盘等传到 Linux 后替换下方源路径，复制为 config/net.yaml。
cp /绝对路径/自己的完整配置.yaml config/net.yaml
chmod 600 config/net.yaml
sh install-mihomo.sh
```

配置必须是自己的完整 Clash/mihomo YAML，不是订阅链接或节点列表。缺少配置时先补齐，再重跑同一命令。使用当前普通用户安装，不要 sudo；安装到 `$HOME/clashctl-$(hostname -s)`，并配置新 Bash 终端自动启用代理。

安装成功后打开新的 Bash 终端验证：

```bash
clashctl status
clashctl ui
# 需要时：clashctl on / clashctl off
# 在本机查看面板密钥：clashctl secret（不要分享输出）
```

## 更换配置

把自己的新完整 YAML 放回 `config/net.yaml` 并保持权限 600，在本包目录用 Bash 执行：

```bash
export CLASHCTL_HOME="$HOME/clashctl-$(hostname -s)"
. "$CLASHCTL_HOME/scripts/cmd/clashctl.sh"
clashctl sub add --name self --raw --use "file://$(pwd -P)/config/net.yaml"
clashctl status
```

保留这个本地配置文件供后续更新使用。重跑安装器不会常规覆盖已安装配置；`switch-sub.sh` 对应旧实例目录和 API 8055，不适用于本入口的 8099。

## 关键提醒

- 仅适用 Linux **x86-64-v3** CPU；需已有 `bash curl ss awk gzip tar unzip install flock od` 等系统工具。
- 预留端口 **7890/7891/7892/7897/1053/8099**；自己的基础配置需保留 `port: 7897`、`socks-port: 7891`、`redir-port: 7892` 并启用 DNS。安装器设置混合代理 7890、管理 API **0.0.0.0:8099**、DNS **0.0.0.0:1053**，务必用防火墙限制访问；面板为 `http://<服务器IP>:8099/ui/`。
- 安装最后会测试外网代理；远程规则/节点提供者仍可能需要网络，离线依赖齐全不代表全程可断网。
- 本包保留完整 `upstream/`，不含个人配置或整个 `ai-tools/`；不要再次分发填入个人配置的目录。推荐上述包装入口，不要混用 `upstream/install.sh`。

## 上游与许可

基于 [nelvko/clash-for-linux-install](https://github.com/nelvko/clash-for-linux-install)（MIT）；本仓库为独立脱敏离线分发版，非上游官方发行版。原始署名与许可见 [LICENSE](LICENSE) 和 `upstream/LICENSE`。
