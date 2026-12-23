#!/bin/sh
set -eu

if [ -n "${SUDO_USER:-}" ] && [ "$SUDO_USER" != root ]; then
    echo '请不要使用 sudo，直接用当前登录用户运行此脚本。' >&2
    exit 1
fi
for command in bash curl ss awk gzip tar unzip install flock od; do
    command -v "$command" >/dev/null 2>&1 || { echo "缺少命令：$command" >&2; exit 1; }
done

src=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd -P)
package="$src/upstream"
dst="$HOME/clashctl-$(hostname -s)"
export CLASHCTL_HOME="$dst"
umask 077

# Sanitized distribution: no personal subscription is bundled.
if [ ! -s "$src/config/net.yaml" ]; then
    echo '本分发包不含个人订阅配置。请将自己的完整 Clash/mihomo YAML 配置放到：' >&2
    printf '  %s\n' "$src/config/net.yaml" >&2
    echo '可从 Mac 的 Clash 客户端「Profiles/配置」复制或导出当前 profile 的完整 YAML/config.yaml（含 proxies/proxy-groups/rules 等），用 scp/U盘等传到此处；不要只填订阅 URL 文本。' >&2
    echo '请使用 chmod 600 config/net.yaml 保护该文件，然后在本目录重跑 sh install-mihomo.sh。' >&2
    echo '格式、端口要求及已安装后的切换方法请先阅读 README.md。' >&2
    # Fail before creating a partial installation; retain existing-install behavior.
    if [ ! -e "$dst" ]; then
        exit 1
    fi
else
    echo '正在使用 config/net.yaml；请确认其中仅包含你有权使用的配置。'
fi

check_ports() {
    ports=$(ss -H -lntup | awk '$5 ~ /:(7890|7891|7892|7897|1053|8099)$/')
    if [ -n "$ports" ]; then
        printf '所需端口已被占用：\n%s\n' "$ports" >&2
        echo '查看占用进程：sudo ss -lntup | grep -E ":(7890|7891|7892|7897|1053|8099)([[:space:]]|$)"' >&2
        echo '请确认进程用途后再停止；clashctl off 只停止当前安装的 Clash。' >&2
        return 1
    fi
}

if [ ! -e "$dst" ]; then
    [ "$(uname -m)" = x86_64 ] || { echo '现有 mihomo 内核仅支持 x86_64。' >&2; exit 1; }
    check_ports

    mkdir -m 700 "$dst"
    mkdir "$dst/bin" "$dst/scripts" "$dst/resources"
    cp -R "$package/scripts/cmd" "$package/scripts/lib" "$package/scripts/init" "$dst/scripts/"
    cp -R "$package/resources/." "$dst/resources/"
    cp "$package/.env" "$dst/.env"
    sed -i 's/^CLASHCTL_KERNEL=.*/CLASHCTL_KERNEL=mihomo/; s/^INIT_TYPE=.*/INIT_TYPE=nohup/' "$dst/.env"
    gzip -dc "$package/archives/mihomo-linux-amd64-v3-v1.19.30.gz" > "$dst/bin/mihomo"
    chmod 700 "$dst/bin/mihomo"
    tar -xzf "$package/archives/yq_linux_amd64.tar.gz" -C "$dst/bin" ./yq_linux_amd64
    mv "$dst/bin/yq_linux_amd64" "$dst/bin/yq"
    tar -xzf "$package/archives/subconverter_linux64.tar.gz" -C "$dst/bin"
    cp "$dst/bin/subconverter/pref.example.yml" "$dst/bin/subconverter/pref.yml"
    unzip -oq "$package/archives/dist.zip" -d "$dst/resources"
    install -m 600 "$src/config/net.yaml" "$dst/resources/config.yaml"
    secret=$(od -An -N24 -tx1 /dev/urandom | tr -d ' \n')
    SECRET="$secret" "$dst/bin/yq" -i '.external-controller = "0.0.0.0:8099" | .secret = strenv(SECRET)' "$dst/resources/mixin.yaml"
    unset secret

    cat > "$dst/scripts/local-overrides.sh" <<'EOF'
service_is_active() {
    local pid exe
    [ -r "$CLASH_RESOURCES_DIR/mihomo.pid" ] || return 1
    read -r pid < "$CLASH_RESOURCES_DIR/mihomo.pid"
    [[ "$pid" =~ ^[0-9]+$ ]] || return 1
    exe=$(readlink -f "/proc/$pid/exe" 2>/dev/null) || return 1
    [ "$exe" = "$(readlink -f "$BIN_KERNEL")" ]
}
service_start() {
    service_is_active && return 0
    nohup "$BIN_KERNEL" -d "$CLASH_RESOURCES_DIR" -f "$CLASH_CONFIG_RUNTIME" </dev/null >"$CLASH_RESOURCES_DIR/mihomo.log" 2>&1 &
    printf '%s\n' "$!" > "$CLASH_RESOURCES_DIR/mihomo.pid"
    sleep 1
    service_is_active
}
service_stop() {
    service_is_active || return 0
    local pid
    read -r pid < "$CLASH_RESOURCES_DIR/mihomo.pid"
    kill "$pid"
}
clashui() {
    service_is_active || { echo 'Clash 尚未启动，请执行 clashctl on'; return 1; }
    echo '管理面板：http://<服务器IP>:8099/ui/'
    echo '查看面板密钥：clashctl secret'
}
set_system_proxy() {
    export http_proxy=http://127.0.0.1:7890
    export https_proxy="$http_proxy" HTTP_PROXY="$http_proxy" HTTPS_PROXY="$http_proxy"
    export all_proxy=socks5h://127.0.0.1:7890 ALL_PROXY=socks5h://127.0.0.1:7890
    no_proxy="${no_proxy:-${NO_PROXY:-}}"
    export no_proxy="${no_proxy:+$no_proxy,}localhost,127.0.0.1,::1,.didichuxing.com,.xiaojukeji.com"
    export NO_PROXY="$no_proxy"
}
EOF
    printf '\n. "$CLASHCTL_HOME/scripts/local-overrides.sh"\n' >> "$dst/scripts/cmd/clashctl.sh"
    echo '检查 Clash 配置……'
    bash -c '. "$CLASHCTL_HOME/scripts/cmd/clashctl.sh"; _merge_config'
    touch "$dst/.installed"
elif [ ! -f "$dst/.installed" ]; then
    echo "安装目录不完整，不会覆盖：$dst" >&2
    exit 1
fi

if [ "$("$dst/bin/yq" '.mixed-port' "$dst/resources/runtime.yaml")" = 7898 ] &&
   [ "$("$dst/bin/yq" '.external-controller' "$dst/resources/runtime.yaml")" = 127.0.0.1:18055 ]; then
    echo '正在迁移旧版 Clash 配置……'
    check_ports

    # The previous installer changed these values and removed the three proxy ports.
    backup=$(mktemp -d "$dst/.migration.XXXXXX")
    cp "$dst/resources/config.yaml" "$backup/config.yaml"
    cp "$dst/resources/mixin.yaml" "$backup/mixin.yaml"
    cp "$dst/resources/runtime.yaml" "$backup/runtime.yaml"
    cp "$dst/scripts/local-overrides.sh" "$backup/local-overrides.sh"
    bash -c '. "$CLASHCTL_HOME/scripts/cmd/clashctl.sh"; service_stop'
    if ! (
        SOURCE_CONFIG="$src/config/net.yaml" "$dst/bin/yq" -i '
            .port = load(strenv(SOURCE_CONFIG)).port |
            .socks-port = load(strenv(SOURCE_CONFIG)).socks-port |
            .redir-port = load(strenv(SOURCE_CONFIG)).redir-port
        ' "$dst/resources/config.yaml" &&
        "$dst/bin/yq" -i '.mixed-port = 7890 | .external-controller = "0.0.0.0:8099" | .dns.listen = "0.0.0.0:1053"' "$dst/resources/mixin.yaml" &&
        sed -i 's/7898/7890/g; s/18055/8099/g' "$dst/scripts/local-overrides.sh" &&
        bash -c '. "$CLASHCTL_HOME/scripts/cmd/clashctl.sh"; _merge_config'
    ); then
        cp "$backup/config.yaml" "$dst/resources/config.yaml"
        cp "$backup/mixin.yaml" "$dst/resources/mixin.yaml"
        cp "$backup/runtime.yaml" "$dst/resources/runtime.yaml"
        cp "$backup/local-overrides.sh" "$dst/scripts/local-overrides.sh"
        echo '迁移失败，已恢复原配置。请检查上面的错误信息。' >&2
        exit 1
    fi
    if [ -f "$HOME/.bashrc" ]; then
        sed -i 's@flock "\$CLASHCTL_HOME/start.lock"@flock -o "\$CLASHCTL_HOME/start.lock"@g' "$HOME/.bashrc"
    fi
    echo "旧配置已备份到：$backup"
fi

if [ "$("$dst/bin/yq" '.mixed-port' "$dst/resources/runtime.yaml")" = 7890 ] &&
   [ "$("$dst/bin/yq" '.external-controller' "$dst/resources/runtime.yaml")" = 127.0.0.1:8099 ]; then
    echo '正在开放管理面板的服务器 IP 访问……'
    backup=$(mktemp "$dst/resources/.mixin.XXXXXX")
    cp "$dst/resources/mixin.yaml" "$backup"
    if ! ("$dst/bin/yq" -i '.external-controller = "0.0.0.0:8099"' "$dst/resources/mixin.yaml" &&
          bash -c '. "$CLASHCTL_HOME/scripts/cmd/clashctl.sh"; _merge_config'); then
        cp "$backup" "$dst/resources/mixin.yaml"
        echo '面板配置更新失败，已恢复原配置。' >&2
        exit 1
    fi
    bash -c '. "$CLASHCTL_HOME/scripts/cmd/clashctl.sh"; if service_is_active; then service_stop; sleep 1; fi'
fi

if [ "$("$dst/bin/yq" '.mixed-port' "$dst/resources/runtime.yaml")" != 7890 ] ||
   [ "$("$dst/bin/yq" '.external-controller' "$dst/resources/runtime.yaml")" != 0.0.0.0:8099 ]; then
    echo "检测到旧版安装：$dst。现有服务和配置未修改，需要先迁移端口。" >&2
    exit 1
fi

cat > "$dst/scripts/ui-info.sh" <<'EOF'
clashui() {
    local ip found=
    service_is_active || echo 'Clash 尚未启动，请执行 clashctl on。'
    for ip in $(hostname -I 2>/dev/null); do
        case "$ip" in
            *:*) continue ;;
            127.*) continue ;;
        esac
        echo "管理面板：http://$ip:8099/ui/"
        found=1
    done
    [ -n "$found" ] || echo '管理面板：http://<服务器IP>:8099/ui/'
    echo '面板连接配置：协议 http；主机填上述服务器 IP；端口 8099；二级路径留空。'
    echo '密码请在此服务器执行：clashctl secret'
    echo '浏览器应直连服务器 IP；127.0.0.1 指浏览器所在的电脑。'
}
EOF
if ! grep -Fq '. "$CLASHCTL_HOME/scripts/ui-info.sh"' "$dst/scripts/local-overrides.sh"; then
    printf '\n. "$CLASHCTL_HOME/scripts/ui-info.sh"\n' >> "$dst/scripts/local-overrides.sh"
fi

# Serialize startup when several terminals open at once.
if ! flock -o "$dst/start.lock" bash -c '
    . "$CLASHCTL_HOME/scripts/cmd/clashctl.sh"
    if service_is_active; then
        read -r pid < "$CLASH_RESOURCES_DIR/mihomo.pid"
        if ! ss -H -lntp | awk -v pid="$pid" '\''
            index($0, "pid=" pid ",") {
                if ($4 == "0.0.0.0:8099") ui=1
                port=$4; sub(/^.*:/, "", port); found[port]=1
            }
            END {
                split("7890 7891 7892 7897 1053", required, " ")
                for (i=1; i<=5; i++) if (!found[required[i]]) exit 1
                exit !ui
            }'\''; then
            echo "检测到 Clash 监听地址或端口不完整，正在重启……"
            service_stop
            sleep 1
        fi
    fi
    service_start
'; then
    echo "Clash 启动失败，查看日志：tail -n 30 $dst/resources/mihomo.log" >&2
    exit 1
fi
pid=$(cat "$dst/resources/mihomo.pid")
if ! ss -H -lntp | awk -v pid="$pid" '$4 == "0.0.0.0:8099" && index($0, "pid=" pid ",") {found=1} END {exit !found}'; then
    echo 'Clash 已启动，但管理面板未监听 0.0.0.0:8099，请检查端口占用和日志。' >&2
    exit 1
fi
missing=$(ss -H -lntp | awk -v pid="$pid" '
    index($0, "pid=" pid ",") {port=$4; sub(/^.*:/, "", port); found[port]=1}
    END {
        split("7890 7891 7892 7897 1053", required, " ")
        for (i=1; i<=5; i++) if (!found[required[i]]) printf "%s ", required[i]
    }
')
if [ -n "$missing" ]; then
    echo "Clash 未能监听以下端口：$missing" >&2
    echo '请检查端口是否被其他进程占用：sudo ss -lntup' >&2
    exit 1
fi

if ! grep -Fq '# clashctl-auto-proxy-start' "$HOME/.bashrc" 2>/dev/null; then
    cat >> "$HOME/.bashrc" <<'EOF'

# clashctl-auto-proxy-start
if [ -n "${PS1:-}" ]; then
    CLASHCTL_AUTO_LOADED=1
    CLASHCTL_HOME="$HOME/clashctl-$(hostname -s)"
    if [ -f "$CLASHCTL_HOME/.installed" ]; then
        export CLASHCTL_HOME
        . "$CLASHCTL_HOME/scripts/cmd/clashctl.sh"
        if flock -o "$CLASHCTL_HOME/start.lock" bash -c '. "$CLASHCTL_HOME/scripts/cmd/clashctl.sh"; service_start'; then
            set_system_proxy
        else
            echo 'Clash 启动失败，请检查 clashctl 日志。' >&2
        fi
    fi
fi
# clashctl-auto-proxy-end
EOF
fi

login_rc="$HOME/.profile"
if [ -f "$HOME/.bash_profile" ]; then
    login_rc="$HOME/.bash_profile"
elif [ -f "$HOME/.bash_login" ]; then
    login_rc="$HOME/.bash_login"
fi
if ! grep -Fq '# clashctl-login-hook' "$login_rc" 2>/dev/null; then
    cat >> "$login_rc" <<'EOF'

# clashctl-login-hook
if [ -n "${PS1:-}" ] && [ -z "${CLASHCTL_AUTO_LOADED:-}" ] && [ -f "$HOME/.bashrc" ]; then
    . "$HOME/.bashrc"
fi
EOF
fi

echo '正在测试管理面板和代理……'
if ! curl -fsS -o /dev/null --max-time 5 --noproxy '*' http://127.0.0.1:8099/ui/; then
    echo '管理面板测试失败，请检查 Clash 日志。' >&2
    exit 1
fi
bash -c '. "$CLASHCTL_HOME/scripts/cmd/clashctl.sh"; clashui'
if ! curl -fsS -o /dev/null --connect-timeout 10 --max-time 30 --noproxy '' --proxy http://127.0.0.1:7890 https://www.google.com; then
    echo '管理面板已启动，但外网代理测试失败，请检查节点和网络。' >&2
    exit 1
fi
echo 'Clash、管理面板和代理测试均已通过。'
if [ -t 0 ] && [ -t 1 ]; then
    echo '正在进入已配置代理的终端；以后新开的 Bash 终端会自动启用。'
    exec bash -i
fi
echo '请打开新的 Bash 终端，以自动加载代理和 clashctl。'
