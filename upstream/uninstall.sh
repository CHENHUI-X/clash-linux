#!/usr/bin/env bash

CLASHCTL_SRC="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
. "$CLASHCTL_SRC/scripts/preflight.sh"
. "$CLASHCTL_SRC/scripts/cmd/off.sh"

! _is_root && tunstatus >&/dev/null && {
    _errorcat "请先关闭 Tun 模式"
    exit
}
uninstall_service

# 清理旧版 sub update --auto 遗留的自管 crontab
command -v crontab >&/dev/null && {
    crontab -l 2>/dev/null | grep -Fv "$CLASHCTL_CRON_TAG" | crontab -
}

/usr/bin/rm -rf "$CLASHCTL_HOME"
revoke_rc

_okcat '✨' "已卸载，相关配置已清除"

# AI 工具 (codex / Claude Code) 不随脚本卸载,仅告知用户
for _ai_bin in codex claude; do
    command -v "$_ai_bin" >&/dev/null && {
        _okcat 'ℹ️' "已保留 $_ai_bin:$(command -v "$_ai_bin") (如需卸载请手动删除)"
    }
done

[ -n "$http_proxy" ] && _failcat '❗' "当前终端仍残留代理环境变量，重开终端即可清除"
