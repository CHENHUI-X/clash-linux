#!/usr/bin/env bash

CLASHCTL_SRC="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
. "$CLASHCTL_SRC/scripts/preflight.sh"

valid_env
parse_args "$@"

_okcat "安装内核：$CLASHCTL_KERNEL"
_okcat '📦' "安装路径：$CLASHCTL_HOME"

prepare_zip

install_service
install_clashctl

_merge_config
_detect_proxy_port
clashui
[ -z "$(_get_secret)" ] && clashsecret "$(_get_random_val)" >/dev/null
clashsecret

_valid_config "$CLASH_CONFIG_BASE" && {
    CLASHCTL_SUB_URL="file://$CLASH_CONFIG_BASE"
}
clashsub add --use "$CLASHCTL_SUB_URL"
_okcat '🎉' "请执行 source ~/.bashrc 为当前 SHELL 加载 clashctl 命令"

# ── 可选:离线安装 AI 工具 (codex / Claude Code) ──────────────────────────
# 安装包位于 本仓库 ../ai-tools/ 或 archives/,存在即安装;用户可用参数跳过
_ai_pkg() {
    find "${CLASHCTL_SRC}/../ai-tools" "${ARCHIVE_BASE_DIR}" -maxdepth 1 -name "$1" -print -quit 2>/dev/null
}

install_ai_tools() {
    local bin_dir="${HOME}/.local/bin"
    local tmp_dir codex_pkg claude_pkg version

    if [ "$CLASHCTL_SKIP_AI_TOOLS" = "1" ]; then
        _okcat '⏭️ ' "已跳过 AI 工具安装 (CLASHCTL_SKIP_AI_TOOLS=1)"
        return 0
    fi

    mkdir -p "$bin_dir"
    tmp_dir=$(mktemp -d)
    trap 'rm -rf "$tmp_dir"' RETURN

    # codex
    codex_pkg=$(_ai_pkg 'codex-*.tar.gz')
    if [ -n "$codex_pkg" ]; then
        _okcat '🤖' "安装 codex..."
        tar -xzf "$codex_pkg" -C "$tmp_dir" || {
            _failcat "codex 解压失败: $codex_pkg"
        }
        /usr/bin/install -m 755 "$tmp_dir"/codex-* "$bin_dir/codex" 2>/dev/null && {
            version=$("$bin_dir/codex" --version 2>/dev/null | head -1)
            _okcat '✅' "codex 已安装 → $bin_dir/codex ($version)"
        } || _failcat "codex 安装失败"
    else
        _failcat "未找到 codex 安装包，跳过"
    fi

    # Claude Code
    claude_pkg=$(_ai_pkg 'claude-code-*.tgz')
    if [ -n "$claude_pkg" ]; then
        _okcat '🤖' "安装 Claude Code..."
        tar -xzf "$claude_pkg" -C "$tmp_dir" || {
            _failcat "Claude Code 解压失败: $claude_pkg"
        }
        /usr/bin/install -m 755 "$tmp_dir"/package/claude "$bin_dir/claude" 2>/dev/null && {
            version=$("$bin_dir/claude" --version 2>/dev/null | head -1)
            _okcat '✅' "Claude Code 已安装 → $bin_dir/claude ($version)"
        } || _failcat "Claude Code 安装失败"
    else
        _failcat "未找到 Claude Code 安装包，跳过"
    fi

    _okcat '🎉' "AI 工具安装完成，重启终端或 source ~/.bashrc 后即可使用 codex / claude"
}

install_ai_tools
