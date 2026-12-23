# 请在这里放自己的配置

本分发包不附带任何个人订阅 YAML。安装入口固定读取本目录下的 `net.yaml`（即包根目录的 `config/net.yaml`）；请从自己有权使用的订阅导出完整 Clash/mihomo YAML 并放到该位置，建议目录权限 700、文件权限 600。

它必须是完整、可被 mihomo v1.19.30 校验的 YAML，不是订阅 URL、Base64 列表或单节点链接。端口/DNS 设置、首次安装和已安装实例的切换方法见包根目录 `README.md`。

全新安装补齐文件后，在包根目录重跑 `sh install-mihomo.sh`。已成功安装的实例不会因常规重跑而覆盖配置，请使用 README 中针对 `HOME/clashctl-主机名` 的 `clashctl sub add` 方法；原 `switch-sub.sh` 的默认目录和 API 端口对应旧实例，不能直接套用。

不要把填好个人配置的目录或任何节点密钥、订阅链接再次公开分发。
