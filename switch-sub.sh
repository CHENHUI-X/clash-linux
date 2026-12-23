#!/bin/bash
# 切换 clash 订阅配置：零停机热重载，不重启进程、不断网
# 用法: bash switch-sub.sh <订阅yaml路径> [订阅名]
#   例: bash switch-sub.sh config/net.yaml self
set -eu

[ $# -ge 1 ] || { echo "用法: bash switch-sub.sh <订阅yaml路径> [订阅名]" >&2; exit 1; }
NEW=$(readlink -f "$1")
NAME=${2:-$(basename "$NEW" | sed 's/\.[^.]*$//')}
[ -s "$NEW" ] || { echo "文件不存在或为空: $NEW" >&2; exit 1; }

export CLASHCTL_HOME=${CLASHCTL_HOME:-$HOME/clashctl}
R="$CLASHCTL_HOME/resources"
. "$CLASHCTL_HOME/scripts/cmd/clashctl.sh"

SECRET=$(_get_secret)
API="http://127.0.0.1:8055"
CAND="$R/.candidate.yaml"

# 1. 合并 mixin 并离线校验（不碰运行中的进程），失败即退出、线上无影响
CLASH_CONFIG_BASE="$NEW"
CLASH_CONFIG_RUNTIME="$CAND"
CLASH_CONFIG_TEMP="$R/.candidate.prev"
: > "$CLASH_CONFIG_TEMP"
_merge_config >/dev/null 2>&1 || { echo "配置校验失败，未做任何改动" >&2; exit 1; }

# 2. 热重载：失败时内核自动保留旧配置
code=$(curl -s -o /dev/null -w '%{http_code}' --noproxy '*' --max-time 20 \
    -X PUT "$API/configs?force=true" \
    -H "Authorization: Bearer $SECRET" -H "Content-Type: application/json" \
    -d "{\"path\": \"$CAND\"}")
[ "$code" = 204 ] || { echo "热重载失败 HTTP $code，线上配置未变" >&2; exit 1; }

# 3. 落盘，保证重启后仍是这套
cp "$NEW" "$R/profiles/$NAME.yaml"
cp "$NEW" "$R/config.yaml"
cp "$CAND" "$R/runtime.yaml"
rm -f "$CAND" "$R/.candidate.prev"
"$BIN_YQ" -i ".use = \"$NAME\"" "$R/profiles.yaml" 2>/dev/null || true

echo "已切换到: $NAME"
curl -s --noproxy '*' -H "Authorization: Bearer $SECRET" "$API/proxies" | python3 -c "
import json,sys
d=json.load(sys.stdin)['proxies']
for k,v in d.items():
    if v.get('all') and v.get('now'): print(f'  {k} → {v[\"now\"]}')
" 2>/dev/null || true
