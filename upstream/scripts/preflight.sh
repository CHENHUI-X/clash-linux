#!/usr/bin/env bash

. "$CLASHCTL_SRC/.env"
. "$CLASHCTL_SRC/.env.install"

for lib_file in "$CLASHCTL_SRC"/scripts/lib/*.sh; do
    [ -f "$lib_file" ] || continue
    . "$lib_file"
done

ARCHIVE_BASE_DIR="${CLASHCTL_SRC}/archives"
ZIP_BASE_DIR="${ARCHIVE_BASE_DIR}"

CLASHCTL_CMD_DIR="${CLASHCTL_HOME}/scripts/cmd"

valid_required() {
    local required_cmds=("xz" "pgrep" "pkill" "curl" "tar" 'unzip' 'gzip' 'shuf')
    local missing=()
    for cmd in "${required_cmds[@]}"; do
        command -v "$cmd" >&/dev/null || missing+=("$cmd")
    done

    command -v ss >&/dev/null || command -v netstat >&/dev/null || missing+=("ss/netstat")
    command -v ip >&/dev/null || command -v hostname >&/dev/null || missing+=("ip/hostname")

    [ ${#missing[@]} -eq 0 ] || _errorcat "请先安装以下命令：${missing[*]}" || exit
}

valid_env() {
    valid_required

    [ -d "$CLASHCTL_HOME" ] && {
        _errorcat "请先执行卸载脚本,以清除安装路径：$CLASHCTL_HOME"
        exit
    }

    local _d="$CLASHCTL_HOME"
    while [[ ! -d "$_d" ]]; do _d="$(dirname "$_d")"; done
    [[ -w "$_d" ]] || _errorcat "${CLASHCTL_HOME}：当前路径不可用，请在 .env.install 中更换安装路径。" || exit
}

parse_args() {
    for arg in "$@"; do
        case $arg in
        mihomo)
            CLASHCTL_KERNEL=mihomo
            ;;
        clash)
            CLASHCTL_KERNEL=clash
            ;;
        http*)
            CLASHCTL_SUB_URL=$arg
            ;;
        esac
    done
}

prepare_zip() {
    load_zip >&/dev/null
    local required_zips=()
    case "${CLASHCTL_KERNEL}" in
    clash)
        [ ! -f "$ZIP_CLASH" ] && required_zips+=("clash")
        ;;
    mihomo | *)
        [ ! -f "$ZIP_MIHOMO" ] && required_zips+=("mihomo")
        ;;
    esac
    [ ! -f "$ZIP_YQ" ] && required_zips+=("yq")
    [ ! -f "$ZIP_SUBCONVERTER" ] && required_zips+=("subconverter")

    download_zip "${required_zips[@]}"

    case "${CLASHCTL_KERNEL}" in
    clash)
        ZIP_KERNEL="$ZIP_CLASH"
        ;;
    mihomo | *)
        ZIP_KERNEL="$ZIP_MIHOMO"
        ;;
    esac
    BIN_KERNEL="${BIN_BASE_DIR}/$CLASHCTL_KERNEL"
    unzip_zip
}
load_zip() {
    local matches=()
    shopt -s nullglob
    matches=("${ZIP_BASE_DIR}"/clash*)
    ZIP_CLASH="${matches[0]:-}"
    matches=("${ZIP_BASE_DIR}"/mihomo*)
    ZIP_MIHOMO="${matches[0]:-}"
    matches=("${ZIP_BASE_DIR}"/yq*)
    ZIP_YQ="${matches[0]:-}"
    matches=("${ZIP_BASE_DIR}"/subconverter*)
    ZIP_SUBCONVERTER="${matches[0]:-}"
    shopt -u nullglob
}
_fetch_latest_tag() {
    local repo=$1
    local body
    body=$(curl -sSL --fail --max-time 10 --retry 1 -H 'Accept: application/vnd.github+json' \
        "https://api.github.com/repos/${repo}/releases/latest" 2>/dev/null)

    # 直连 api.github.com 失败时，尝试通过加速源代理请求（并非所有代理都支持 api.github.com，逐个尝试直到成功）
    [ -n "$body" ] || {
        local proxy
        for proxy in ${GH_PROXY:+$GH_PROXY} $GH_PROXY_CANDIDATES; do
            [ "$proxy" = auto ] && continue
            body=$(curl -sSL --fail --max-time 10 --retry 1 -H 'Accept: application/vnd.github+json' \
                "${proxy%/}/https://api.github.com/repos/${repo}/releases/latest" 2>/dev/null)
            [ -n "$body" ] && break
        done
    }

    [ -n "$body" ] || return 1
    local tag
    tag=$(printf '%s' "$body" | grep -oE '"tag_name"[[:space:]]*:[[:space:]]*"[^"]+"' | head -1 |
        sed -E 's/.*"([^"]+)"[[:space:]]*$/\1/')
    [ -n "$tag" ] && printf '%s\n' "$tag"
}

_resolve_version() {
    local varname=$1 repo=$2
    local local_version="${!varname}"
    local check_latest="${CLASHCTL_CHECK_LATEST_VERSION:-1}"
    local latest_failed=0

    case "$check_latest" in
    1)
        local tag
        tag=$(_fetch_latest_tag "$repo") && {
            printf -v "$varname" '%s' "$tag"
            _okcat '🏷️ ' "${repo} → $tag（最新版本）"
            return 0
        }
        latest_failed=1
        ;;
    esac

    [ -n "$local_version" ] && {
        if [ "$latest_failed" -ne 0 ] && [ "${CLASHCTL_LATEST_VERSION_FALLBACK_WARNED:-0}" -eq 0 ]; then
            _errorcat '⚠️ ' "依赖最新版本查询失败，已回退到指定版本" || true
            CLASHCTL_LATEST_VERSION_FALLBACK_WARNED=1
        fi
        printf -v "$varname" '%s' "$local_version"
        _okcat '🏷️ ' "${repo} → $local_version（指定版本）"
        return 0
    }

    if [ "$latest_failed" -ne 0 ]; then
        _errorcat "${repo} 最新版本查询失败，且未在 .env.install 指定 $varname"
    else
        _errorcat "${repo} 未指定版本，请在 .env.install 手动指定 $varname"
    fi
    return 1
}

GH_PROXY_CANDIDATES="${GH_PROXY_CANDIDATES:-https://ghfast.top https://gh.zwy.one https://ghproxy.cxkpro.top https://cdn.crashmc.com https://gh-proxy.com https://gh.llkk.cc https://ghproxy.net https://gh-proxy.org}"
GH_PROXY_PROBE_TIMEOUT="${GH_PROXY_PROBE_TIMEOUT:-5}"
_GH_PROXY_RESOLVED=""
_GH_PROXY_TRIED=0
_GH_PROXY_DEAD="" # 空格分隔，本次运行中已确认不可用的加速源，避免各文件重复踩坑

_gh_proxy_is_dead() {
    [ -n "$1" ] || return 1
    case " $_GH_PROXY_DEAD " in
    *" $1 "*) return 0 ;;
    esac
    return 1
}
_gh_proxy_mark_dead() {
    [ -n "$1" ] && ! _gh_proxy_is_dead "$1" && _GH_PROXY_DEAD="$_GH_PROXY_DEAD $1"
}

# 探测单个加速源是否可用：拉取一个已知的小文件，快速判活
_probe_gh_proxy() {
    local proxy=$1
    curl -sS -o /dev/null --max-time "$GH_PROXY_PROBE_TIMEOUT" --retry 0 \
        -w '%{http_code}' \
        "${proxy%/}/https://raw.githubusercontent.com/MetaCubeX/mihomo/main/README.md" 2>/dev/null |
        grep -qE '^(200|301|302)$'
}

# 确定本次安装使用的加速源，结果缓存于 _GH_PROXY_RESOLVED（仅探测一次）：
# - GH_PROXY 手动指定为固定地址（非 auto/空）时直接使用；
# - 否则从 GH_PROXY_CANDIDATES 中依次探测，选用首个可用的（探测失败的顺带记入黑名单）。
_ensure_gh_proxy() {
    if [ -n "$GH_PROXY" ] && [ "$GH_PROXY" != auto ]; then
        _GH_PROXY_RESOLVED=$GH_PROXY
        return 0
    fi

    [ "$_GH_PROXY_TRIED" -eq 1 ] && {
        [ -n "$_GH_PROXY_RESOLVED" ]
        return $?
    }
    _GH_PROXY_TRIED=1

    _okcat '🔎' "自动探测可用的 GitHub 加速代理..."
    local candidate
    for candidate in $GH_PROXY_CANDIDATES; do
        if _probe_gh_proxy "$candidate"; then
            _okcat '✅' "已选用代理：$candidate"
            _GH_PROXY_RESOLVED=$candidate
            return 0
        fi
        _failcat '⏭️ ' "代理不可用，跳过：$candidate"
        _gh_proxy_mark_dead "$candidate"
    done

    _errorcat '⚠️ ' "未探测到可用代理，将尝试直连 GitHub"
    _GH_PROXY_RESOLVED=""
    return 1
}

# 下载单个文件：按 [已选代理 → 其余候选代理 → 直连] 顺序重试，
# 某个来源下载失败（含超时）时自动切换下一个并记入黑名单（后续文件不再重试），
# 避免死等同一个失效的中转源。一旦下载成功，会更新 _GH_PROXY_RESOLVED，后续文件优先复用它。
_gh_download() {
    local url=$1 target=$2
    _ensure_gh_proxy

    local -a candidates=()
    if [ -n "$_GH_PROXY_RESOLVED" ] && ! _gh_proxy_is_dead "$_GH_PROXY_RESOLVED"; then
        candidates+=("$_GH_PROXY_RESOLVED")
    fi
    local c
    for c in $GH_PROXY_CANDIDATES; do
        [ "$c" = "$_GH_PROXY_RESOLVED" ] && continue
        _gh_proxy_is_dead "$c" && continue
        candidates+=("$c")
    done
    candidates+=("") # 直连兜底

    local proxy full_url
    for proxy in "${candidates[@]}"; do
        full_url="${proxy:+${proxy%/}/}${url}"
        _okcat '⏳' "正在下载：$full_url"
        curl \
            --progress-bar \
            --show-error \
            --fail \
            --insecure \
            --location \
            --max-time "$CLASHCTL_DOWNLOAD_TIMEOUT" \
            --retry 1 \
            --output "$target" \
            "$full_url" && {
            _GH_PROXY_RESOLVED=$proxy
            return 0
        }
        rm -f "$target"
        _gh_proxy_mark_dead "$proxy"
        _failcat "下载失败，切换下一个来源重试..."
    done

    _errorcat "所有代理及直连均下载失败：$url"
    return 1
}

download_zip() {
    (($#)) || return 0
    local url_clash url_mihomo url_yq url_subconverter
    local arch=$(uname -m)

    CLASHCTL_LATEST_VERSION_FALLBACK_WARNED=0
    case "${CLASHCTL_CHECK_LATEST_VERSION:-1}" in
    1) _okcat '🔎' "查询依赖最新版本..." ;;
    esac
    local item
    for item in "$@"; do
        case $item in
        mihomo) _resolve_version VERSION_MIHOMO MetaCubeX/mihomo || exit ;;
        yq) _resolve_version VERSION_YQ mikefarah/yq || exit ;;
        subconverter) _resolve_version VERSION_SUBCONVERTER "$SUBCONVERTER_REPO" || exit ;;
        esac
    done

    case "$arch" in
    x86_64)
        local flags=$(grep -m1 '^flags' /proc/cpuinfo)
        local level=v1
        grep -qw sse4_2 <<<"$flags" && grep -qw popcnt <<<"$flags" && level=v2
        grep -qw avx2 <<<"$flags" && grep -qw fma <<<"$flags" && level=v3
        VERSION_MIHOMO=${level}-$VERSION_MIHOMO

        url_clash=https://github.com/nelvko/clash-for-linux-install/releases/download/clash/clash-linux-amd64-2023.08.17.gz
        url_mihomo=https://github.com/MetaCubeX/mihomo/releases/download/${VERSION_MIHOMO##*-}/mihomo-linux-amd64-${VERSION_MIHOMO}.gz
        url_yq=https://github.com/mikefarah/yq/releases/download/${VERSION_YQ}/yq_linux_amd64.tar.gz
        url_subconverter=https://github.com/${SUBCONVERTER_REPO}/releases/download/${VERSION_SUBCONVERTER}/subconverter_linux64.tar.gz
        ;;
    *86*)
        url_clash=https://github.com/nelvko/clash-for-linux-install/releases/download/clash/clash-linux-386-2023.08.17.gz
        url_mihomo=https://github.com/MetaCubeX/mihomo/releases/download/${VERSION_MIHOMO##*-}/mihomo-linux-386-${VERSION_MIHOMO}.gz
        url_yq=https://github.com/mikefarah/yq/releases/download/${VERSION_YQ}/yq_linux_386.tar.gz
        url_subconverter=https://github.com/${SUBCONVERTER_REPO}/releases/download/${VERSION_SUBCONVERTER}/subconverter_linux32.tar.gz
        ;;
    armv*)
        url_clash=https://github.com/nelvko/clash-for-linux-install/releases/download/clash/clash-linux-armv5-2023.08.17.gz
        url_mihomo=https://github.com/MetaCubeX/mihomo/releases/download/${VERSION_MIHOMO##*-}/mihomo-linux-armv7-${VERSION_MIHOMO}.gz
        url_yq=https://github.com/mikefarah/yq/releases/download/${VERSION_YQ}/yq_linux_arm.tar.gz
        url_subconverter=https://github.com/${SUBCONVERTER_REPO}/releases/download/${VERSION_SUBCONVERTER}/subconverter_armv7.tar.gz
        ;;
    aarch64)
        url_clash=https://github.com/nelvko/clash-for-linux-install/releases/download/clash/clash-linux-arm64-2023.08.17.gz
        url_mihomo=https://github.com/MetaCubeX/mihomo/releases/download/${VERSION_MIHOMO##*-}/mihomo-linux-arm64-${VERSION_MIHOMO}.gz
        url_yq=https://github.com/mikefarah/yq/releases/download/${VERSION_YQ}/yq_linux_arm64.tar.gz
        url_subconverter=https://github.com/${SUBCONVERTER_REPO}/releases/download/${VERSION_SUBCONVERTER}/subconverter_aarch64.tar.gz
        ;;
    *)
        _errorcat "未知的架构版本：$arch，请自行下载对应版本至 ${ZIP_BASE_DIR} 目录" || exit
        ;;
    esac

    local -A urls=(
        [clash]="$url_clash"
        [mihomo]="$url_mihomo"
        [yq]="$url_yq"
        [subconverter]="$url_subconverter"
    )

    local item target_zips=() level=
    _okcat '🖥️ ' "系统架构：$arch $level"
    for item in "$@"; do
        local url="${urls[$item]}"
        local target="${ZIP_BASE_DIR}/$(basename "$url")"
        _gh_download "$url" "$target"
        target_zips+=("$target")
    done
    valid_zip "${target_zips[@]}"
    load_zip >&/dev/null
}
valid_zip() {
    (($#)) || return 1
    local zip fail_zips=()
    for zip in "$@"; do
        gzip -tq "$zip" || unzip -tqq "$zip" || fail_zips+=("$zip")
    done

    [ ${#fail_zips[@]} -eq 0 ] || _errorcat "文件验证失败：${fail_zips[*]} 请删除后重试，或自行下载对应版本至 ${ZIP_BASE_DIR} 目录" || exit
}
unzip_zip() {
    valid_zip "$ZIP_KERNEL" "$ZIP_YQ" "$ZIP_SUBCONVERTER" "$ZIP_UI"
    /usr/bin/install -D <(gzip -dc "$ZIP_KERNEL") "$BIN_KERNEL"
    tar -xf "$ZIP_YQ" -C "${BIN_BASE_DIR}"
    /bin/mv -f "${BIN_BASE_DIR}"/yq_* "${BIN_BASE_DIR}/yq"
    tar -xf "$ZIP_SUBCONVERTER" -C "$BIN_BASE_DIR"
    /bin/cp "$BIN_SUBCONVERTER_DIR/pref.example.yml" "$BIN_SUBCONVERTER_CONFIG"
    unzip -oqq "$ZIP_UI" -d "$CLASH_RESOURCES_DIR" 2>/dev/null || tar -xf "$ZIP_UI" -C "$CLASH_RESOURCES_DIR"
}

_set_envs() {
    _set_env INIT_TYPE "$INIT_TYPE"
    _set_env CLASHCTL_KERNEL "$CLASHCTL_KERNEL"
}

install_clashctl() {
    local target_dir=$CLASHCTL_HOME
    local resource

    /usr/bin/install -d \
        "$target_dir/bin" \
        "$target_dir/scripts" \
        "$target_dir/resources"

    touch "$CLASH_CONFIG_BASE"

    /usr/bin/install -m 644 "$CLASHCTL_SRC/.env" "$target_dir/.env" && _set_envs
    /usr/bin/install -m 755 "$CLASHCTL_SRC/uninstall.sh" "$target_dir/uninstall.sh"

    /bin/cp -a "$CLASHCTL_SRC/scripts/cmd" "$target_dir/scripts/"
    /bin/cp -a "$CLASHCTL_SRC/scripts/lib" "$target_dir/scripts/"
    /bin/cp -a "$CLASHCTL_SRC/scripts/init" "$target_dir/scripts/"

    for resource in "$CLASHCTL_SRC"/resources/*; do
        /bin/cp -r "$resource" "$target_dir/resources/"
    done
    apply_rc
}

detect_rc() {
    command -v bash >&/dev/null && {
        SHELL_RC_BASH="${HOME}/.bashrc"
    }
    command -v zsh >&/dev/null && {
        SHELL_RC_ZSH="${HOME}/.zshrc"
    }
    command -v fish >&/dev/null && {
        SHELL_RC_FISH="${HOME}/.config/fish/conf.d/clashctl.fish"
    }
}
apply_rc() {
    detect_rc

    local source_clashctl=$(
        cat <<EOF
export CLASHCTL_HOME=$CLASHCTL_HOME
. \$CLASHCTL_HOME/scripts/cmd/clashctl.sh
EOF
    )

    local rc written=()
    for rc in "$SHELL_RC_BASH" "$SHELL_RC_ZSH"; do
        [ ! -e "$rc" ] && continue

        [ "$(tail -c 1 -- "$rc" | wc -l)" -eq 0 ] && {
            printf '\n' >>"$rc"
        }

        printf '%s\n' "$source_clashctl" >>"$rc"

        written+=("$rc")
    done

    [ -n "$SHELL_RC_FISH" ] && {
        mkdir -p -- "$(dirname -- "$SHELL_RC_FISH")"
        local fish_quoted=${CLASHCTL_HOME//\\/\\\\}
        fish_quoted=${fish_quoted//\'/\\\'}
        {
            printf "# clashctl shell-rc (managed by install.sh, do not edit)\n"
            printf "set -gx CLASHCTL_HOME '%s'\n\n" "$fish_quoted"
            cat -- "$CLASHCTL_CMD_DIR/clashctl.fish"
        } >"$SHELL_RC_FISH"
        chmod 0644 -- "$SHELL_RC_FISH"
        written+=("$SHELL_RC_FISH")
    }

    [ ${#written[@]} -gt 0 ] && _okcat '📄' "已写入 shell 配置：${written[*]}"
    . "$CLASHCTL_CMD_DIR"/clashctl.sh
}
revoke_rc() {
    detect_rc

    local rc
    for rc in "$SHELL_RC_BASH" "$SHELL_RC_ZSH"; do
        [ ! -f "$rc" ] && continue
        sed -i.bak --follow-symlinks '/CLASHCTL_HOME/d' "$rc" 2>/dev/null
    done

    [ -n "$SHELL_RC_FISH" ] && rm -f -- "$SHELL_RC_FISH" 2>/dev/null
}
