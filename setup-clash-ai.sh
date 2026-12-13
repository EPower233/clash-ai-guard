#!/usr/bin/env bash
# setup-clash-ai.sh —— Linux 版一键配置（Windows 版是 Setup-ClashAI.ps1，macOS 版是 setup-clash-ai-macos.sh）：安全连接 AI、合理分流、安全连接代理。
#
# 前提：已安装 Clash Verge Rev（deb / rpm / AppImage），至少打开过一次，并在「订阅」页导入了至少一个订阅。
# 用法（用普通用户运行，不要加 sudo；需要 root 的步骤脚本会自己调用 sudo）：
#   bash setup-clash-ai.sh                交互式配置：启动时逐项选择
#   bash setup-clash-ai.sh --update-nodes Clash Verge 更新订阅后，原地刷新「组合配置」里的内联节点（不需要 sudo）
#   bash setup-clash-ai.sh --export-mobile ./mobile 从已有「组合配置」导出手机端 Clash Mi 与 Shadowrocket 配置（不需要 sudo）
#   bash setup-clash-ai.sh --dry-run      只生成并检查配置、预览各层节点，不改任何东西
#   bash setup-clash-ai.sh --verify       配好之后跑一遍验证清单
# 每个选项也可以用参数直接给出，给了就不再问，例如：
#   bash setup-clash-ai.sh --subscriptions all --ai-keywords ';GPT' --timezone Asia/Singapore --adblock off --dual-exit no --yes
# 其他参数：
#   --chain-nodes 链接/文件/keep  链式代理独享落地节点（支持 vmess/vless/trojan/ss/hy2/socks5 链接、文件路径，或 keep 保留已有节点）
#   --claude-group auto|on|off    有链式节点时是否单独建「Claude」锁死组（默认 auto = 有链式节点时自动开启）
#   --export-mobile 目录          导出手机端配置（ClashMi-Mobile.yaml 与 Shadowrocket-AI.conf）到指定目录
#   --dual-exit no|all|split      双出口（见下），配合 --default-if 网卡 --clash-if 网卡 --lan-dns 地址
#   --game-accel              兼容网游加速器：将 TUN strict-route 设为 false 并启用「游戏防串流」策略组防漏钩封号
#   --restart-clash           由脚本退出 Clash Verge，改完再自动重新打开（不加就要你自己从托盘图标退出）
#   --clash-dir 目录          Clash Verge 配置目录不在默认位置时
#   --mihomo 路径             内核不在 /usr/bin/verge-mihomo 时
#   --skip-system             只改 Clash，不动时区、对时和网络设置
#
# 双出口：all = 开 TUN 时一切经 Clash 从「Clash 出口」出去，关 TUN 时一切走「默认出口」；
#   split = 直连流量走「默认出口」，代理流量（所有节点）走「Clash 出口」。两个出口各是哪块网卡由你选。
#
# 会改什么：Clash Verge 的 config.yaml / verge.yaml / profiles.yaml / 全局扩展覆写配置，新增「组合配置」与「安全直连」；
# 系统时区与自动对时，开启宽松反向路径校验（rp_filter=2，防 Fedora 等发行版丢弃 TUN 与双出口回包），
# 若开着 firewalld 则将 TUN 接口（Mihomo / Meta）加入 trusted 区域，并用 NetworkManager 关闭所有有线/无线连接档案的 IPv6 及安装新网络自动防护钩子；
# 选了双出口时再调高 Clash 出口的跃点数。
# 改之前全部备份到 Clash Verge 配置目录下的 setup-backup-时间 目录。
# 不会做：禁用任何网卡、改订阅链接、替你选 AI 节点。

if [ -z "${BASH_VERSION:-}" ]; then echo "请用 bash 运行：bash $0" >&2; exit 1; fi
# bash 5.2 起替换文本里的 & 会被换成匹配到的内容，正则里可能有 &，关掉
shopt -u patsub_replacement 2>/dev/null || true
set -o pipefail

OS_KIND=linux
SCRIPT_NAME=setup-clash-ai.sh
TRAY_NAME=托盘图标
VERIFY_UA='Mozilla/5.0 (X11; Linux x86_64) Chrome/130 Safari/537.36'
DEFAULT_VERGE_DIR="${XDG_DATA_HOME:-$HOME/.local/share}/io.github.clash-verge-rev.clash-verge-rev"

# ───────────── 参数 ─────────────
DRY_RUN=0 VERIFY=0 UPDATE_NODES=0 SKIP_SYSTEM=0 YES=0 RESTART_CLASH=0 GAME_ACCEL=0
SUBSCRIPTIONS='' AI_KEYWORDS='' TIMEZONE='' ADBLOCK='' DUAL_EXIT=''
DEFAULT_IF='' CLASH_IF='' LAN_DNS='' CLASH_DIR='' MIHOMO=''
CHAIN_NODES='' CLAUDE_GROUP='auto' EXPORT_MOBILE=''
SUBSCRIPTIONS_SET=0 AI_KEYWORDS_SET=0 CHAIN_NODES_SET=0 FULL_SETUP_SET=0

usage() { awk 'NR == 1 { next } /^$/ { exit } { sub(/^# ?/, ""); print }' "$0"; }

while (( $# )); do
    opt=$1 val='' has_val=0
    if [[ $opt == --*=* ]]; then val=${opt#*=}; opt=${opt%%=*}; has_val=1; fi
    case $opt in
        --dry-run) DRY_RUN=1 FULL_SETUP_SET=1 ;;
        --verify) VERIFY=1 ;;
        --update-nodes) UPDATE_NODES=1 ;;
        --skip-system) SKIP_SYSTEM=1 FULL_SETUP_SET=1 ;;
        --game-accel) GAME_ACCEL=1 FULL_SETUP_SET=1 ;;
        --restart-clash) RESTART_CLASH=1 FULL_SETUP_SET=1 ;;
        -y|--yes) YES=1 ;;
        -h|--help) usage; exit 0 ;;
        --subscriptions|--ai-keywords|--timezone|--adblock|--dual-exit|--default-if|--wired|--clash-if|--wifi|--lan-dns|--gateway|--chain-nodes|--claude-group|--export-mobile|--clash-dir|--mihomo)
            if (( ! has_val )); then
                (( $# >= 2 )) || { echo "参数 $opt 后面要跟一个值" >&2; exit 2; }
                val=$2; shift
            fi
            case $opt in
                --subscriptions) SUBSCRIPTIONS=$val SUBSCRIPTIONS_SET=1 FULL_SETUP_SET=1 ;;
                --ai-keywords) AI_KEYWORDS=$val AI_KEYWORDS_SET=1 FULL_SETUP_SET=1 ;;
                --timezone) TIMEZONE=$val FULL_SETUP_SET=1 ;;
                --adblock) ADBLOCK=$val FULL_SETUP_SET=1 ;;
                --dual-exit) DUAL_EXIT=$val FULL_SETUP_SET=1 ;;
                --default-if|--wired) DEFAULT_IF=$val FULL_SETUP_SET=1 ;;   # --wired / --wifi / --gateway 是兼容旧写法
                --clash-if|--wifi) CLASH_IF=$val FULL_SETUP_SET=1 ;;
                --lan-dns|--gateway) LAN_DNS=$val FULL_SETUP_SET=1 ;;
                --chain-nodes) CHAIN_NODES=$val CHAIN_NODES_SET=1 FULL_SETUP_SET=1 ;;
                --claude-group) CLAUDE_GROUP=$val FULL_SETUP_SET=1 ;;
                --export-mobile) EXPORT_MOBILE=$val ;;
                --clash-dir) CLASH_DIR=$val ;;
                --mihomo) MIHOMO=$val ;;
            esac ;;
        *) echo "不认识的参数：$1（用 --help 查看用法）" >&2; exit 2 ;;
    esac
    shift
done
[[ -z $ADBLOCK || $ADBLOCK == on || $ADBLOCK == off ]] || { echo '--adblock 只能是 on 或 off' >&2; exit 2; }
[[ -z $DUAL_EXIT || $DUAL_EXIT =~ ^(no|all|split|yes)$ ]] || { echo '--dual-exit 只能是 no、all 或 split' >&2; exit 2; }
[[ $CLAUDE_GROUP =~ ^(auto|on|off)$ ]] || { echo '--claude-group 只能是 auto、on 或 off' >&2; exit 2; }
[[ $DUAL_EXIT == yes ]] && DUAL_EXIT=all

VERGE_DIR=${CLASH_DIR:-$DEFAULT_VERGE_DIR}
PROFILE_NAME='组合配置'
PROFILE_MARKER='# 组合配置'
SAFE_DIRECT_NAME='安全直连'
SAFE_DIRECT_MARKER='# 安全直连'

# 默认筛选规则（三端与模板一致）
REGION_AI='新加坡|狮城|台湾|日本|韩国|美国|加拿大|英国|德国|法国|荷兰|澳大利亚|Singapore|Taiwan|Japan|Korea|United States|USA|Canada|United Kingdom|Germany|France|Netherlands|Australia'
BLOCK_AI='香港|澳门|中国|俄罗斯|伊朗|朝鲜|Hong Kong|HongKong|Macau|China|Russia'
INFO_FILTER='剩余|到期|套餐|官网|客服|邮箱|重置|过期|支持AI|Traffic|Expire|Reset'

TZ_LABELS=(新加坡 台北 东京 首尔 美国西部 美国东部 伦敦 不改时区)
TZ_IDS=(Asia/Singapore Asia/Taipei Asia/Tokyo Asia/Seoul America/Los_Angeles America/New_York Europe/London skip)

# ───────────── 输出与提问（兼容 Bash 3.2+） ─────────────
if [[ -t 1 ]]; then RED=$'\e[31m' GREEN=$'\e[32m' YELLOW=$'\e[33m' CYAN=$'\e[36m' OFF=$'\e[0m'
else RED='' GREEN='' YELLOW='' CYAN='' OFF=''; fi
say() { if [[ -n ${2:-} ]]; then printf '%s%s%s\n' "$2" "$1" "$OFF"; else printf '%s\n' "$1"; fi; }
die() { say ''; say "出错：$1" "$RED"; exit 1; }
trim() { local s=$1; s=${s#"${s%%[![:space:]]*}"}; s=${s%"${s##*[![:space:]]}"}; printf '%s' "$s"; }
unquote() { local s; s=$(trim "$1"); s=${s#\'}; s=${s%\'}; s=${s#\"}; s=${s%\"}; printf '%s' "$s"; }
join_by() { local sep=$1 out=''; shift; (( $# )) || return 0; out=$1; shift; local x; for x in "$@"; do out="${out}${sep}${x}"; done; printf '%s' "$out"; }
count_lines() { grep -c ''; }
lower() { printf '%s' "$1" | tr '[:upper:]' '[:lower:]'; }

# 结果放在 REPLY_VAL；读不到输入（EOF）时返回 1 并用默认值
ask() {
    local a
    if [[ -n ${2:-} ]]; then read -r -p "$1 [$2] " a || { REPLY_VAL=${2:-}; return 1; }
    else read -r -p "$1 " a || { REPLY_VAL=''; return 1; }; fi
    a=$(trim "$a")
    REPLY_VAL=${a:-${2:-}}
}
# 问到输入合法为止：几个选项之一（y / n 当作 yes / no）
ask_choice() {
    local prompt=$1 def=$2 a c; shift 2
    while true; do
        ask "$prompt" "$def"; a=$(lower "$REPLY_VAL")
        [[ $a == y ]] && a=yes; [[ $a == n ]] && a=no
        for c in "$@"; do [[ $a == "$c" ]] && { REPLY_VAL=$a; return 0; }; done
        say "  请输入 $(join_by ' / ' "$@")" "$YELLOW"
    done
}
# 问到输入合法为止：1 到 count 的序号，REPLY_VAL 是下标
ask_index() {
    while true; do
        ask "$1" "$3"
        if [[ $REPLY_VAL =~ ^[0-9]+$ ]] && (( 10#$REPLY_VAL >= 1 && 10#$REPLY_VAL <= $2 )); then REPLY_VAL=$(( 10#$REPLY_VAL - 1 )); return 0; fi
        say "  请输入 1 到 $2 之间的序号" "$YELLOW"
    done
}

# 节点筛选和内核一样区分大小写：优先 grep -P（Linux），次选 perl（macOS 自带），最后退回 grep -E
if printf 'a\n' | grep -qP 'a' 2>/dev/null; then
    re_keep() { grep -P -- "$1"; }
    re_drop() { grep -v -P -- "$1"; }
    test_regex() { local rc=0; grep -P -- "$1" </dev/null >/dev/null 2>&1 || rc=$?; (( rc != 2 )); }
elif perl -e 1 >/dev/null 2>&1; then
    re_keep() { perl -CSDA -ne 'BEGIN { $re = shift @ARGV } print if /$re/' "$1"; }
    re_drop() { perl -CSDA -ne 'BEGIN { $re = shift @ARGV } print unless /$re/' "$1"; }
    test_regex() { perl -CSDA -e 'my $p = shift; exit(defined(eval { qr/$p/ }) ? 0 : 1)' "$1" 2>/dev/null; }
else
    re_keep() { grep -E -- "$1"; }
    re_drop() { grep -v -E -- "$1"; }
    test_regex() { local rc=0; grep -E -- "$1" </dev/null >/dev/null 2>&1 || rc=$?; (( rc != 2 )); }
fi
yq() { printf "'%s'" "${1//\'/\'\'}"; }
esc_re() { printf '%s' "$1" | sed 's/[][\\^$.|?*+(){}]/\\&/g'; }

# 按行读写文件（去掉 CR），读进全局数组 LINES，兼容无 nameref 的 Bash 3.2
load_lines() { local l; LINES=(); while IFS= read -r l || [[ -n $l ]]; do LINES+=("${l%$'\r'}"); done < "$1"; }
save_lines() { printf '%s\n' "${LINES[@]}" > "$1"; }
set_top_key() {
    local k=$1 v=$2 i
    for i in "${!LINES[@]}"; do [[ ${LINES[i]} == "$k:"* ]] && { LINES[i]="$k: $v"; return; }; done
    LINES+=("$k: $v")
}
set_tun_key() {
    local k=$1 v=$2 i t=-1
    for i in "${!LINES[@]}"; do [[ ${LINES[i]} == 'tun:' ]] && { t=$i; break; }; done
    if (( t < 0 )); then for i in "${!LINES[@]}"; do [[ ${LINES[i]} == 'tun: {}' ]] && { LINES[i]='tun:'; t=$i; break; }; done; fi
    if (( t < 0 )); then LINES+=('tun:'); t=$(( ${#LINES[@]} - 1 )); fi
    for (( i = t + 1; i < ${#LINES[@]}; i++ )); do
        [[ ${LINES[i]} == [[:space:]]* ]] || break
        [[ ${LINES[i]} == "  $k:"* ]] && { LINES[i]="  $k: $v"; return; }
    done
    LINES=("${LINES[@]:0:t+1}" "  $k: $v" "${LINES[@]:t+1}")
}
set_tun_list() {
    local k=$1 i t=-1 end v
    shift
    local -a items=()
    for v in "$@"; do items+=("  - $v"); done
    for i in "${!LINES[@]}"; do [[ ${LINES[i]} == 'tun:' ]] && { t=$i; break; }; done
    if (( t < 0 )); then for i in "${!LINES[@]}"; do [[ ${LINES[i]} == 'tun: {}' ]] && { LINES[i]='tun:'; t=$i; break; }; done; fi
    if (( t < 0 )); then LINES+=('tun:'); t=$(( ${#LINES[@]} - 1 )); fi
    for (( i = t + 1; i < ${#LINES[@]}; i++ )); do
        [[ ${LINES[i]} == [[:space:]]* ]] || break
        if [[ ${LINES[i]} == "  $k:"* ]]; then
            end=$(( i + 1 ))
            while (( end < ${#LINES[@]} )) && [[ ${LINES[end]} =~ ^[[:space:]]+-[[:space:]] ]]; do
                end=$(( end + 1 ))
            done
            LINES=("${LINES[@]:0:i}" "  $k:" "${items[@]}" "${LINES[@]:end}")
            return
        fi
    done
    LINES=("${LINES[@]:0:t+1}" "  $k:" "${items[@]}" "${LINES[@]:t+1}")
}

# ───────────── 订阅与节点 ─────────────
# 订阅列表：Clash Verge 的 profiles.yaml 里的条目（SUB_* 是同下标的几个数组）
read_subscriptions() {
    SUB_UID=() SUB_TYPE=() SUB_NAME=() SUB_FILE=() SUB_UPDATED=() SUB_OPTS=()
    local l i=-1 ov
    local re_uid='^- uid:[[:space:]]*([^[:space:]]+)'
    local re_key='^  (type|name|file|updated):[[:space:]]*(.*)$'
    local re_opt='^    (merge|script|rules|proxies|groups):[[:space:]]*([^[:space:]]+)'
    while IFS= read -r l || [[ -n $l ]]; do
        l=${l%$'\r'}
        if [[ $l =~ $re_uid ]]; then
            i=$(( i + 1 ))
            SUB_UID[i]=${BASH_REMATCH[1]} SUB_TYPE[i]='' SUB_NAME[i]='' SUB_FILE[i]='' SUB_UPDATED[i]='' SUB_OPTS[i]=''
        elif (( i >= 0 )) && [[ $l =~ $re_key ]]; then
            case ${BASH_REMATCH[1]} in
                type) SUB_TYPE[i]=$(unquote "${BASH_REMATCH[2]}") ;;
                name) SUB_NAME[i]=$(unquote "${BASH_REMATCH[2]}") ;;
                file) SUB_FILE[i]=$(unquote "${BASH_REMATCH[2]}") ;;
                updated) SUB_UPDATED[i]=$(unquote "${BASH_REMATCH[2]}") ;;
            esac
        elif (( i >= 0 )) && [[ $l =~ $re_opt ]]; then
            ov=$(unquote "${BASH_REMATCH[2]}")
            [[ -n $ov && $ov != null ]] && SUB_OPTS[i]="${SUB_OPTS[i]}${SUB_OPTS[i]:+ }${ov}"
        fi
    done < "$VERGE_DIR/profiles.yaml"
}

# 订阅文件里的节点名，一行一个（只用来预览；真正的筛选由内核做）
# 认得两种常见写法：- {name: …, …} 和 - name: …（列表项可以顶格，name 也可以不是第一个键）
node_names() {
    local path=$VERGE_DIR/profiles/$1 l started=0 ind=-1 rest n re_key
    local re_start='^proxies:[[:space:]]*(#.*)?$' re_top='^[^[:space:]#-]' re_item='^([[:space:]]*)-[[:space:]]*(.*)$'
    local re_flow="^[{][[:space:]]*name:[[:space:]]*(\"[^\"]*\"|'[^']*'|[^,}]+)" re_block='^name:[[:space:]]*(.+)$'
    [[ -n $1 && -f $path ]] || return 0
    while IFS= read -r l || [[ -n $l ]]; do
        l=${l%$'\r'}
        if (( ! started )); then [[ $l =~ $re_start ]] && started=1; continue; fi
        [[ $l =~ $re_top ]] && break
        if [[ $l =~ $re_item ]]; then
            (( ind < 0 )) && ind=${#BASH_REMATCH[1]}
            (( ${#BASH_REMATCH[1]} == ind )) || continue
            rest=${BASH_REMATCH[2]}
            if [[ $rest =~ $re_flow ]] || [[ $rest =~ $re_block ]]; then n=${BASH_REMATCH[1]}; else continue; fi
        elif (( ind >= 0 )); then
            re_key="^ {$(( ind + 2 ))}name:[[:space:]]*(.+)$"
            [[ $l =~ $re_key ]] || continue
            n=${BASH_REMATCH[1]}
        else
            continue
        fi
        unquote "$n"; printf '\n'
    done < "$path" | re_drop "$INFO_FILTER"
}

# 提取订阅文件里 proxies: 下的原始节点块并缩进到 payload: 下（使用 type: inline 彻底绕开 CVR 2.5.10+ 服务沙盒与 SAFE_PATHS 限制）
proxies_payload() {
    local path=$VERGE_DIR/profiles/$1 l started=0
    local re_start='^proxies:[[:space:]]*(#.*)?$' re_top='^[^[:space:]#-]' re_blank='^[[:space:]]*(#.*)?$'
    [[ -n $1 && -f $path ]] || return 0
    while IFS= read -r l || [[ -n $l ]]; do
        l=${l%$'\r'}
        if (( ! started )); then [[ $l =~ $re_start ]] && started=1; continue; fi
        [[ $l =~ $re_top ]] && break
        [[ $l =~ $re_blank ]] && continue
        printf '      %s\n' "$l"
    done < "$path"
}

# 100% 字面量模板替换（结果写入 REPLY_STR，不吃末尾换行，也不受 bash 3.2 下 \ / & 转义影响）
replace_tok() {
    local s=$1 k=$2 v=$3 out=''
    while [[ $s == *"$k"* ]]; do
        out="${out}${s%%"$k"*}${v}"
        s=${s#*"$k"}
    done
    REPLY_STR="${out}${s}"
}

# 内核本地控制接口：兼容 Linux /run、macOS /var/run 服务模式 socket、sidecar Unix socket 与 TCP 控制器
api() {
    local sock secret cfg_sock tcp_ctrl
    local -a socks=()
    secret=$(unquote "$(sed -n 's/^secret:[[:space:]]*//p' "$VERGE_DIR/config.yaml" 2>/dev/null | head -1)")
    cfg_sock=$(unquote "$(sed -n 's/^external-controller-unix:[[:space:]]*//p' "$VERGE_DIR/config.yaml" 2>/dev/null | head -1)")
    if [[ -z $CLASH_DIR ]]; then
        socks+=("/run/clash-verge-service/users/$(id -u)/verge-mihomo.sock" "/var/run/clash-verge-service/users/$(id -u)/verge-mihomo.sock")
    fi
    socks+=("$cfg_sock" "$VERGE_DIR/verge-mihomo.sock")
    for sock in "${socks[@]}"; do
        [[ -n $sock && -S $sock ]] || continue
        if [[ -n $secret ]]; then
            curl -sf -m 3 --unix-socket "$sock" -H "Authorization: Bearer $secret" "http://localhost$1" 2>/dev/null && return 0
        fi
        curl -sf -m 3 --unix-socket "$sock" "http://localhost$1" 2>/dev/null && return 0
    done
    tcp_ctrl=$(unquote "$(sed -n 's/^external-controller:[[:space:]]*//p' "$VERGE_DIR/config.yaml" 2>/dev/null | head -1)")
    if [[ -n $tcp_ctrl && -z $CLASH_DIR ]]; then
        if [[ -n $secret ]]; then
            curl -sf -m 3 -H "Authorization: Bearer $secret" "http://${tcp_ctrl}$1" 2>/dev/null && return 0
        fi
        curl -sf -m 3 "http://${tcp_ctrl}$1" 2>/dev/null && return 0
    fi
    return 1
}
group_now() {
    local raw
    raw=$(api "/proxies/$1") || return 0
    # 优先用 perl（macOS 未装命令行工具时调 python3 会弹安装提示窗）
    if perl -MJSON::PP -e 1 >/dev/null 2>&1; then
        perl -CO -MJSON::PP -0777 -e 'my $j = eval { decode_json(<STDIN>) } or exit 1; print $j->{now} // ""' <<< "$raw" 2>/dev/null
    elif [[ $OS_KIND != macos ]] && command -v python3 >/dev/null 2>&1; then
        python3 -c 'import json,sys; print(json.load(sys.stdin).get("now") or "", end="")' <<< "$raw" 2>/dev/null
    fi
}
GROUP_OTHER='%E5%85%B6%E4%BB%96'   # 「其他」URL 编码后的样子
GROUP_CHAIN_FRONT='%E9%93%BE%E5%BC%8F%E5%89%8D%E7%BD%AE'
GROUP_CLAUDE_FRONT='Claude%20%E5%89%8D%E7%BD%AE%E5%85%A5%E5%8F%A3'

find_combined_profile_path() {
    local cur_uid i first pfile=$VERGE_DIR/profiles.yaml
    [[ -f $pfile ]] || return 0
    read_subscriptions
    cur_uid=$(trim "$(sed -n 's/^current:[[:space:]]*//p' "$pfile" 2>/dev/null | head -1)")
    if [[ -n $cur_uid ]]; then
        for i in "${!SUB_UID[@]}"; do
            if [[ ${SUB_UID[i]} == "$cur_uid" && -n ${SUB_FILE[i]} && -f $VERGE_DIR/profiles/${SUB_FILE[i]} ]]; then
                first=''; IFS= read -r first < "$VERGE_DIR/profiles/${SUB_FILE[i]}" || true
                first=${first#$'\xef\xbb\xbf'}
                if [[ $first == "$PROFILE_MARKER"* ]]; then
                    printf '%s' "$VERGE_DIR/profiles/${SUB_FILE[i]}"
                    return 0
                fi
            fi
        done
    fi
    for i in "${!SUB_UID[@]}"; do
        [[ ${SUB_TYPE[i]} == local && -n ${SUB_FILE[i]} && -f $VERGE_DIR/profiles/${SUB_FILE[i]} ]] || continue
        first=''; IFS= read -r first < "$VERGE_DIR/profiles/${SUB_FILE[i]}" || true
        first=${first#$'\xef\xbb\xbf'}
        if [[ $first == "$PROFILE_MARKER"* ]]; then
            printf '%s' "$VERGE_DIR/profiles/${SUB_FILE[i]}"
            return 0
        fi
    done
}

export_mobile() {
    local out_dir=$1 src_prof=${2:-} abs_out meta chain_cnt has_cg mihomo out
    [[ -n $src_prof ]] || src_prof=$(find_combined_profile_path)
    [[ -n $src_prof && -f $src_prof ]] || die '找不到已生成的「组合配置」：请先完整运行一次脚本生成组合配置，再导出移动端配置。'
    command -v perl >/dev/null 2>&1 || die '导出移动端配置需要系统自带的 perl。'
    mkdir -p "$out_dir" || die "无法创建导出目录：${out_dir}"
    abs_out=$(cd "$out_dir" && pwd)
    meta=$(perl -e "$MOBILE_CHAIN_PL" -- export-mobile "$src_prof" "$abs_out" "$SCRIPT_NAME") || exit 1
    chain_cnt=${meta%% *}; has_cg=${meta#* }
    mihomo=$(find_mihomo)
    if [[ -n $mihomo ]]; then
        out=$("$mihomo" -t -d "$VERGE_DIR" -f "$abs_out/ClashMi-Mobile.yaml" 2>&1)
        [[ $out == *'test is successful'* ]] || die "导出的 ClashMi-Mobile.yaml 内核检查未通过："$'\n'"$out"
    fi
    say "已导出移动端配置到 ${abs_out} ：" "$GREEN"
    say "  - Clash Mi / FlClash / CMFA（含全部内联节点$( (( chain_cnt > 0 )) && printf '与链式代理' )，直接导入即用）：${abs_out}/ClashMi-Mobile.yaml" "$GREEN"
    say "  - Shadowrocket 分流配置（自动禁 QUIC、防 DNS 泄露$( (( has_cg )) && printf '、Claude 锁死组' )）：${abs_out}/Shadowrocket-AI.conf" "$GREEN"
    if (( chain_cnt > 0 )); then
        say "  - Shadowrocket 链式落地节点一键导入链接（含私人密钥，勿公开）：${abs_out}/Shadowrocket-ChainNodes.txt" "$YELLOW"
    fi
}

ask_and_resolve_chain_nodes() {
    CHAIN_NAMES_QUOTED='' CHAIN_NAMES_PLAIN='' CHAIN_YAML_ITEMS='' ENABLE_CLAUDE_GROUP=0
    local ex_prof ex_names parsed l line_no=0 low_spec
    ex_prof=$(find_combined_profile_path)
    if (( ! CHAIN_NODES_SET && ! YES )); then
        ex_names=''
        if [[ -n $ex_prof ]] && command -v perl >/dev/null 2>&1; then
            ex_names=$(perl -e "$MOBILE_CHAIN_PL" -- detect-existing "$ex_prof" 2>/dev/null || true)
        fi
        say ''
        say '链式代理（可选进阶）：有自建 VPS 或独享静态住宅节点时，可借机场节点做高速前置中转（dialer-proxy），目标网站看到的始终是独享落地 IP。'
        if [[ -n $ex_names ]]; then
            ask "检测到已有链式落地节点（${ex_names}）：回车保留（keep），输入 none 清除，或粘贴新节点链接/文件路径" 'keep'
            CHAIN_NODES=$REPLY_VAL
        else
            ask '链式落地节点（粘贴 vmess/vless/trojan/ss/hy2/socks5 链接或文件路径，多个用逗号隔开；没有就直接回车跳过）' ''
            CHAIN_NODES=$REPLY_VAL
        fi
    fi
    low_spec=$(lower "$(trim "$CHAIN_NODES")")
    if [[ -n $low_spec && $low_spec != none && $low_spec != off && $low_spec != no ]]; then
        command -v perl >/dev/null 2>&1 || die '解析链式代理节点需要系统自带的 perl。'
        parsed=$(perl -e "$MOBILE_CHAIN_PL" -- parse-chain "$CHAIN_NODES" "$ex_prof") || exit 1
        while IFS= read -r l || [[ -n $l ]]; do
            line_no=$(( line_no + 1 ))
            if (( line_no == 1 )) && [[ $l == NAMES:* ]]; then
                CHAIN_NAMES_QUOTED=${l#NAMES:}
            elif (( line_no == 2 )) && [[ $l == PLAIN:* ]]; then
                CHAIN_NAMES_PLAIN=${l#PLAIN:}
            else
                CHAIN_YAML_ITEMS="${CHAIN_YAML_ITEMS}${l}"$'\n'
            fi
        done <<< "$parsed"
        if [[ -n $CHAIN_NAMES_QUOTED ]]; then
            if [[ $CLAUDE_GROUP == on ]]; then ENABLE_CLAUDE_GROUP=1
            elif [[ $CLAUDE_GROUP == off ]]; then ENABLE_CLAUDE_GROUP=0
            elif (( YES )); then ENABLE_CLAUDE_GROUP=1
            else
                ask_choice '是否为链式落地节点单独建立「Claude」锁死组（Claude 全链路仅允许走该落地 IP，Google 与其他 AI 走 AI 组）？on / off' on on off
                [[ $REPLY_VAL == on ]] && ENABLE_CLAUDE_GROUP=1
            fi
        fi
    fi
}

# 原地刷新已有「组合配置」中的内联订阅节点（不需要 sudo，也不用重答问题）
update_nodes() {
    read_subscriptions
    local i existing=-1 first prof_path l cur_src='' in_payload=0 count=0 pl mihomo check out
    local re_src='^    # setup-clash-ai source-file:[[:space:]]*([^[:space:]]+)'
    local -a out_lines=()
    for i in "${!SUB_UID[@]}"; do
        [[ ${SUB_TYPE[i]} == local && -n ${SUB_FILE[i]} && -f $VERGE_DIR/profiles/${SUB_FILE[i]} ]] || continue
        first=''; IFS= read -r first < "$VERGE_DIR/profiles/${SUB_FILE[i]}" || true
        first=${first#$'\xef\xbb\xbf'}
        if [[ $first == "$PROFILE_MARKER"* ]]; then existing=$i; break; fi
    done
    (( existing >= 0 )) || die '还没有生成过「组合配置」：请先完整运行一次脚本。'
    prof_path=$VERGE_DIR/profiles/${SUB_FILE[existing]}
    while IFS= read -r l || [[ -n $l ]]; do
        l=${l%$'\r'}
        if (( in_payload )); then
            [[ $l == '      '* ]] && continue
            in_payload=0
        fi
        if [[ $l =~ $re_src ]]; then
            cur_src=${BASH_REMATCH[1]}
            out_lines+=("$l")
        elif [[ -n $cur_src && $l == '    payload:' ]]; then
            pl=$(proxies_payload "$cur_src")
            [[ -n $pl ]] || die "订阅文件 $cur_src 不存在或没有节点：请先在 Clash Verge 订阅页更新订阅；若已删除或重新导入过订阅（底层文件名已变），请不带 --update-nodes 重新运行一次脚本。"
            out_lines+=('    payload:' "$pl")
            cur_src='' in_payload=1 count=$(( count + 1 ))
        else
            [[ $l != '    '* ]] && cur_src=''
            out_lines+=("$l")
        fi
    done < "$prof_path"
    (( count > 0 )) || die '当前「组合配置」还是旧版 type: file 格式，请完整重新运行一次脚本升级到内联格式。'
    check=$(mktemp "${TMPDIR:-/tmp}/combined-profile-update.XXXXXX") || die '建不了临时文件。'
    printf '%s\n' "${out_lines[@]}" > "$check"
    mihomo=$(find_mihomo)
    if [[ -n $mihomo ]]; then
        out=$("$mihomo" -t -d "$VERGE_DIR" -f "$check" 2>&1)
        [[ $out == *'test is successful'* ]] || { rm -f "$check"; die "刷新节点后内核检查未通过，未改动原文件："$'\n'"$out"; }
    fi
    printf '%s\n' "${out_lines[@]}" > "$prof_path" || { rm -f "$check"; die '写入更新后的组合配置失败。'; }
    rm -f "$check"
    say "已从 $count 个订阅文件同步最新节点到「组合配置」（${SUB_FILE[existing]}）。在 Clash Verge「订阅」页点一下重新激活即可生效。" "$GREEN"
}

# ───────────── 公共验证辅助函数 ─────────────
VERIFY_OK=0 VERIFY_BAD=0
mark() {
    local color
    case $1 in 通过) color=$GREEN; VERIFY_OK=$(( VERIFY_OK + 1 )) ;; 失败) color=$RED; VERIFY_BAD=$(( VERIFY_BAD + 1 )) ;; 跳过|提醒) color=$YELLOW ;; *) color=$CYAN ;; esac
    say "[$1] $2  $3" "$color"
}
check_chromium_browser() {
    local name=$1 state=$2 scheme=$3 res q d
    [[ -f $state ]] || return 0
    # 文件路径作为参数传入解释器内部打开（而非 shell < 重定向），避免 macOS TCC 拦截无完全磁盘访问权限的终端时在 stderr 打出 Operation not permitted
    if perl -MJSON::PP -e 1 >/dev/null 2>&1; then
        res=$(perl -MJSON::PP -e '
            open my $fh, "<", $ARGV[0] or exit 1;
            local $/;
            my $j = eval { decode_json(<$fh>) } or exit 1;
            my $labs = $j->{browser}{enabled_labs_experiments} || [];
            my $q = (grep { $_ eq "enable-quic\@2" } @$labs) ? "off" : "on";
            my $d = $j->{dns_over_https}{mode} // "automatic";
            print "$q $d\n";
        ' "$state" 2>/dev/null) || return 0
    elif [[ $OS_KIND != macos ]] && command -v python3 >/dev/null 2>&1; then
        res=$(python3 -c '
import json, sys
with open(sys.argv[1], "r", encoding="utf-8") as f:
    j = json.load(f)
labs = (j.get("browser") or {}).get("enabled_labs_experiments") or []
q = "off" if "enable-quic@2" in labs else "on"
d = (j.get("dns_over_https") or {}).get("mode") or "automatic"
print(q, d)
' "$state" 2>/dev/null) || return 0
    else
        return 0
    fi
    q=${res%% *}; d=${res#* }
    if [[ $q == off ]]; then mark 通过 "${name} 已关 HTTP/3（QUIC）" 'enable-quic = Disabled'
    else mark 提醒 "${name} 还没关 HTTP/3（QUIC）" "TUN 会静默丢弃 UDP 443，不关会导致切任何节点都卡：打开 ${scheme}://flags/#enable-quic 设为 Disabled 并重启浏览器"; fi
    if [[ $d == off ]]; then mark 通过 "${name} 已关安全 DNS（DoH）" 'dns_over_https = off'
    else mark 提醒 "${name} 还没关安全 DNS（DoH）" "当前模式为 ${d}，会绕过 Clash 的 Fake-IP：到浏览器设置关闭「使用安全 DNS」"; fi
}
check_gecko_browser() {
    local name=$1 r pf pfile='' extfile ext_flat rtc_off=0
    shift
    local -a cands=()
    for r in "$@"; do
        [[ -d $r ]] || continue
        for pf in "$r"/*/prefs.js; do [[ -f $pf ]] && cands+=("$pf"); done
    done
    (( ${#cands[@]} )) || return 0
    pfile=$(ls -1t "${cands[@]}" 2>/dev/null | head -1)
    [[ -n $pfile && -f $pfile ]] || return 0
    grep -q '' "$pfile" 2>/dev/null || return 0
    extfile="${pfile%/prefs.js}/extension-settings.json"
    ext_flat=$(cat "$extfile" 2>/dev/null | tr -d '[:space:]' || true)
    if grep -Eq '^user_pref\("network\.http\.http3\.enable",[[:space:]]*false\);' "$pfile" 2>/dev/null; then
        mark 通过 "${name} 已关 HTTP/3（QUIC）" 'network.http.http3.enable = false'
    else
        mark 提醒 "${name} 还没关 HTTP/3（QUIC）" 'TUN 会静默丢弃 UDP 443，不关会导致网页卡顿：about:config 把 network.http.http3.enable 设为 false'
    fi
    if grep -Eq '^user_pref\("network\.trr\.mode",[[:space:]]*5\);' "$pfile" 2>/dev/null; then
        mark 通过 "${name} 已关安全 DNS（DoH）" 'network.trr.mode = 5'
    else
        mark 提醒 "${name} 未显式关闭安全 DNS（DoH）" '建议到设置 → 隐私与安全 →「基于 HTTPS 的 DNS」选「关闭」（或 about:config 设 network.trr.mode = 5）'
    fi
    if grep -Eq '^user_pref\("media\.peerconnection\.enabled",[[:space:]]*false\);' "$pfile" 2>/dev/null || [[ $ext_flat == *'"network.peerConnectionEnabled":'*'"value":false'* ]]; then
        rtc_off=1
    fi
    if [[ $ext_flat == *'jid0-oFxt2GoakYukFl7Yp42Kq@jetpack'* ]] && (( ! rtc_off )); then
        mark 提醒 "${name} 装有 WebRTC Control（TUN 下会失效）" 'TUN 无系统代理下它会回退放行 UDP 暴露国内 STUN 真实 IP：请卸载它，改设 media.peerconnection.enabled = false 或装 Disable WebRTC'
    elif (( rtc_off )); then
        mark 通过 "${name} 已关闭 WebRTC" 'media.peerconnection.enabled = false'
    elif grep -Eq '^user_pref\("media\.peerconnection\.ice\.default_address_only",[[:space:]]*true\);' "$pfile" 2>/dev/null && grep -Eq '^user_pref\("media\.peerconnection\.ice\.no_host",[[:space:]]*true\);' "$pfile" 2>/dev/null; then
        mark 通过 "${name} 已限制 WebRTC 网卡暴露" 'default_address_only + no_host（注意国内 STUN 仍可能走直连，高风控场景建议关 media.peerconnection.enabled）'
    else
        mark 提醒 "${name} 未关闭 WebRTC" '分流模式下网页可借国内 STUN 直连套出真实公网 IP：建议 about:config 设 media.peerconnection.enabled = false 或装 Disable WebRTC'
    fi
}
check_clock_skew() {
    local ts=$1 now diff re_num='^[0-9]+$'
    ts=${ts%%.*}
    [[ $ts =~ $re_num ]] || return 0
    now=$(date +%s)
    diff=$(( now > ts ? now - ts : ts - now ))
    if (( diff > 60 )); then mark 失败 '系统时间准确' "本机与标准时间相差 ${diff} 秒，会导致加密 DNS（DoH）和代理节点握手失败，请检查自动对时"
    else mark 通过 '系统时间准确' "误差 ${diff} 秒"; fi
}
trace() { curl -s -m 15 "$1" 2>/dev/null; }
kv() { sed -n "s/^$1=//p" <<< "$2" | head -1; }

read_dual_exit_merge() {
    DE_MODE='' DE_CLASH='' DE_DEF=''
    local merge=$VERGE_DIR/profiles/Merge.yaml l re_de='^# setup-clash-ai dual-exit: mode=(all|split); clash=([^;]+); default=([^;]*)$'
    [[ -f $merge ]] || return 0
    while IFS= read -r l || [[ -n $l ]]; do
        l=${l%$'\r'}
        [[ $l =~ $re_de ]] && { DE_MODE=${BASH_REMATCH[1]} DE_CLASH=$(trim "${BASH_REMATCH[2]}") DE_DEF=$(trim "${BASH_REMATCH[3]}"); return 0; }
    done < "$merge"
    DE_CLASH=$(trim "$(sed -n 's/^interface-name:[[:space:]]*//p' "$merge" | head -1)")
    [[ -n $DE_CLASH ]] && DE_MODE=all
}

read_active_profile_state() {
    CUR_UID='' CUR_NAME='' CUR_FILE='' CUR_IDX=-1 COMBINED_ACTIVE=0 SAFE_ACTIVE=0
    local i first
    CUR_UID=$(trim "$(sed -n 's/^current:[[:space:]]*//p' "$VERGE_DIR/profiles.yaml" 2>/dev/null | head -1)")
    [[ -n $CUR_UID ]] || return 0
    read_subscriptions
    for i in "${!SUB_UID[@]}"; do
        if [[ ${SUB_UID[i]} == "$CUR_UID" ]]; then
            CUR_IDX=$i
            CUR_NAME=${SUB_NAME[i]:-$CUR_UID}
            CUR_FILE=${SUB_FILE[i]}
            if [[ -n ${SUB_FILE[i]} && -f $VERGE_DIR/profiles/${SUB_FILE[i]} ]]; then
                first=''; IFS= read -r first < "$VERGE_DIR/profiles/${SUB_FILE[i]}" || true
                first=${first#$'\xef\xbb\xbf'}
                [[ $first == "$PROFILE_MARKER"* ]] && COMBINED_ACTIVE=1
                [[ $first == "$SAFE_DIRECT_MARKER"* ]] && SAFE_ACTIVE=1
            fi
            break
        fi
    done
}

# 检查全局 Script.js、当前配置挂载的局部覆写（option.script / merge / proxies / groups / rules），以及组合配置引用的订阅是否长期未更新或有新节点未同步
check_overrides_and_sub_freshness() {
    local gs=$VERGE_DIR/profiles/Script.js js_flat ov_uid j ov_file y_rem ov_hits=''
    if [[ -f $gs ]]; then
        js_flat=$(grep -v '^[[:space:]]*//' "$gs" 2>/dev/null | tr -d '[:space:]')
        if [[ -n $js_flat && $js_flat != 'functionmain(config,profileName){returnconfig;}' && $js_flat != 'functionmain(config){returnconfig;}' ]]; then
            ov_hits='Script.js（全局脚本）'
        fi
    fi
    if (( CUR_IDX >= 0 )) && [[ -n ${SUB_OPTS[CUR_IDX]:-} ]]; then
        for ov_uid in ${SUB_OPTS[CUR_IDX]}; do
            for j in "${!SUB_UID[@]}"; do
                [[ ${SUB_UID[j]} == "$ov_uid" && -n ${SUB_FILE[j]} && -f $VERGE_DIR/profiles/${SUB_FILE[j]} ]] || continue
                ov_file=$VERGE_DIR/profiles/${SUB_FILE[j]}
                if [[ ${SUB_FILE[j]} == *.js ]]; then
                    js_flat=$(grep -v '^[[:space:]]*//' "$ov_file" 2>/dev/null | tr -d '[:space:]')
                    if [[ -n $js_flat && $js_flat != 'functionmain(config,profileName){returnconfig;}' && $js_flat != 'functionmain(config){returnconfig;}' ]]; then
                        ov_hits="${ov_hits}${ov_hits:+、}${SUB_FILE[j]}"
                    fi
                elif [[ ${SUB_FILE[j]} == *.yaml ]]; then
                    y_rem=$(grep -vE '^[[:space:]]*(#|$)|^(prepend|append|delete):[[:space:]]*\[\][[:space:]]*$' "$ov_file" 2>/dev/null || true)
                    [[ -n $y_rem ]] && ov_hits="${ov_hits}${ov_hits:+、}${SUB_FILE[j]}"
                fi
            done
        done
    fi
    [[ -n $ov_hits ]] && mark 提醒 '扩展脚本或局部覆写' "检测到 ${ov_hits} 含有自定义内容；若代理页残留死节点或规则异常，请右键配置检查扩展脚本/扩展配置"

    if (( COMBINED_ACTIVE )) && [[ -n $CUR_FILE && -f $VERGE_DIR/profiles/$CUR_FILE ]]; then
        local comb_path=$VERGE_DIR/profiles/$CUR_FILE src_f sname supd now_s days re_num='^[0-9]+$'
        now_s=$(date +%s)
        while IFS= read -r src_f; do
            [[ -n $src_f ]] || continue
            if [[ ! -f $VERGE_DIR/profiles/$src_f ]]; then
                mark 提醒 '订阅源文件缺失' "找不到 ${src_f}（可能删除或重新导入过该订阅），下次换节点需完整重跑一次 ${SCRIPT_NAME}"
                continue
            fi
            sname=$src_f supd=''
            for j in "${!SUB_UID[@]}"; do
                if [[ ${SUB_FILE[j]} == "$src_f" ]]; then
                    sname=${SUB_NAME[j]:-$src_f}; supd=${SUB_UPDATED[j]}; break
                fi
            done
            if [[ $supd =~ $re_num ]] && (( supd > 0 && now_s - supd >= 1209600 )); then
                days=$(( (now_s - supd) / 86400 ))
                mark 提醒 '机场订阅长期未更新' "订阅「${sname}」已 ${days} 天未更新成功，请到订阅页点更新检查订阅链接是否失效（更新后运行 bash ${SCRIPT_NAME} --update-nodes 同步）"
            elif [[ $VERGE_DIR/profiles/$src_f -nt $comb_path ]]; then
                mark 提醒 '订阅有新节点未同步' "订阅「${sname}」更新过节点，运行 bash ${SCRIPT_NAME} --update-nodes 可将最新节点同步进组合配置"
            fi
        done < <(sed -n 's/^    # setup-clash-ai source-file:[[:space:]]*//p' "$comb_path" 2>/dev/null)
    fi
}

check_active_groups() {
    (( SAFE_ACTIVE )) && return 0
    local now
    now=$(group_now Claude)
    if [[ -n $now ]]; then
        if [[ $now == REJECT ]]; then mark 失败 'Claude 专属组选的节点' 'Claude 组还停在「拒绝」：到 Clash Verge 代理页给 Claude 组选一个链式落地节点'
        else mark 信息 'Claude 专属组选的节点' "$now"; fi
    fi
    now=$(group_now "$GROUP_CHAIN_FRONT")
    if [[ -n $now ]]; then
        if [[ $now == REJECT ]]; then mark 失败 '「链式前置」选的中转节点' '「链式前置」还停在「拒绝」，链式落地节点无法连通：请给它选一个高速机场中转节点'
        else mark 信息 '「链式前置」选的中转节点' "$now"; fi
    fi
    now=$(group_now "$GROUP_CLAUDE_FRONT")
    if [[ -n $now ]]; then
        if [[ $now == REJECT ]]; then mark 失败 '「Claude 前置入口」选的中转节点' '「Claude 前置入口」还停在「拒绝」，链式落地节点无法连通：请给它选一个高速机场中转节点'
        else mark 信息 '「Claude 前置入口」选的中转节点' "$now"; fi
    fi
    now=$(group_now AI)
    if [[ -z $now ]]; then mark 跳过 'AI 组选的节点' '读不到：Clash 没在运行，或者当前配置不是「组合配置」'
    elif [[ $now == REJECT ]]; then mark 失败 'AI 组选的节点' 'AI 组还停在「拒绝」：到 Clash Verge 的代理页给 AI 组选一个节点'
    else mark 信息 'AI 组选的节点' "$now"; fi
    now=$(group_now "$GROUP_OTHER")
    [[ -n $now ]] && mark 信息 '「其他」组选的节点' "$now"
}

verify_common_configs_and_env() {
    local mode_arg=$1
    if [[ -f $VERGE_DIR/config.yaml ]]; then
        local re_valid_stack='^(system|gvisor|mixed)$' mode_val tun_stack
        mode_val=$(unquote "$(sed -n 's/^mode:[[:space:]]*//p' "$VERGE_DIR/config.yaml" 2>/dev/null | head -1)")
        if [[ $mode_val == direct ]]; then mark 失败 'Clash 运行模式' '当前处于「直连（direct）」模式，所有分流与防泄露规则均被跳过！请切回「规则（rule）」模式'
        elif [[ $mode_val == global ]]; then mark 提醒 'Clash 运行模式' '当前处于「全局（global）」模式，国内网站也会走代理；日常建议保持「规则（rule）」模式'
        elif [[ -n $mode_val ]]; then mark 通过 'Clash 运行模式' "${mode_val}（规则模式）"; fi
        tun_stack=$(unquote "$(awk '/^tun:/ { f=1; next } f && /^[^[:space:]]/ { f=0 } f && /^  stack:/ { sub(/^  stack:[[:space:]]*/, ""); print; exit }' "$VERGE_DIR/config.yaml" 2>/dev/null)")
        if [[ -n $tun_stack ]] && ! [[ $tun_stack =~ $re_valid_stack ]]; then
            mark 失败 'TUN 协议栈合法' "当前是 ${tun_stack}（非法值，会导致 TUN 启动失败），请重新运行脚本改为 mixed"
        elif [[ $OS_KIND == macos && $tun_stack == gvisor ]]; then
            mark 提醒 'macOS TUN 协议栈' '当前是 gvisor；macOS 上容易出现高延迟、休眠后断流或 UDP 自环，建议重新运行脚本改用 mixed'
        elif [[ $OS_KIND == macos && -n $tun_stack ]]; then
            mark 通过 'macOS TUN 协议栈' "$tun_stack"
        fi
        if grep -q 'tcp://any:53' "$VERGE_DIR/config.yaml" 2>/dev/null; then
            mark 通过 'TUN DNS 劫持含 TCP 53' 'any:53 + tcp://any:53'
        else
            mark 提醒 'TUN DNS 劫持缺 TCP 53' 'config.yaml 缺少 tcp://any:53，重新运行脚本可补上'
        fi
        if [[ $mode_arg == all ]]; then
            if grep -Eq '^  auto-detect-interface:[[:space:]]*false([[:space:]]|$)' "$VERGE_DIR/config.yaml" 2>/dev/null; then
                mark 通过 '双出口 all 已关闭自动探测出口' 'auto-detect-interface = false'
            else
                mark 失败 '双出口 all 已关闭自动探测出口' 'all 模式下 auto-detect-interface 需要为 false，请到 TUN 设置关闭「自动选择流量出口接口」'
            fi
        fi
        if [[ -f $VERGE_DIR/profiles/Merge.yaml ]] && grep -Eq '^# setup-clash-ai game-accel:[[:space:]]*true([[:space:]]|$)' "$VERGE_DIR/profiles/Merge.yaml" 2>/dev/null; then
            if grep -Eq '^  strict-route:[[:space:]]*true([[:space:]]|$)' "$VERGE_DIR/config.yaml" 2>/dev/null; then
                mark 提醒 '网游加速器与 TUN strict-route 冲突' '已启用游戏加速器兼容配置但 config.yaml 的 strict-route 仍为 true，建议加 --game-accel 重跑脚本或改为 false'
            fi
        fi
    fi
    if [[ -f $VERGE_DIR/verge.yaml ]]; then
        if grep -Eq '^enable_dns_settings:[[:space:]]*true([[:space:]]|$)' "$VERGE_DIR/verge.yaml" 2>/dev/null; then
            mark 失败 'Clash Verge DNS 覆写已关闭' 'enable_dns_settings 为 true，会覆盖整套防泄露 DNS 分流！请关掉「DNS 覆写」或重新运行脚本'
        fi
        if grep -Eq '^enable_system_proxy:[[:space:]]*true([[:space:]]|$)' "$VERGE_DIR/verge.yaml" 2>/dev/null; then
            mark 提醒 'Clash Verge 系统代理开关' '当前开着系统代理，纯 TUN 模式下建议关闭系统代理'
        fi
    fi
    local ev ev_val env_px=''
    for ev in HTTP_PROXY HTTPS_PROXY ALL_PROXY http_proxy https_proxy all_proxy; do
        eval "ev_val=\${$ev:-}"
        [[ -n $ev_val ]] && env_px="${env_px}${env_px:+；}${ev}=${ev_val}"
    done
    [[ -n $env_px ]] && mark 提醒 '环境变量代理残留' "检测到 ${env_px}，纯 TUN 模式下可能导致命令行或客户端连不上旧端口"
    check_overrides_and_sub_freshness
}

# split 双出口：分别下载 1 MB，看是哪块网卡在收（需各端提供 nic_rx_bytes 与 nic_is_up）
test_split_exit() {
    local kind url range want other what w0 o0 got w o detail probe
    for kind in proxy direct; do
        if [[ $kind == proxy ]]; then url='https://speed.cloudflare.com/__down?bytes=1048576' range='' want=$1 other=$2 what="代理流量走 Clash 出口（$1）"
        else url='https://mirrors.aliyun.com/ubuntu/ls-lR.gz' range='0-1048575' want=$2 other=$1 what="直连流量走默认出口（$2）"; fi
        w0=$(nic_rx_bytes "$want"); o0=$(nic_rx_bytes "$other")
        got=$(curl -s -o /dev/null -m 30 ${range:+-r "$range"} -w '%{size_download}' "$url" 2>/dev/null); got=${got%%.*}; got=${got:-0}
        w=$(( ${w0:+$(nic_rx_bytes "$want")} - ${w0:-0} )); o=$(( ${o0:+$(nic_rx_bytes "$other")} - ${o0:-0} ))
        detail="$want 收到 $(( w / 1024 )) KB，$other 收到 $(( o / 1024 )) KB"
        if (( got < 524288 )); then mark 跳过 "$what" "下载没成功（只下到 $(( got / 1024 )) KB）"
        elif (( w * 10 >= got * 9 && o * 2 < got )); then mark 通过 "$what" "$detail"
        elif [[ $kind == direct ]] && (( o * 10 >= got * 9 )); then
            if ! nic_is_up "$want"; then
                mark 通过 "默认出口（$want）未连接已自动切备用" "$detail（已正常改走 $other）"
            else
                probe=$(curl --interface "$want" -s -o /dev/null -m 4 -w '%{http_code}' 'https://223.5.5.5/resolve?name=qq.com&type=A' 2>/dev/null)
                if [[ $probe != 200 ]]; then mark 通过 "默认出口（$want）断外网已自动切备用" "$detail（当前不通外网，已正常改走 $other）"
                else mark 失败 "$what" "$detail"; fi
            fi
        else mark 失败 "$what" "$detail"; fi
    done
}

# 公共连通性与 DNS 接管探测（需各端提供 dns_a、route_if、nic_tx_bytes；结果把 DNS 查询结果留在 LAST_DNS_A）
verify_tunnel_probes() {
    local tun_if=$1 mode=$2 clash_if=$3 def_if=$4
    local c a='' sys_a before=0 dev sent w gl dual_text=否
    LAST_DNS_A=''
    [[ $mode == all ]] && dual_text="all（开 TUN 时一切走 ${clash_if}，关 TUN 走 ${def_if}）"
    [[ $mode == split ]] && dual_text="split（代理走 ${clash_if}，直连走 ${def_if}）"
    read_active_profile_state
    say ''
    say "TUN：$([[ -n $tun_if ]] && echo "开（${tun_if}）" || echo 关)；当前配置：${CUR_NAME:-未知}；双出口：$dual_text" "$CYAN"
    if (( ! COMBINED_ACTIVE && ! SAFE_ACTIVE )); then
        mark 失败 '当前启用的配置' "当前是「${CUR_NAME:-$CUR_UID}」，不是「组合配置」或「安全直连」，分流与防泄露规则未生效：请到订阅页启用「组合配置」"
    fi
    check_active_groups
    if [[ -n $tun_if ]]; then
        if (( SAFE_ACTIVE )); then
            if [[ -z $(trace https://claude.ai/cdn-cgi/trace) ]]; then mark 通过 '安全直连已拦截 AI（claude.ai）' '连接已拒绝，未用真实 IP 发出'
            else mark 失败 '安全直连未拦住 AI' '拿到响应：请确认首页处于「规则」模式，不要切到「直连」模式'; fi
            if [[ -z $(curl -sI -m 8 https://withpersona.com/ 2>/dev/null) ]]; then mark 通过 '安全直连已拦截 KYC（withpersona.com）' '连接已拒绝，未用真实 IP 发出'
            else mark 失败 '安全直连未拦住 KYC' '拿到响应：请确认首页处于「规则」模式，不要切到「直连」模式'; fi
            if [[ -z $(curl -sI -m 8 https://www.google.com/generate_204 2>/dev/null) ]]; then mark 通过 '安全直连已拦截 Google' '连接已拒绝，未用真实 IP 发出'
            else mark 失败 '安全直连未拦住 Google' '拿到响应：请确认首页处于「规则」模式，不要切到「直连」模式'; fi
            c=$(curl -s -m 12 https://myip.ipip.net 2>/dev/null)
            if [[ -n $c ]]; then mark 通过 '其余网站与国内必应正常直连' "$(trim "$c")"; else mark 失败 '其余网站正常直连' '没有响应'; fi
        else
            [[ $mode == all && -n $def_if ]] && before=$(nic_tx_bytes "$def_if")
            c=$(trace https://claude.ai/cdn-cgi/trace)
            if [[ -z $c ]]; then mark 失败 'Claude 走 AI 节点' '没有响应：AI 组是不是还停在「拒绝」？'
            elif [[ $(kv loc "$c") =~ ^(CN|HK|MO|RU|IR|KP)$ ]]; then mark 失败 'Claude 走 AI 节点' "出口 $(kv ip "$c") 在 $(kv loc "$c")，这个地区不支持 AI"
            else mark 通过 'Claude 走 AI 节点' "出口 $(kv ip "$c")，地区 $(kv loc "$c")"; fi
            c=$(trace https://challenges.cloudflare.com/cdn-cgi/trace)
            if [[ -z $c ]]; then mark 失败 'Cloudflare 验证码走 AI 节点' '没有响应：AI 组是不是还停在「拒绝」？'
            elif [[ $(kv loc "$c") =~ ^(CN|HK|MO|RU|IR|KP)$ ]]; then mark 失败 'Cloudflare 验证码走 AI 节点' "出口 $(kv ip "$c") 在 $(kv loc "$c")，未走支持 AI 的节点"
            else mark 通过 'Cloudflare 验证码走 AI 节点' "出口 $(kv ip "$c")，地区 $(kv loc "$c")"; fi
            gl=$(curl -s -m 15 -A "$VERIFY_UA" -H 'Accept-Language: en-US' https://www.youtube.com/ 2>/dev/null | grep -oE '"GL":"[A-Z]{2}"' | head -1 | cut -d'"' -f4)
            if [[ -z $gl ]]; then mark 跳过 'Google 认定的地区' '没取到（YouTube 没有响应）'
            elif [[ $gl =~ ^(CN|HK|MO)$ ]]; then mark 失败 'Google 认定的地区' "Google 认为你在 ${gl}，Gemini 等 Google AI 可能用不了：给 AI 组换一个未被 Google 送中的节点"
            else mark 通过 'Google 认定的地区' "${gl}（Google 全系均走 AI 层）"; fi
            c=$(trace https://www.cloudflare.com/cdn-cgi/trace)
            if [[ -n $c ]]; then mark 信息 '其他网站的出口' "$(kv ip "$c")，地区 $(kv loc "$c")（应是「其他」层所选节点）"; check_clock_skew "$(kv ts "$c")"; else mark 失败 '其他网站的出口' '没有响应'; fi
            c=$(curl -s -m 12 https://myip.ipip.net 2>/dev/null)
            if [[ -n $c ]]; then mark 信息 '国内网站直连' "$(trim "$c")"; else mark 失败 '国内网站直连' '没有响应'; fi
            a=$(dns_a claude.ai); LAST_DNS_A=$a
            if [[ $a == 198.18.* ]]; then mark 通过 'DNS 被 Clash 接管' "查询拿到假 IP $a"; else mark 失败 'DNS 被 Clash 接管' "拿到的是 ${a:-（没有结果）}"; fi
            if [[ $OS_KIND == macos ]]; then
                sys_a=$(dscacheutil -q host -a name "verify-$RANDOM$RANDOM.claude.ai" 2>/dev/null | awk '$1 == "ip_address:" { print $2; exit }')
                if [[ $sys_a == 198.18.* ]]; then mark 通过 '系统 DNS 也被 Clash 接管' "系统解析拿到假 IP $sys_a"
                else mark 失败 '系统 DNS 也被 Clash 接管' "系统解析拿到的是 ${sys_a:-（没有结果）}：系统 DNS 绕过了 Clash，查询会泄露、结果可能被污染。在 Clash Verge 里关掉再打开一次 TUN（它开 TUN 时会临时接管系统 DNS）"; fi
            fi
            if command -v dig >/dev/null 2>&1; then
                w=$(dig +short TXT whoami.ds.akahelp.net 2>/dev/null | tr -d '"' | grep '^ecs' | tr '\n' ' ')
                if [[ -n $w ]]; then mark 信息 'Clash 自己的境外查询出口' "$w"; else mark 跳过 'Clash 自己的境外查询出口' '查询没有返回'; fi
            else
                mark 跳过 'Clash 自己的境外查询出口' '没有 dig'
            fi
            if [[ $mode == all && -n $def_if ]]; then
                sent=$(( $(nic_tx_bytes "$def_if") - ${before:-0} ))
                if (( sent < 65536 )); then mark 通过 "默认出口（${def_if}）基本不发数据" "测试期间只发出 $(( sent / 1024 )) KB"
                else mark 失败 "默认出口（${def_if}）基本不发数据" "测试期间发出 $(( sent / 1024 )) KB"; fi
            fi
            if [[ $mode == split && -n $def_if ]]; then test_split_exit "$clash_if" "$def_if"; fi
        fi
    else
        mark 跳过 'Claude / DNS 相关检查' 'TUN 关着时这些请求会直连出去，所以不测；打开 TUN 后再运行一次 --verify'
        c=$(trace https://www.cloudflare.com/cdn-cgi/trace)
        if [[ -n $c ]]; then mark 信息 'TUN 关时的出口' "$(kv ip "$c")，地区 $(kv loc "$c")（应是本地网络）"; check_clock_skew "$(kv ts "$c")"; fi
        if [[ -n $mode ]]; then
            dev=$(route_if 1.1.1.1)
            if [[ -n $dev ]] && { [[ -n $def_if && $dev == "$def_if" ]] || [[ -z $def_if && $dev != "$clash_if" ]]; }; then
                mark 通过 "TUN 关时走默认出口（${def_if}）" "系统选 $dev"
            else
                mark 失败 "TUN 关时走默认出口（${def_if}）" "系统选 ${dev:-（没有路由）}"
            fi
        fi
    fi
}

# ───────────── 共享配置片段与模板（由 build.sh 从 src/yaml/ 单一信源注入） ─────────────
IFS= read -r -d '' SHARED_CLAUDE_CORE <<'YAML' || true
  claude-core:
    type: inline
    behavior: classical
    payload:
      # Claude / Anthropic 全系主域、API、Code、MCP 与 Artifacts 沙盒
      - DOMAIN-SUFFIX,anthropic.com
      - DOMAIN-SUFFIX,anthropic.io
      - DOMAIN-SUFFIX,anthropic.team
      - DOMAIN-SUFFIX,claude.ai
      - DOMAIN-SUFFIX,claude.com
      - DOMAIN-SUFFIX,clau.de
      - DOMAIN-SUFFIX,claude.codes
      - DOMAIN-SUFFIX,claude.app
      - DOMAIN-SUFFIX,claude.dev
      - DOMAIN-SUFFIX,claude.new
      - DOMAIN-SUFFIX,claude.site
      - DOMAIN-SUFFIX,claudeacademy.com
      - DOMAIN-SUFFIX,chatbotclaude.com
      - DOMAIN-SUFFIX,claudepages.dev
      - DOMAIN-SUFFIX,claudestudio.com
      - DOMAIN-SUFFIX,claudemcpclient.com
      - DOMAIN-SUFFIX,claudemcpcontent.com
      - DOMAIN-SUFFIX,claudeusercontent.com
      - DOMAIN,servd-anthropic-website.b-cdn.net
      - DOMAIN,anthropic.com.cdn.cloudflare.net
      - DOMAIN,anthropic.auth0.com
      - DOMAIN,anthropic-com.ghost.io
      # Claude / OpenAI 官方实名与人脸核验（Persona KYC）
      - DOMAIN-SUFFIX,withpersona.com
      - DOMAIN-SUFFIX,withpersona-cdn.com
      - DOMAIN-SUFFIX,persona.com
      - DOMAIN-SUFFIX,personacdn.com
      - DOMAIN-SUFFIX,persona-cdn.com
YAML
SHARED_CLAUDE_CORE=${SHARED_CLAUDE_CORE%$'\n'}

IFS= read -r -d '' SHARED_AI_CORE <<'YAML' || true
  ai-core:
    type: inline
    behavior: classical
    payload:
      # Google 全系核心域名与 .google 专属顶级域（配合下方 GEOSITE / GEOIP 策略全量进 AI 组）
      - DOMAIN-SUFFIX,google
      - DOMAIN-SUFFIX,google.com
      - DOMAIN-SUFFIX,googleapis.com
      - DOMAIN-SUFFIX,googleusercontent.com
      - DOMAIN-SUFFIX,gstatic.com
      - DOMAIN-SUFFIX,youtube.com
      - DOMAIN-SUFFIX,youtu.be
      - DOMAIN-SUFFIX,ytimg.com
      - DOMAIN-SUFFIX,googlevideo.com
      - DOMAIN-SUFFIX,ggpht.com
      - DOMAIN-SUFFIX,gvt1.com
      - DOMAIN-SUFFIX,gvt2.com
      - DOMAIN-SUFFIX,1e100.net
      - DOMAIN-SUFFIX,recaptcha.net
      - DOMAIN-SUFFIX,gmail.com
      - DOMAIN-SUFFIX,g.co
      - DOMAIN-SUFFIX,goo.gl
      - DOMAIN-SUFFIX,deepmind.com
      # 其他海外身份与学生资格核验（Gemini 等用的 SheerID，以及常见海外证件核验）
      - DOMAIN-SUFFIX,sheerid.com
      - DOMAIN-SUFFIX,onfido.com
      - DOMAIN-SUFFIX,veriff.com
      - DOMAIN-SUFFIX,veriff.me
      - DOMAIN-SUFFIX,jumio.com
      # 上游 AI 列表没收的 AI 服务与必应 Copilot 接口
      - DOMAIN-SUFFIX,character.ai
      - DOMAIN-SUFFIX,characterai.io
      - DOMAIN-SUFFIX,suno.com
      - DOMAIN-SUFFIX,suno.ai
      - DOMAIN,sydney.bing.com
      - DOMAIN,edgeservices.bing.com
      # 你自己要加进 AI 层的域名写在这里（DNS 也会自动跟着走 AI 层，切「安全直连」时也会自动封死）
YAML
SHARED_AI_CORE=${SHARED_AI_CORE%$'\n'}

IFS= read -r -d '' SHARED_AI_EXCLUDE <<'YAML' || true
  ai-exclude:
    type: inline
    behavior: domain
    payload:
      # 上游 AI 列表里收得太宽的：LivePerson（很多网站的客服插件）、Envato（素材站全站）
      - '+.liveperson.net'
      - '+.lpsnmedia.net'
      - '+.envato.com'
      - '+.envato-static.com'
      - '+.envatousercontent.com'
      - '+.themeforest.net'
      # 模型权重与插件仓库（动辄数 GB 且不锁账号地区）：送去「其他」层免得烧掉高倍率 AI 节点流量，「安全直连」下也不封死
      - '+.huggingface.co'
      - '+.hf.co'
      - '+.hf.space'
      - '+.ollama.com'
      - '+.comfy.org'
      - '+.comfyci.org'
      - '+.comfyregistry.org'
YAML
SHARED_AI_EXCLUDE=${SHARED_AI_EXCLUDE%$'\n'}

IFS= read -r -d '' SHARED_FAKE_IP_FILTER <<'YAML' || true
  fake-ip-filter:
    # 只放必须拿到真实地址的域名；某个程序在 TUN 下出问题时，再把它的域名加到这里。
    # 注意：若把企业/校园网纯内网的非 .cn 域名（如 +.internal.example.org）加进此处，因下方开启了嗅探（override-destination: true），
    # 内网 IP 会被还原回域名并跳过 no-resolve 局域网网段规则；请同步在 rules 中加一条 DOMAIN-SUFFIX,internal.example.org,DIRECT（并按需在 nameserver-policy 指定内网 DNS）。
    # 局域网和保留域名：这些名字本来就不该出局域网
    - '*.lan'
    - '*.local'
    - '*.localdomain'
    - '*.home.arpa'
    - '*.localhost'
    - '*.test'
    - '*.example'
    - '*.invalid'
    # 对时：对时程序会缓存地址，拿到假 IP 容易对时失败
    - '+.pool.ntp.org'
    - 'time.*.com'
    - 'time.*.gov'
    - 'time.*.edu.cn'
    - 'time.apple.com'
    - 'time.*.apple.com'
    - 'time1.*.com'
    - 'time2.*.com'
    - 'time3.*.com'
    - 'time4.*.com'
    - 'time5.*.com'
    - 'time6.*.com'
    - 'time7.*.com'
    - 'ntp.*.com'
    - 'ntp1.*.com'
    - 'ntp2.*.com'
    - 'ntp3.*.com'
    - 'ntp4.*.com'
    - 'ntp5.*.com'
    - 'ntp6.*.com'
    - 'ntp7.*.com'
    - '*.time.edu.cn'
    - '*.ntp.org.cn'
    - 'time1.cloud.tencent.com'
    # Windows / macOS / Linux / Firefox 联网与认证门户检测：拿到假 IP 会让系统误判「无 Internet」（物理网卡绑定探测不通 198.18.x.x）或反复弹认证页
    - '*.msftconnecttest.com'
    - '*.msftncsi.com'
    - 'captive.apple.com'
    - 'nmcheck.gnome.org'
    - 'networkcheck.kde.org'
    - 'connectivity-check.ubuntu.com'
    - 'fedoraproject.org'
    - 'ping.archlinux.org'
    - 'conncheck.opensuse.org'
    - 'detectportal.firefox.com'
    # STUN：网页通话、P2P 穿透要用真实地址
    - 'stun.*.*'
    - 'stun.*.*.*'
    # QQ 快捷登录：必须解析到 127.0.0.1
    - 'localhost.ptlogin2.qq.com'
    # 网游加速器（雷神 / UU 等 WFP 进程驱动）与 Minecraft 正版联机：驱动靠真实目标 IP 识别接管，拿 198.18.x.x 假 IP 会漏钩掉进代理
    - '+.leigod.com'
    - '+.nn.com'
    - '+.uu.163.com'
    - '+.hypixel.net'
    - '+.mojang.com'
    - '+.minecraft.net'
    - '+.minecraftservices.com'
    - '*.xboxlive.com'
    - '+.lunarclientprod.com'
YAML
SHARED_FAKE_IP_FILTER=${SHARED_FAKE_IP_FILTER%$'\n'}

IFS= read -r -d '' SHARED_SNIFFER <<'YAML' || true
sniffer:
  enable: true
  force-dns-mapping: true
  parse-pure-ip: true
  override-destination: true
  sniff:
    HTTP:
      ports: [80, '8080-8880']
    TLS:
      ports: [443, 8443, 9443]
    QUIC:
      ports: [443, 8443]
  skip-domain:
    - +.apple.co
    - Mijia Cloud
    - dlg.io.mi.com
    - +.oray.com
    - +.sunlogin.net
    - +.push.apple.com
YAML
SHARED_SNIFFER=${SHARED_SNIFFER%$'\n'}

IFS= read -r -d '' MOBILE_CHAIN_PL <<'PERL' || true
use strict;
use warnings;
use utf8;
use Encode qw(decode_utf8 encode_utf8);
use JSON::PP ();
use MIME::Base64 qw(decode_base64 encode_base64);

binmode(STDOUT, ':encoding(UTF-8)');
binmode(STDERR, ':encoding(UTF-8)');
@ARGV = map { decode_utf8($_, 1) } @ARGV;

my $REGION_AI   = '新加坡|狮城|台湾|日本|韩国|美国|加拿大|英国|德国|法国|荷兰|澳大利亚|Singapore|Taiwan|Japan|Korea|United States|USA|Canada|United Kingdom|Germany|France|Netherlands|Australia';
my $BLOCK_AI    = '香港|澳门|中国|俄罗斯|伊朗|朝鲜|Hong Kong|HongKong|Macau|China|Russia';
my $INFO_FILTER = '剩余|到期|套餐|官网|客服|邮箱|重置|过期|支持AI|Traffic|Expire|Reset';

sub fail {
    my ($msg) = @_;
    print STDERR "$msg\n";
    exit 1;
}

sub trim {
    my ($s) = @_;
    return '' unless defined $s;
    $s =~ s/^\s+//;
    $s =~ s/\s+$//;
    return $s;
}

sub yq {
    my ($s) = @_;
    $s = '' unless defined $s;
    $s =~ s/'/''/g;
    return "'$s'";
}

sub esc_re {
    my ($s) = @_;
    $s =~ s/([\\\^\$\.\|\?\*\+\(\)\[\]\{\}])/\\$1/g;
    return $s;
}

sub unquote_yaml {
    my ($s) = @_;
    return '' unless defined $s;
    my $t = trim($s);
    if (length($t) >= 2 && substr($t, 0, 1) eq "'" && substr($t, -1) eq "'") {
        my $in = substr($t, 1, length($t) - 2);
        $in =~ s/''/'/g;
        return $in;
    }
    if (length($t) >= 2 && substr($t, 0, 1) eq '"' && substr($t, -1) eq '"') {
        my $in = substr($t, 1, length($t) - 2);
        $in =~ s/\\"/"/g;
        $in =~ s/\\\\/\\/g;
        return $in;
    }
    $t =~ s/\s+#.*$//;
    return trim($t);
}

sub split_flow_list {
    my ($raw) = @_;
    my $t = trim($raw);
    $t =~ s/^\[//;
    $t =~ s/\]$//;
    my @res;
    my $cur = '';
    my ($in_sq, $in_dq) = (0, 0);
    my @chars = split //, $t;
    for (my $i = 0; $i < scalar(@chars); $i++) {
        my $ch = $chars[$i];
        if ($in_sq) {
            if ($ch eq "'" && $i + 1 < scalar(@chars) && $chars[$i + 1] eq "'") {
                $cur .= "''";
                $i++;
                next;
            }
            $in_sq = 0 if $ch eq "'";
            $cur .= $ch;
        } elsif ($in_dq) {
            if ($ch eq '\\' && $i + 1 < scalar(@chars)) {
                $cur .= $ch . $chars[$i + 1];
                $i++;
                next;
            }
            $in_dq = 0 if $ch eq '"';
            $cur .= $ch;
        } else {
            if ($ch eq "'") {
                $in_sq = 1;
                $cur .= $ch;
            } elsif ($ch eq '"') {
                $in_dq = 1;
                $cur .= $ch;
            } elsif ($ch eq ',') {
                my $v = unquote_yaml($cur);
                push @res, $v if $v ne '';
                $cur = '';
            } else {
                $cur .= $ch;
            }
        }
    }
    my $last = unquote_yaml($cur);
    push @res, $last if $last ne '';
    return @res;
}

sub read_utf8_lines {
    my ($path) = @_;
    open my $fh, '<:encoding(UTF-8)', $path or fail("读取文件失败：$path ($!)");
    my @lines;
    while (my $l = <$fh>) {
        $l =~ s/^\x{FEFF}// if !@lines;
        $l =~ s/\r?\n$//;
        push @lines, $l;
    }
    close $fh;
    return @lines;
}

sub write_utf8_file {
    my ($path, $text) = @_;
    $text =~ s/\r\n/\n/g;
    open my $fh, '>:encoding(UTF-8)', $path or fail("写入文件失败：$path ($!)");
    print $fh $text;
    close $fh;
}

sub url_unescape {
    my ($s) = @_;
    return '' unless defined $s;
    my $bytes = encode_utf8($s);
    $bytes =~ s/%([0-9A-Fa-f]{2})/chr(hex($1))/eg;
    return decode_utf8($bytes, 1);
}

sub url_escape {
    my ($s) = @_;
    return '' unless defined $s;
    my $bytes = encode_utf8($s);
    $bytes =~ s/([^A-Za-z0-9\-_.~])/sprintf("%%%02X", ord($1))/eg;
    return $bytes;
}

sub decode_b64_utf8 {
    my ($b64) = @_;
    $b64 =~ s/\s+//g;
    $b64 =~ tr/-_/+\//;
    my $rem = length($b64) % 4;
    fail("无效的 Base64 内容") if $rem == 1;
    $b64 .= ('=' x (4 - $rem)) if $rem > 0;
    return decode_utf8(decode_base64($b64), 1);
}

sub parse_query {
    my ($q) = @_;
    my %h;
    return \%h unless defined $q && $q ne '';
    $q =~ s/^\?//;
    for my $kv (split /&/, $q) {
        next if $kv eq '';
        my ($k, $v) = split /=/, $kv, 2;
        $h{url_unescape($k)} = defined($v) ? url_unescape($v) : '';
    }
    return \%h;
}

sub convert_uri_to_proxy {
    my ($raw, $idx, $dialer) = @_;
    my $u = trim($raw);
    if ($u =~ /^vmess:\/\/(.+)$/i) {
        my $json_str = decode_b64_utf8(trim($1));
        my $j = eval { JSON::PP->new->decode(encode_utf8($json_str)) };
        fail("无法解析 vmess JSON：$u") unless ref($j) eq 'HASH';
        my $name = trim($j->{ps} // '') || "chain-vmess-$idx";
        my $srv  = trim($j->{add} // '');
        $srv =~ s/^\[|\]$//g;
        my $port = int($j->{port} // 0);
        my $uuid = trim($j->{id} // '');
        fail("vmess 链接缺少服务器、端口或 UUID：$u") unless $srv ne '' && $port > 0 && $uuid ne '';
        my $aid = ($j->{aid} // '') =~ /^\d+$/ ? int($j->{aid}) : 0;
        my $cipher = trim($j->{scy} // '') || 'auto';
        my $tls = (($j->{tls} // '') eq 'tls' || ($j->{tls} // '') eq 'true') ? 1 : 0;
        my $net = lc(trim($j->{net} // 'tcp') || 'tcp');
        my $host_hdr = trim($j->{host} // '');
        my $sni = trim($j->{sni} // '');
        $sni = $host_hdr if $sni eq '' && $tls && $host_hdr ne '' && $host_hdr !~ /,/;

        my @l = (
            "  - name: " . yq($name),
            "    type: vmess",
            "    server: " . yq($srv),
            "    port: $port",
            "    uuid: " . yq($uuid),
            "    alterId: $aid",
            "    cipher: " . yq($cipher),
            "    udp: true",
        );
        if ($tls) {
            push @l, "    tls: true";
            push @l, "    servername: " . yq($sni) if $sni ne '';
            my $fp = trim($j->{fp} // '');
            push @l, "    client-fingerprint: " . yq($fp) if $fp ne '';
            my $alpn = trim($j->{alpn} // '');
            if ($alpn ne '') {
                my @as = map { yq($_) } grep { $_ ne '' } map { trim($_) } split /,/, $alpn;
                push @l, "    alpn: [" . join(', ', @as) . "]" if @as;
            }
        }
        if ($net eq 'ws') {
            my $wsp = trim($j->{path} // '') || '/';
            push @l, "    network: ws", "    ws-opts:", "      path: " . yq($wsp);
            if ($host_hdr ne '') {
                push @l, "      headers:", "        Host: " . yq($host_hdr);
            }
        } elsif ($net eq 'grpc') {
            push @l, "    network: grpc";
            my $gp = trim($j->{path} // '');
            if ($gp ne '') {
                push @l, "    grpc-opts:", "      grpc-service-name: " . yq($gp);
            }
        }
        push @l, "    dialer-proxy: " . yq($dialer) if defined($dialer) && $dialer ne '';
        return { name => $name, yaml => join("\n", @l) };
    }

    if ($u =~ /^ss:\/\/([^#]+)(?:#(.*))?$/i) {
        my $body = trim($1);
        my $frag = defined($2) && trim($2) ne '' ? url_unescape(trim($2)) : "chain-ss-$idx";
        $body =~ s/\?.*$//;
        my ($userinfo, $srv, $port);
        if ($body =~ /^([^@]+)@(\[[^\]]+\]|[^:\/?#]+):(\d+)\/?$/) {
            ($userinfo, $srv, $port) = ($1, $2, int($3));
            $userinfo = ($userinfo !~ /:/) ? decode_b64_utf8($userinfo) : url_unescape($userinfo);
        } else {
            my $dec = decode_b64_utf8($body);
            fail("无法解析 ss 链接：$u") unless $dec =~ /^(.+)@(\[[^\]]+\]|[^:\/?#]+):(\d+)\/?$/;
            ($userinfo, $srv, $port) = ($1, $2, int($3));
        }
        $srv =~ s/^\[|\]$//g;
        my ($method, $pass) = split /:/, $userinfo, 2;
        fail("ss 链接缺少加密方式或密码：$u") unless defined($method) && defined($pass);
        my @l = (
            "  - name: " . yq($frag),
            "    type: ss",
            "    server: " . yq($srv),
            "    port: $port",
            "    cipher: " . yq($method),
            "    password: " . yq($pass),
            "    udp: true",
        );
        push @l, "    dialer-proxy: " . yq($dialer) if defined($dialer) && $dialer ne '';
        return { name => $frag, yaml => join("\n", @l) };
    }

    if ($u =~ /^(vless|trojan|hysteria2|hy2|socks5|socks):\/\/(?:([^@\/?#]*)@)?(\[[^\]]+\]|[^:?\/#]+):(\d+)\/?(?:\?([^#]*))?(?:#(.*))?$/i) {
        my $scheme = lc($1);
        my $user_raw = $2 // '';
        my $srv = $3;
        $srv =~ s/^\[|\]$//g;
        my $port = int($4);
        my $q = parse_query($5 // '');
        my $name = (defined($6) && trim($6) ne '') ? url_unescape(trim($6)) : "chain-$scheme-$idx";
        my @l = ("  - name: " . yq($name));

        if ($scheme eq 'socks5' || $scheme eq 'socks') {
            push @l, "    type: socks5", "    server: " . yq($srv), "    port: $port";
            if ($user_raw ne '') {
                if ($user_raw =~ /^([^:]*):(.*)$/) {
                    push @l, "    username: " . yq(url_unescape($1)), "    password: " . yq(url_unescape($2));
                } else {
                    my $dec = eval { decode_b64_utf8($user_raw) } // '';
                    if ($dec =~ /^([^:]+):(.*)$/) {
                        push @l, "    username: " . yq($1), "    password: " . yq($2);
                    }
                }
            }
            push @l, "    tls: true" if ($q->{tls} // '') =~ /^(1|true|tls)$/i;
            push @l, "    udp: true";
        } elsif ($scheme eq 'hysteria2' || $scheme eq 'hy2') {
            push @l, "    type: hysteria2", "    server: " . yq($srv), "    port: $port", "    password: " . yq(url_unescape($user_raw));
            push @l, "    sni: " . yq($q->{sni}) if ($q->{sni} // '') ne '';
            push @l, "    skip-cert-verify: true" if ($q->{insecure} // '') =~ /^(1|true)$/i || ($q->{allowInsecure} // '') =~ /^(1|true)$/i;
            if (($q->{obfs} // '') ne '') {
                push @l, "    obfs: " . yq($q->{obfs});
                push @l, "    obfs-password: " . yq($q->{'obfs-password'}) if ($q->{'obfs-password'} // '') ne '';
            }
        } elsif ($scheme eq 'trojan') {
            push @l, "    type: trojan", "    server: " . yq($srv), "    port: $port", "    password: " . yq(url_unescape($user_raw)), "    udp: true";
            my $sni = ($q->{sni} // '') ne '' ? $q->{sni} : ($q->{peer} // '');
            push @l, "    sni: " . yq($sni) if $sni ne '';
            push @l, "    client-fingerprint: " . yq($q->{fp}) if ($q->{fp} // '') ne '';
            push @l, "    skip-cert-verify: true" if ($q->{allowInsecure} // '') =~ /^(1|true)$/i || ($q->{insecure} // '') =~ /^(1|true)$/i;
            my $net = lc($q->{type} // 'tcp');
            if ($net eq 'ws') {
                my $wsp = ($q->{path} // '') ne '' ? $q->{path} : '/';
                push @l, "    network: ws", "    ws-opts:", "      path: " . yq($wsp);
                push @l, "      headers:", "        Host: " . yq($q->{host}) if ($q->{host} // '') ne '';
            } elsif ($net eq 'grpc') {
                my $gs = ($q->{serviceName} // '') ne '' ? $q->{serviceName} : ($q->{path} // '');
                push @l, "    network: grpc";
                push @l, "    grpc-opts:", "      grpc-service-name: " . yq($gs) if $gs ne '';
            }
        } elsif ($scheme eq 'vless') {
            push @l, "    type: vless", "    server: " . yq($srv), "    port: $port", "    uuid: " . yq(url_unescape($user_raw)), "    udp: true";
            my $sec = lc($q->{security} // '');
            if ($sec eq 'tls' || $sec eq 'reality') {
                push @l, "    tls: true";
                my $sni = ($q->{sni} // '') ne '' ? $q->{sni} : ($q->{peer} // '');
                push @l, "    servername: " . yq($sni) if $sni ne '';
                push @l, "    client-fingerprint: " . yq($q->{fp}) if ($q->{fp} // '') ne '';
                push @l, "    flow: " . yq($q->{flow}) if ($q->{flow} // '') ne '';
                push @l, "    skip-cert-verify: true" if ($q->{allowInsecure} // '') =~ /^(1|true)$/i || ($q->{insecure} // '') =~ /^(1|true)$/i;
                if ($sec eq 'reality' && ($q->{pbk} // '') ne '') {
                    push @l, "    reality-opts:", "      public-key: " . yq($q->{pbk});
                    push @l, "      short-id: " . yq($q->{sid}) if ($q->{sid} // '') ne '';
                }
            }
            my $net = lc($q->{type} // 'tcp');
            if ($net eq 'ws') {
                my $wsp = ($q->{path} // '') ne '' ? $q->{path} : '/';
                push @l, "    network: ws", "    ws-opts:", "      path: " . yq($wsp);
                push @l, "      headers:", "        Host: " . yq($q->{host}) if ($q->{host} // '') ne '';
            } elsif ($net eq 'grpc') {
                my $gs = ($q->{serviceName} // '') ne '' ? $q->{serviceName} : ($q->{path} // '');
                push @l, "    network: grpc";
                push @l, "    grpc-opts:", "      grpc-service-name: " . yq($gs) if $gs ne '';
            }
        }
        push @l, "    dialer-proxy: " . yq($dialer) if defined($dialer) && $dialer ne '';
        return { name => $name, yaml => join("\n", @l) };
    }
    fail("不支持或格式有误的代理节点链接：$u（支持 vmess / vless / trojan / ss / hysteria2 / socks5）");
}

sub parse_proxy_item {
    my ($lines_ref, $base_ind) = @_;
    my @norm = map { length($_) >= $base_ind ? substr($_, $base_ind) : do { (my $t = $_) =~ s/^\s+//; $t } } @$lines_ref;
    my $first = $norm[0] // '';
    my %f;
    my $is_flow = ($first =~ /^-\s*\{(.*)\}\s*(?:#.*)?$/) ? 1 : 0;
    if ($is_flow) {
        my $body = $1;
        for my $k (qw(name type server port uuid alterId cipher tls servername sni password username network flow client-fingerprint skip-cert-verify dialer-proxy obfs obfs-password)) {
            my $qk = quotemeta($k);
            if ($body =~ /(?:^|,)\s*$qk:\s*('(?:''|[^'])*'|"(?:\\.|[^"])*"|[^,}\[\]]+)/) {
                $f{$k} = unquote_yaml($1);
            }
        }
        if ($body =~ /ws-opts:\s*\{([^}]*(?:\{[^}]*\}[^}]*)*)\}/) {
            my $wsb = $1;
            $f{ws_path} = unquote_yaml($1) if $wsb =~ /path:\s*('(?:''|[^'])*'|"(?:\\.|[^"])*"|[^,}]+)/;
            $f{ws_host} = unquote_yaml($1) if $wsb =~ /Host:\s*('(?:''|[^'])*'|"(?:\\.|[^"])*"|[^,}]+)/;
        }
        $f{grpc_service} = unquote_yaml($1) if $body =~ /grpc-service-name:\s*('(?:''|[^'])*'|"(?:\\.|[^"])*"|[^,}]+)/;
        $f{pbk} = unquote_yaml($1) if $body =~ /public-key:\s*('(?:''|[^'])*'|"(?:\\.|[^"])*"|[^,}]+)/;
        $f{sid} = unquote_yaml($1) if $body =~ /short-id:\s*('(?:''|[^'])*'|"(?:\\.|[^"])*"|[^,}]+)/;
    } else {
        my $sub_sec = '';
        for my $nl (@norm) {
            if ($nl =~ /^(?:-\s+|  )([a-zA-Z0-9_-]+):\s*(.*)$/) {
                my ($k, $v) = ($1, trim($2));
                if ($v eq '' || $v =~ /^#/) {
                    $sub_sec = $k;
                } else {
                    $sub_sec = '';
                    $f{$k} = unquote_yaml($v);
                }
            } elsif ($sub_sec eq 'ws-opts') {
                $f{ws_path} = unquote_yaml($1) if $nl =~ /^\s{4}path:\s*(.+)$/;
                $f{ws_host} = unquote_yaml($1) if $nl =~ /^\s{6}Host:\s*(.+)$/;
            } elsif ($sub_sec eq 'grpc-opts' && $nl =~ /^\s{4}grpc-service-name:\s*(.+)$/) {
                $f{grpc_service} = unquote_yaml($1);
            } elsif ($sub_sec eq 'reality-opts') {
                $f{pbk} = unquote_yaml($1) if $nl =~ /^\s{4}public-key:\s*(.+)$/;
                $f{sid} = unquote_yaml($1) if $nl =~ /^\s{4}short-id:\s*(.+)$/;
            }
        }
    }
    return { is_flow => $is_flow, norm => \@norm, fields => \%f };
}

sub split_yaml_proxy_items {
    my ($lines_ref) = @_;
    my @items;
    my $ind = -1;
    my @cur;
    for my $l (@$lines_ref) {
        next if $l =~ /^\s*$/ || $l =~ /^\s*#/;
        if ($l =~ /^(\s*)-\s+/) {
            my $this_ind = length($1);
            $ind = $this_ind if $ind < 0;
            if ($this_ind == $ind) {
                push @items, parse_proxy_item(\@cur, $ind) if @cur;
                @cur = ($l);
                next;
            }
        }
        push @cur, $l if @cur;
    }
    push @items, parse_proxy_item(\@cur, $ind) if @cur && $ind >= 0;
    return @items;
}

sub format_proxy_top {
    my ($p, $ov_name, $ov_dialer, $strip_if) = @_;
    my $final_name = (defined($ov_name) && $ov_name ne '') ? $ov_name : ($p->{fields}{name} // '');
    if ($p->{is_flow}) {
        my $line = $p->{norm}[0];
        if (defined($ov_name) && $ov_name ne '') {
            my $qn = yq($final_name);
            $line =~ s/(^-\s*\{\s*|,\s*)name:\s*('(?:''|[^'])*'|"(?:\\.|[^"])*"|[^,}]+)/${1}name: $qn/;
        }
        if ($strip_if) {
            $line =~ s/,\s*interface-name:\s*('(?:''|[^'])*'|"(?:\\.|[^"])*"|[^,}]+)//g;
            $line =~ s/(\{\s*)interface-name:\s*('(?:''|[^'])*'|"(?:\\.|[^"])*"|[^,}]+)\s*,\s*/$1/g;
        }
        if (defined($ov_dialer) && $ov_dialer ne '') {
            my $qd = yq($ov_dialer);
            if ($line =~ /(?:^|\{|,)\s*dialer-proxy:\s*/) {
                $line =~ s/((?:^|\{|,)\s*dialer-proxy:\s*)('(?:''|[^'])*'|"(?:\\.|[^"])*"|[^,}]+)/$1$qd/;
            } else {
                $line =~ s/\}\s*(?:#.*)?$/, dialer-proxy: $qd }/;
            }
        }
        return "  $line";
    } else {
        my @out;
        my $has_d = 0;
        for my $nl (@{$p->{norm}}) {
            next if $strip_if && $nl =~ /^(?:-\s+|  )interface-name:\s*/;
            if (defined($ov_name) && $ov_name ne '' && $nl =~ /^(-\s+|  )name:\s*/) {
                push @out, "  " . $1 . "name: " . yq($final_name);
                next;
            }
            if (defined($ov_dialer) && $ov_dialer ne '' && $nl =~ /^(-\s+|  )dialer-proxy:\s*/) {
                push @out, "  " . $1 . "dialer-proxy: " . yq($ov_dialer);
                $has_d = 1;
                next;
            }
            push @out, "  $nl";
        }
        push @out, "    dialer-proxy: " . yq($ov_dialer) if defined($ov_dialer) && $ov_dialer ne '' && !$has_d;
        return join("\n", @out);
    }
}

sub proxy_fields_to_uri {
    my ($f) = @_;
    my $t    = lc($f->{type} // '');
    my $name = $f->{name} // 'node';
    my $srv  = $f->{server} // '';
    my $port = $f->{port} // '';
    return '' if $srv eq '' || $port eq '';
    my $host_part = ($srv =~ /:/ && $srv !~ /^\[/) ? "[$srv]" : $srv;
    my $frag = url_escape($name);

    if ($t eq 'vmess') {
        my $tls_val = (($f->{tls} // '') =~ /^(true|tls|1)$/i) ? 'tls' : '';
        my $net_val = ($f->{network} // '') ne '' ? $f->{network} : 'tcp';
        my $sni_val = ($f->{servername} // '') ne '' ? $f->{servername} : ($f->{sni} // '');
        my $host_val = ($f->{ws_host} // '') ne '' ? $f->{ws_host} : (($net_val eq 'ws' && $sni_val ne '') ? $sni_val : '');
        my $path_val = ($f->{ws_path} // '') ne '' ? $f->{ws_path} : (($f->{grpc_service} // '') ne '' ? $f->{grpc_service} : ($net_val eq 'ws' ? '/' : ''));
        my %obj = (
            v    => '2',
            ps   => "$name",
            add  => "$srv",
            port => "$port",
            id   => ($f->{uuid} // ''),
            aid  => (($f->{alterId} // '') ne '' ? "$f->{alterId}" : '0'),
            scy  => (($f->{cipher} // '') ne '' ? "$f->{cipher}" : 'auto'),
            net  => "$net_val",
            type => 'none',
            host => "$host_val",
            path => "$path_val",
            tls  => "$tls_val",
            sni  => "$sni_val",
            alpn => '',
            fp   => ($f->{'client-fingerprint'} // ''),
        );
        my $json_bytes = encode_utf8(JSON::PP->new->canonical(1)->encode(\%obj));
        return 'vmess://' . encode_base64($json_bytes, '');
    }
    if ($t eq 'ss') {
        my $raw_auth = ($f->{cipher} // '') . ':' . ($f->{password} // '');
        my $b64 = encode_base64(encode_utf8($raw_auth), '');
        $b64 =~ s/=+$//;
        return "ss://${b64}\@${host_part}:${port}#${frag}";
    }
    if ($t eq 'vless' || $t eq 'trojan' || $t eq 'hysteria2') {
        my $cred = ($t eq 'vless') ? ($f->{uuid} // '') : ($f->{password} // '');
        my @qp;
        my $sni_val = ($f->{servername} // '') ne '' ? $f->{servername} : ($f->{sni} // '');
        if ($t eq 'vless') {
            push @qp, 'encryption=none';
            if (($f->{pbk} // '') ne '') {
                push @qp, 'security=reality', 'pbk=' . url_escape($f->{pbk});
                push @qp, 'sid=' . url_escape($f->{sid}) if ($f->{sid} // '') ne '';
            } elsif (($f->{tls} // '') =~ /^(true|tls|1)$/i) {
                push @qp, 'security=tls';
            }
            push @qp, 'flow=' . url_escape($f->{flow}) if ($f->{flow} // '') ne '';
        }
        push @qp, 'sni=' . url_escape($sni_val) if $sni_val ne '';
        push @qp, 'fp=' . url_escape($f->{'client-fingerprint'}) if ($f->{'client-fingerprint'} // '') ne '';
        if (($f->{'skip-cert-verify'} // '') =~ /^(true|1)$/i) {
            push @qp, ($t eq 'hysteria2' ? 'insecure=1' : 'allowInsecure=1');
        }
        if ($t eq 'hysteria2' && ($f->{obfs} // '') ne '') {
            push @qp, 'obfs=' . url_escape($f->{obfs});
            push @qp, 'obfs-password=' . url_escape($f->{'obfs-password'}) if ($f->{'obfs-password'} // '') ne '';
        }
        if (($f->{network} // '') eq 'ws') {
            push @qp, 'type=ws';
            push @qp, 'path=' . url_escape($f->{ws_path}) if ($f->{ws_path} // '') ne '';
            push @qp, 'host=' . url_escape($f->{ws_host}) if ($f->{ws_host} // '') ne '';
        } elsif (($f->{network} // '') eq 'grpc') {
            push @qp, 'type=grpc';
            push @qp, 'serviceName=' . url_escape($f->{grpc_service}) if ($f->{grpc_service} // '') ne '';
        }
        my $qs = @qp ? ('?' . join('&', @qp)) : '';
        return "${t}://" . url_escape($cred) . "\@${host_part}:${port}${qs}#${frag}";
    }
    if ($t eq 'socks5') {
        my $auth = ($f->{username} // '') ne '' ? (url_escape($f->{username}) . ':' . url_escape($f->{password} // '') . '@') : '';
        return "socks5://${auth}${host_part}:${port}#${frag}";
    }
    return '';
}

sub extract_existing_chains {
    my ($prof_path, $target_dialer) = @_;
    return () unless defined($prof_path) && $prof_path ne '' && -f $prof_path;
    my @lines = read_utf8_lines($prof_path);
    my $start = -1;
    for (my $i = 0; $i < scalar(@lines); $i++) {
        if ($lines[$i] =~ /^proxies:\s*(?:#.*)?$/) { $start = $i; last; }
    }
    return () if $start < 0;
    my @sec;
    for (my $i = $start + 1; $i < scalar(@lines); $i++) {
        last if $lines[$i] =~ /^[^\s#-]/;
        push @sec, $lines[$i];
    }
    my @res;
    for my $p (split_yaml_proxy_items(\@sec)) {
        if (($p->{fields}{type} // '') ne 'direct' && ($p->{fields}{'dialer-proxy'} // '') ne '') {
            push @res, {
                name   => $p->{fields}{name},
                dialer => $p->{fields}{'dialer-proxy'},
                yaml   => format_proxy_top($p, '', $target_dialer, 1),
                fields => $p->{fields},
            };
        }
    }
    return @res;
}

my $cmd = shift @ARGV // '';

if ($cmd eq 'detect-existing') {
    my ($prof_path) = @ARGV;
    my @chains = extract_existing_chains($prof_path, '链式前置');
    print join('、', map { $_->{name} } @chains);
    exit 0;
}

if ($cmd eq 'parse-chain') {
    my ($spec, $existing_prof) = @ARGV;
    $spec = trim($spec // '');
    exit 0 if $spec eq '' || lc($spec) =~ /^(none|off|no)$/;

    my @res;
    if (lc($spec) eq 'keep') {
        @res = extract_existing_chains($existing_prof, '链式前置');
        fail('指定了 --chain-nodes keep，但已有「组合配置」中没有检测到任何带 dialer-proxy 的链式落地节点。') unless @res;
    } else {
        my $content = (-f $spec) ? join("\n", read_utf8_lines($spec)) : $spec;
        if ($content =~ /^\s*(?:proxies:\s*$|-\s*\{?\s*name:\s*)/m) {
            my @ylines = split /\r?\n/, $content;
            my $pstart = 0;
            for (my $i = 0; $i < scalar(@ylines); $i++) {
                if ($ylines[$i] =~ /^proxies:\s*(?:#.*)?$/) { $pstart = $i + 1; last; }
            }
            my @sec;
            for (my $i = $pstart; $i < scalar(@ylines); $i++) {
                last if $pstart > 0 && $ylines[$i] =~ /^[^\s#-]/;
                push @sec, $ylines[$i];
            }
            my %seen;
            for my $p (split_yaml_proxy_items(\@sec)) {
                next if ($p->{fields}{type} // '') eq 'direct' || ($p->{fields}{name} // '') eq '';
                my $nm = $p->{fields}{name};
                my $base = $nm;
                my $n = 2;
                while ($seen{$nm}) { $nm = "$base-$n"; $n++; }
                $seen{$nm} = 1;
                push @res, { name => $nm, yaml => format_proxy_top($p, $nm, '链式前置', 1) };
            }
            fail('提供的节点 YAML 文件中没有解析到有效代理节点。') unless @res;
        } else {
            my @toks = grep { $_ ne '' && $_ !~ /^#/ } map { trim($_) } split /[\r\n,;]+/, $content;
            my %seen;
            my $idx = 1;
            for my $tok (@toks) {
                my $it = convert_uri_to_proxy($tok, $idx++, '链式前置');
                my $nm = $it->{name};
                my $base = $nm;
                my $n = 2;
                while ($seen{$nm}) { $nm = "$base-$n"; $n++; }
                if ($nm ne $it->{name}) {
                    my ($ptmp) = split_yaml_proxy_items([split /\n/, $it->{yaml}]);
                    $it = { name => $nm, yaml => format_proxy_top($ptmp, $nm, '链式前置', 0) };
                }
                $seen{$nm} = 1;
                push @res, $it;
            }
        }
    }
    if (@res) {
        print "NAMES:" . join(', ', map { yq($_->{name}) } @res) . "\n";
        print "PLAIN:" . join('、', map { $_->{name} } @res) . "\n";
        print join("\n", map { $_->{yaml} } @res) . "\n";
    }
    exit 0;
}

if ($cmd eq 'export-mobile') {
    my ($prof_path, $out_dir, $script_name) = @ARGV;
    $script_name ||= 'setup-clash-ai.sh';
    fail('找不到已生成的「组合配置」：请先完整运行一次脚本生成组合配置，再导出移动端配置。') unless defined($prof_path) && -f $prof_path;

    my @lines = read_utf8_lines($prof_path);
    my %sections;
    my $cur_key = '';
    for my $l (@lines) {
        if ($l =~ /^([a-zA-Z0-9_-]+):\s*(?:#.*)?$/) {
            $cur_key = $1;
            $sections{$cur_key} ||= [];
            next;
        }
        if ($cur_key ne '' && ($l !~ /^#/ || $l =~ /^\s+#/)) {
            push @{$sections{$cur_key}}, $l;
        }
    }

    my @flat_proxies;
    my %used_names;
    my @chained_list;

    if ($sections{proxies}) {
        for my $p (split_yaml_proxy_items($sections{proxies})) {
            next if ($p->{fields}{type} // '') eq 'direct' || ($p->{fields}{name} // '') eq '';
            my $nm = $p->{fields}{name};
            $used_names{$nm} = 1;
            push @flat_proxies, format_proxy_top($p, '', '', 1);
            if (($p->{fields}{'dialer-proxy'} // '') ne '') {
                push @chained_list, { name => $nm, dialer => $p->{fields}{'dialer-proxy'}, fields => $p->{fields} };
            }
        }
    }

    my %prov_nodes;
    if ($sections{'proxy-providers'}) {
        my @plines = @{$sections{'proxy-providers'}};
        my $i = 0;
        while ($i < scalar(@plines)) {
            if ($plines[$i] =~ /^  ('[^']+'|"[^"]+"|[^:#\s][^:]*):\s*(?:#.*)?$/) {
                my $pkey = unquote_yaml($1);
                my ($ex_filter, $ex_type, $prefix, $in_pay) = ('', '', '', 0);
                my @pay_lines;
                $i++;
                while ($i < scalar(@plines) && $plines[$i] !~ /^  ('[^']+'|"[^"]+"|[^:#\s][^:]*):\s*(?:#.*)?$/) {
                    my $pl = $plines[$i];
                    if (!$in_pay) {
                        if ($pl =~ /^\s{4}exclude-filter:\s*(.+)$/) { $ex_filter = unquote_yaml($1); }
                        elsif ($pl =~ /^\s{4}exclude-type:\s*(.+)$/) { $ex_type = lc(unquote_yaml($1)); }
                        elsif ($pl =~ /^\s{6}additional-prefix:\s*(.+)$/) { $prefix = unquote_yaml($1); }
                        elsif ($pl =~ /^\s{4}payload:\s*(?:#.*)?$/) { $in_pay = 1; }
                    } else {
                        push @pay_lines, $pl;
                    }
                    $i++;
                }
                my %ex_types = map { trim($_) => 1 } split /\|/, $ex_type;
                my @plist;
                for my $it (split_yaml_proxy_items(\@pay_lines)) {
                    my $raw_name = $it->{fields}{name} // '';
                    my $ptype = lc($it->{fields}{type} // '');
                    next if $raw_name eq '' || $ptype eq 'direct' || $ex_types{$ptype};
                    next if $ex_filter ne '' && $raw_name =~ /$ex_filter/;
                    my $full = $prefix . $raw_name;
                    my $base = $full;
                    my $dup = 2;
                    while ($used_names{$full}) { $full = "$base $dup"; $dup++; }
                    $used_names{$full} = 1;
                    push @plist, $full;
                    push @flat_proxies, format_proxy_top($it, $full, '', 1);
                }
                $prov_nodes{$pkey} = \@plist;
                next;
            }
            $i++;
        }
    }
    fail('「组合配置」中没有提取到任何可用代理节点，无法导出。') unless @flat_proxies;

    my %drop_groups = map { $_ => 1 } ('直连', 'Minecraft兜底', '游戏防串流');
    my @groups;
    if ($sections{'proxy-groups'}) {
        my $cur_g;
        my $list_mode = '';
        for my $gl (@{$sections{'proxy-groups'}}) {
            next if $gl =~ /^\s*$/ || $gl =~ /^\s*#/;
            if ($gl =~ /^  -\s+([a-zA-Z0-9_-]+):\s*(.*)$/) {
                push @groups, $cur_g if $cur_g;
                $cur_g = { name => '', type => 'select', proxies => [], use => [], filter => '', exclude_filter => '', url => '', interval => '' };
                $list_mode = '';
                $cur_g->{name} = unquote_yaml($2) if $1 eq 'name';
            } elsif ($cur_g && $gl =~ /^    ([a-zA-Z0-9_-]+):\s*(.*)$/) {
                my ($k, $v) = ($1, trim($2));
                $list_mode = '';
                if ($k eq 'name') { $cur_g->{name} = unquote_yaml($v); }
                elsif ($k eq 'type') { $cur_g->{type} = unquote_yaml($v); }
                elsif ($k eq 'filter') { $cur_g->{filter} = unquote_yaml($v); }
                elsif ($k eq 'exclude-filter') { $cur_g->{exclude_filter} = unquote_yaml($v); }
                elsif ($k eq 'url') { $cur_g->{url} = unquote_yaml($v); }
                elsif ($k eq 'interval') { $cur_g->{interval} = unquote_yaml($v); }
                elsif ($k eq 'proxies') {
                    if ($v =~ /^\[/) { push @{$cur_g->{proxies}}, split_flow_list($v); }
                    elsif ($v eq '') { $list_mode = 'proxies'; }
                } elsif ($k eq 'use') {
                    if ($v =~ /^\[/) { push @{$cur_g->{use}}, split_flow_list($v); }
                    elsif ($v eq '') { $list_mode = 'use'; }
                }
            } elsif ($cur_g && $list_mode ne '' && $gl =~ /^      -\s+(.+)$/) {
                push @{$cur_g->{$list_mode}}, unquote_yaml($1);
            }
        }
        push @groups, $cur_g if $cur_g;
    }

    my @mobile_groups;
    my $has_claude_grp = 0;
    my $ad_default_reject = 0;
    for my $g (@groups) {
        next if $drop_groups{$g->{name}};
        $has_claude_grp = 1 if $g->{name} eq 'Claude';
        $ad_default_reject = 1 if $g->{name} eq '广告拦截' && @{$g->{proxies}} && $g->{proxies}[0] eq 'REJECT';
        my @resolved;
        my %seen_p;
        for my $px (@{$g->{proxies}}) {
            my $m = ($px eq '直连') ? 'DIRECT' : $px;
            next if $drop_groups{$m};
            if (!$seen_p{$m}) { $seen_p{$m} = 1; push @resolved, $m; }
        }
        for my $u (@{$g->{use}}) {
            next unless $prov_nodes{$u};
            for my $pn (@{$prov_nodes{$u}}) {
                next if $g->{filter} ne '' && $pn !~ /$g->{filter}/;
                next if $g->{exclude_filter} ne '' && $pn =~ /$g->{exclude_filter}/;
                if (!$seen_p{$pn}) { $seen_p{$pn} = 1; push @resolved, $pn; }
            }
        }
        push @resolved, 'REJECT' unless @resolved;
        push @mobile_groups, "  - name: " . yq($g->{name}), "    type: $g->{type}", "    proxies:";
        push @mobile_groups, map { "      - " . yq($_) } @resolved;
        push @mobile_groups, "    url: " . yq($g->{url}) if $g->{url} ne '';
        push @mobile_groups, "    interval: $g->{interval}" if $g->{interval} ne '';
    }

    my @rp_lines;
    for my $l (@{$sections{'rule-providers'} // []}) {
        if ($l =~ /^(\s*proxy:\s*)直连\s*$/) { push @rp_lines, "${1}DIRECT"; }
        else { push @rp_lines, $l; }
    }

    my @clean_rules;
    my %rs_target;
    for my $l (@{$sections{rules} // []}) {
        next if $l =~ /^\s*-\s*PROCESS-NAME,/;
        next if $l =~ /,(?:Minecraft兜底|游戏防串流)(?:\s|,|$)/;
        next if $l =~ /^\s*-\s*IP-ASN,/;
        my $cl = $l;
        $cl =~ s/,\(IP-ASN,\d+(?:,no-resolve)?\)//g;
        $cl =~ s/\(IP-ASN,\d+(?:,no-resolve)?\),//g;
        $cl =~ s/,直连(?=\s*(?:,no-resolve)?\s*$)/,DIRECT/;
        if ($cl =~ /^\s*-\s*RULE-SET,([^,\s]+),([^,\s]+)/) {
            $rs_target{$1} = $2;
        }
        push @clean_rules, $cl;
    }

    my @clean_dns;
    for my $l (@{$sections{dns} // []}) {
        next if $l =~ /^\s*listen:\s*/;
        my $dl = $l;
        $dl =~ s/#直连-备用//g;
        $dl =~ s/#直连//g;
        if ($dl =~ /^(\s*'(?:rule-set:loyal-private|geosite:private)':\s*)\[.*\]\s*$/) {
            $dl = $1 . "['system', 'https://223.5.5.5/dns-query', 'https://1.12.12.12/dns-query']";
        }
        push @clean_dns, $dl;
    }

    my $sniffer_block = $sections{sniffer} ? ("sniffer:\n" . join("\n", @{$sections{sniffer}})) : "sniffer:\n  enable: true";
    my $clash_mi_text = join("\n",
        "# Clash Mi / FlClash / Mihomo 移动端专用配置（由 $script_name 从桌面端「组合配置」自动导出）",
        "# 已将所有内联订阅节点扁平化，并剥离桌面双网卡绑定（interface-name）、进程规则与校园网内网 DNS，手机 Wi-Fi / 5G 蜂窝网络通用。",
        "mixed-port: 7890",
        "allow-lan: false",
        "mode: rule",
        "ipv6: false",
        "unified-delay: true",
        "tcp-concurrent: true",
        "profile:",
        "  store-selected: true",
        "  store-fake-ip: true",
        "",
        "proxies:",
        join("\n", @flat_proxies),
        "",
        "proxy-groups:",
        join("\n", @mobile_groups),
        "",
        "rule-providers:",
        join("\n", @rp_lines),
        "",
        "rules:",
        join("\n", @clean_rules),
        "",
        "dns:",
        join("\n", @clean_dns),
        "",
        $sniffer_block,
        ""
    );
    write_utf8_file("$out_dir/ClashMi-Mobile.yaml", $clash_mi_text);

    # Shadowrocket-AI.conf
    my %inline_rp;
    if ($sections{'rule-providers'}) {
        my ($cur_n, $cur_t, $cur_b, $in_p) = ('', '', 'classical', 0);
        for my $l (@{$sections{'rule-providers'}}) {
            if ($l =~ /^  ([a-zA-Z0-9_-]+):\s*(?:#.*)?$/) {
                ($cur_n, $cur_t, $cur_b, $in_p) = ($1, '', 'classical', 0);
                next;
            }
            next if $cur_n eq '';
            if (!$in_p) {
                if ($l =~ /^\s{4}type:\s*(\S+)/) {
                    $cur_t = unquote_yaml($1);
                    $inline_rp{$cur_n} = { behavior => $cur_b, items => [] } if $cur_t eq 'inline';
                } elsif ($l =~ /^\s{4}behavior:\s*(\S+)/) {
                    $cur_b = unquote_yaml($1);
                    $inline_rp{$cur_n}{behavior} = $cur_b if $inline_rp{$cur_n};
                } elsif ($l =~ /^\s{4}payload:\s*(?:#.*)?$/) {
                    $in_p = 1;
                }
            } elsif ($cur_t eq 'inline' && $l =~ /^\s{6,}-\s+(.+)$/) {
                push @{$inline_rp{$cur_n}{items}}, unquote_yaml($1);
            }
        }
    }

    my $claude_target = $has_claude_grp ? 'Claude' : 'AI';
    my @chain_names = map { $_->{name} } @chained_list;
    my $front_grp = (@chained_list && ($chained_list[0]{dialer} // '') ne '') ? $chained_list[0]{dialer} : '链式前置';
    my @sr_groups;
    my ($non_chain_la, $chain_alt) = ('', '');
    if (@chain_names) {
        $chain_alt = join('|', map { my $e = esc_re($_); $e =~ s/,/./g; $e } @chain_names);
        $non_chain_la = "(?!^($chain_alt)\$)";
        push @sr_groups, "Claude = select, REJECT, policy-regex-filter=^($chain_alt)\$" if $has_claude_grp;
        push @sr_groups, "$front_grp = select, REJECT, policy-regex-filter=^${non_chain_la}(?!.*($INFO_FILTER)).+";
    }
    my $ai_re = $chain_alt ne ''
        ? "^((${chain_alt})\$|(?!.*(${BLOCK_AI}|${INFO_FILTER})).*(${REGION_AI}|GPT))"
        : "^(?!.*(${BLOCK_AI}|${INFO_FILTER})).*(${REGION_AI}|GPT)";
    if ($has_claude_grp) {
        push @sr_groups, "AI = select, REJECT, Claude, policy-regex-filter=$ai_re";
    } else {
        push @sr_groups, "AI = select, REJECT, policy-regex-filter=$ai_re";
    }
    push @sr_groups, "其他 = select, policy-regex-filter=^${non_chain_la}(?!.*($INFO_FILTER)).+";
    push @sr_groups, "广告拦截 = select, REJECT, DIRECT" if $ad_default_reject;

    my @sr_rules;
    my %seen_sr;
    my $add_sr = sub {
        my ($r) = @_;
        if (!$seen_sr{$r}) { $seen_sr{$r} = 1; push @sr_rules, $r; }
    };
    my $expand_rp = sub {
        my ($rpn, $tgt) = @_;
        return unless $inline_rp{$rpn};
        my $beh = $inline_rp{$rpn}{behavior};
        for my $it (@{$inline_rp{$rpn}{items}}) {
            next if $it eq '' || $it =~ /^#/;
            if ($beh eq 'domain') {
                if ($it =~ /^\+\.(.+)$/) { $add_sr->("DOMAIN-SUFFIX,$1,$tgt"); }
                elsif ($it =~ /^\.(.+)$/) { $add_sr->("DOMAIN-SUFFIX,$1,$tgt"); }
                else { $add_sr->("DOMAIN,$it,$tgt"); }
            } else {
                my @pts = split /,/, $it;
                if (@pts >= 2) {
                    my ($rt, $rv) = (trim($pts[0]), trim($pts[1]));
                    if ($rt =~ /^(DOMAIN|DOMAIN-SUFFIX|DOMAIN-KEYWORD)$/) { $add_sr->("$rt,$rv,$tgt"); }
                    elsif ($rt =~ /^(IP-CIDR|IP-CIDR6)$/) { $add_sr->("$rt,$rv,$tgt,no-resolve"); }
                }
            }
        }
    };

    push @sr_rules, "# 1. Claude 全链路与 Persona KYC（锁死走 $claude_target，首项 REJECT 防漏）";
    for my $cn ('claude-core', 'claude-only') {
        $expand_rp->($cn, $rs_target{$cn} // $claude_target);
    }
    $add_sr->("RULE-SET,https://raw.githubusercontent.com/blackmatrix7/ios_rule_script/master/rule/Shadowrocket/Anthropic/Anthropic.list,$claude_target");
    $add_sr->("IP-CIDR,160.79.104.0/21,$claude_target,no-resolve");
    $add_sr->("IP-CIDR6,2607:6bc0::/32,$claude_target,no-resolve");

    push @sr_rules, "# 2. Google 全系（Gemini / AI Studio / YouTube / 登录统一走 AI 组，防账号送中与关联）";
    $add_sr->("RULE-SET,https://raw.githubusercontent.com/blackmatrix7/ios_rule_script/master/rule/Shadowrocket/Google/Google.list,AI");
    $add_sr->("RULE-SET,https://raw.githubusercontent.com/blackmatrix7/ios_rule_script/master/rule/Shadowrocket/YouTube/YouTube.list,AI");
    $add_sr->("RULE-SET,https://raw.githubusercontent.com/blackmatrix7/ios_rule_script/master/rule/Shadowrocket/Gemini/Gemini.list,AI");

    push @sr_rules, "# 3. AI 核心清单、海外 KYC 核验与验证码/支付环境";
    for my $an ('ai-core', 'ai-other') {
        $expand_rp->($an, $rs_target{$an} // 'AI');
    }
    $expand_rp->('ai-auth', $rs_target{'ai-auth'} // $claude_target) if $inline_rp{'ai-auth'};

    push @sr_rules, "# 4. 模型仓库与宽泛客服插件分流去「其他」组（防耗尽高倍率 AI 节点流量），其余主流海外 AI 进 AI 组";
    $expand_rp->('ai-exclude', $rs_target{'ai-exclude'} // '其他');
    $add_sr->("RULE-SET,https://raw.githubusercontent.com/blackmatrix7/ios_rule_script/master/rule/Shadowrocket/OpenAI/OpenAI.list,AI");
    for my $ad (qw(openai.com chatgpt.com oaistatic.com oaiusercontent.com perplexity.ai pplx.ai x.ai grok.com mistral.ai poe.com cohere.com groq.com cursor.sh cursor.com midjourney.com elevenlabs.io openrouter.ai together.ai replicate.com)) {
        $add_sr->("DOMAIN-SUFFIX,$ad,AI");
    }

    push @sr_rules, "# 5. 局域网、广告拦截与国内外通用分流（Loyalsoldier Surge/Shadowrocket 规则集）";
    $add_sr->("RULE-SET,https://raw.githubusercontent.com/Loyalsoldier/surge-rules/release/ruleset/private.txt,DIRECT");
    if ($ad_default_reject) {
        $add_sr->("RULE-SET,https://raw.githubusercontent.com/Loyalsoldier/surge-rules/release/ruleset/reject.txt,广告拦截");
    } else {
        push @sr_rules, "# 广告拦截默认关闭（与桌面端 PASS 一致；如需开启请取消下一行注释）";
        push @sr_rules, "# RULE-SET,https://raw.githubusercontent.com/Loyalsoldier/surge-rules/release/ruleset/reject.txt,REJECT";
    }
    $add_sr->("DOMAIN-SUFFIX,bing.com,其他");
    $add_sr->("RULE-SET,https://raw.githubusercontent.com/Loyalsoldier/surge-rules/release/ruleset/proxy.txt,其他");
    $add_sr->("RULE-SET,https://raw.githubusercontent.com/Loyalsoldier/surge-rules/release/ruleset/direct.txt,DIRECT");
    $add_sr->("LAN,DIRECT,no-resolve");
    $add_sr->("RULE-SET,https://raw.githubusercontent.com/Loyalsoldier/surge-rules/release/ruleset/telegramcidr.txt,其他,no-resolve");
    $add_sr->("RULE-SET,https://raw.githubusercontent.com/Loyalsoldier/surge-rules/release/ruleset/cncidr.txt,DIRECT,no-resolve");
    $add_sr->("GEOIP,CN,DIRECT");
    $add_sr->("FINAL,其他,dns-failed");

    my @sr_hdr = (
        "# Shadowrocket（iOS 小火箭）AI 防封控与防泄露分流配置（由 $script_name 自动导出）",
        "# 用法：",
        "#   1. 在 Shadowrocket 首页导入你的机场订阅链接；",
    );
    if (@chained_list) {
        my $cg_note = $has_claude_grp ? '、「Claude」' : '';
        push @sr_hdr, "#   2. 打开同目录的 Shadowrocket-ChainNodes.txt，复制里面的独享落地节点链接导入 Shadowrocket，点节点右侧 (i) →「代理通过 (Proxy Via)」选「$front_grp」；";
        push @sr_hdr, "#   3. 导入并启用本配置文件（配置 → 使用配置），在首页全局路由保持「配置（Config）」，并到策略组给「$front_grp」${cg_note}和「AI」选好节点。";
    } else {
        push @sr_hdr, "#   2. 导入并启用本配置文件（配置 → 使用配置），首页全局路由选「配置（Config）」，并到策略组给「AI」选一个非香港节点（默认停在 REJECT 防漏）。";
    }

    my $sr_text = join("\n",
        @sr_hdr,
        "",
        "[General]",
        "bypass-system = true",
        "skip-proxy = 192.168.0.0/16, 10.0.0.0/8, 172.16.0.0/12, localhost, *.local, captive.apple.com",
        "tun-excluded-routes = 10.0.0.0/8, 100.64.0.0/10, 127.0.0.0/8, 169.254.0.0/16, 172.16.0.0/12, 192.0.0.0/24, 192.0.2.0/24, 192.88.99.0/24, 192.168.0.0/16, 198.51.100.0/24, 203.0.113.0/24, 224.0.0.0/4, 255.255.255.255/32",
        "dns-server = https://223.5.5.5/dns-query, https://1.12.12.12/dns-query",
        "fallback-dns-server = https://1.1.1.1/dns-query#proxy, https://8.8.8.8/dns-query#proxy",
        "ipv6 = false",
        "prefer-ipv6 = false",
        "dns-direct-system = false",
        "icmp-auto-reply = true",
        "always-reject-url-rewrite = false",
        "private-ip-answer = true",
        "dns-direct-fallback-proxy = true",
        "block-quic = all-proxy",
        "always-real-ip = *.lan, *.local, *.localdomain, *.home.arpa, *.localhost, time.apple.com, *.ntp.org.cn, *.pool.ntp.org, captive.apple.com, detectportal.firefox.com, *.msftconnecttest.com, *.msftncsi.com, stun.*.*, localhost.ptlogin2.qq.com",
        "udp-policy-not-supported-behaviour = REJECT",
        "",
        "[Proxy Group]",
        join("\n", @sr_groups),
        "",
        "[Rule]",
        join("\n", @sr_rules),
        ""
    );
    write_utf8_file("$out_dir/Shadowrocket-AI.conf", $sr_text);

    if (@chained_list) {
        my $cg_note = $has_claude_grp ? '，给「Claude」组选落地节点' : '';
        my @ul = (
            "# Shadowrocket 链式代理（Proxy Via / 代理通过）独享落地节点导入清单",
            "# 注意：此文件包含你的私有节点凭证，请勿上传到公开仓库！",
            "# 操作步骤：",
            "#   1. 全选复制下方节点链接，打开 Shadowrocket 会自动弹窗批量导入；",
            "#   2. 导入并启用 Shadowrocket-AI.conf 后，点每个落地节点右侧的 (i) →「代理通过 (Proxy Via)」→ 选择「$front_grp」保存；",
            "#   3. 在 Shadowrocket 首页给「$front_grp」选一个机场高速节点${cg_note}，即可在手机上复刻桌面端链式代理！",
            "",
        );
        for my $cn (@chained_list) {
            my $u = proxy_fields_to_uri($cn->{fields});
            if ($u ne '') { push @ul, $u; }
            else { push @ul, "# 节点 $cn->{name}（类型 " . ($cn->{fields}{type} // 'unknown') . "）不支持自动转链接，请在 Shadowrocket 手动添加并设「代理通过 → $front_grp」"; }
        }
        write_utf8_file("$out_dir/Shadowrocket-ChainNodes.txt", join("\n", @ul) . "\n");
    }

    print scalar(@chained_list) . " " . ($has_claude_grp ? 1 : 0) . "\n";
    exit 0;
}

fail("未知命令：$cmd");
PERL
MOBILE_CHAIN_PL=${MOBILE_CHAIN_PL%$'\n'}

expand_shared() {
    replace_tok "$1" '{{SHARED_CLAUDE_CORE}}' "$SHARED_CLAUDE_CORE"
    replace_tok "$REPLY_STR" '{{SHARED_AI_CORE}}' "$SHARED_AI_CORE"
    replace_tok "$REPLY_STR" '{{SHARED_AI_EXCLUDE}}' "$SHARED_AI_EXCLUDE"
    replace_tok "$REPLY_STR" '{{SHARED_FAKE_IP_FILTER}}' "$SHARED_FAKE_IP_FILTER"
    replace_tok "$REPLY_STR" '{{SHARED_SNIFFER}}' "$SHARED_SNIFFER"
}

IFS= read -r -d '' TEMPLATE <<'YAML' || true
# 组合配置（由 setup-clash-ai.sh 生成）：订阅只当节点来源；三层 DNS / AI / 其他 各选各的节点。
# 端口和 TUN 由 Clash Verge 的基础设置提供，这里不写。

mode: rule
ipv6: false
unified-delay: true
profile:
  store-selected: true
  store-fake-ip: true

{{TOP_PROXIES}}proxy-providers:
{{PROVIDERS}}
proxy-groups:
{{CHAIN_GROUPS}}  # AI 层：第一项是「拒绝」，没选过或选中的节点消失时直接断开，不会悄悄换出口。
  # 只列支持 AI 的地区的节点；机场注明了哪些节点能用 AI 时，按机场的说明改 filter。
  - name: AI
    type: select
    proxies: {{AI_PROXIES}}
    use: {{USE}}
    filter: {{AI_FILTER}}
    exclude-filter: {{AI_EXCLUDE}}
  # 其他层：其余所有需要代理的流量。
  - name: 其他
    type: select
    use: {{USE}}
  # DNS 层：Clash 自己查境外域名时从这里出去。默认跟「其他」层走同一个节点，也可以单独选一个；没有直连选项。
  - name: DNS
    type: select
    proxies: [其他]
    use: {{USE}}
  # 广告开关：PASS = 关闭（继续往下匹配），REJECT = 开启。
  - name: 广告拦截
    type: select
    proxies: {{AD_PROXIES}}
{{GAME_GROUP}}  # 全局模式（Clash Verge 首页切到「全局」）用这个组：默认跟「其他」层走，选 AI 就一切走 AI 节点。
  - name: GLOBAL
    type: select
    proxies: [其他, AI]
    use: {{USE}}
{{SPLIT_GROUP}}
rule-providers:
  # Claude / Anthropic 本体与 Persona KYC：配了独立 Claude 链式组时锁死走独享落地 IP（否则跟 AI 组走）；切「安全直连」时直接 REJECT 防泄露。
{{SHARED_CLAUDE_CORE}}
  # Google 全系与其他 AI 本体及资格核验：挂代理时走 AI 保证同出口 IP；切「安全直连」时直接 REJECT 防泄露。
{{SHARED_AI_CORE}}
  # 通用验证码、Apple 登录、Stripe 支付与前端遥测：挂代理时跟着 AI 走（保证过盾/绑卡与 AI 页面同一出口 IP）；切「安全直连」时放行直连不误伤日常网站。
  ai-auth:
    type: inline
    behavior: classical
    payload:
      - DOMAIN-SUFFIX,challenges.cloudflare.com
      - DOMAIN-SUFFIX,hcaptcha.com
      - DOMAIN-SUFFIX,arkoselabs.com
      - DOMAIN-SUFFIX,funcaptcha.com
      - DOMAIN,appleid.apple.com
      - DOMAIN,idmsa.apple.com
      - DOMAIN,appleid.cdn-apple.com
      - DOMAIN-SUFFIX,stripe.com
      - DOMAIN-SUFFIX,stripe.network
      - DOMAIN-SUFFIX,stripecdn.com
      - DOMAIN-SUFFIX,sentry.io
      - DOMAIN-SUFFIX,statsigapi.net
      - DOMAIN,api.statsig.com
      - DOMAIN-SUFFIX,featuregates.org
      - DOMAIN-SUFFIX,prodregistryv2.org
      - DOMAIN-SUFFIX,beyondwickedmapping.org
      - DOMAIN,browser-intake-us5-datadoghq.com
      - DOMAIN-KEYWORD,datadog
      - DOMAIN-KEYWORD,sift
      - DOMAIN-SUFFIX,intercom.io
      - DOMAIN-SUFFIX,intercomcdn.com
      - DOMAIN-SUFFIX,segment.io
      - DOMAIN-SUFFIX,segment.com
      - DOMAIN,cdn.usefathom.com
{{SHARED_AI_EXCLUDE}}
  ai-list:
    type: http
    behavior: domain
    format: yaml
    url: 'https://raw.githubusercontent.com/MetaCubeX/meta-rules-dat/meta/geo/geosite/category-ai-!cn.yaml'
    path: ./ruleset/meta-ai-noncn.yaml
    interval: 86400
    proxy: 其他
  loyal-private:
    type: http
    behavior: domain
    format: yaml
    url: 'https://raw.githubusercontent.com/Loyalsoldier/clash-rules/release/private.txt'
    path: ./ruleset/loyal-private.yaml
    interval: 86400
    proxy: 其他
  loyal-reject:
    type: http
    behavior: domain
    format: yaml
    url: 'https://raw.githubusercontent.com/Loyalsoldier/clash-rules/release/reject.txt'
    path: ./ruleset/loyal-reject.yaml
    interval: 86400
    proxy: 其他
  loyal-proxy:
    type: http
    behavior: domain
    format: yaml
    url: 'https://raw.githubusercontent.com/Loyalsoldier/clash-rules/release/proxy.txt'
    path: ./ruleset/loyal-proxy.yaml
    interval: 86400
    proxy: 其他
  loyal-direct:
    type: http
    behavior: domain
    format: yaml
    url: 'https://raw.githubusercontent.com/Loyalsoldier/clash-rules/release/direct.txt'
    path: ./ruleset/loyal-direct.yaml
    interval: 86400
    proxy: 其他
  loyal-lancidr:
    type: http
    behavior: ipcidr
    format: yaml
    url: 'https://raw.githubusercontent.com/Loyalsoldier/clash-rules/release/lancidr.txt'
    path: ./ruleset/loyal-lancidr.yaml
    interval: 86400
    proxy: 其他
  loyal-cncidr:
    type: http
    behavior: ipcidr
    format: yaml
    url: 'https://raw.githubusercontent.com/Loyalsoldier/clash-rules/release/cncidr.txt'
    path: ./ruleset/loyal-cncidr.yaml
    interval: 86400
    proxy: 其他
  loyal-telegramcidr:
    type: http
    behavior: ipcidr
    format: yaml
    url: 'https://raw.githubusercontent.com/Loyalsoldier/clash-rules/release/telegramcidr.txt'
    path: ./ruleset/loyal-telegramcidr.yaml
    interval: 86400
    proxy: 其他

rules:
  # 境外与高风控服务（Cloudflare 验证 / Google 全系 / AI / KYC / 必应 / 代理列表）禁掉 HTTP/3（QUIC），强制改用普通 HTTPS（配合下方 QUIC 嗅探，走国内 IP 的 Google QUIC 也会被拦下）；国内直连应用正常放行 QUIC。
  # 注意：TUN 对 UDP 的 REJECT 不会回 ICMP 拒绝包，浏览器访问境外网站前仍建议顺手关掉 QUIC，避免首包等待回退。
  - AND,((NETWORK,UDP),(DST-PORT,443),(OR,((GEOSITE,google),(GEOSITE,youtube),(GEOSITE,google-cn),(GEOSITE,googlefcm),(GEOSITE,google-gemini),(GEOSITE,google-deepmind),(GEOIP,google,no-resolve),(RULE-SET,claude-core),(RULE-SET,ai-core),(RULE-SET,ai-auth),(GEOSITE,anthropic),(RULE-SET,ai-list),(GEOSITE,category-ai-!cn),(IP-CIDR,160.79.104.0/21,no-resolve),(IP-CIDR6,2607:6bc0::/32,no-resolve),(IP-ASN,399358,no-resolve),(DOMAIN-SUFFIX,bing.com),(RULE-SET,loyal-proxy)))),REJECT
  # Claude 全链路与配套验证码/支付：配了独立 Claude 链式组时最高优先级锁死走独享落地（否则走 AI 组）。
  - RULE-SET,claude-core,{{CLAUDE_TARGET}}
  - GEOSITE,anthropic,{{CLAUDE_TARGET}}
  - IP-CIDR,160.79.104.0/21,{{CLAUDE_TARGET}},no-resolve
  - IP-CIDR6,2607:6bc0::/32,{{CLAUDE_TARGET}},no-resolve
  - IP-ASN,399358,{{CLAUDE_TARGET}},no-resolve
  # Google 所有策略全部走 AI 组：包括 Gemini、AI Studio、Antigravity、YouTube 和 Google 登录，
  # 保证 Google 账号 Cookie 与所有 AI 服务始终从同一个支持 AI 的出口出去（同时防止上游把国内可达的 Google 域名放进直连暴露真实 IP）。
  - GEOSITE,google,AI
  - GEOSITE,youtube,AI
  - GEOSITE,google-cn,AI
  - GEOSITE,googlefcm,AI
  - GEOSITE,google-gemini,AI
  - GEOSITE,google-deepmind,AI
  # AI 层：自己写的 AI + KYC 清单与配套验证清单最先匹配，不依赖上游。
  - RULE-SET,ai-core,AI
  - RULE-SET,ai-auth,{{CLAUDE_TARGET}}
  # 上游 AI 列表里收得太宽的项与模型仓库送去「其他」，其余进 AI 层（带内置 geosite 离线兜底，防首次启动规则集未下好时漏出）。
  - RULE-SET,ai-exclude,其他
  - RULE-SET,ai-list,AI
  - GEOSITE,category-ai-!cn,AI
  # Google 的 IP 段兜底：不经域名直连 IP 或域名规则失效时的最后一道防线。
  - GEOIP,google,AI,no-resolve
  # 网游加速器（雷神 / UU 等）自身中转进程与控制域名直连，避免加速器加密隧道再被套进机场代理。
  - PROCESS-NAME,leishenSdk.exe,{{DIRECT_TARGET}}
  - PROCESS-NAME,leigod.exe,{{DIRECT_TARGET}}
  - PROCESS-NAME,uu.exe,{{DIRECT_TARGET}}
  - PROCESS-NAME,uupersistent.exe,{{DIRECT_TARGET}}
  - DOMAIN-SUFFIX,leigod.com,{{DIRECT_TARGET}}
  - DOMAIN-SUFFIX,nn.com,{{DIRECT_TARGET}}
  - DOMAIN-SUFFIX,uu.163.com,{{DIRECT_TARGET}}
{{GAME_RULES}}  # 通用规则：Loyalsoldier（带内置 private 离线兜底）。
  - RULE-SET,loyal-private,{{DIRECT_TARGET}}
  - GEOSITE,private,{{DIRECT_TARGET}}
  - RULE-SET,loyal-reject,广告拦截
  # 挂代理时必应整个走「其他」，稳定使用国际版搜索，避免被国内 CDN 跳回特供版。
  - DOMAIN-SUFFIX,bing.com,其他
  - RULE-SET,loyal-proxy,其他
  - RULE-SET,loyal-direct,{{DIRECT_TARGET}}
  - RULE-SET,loyal-lancidr,{{DIRECT_TARGET}},no-resolve
  - GEOIP,private,{{DIRECT_TARGET}},no-resolve
  - RULE-SET,loyal-telegramcidr,其他,no-resolve
  - RULE-SET,loyal-cncidr,{{DIRECT_TARGET}}
  # 其余未命中直连规则的未知境外 QUIC 一律拒绝，改走普通 HTTPS 进「其他」层。
  - AND,((NETWORK,UDP),(DST-PORT,443)),REJECT
  - MATCH,其他

dns:
  enable: true
  listen: 127.0.0.1:1053
  ipv6: false
  enhanced-mode: fake-ip
  fake-ip-range: 198.18.0.1/16
{{SHARED_FAKE_IP_FILTER}}
  # 只用来解析下面 DoH 地址里的域名（这里写的全是 IP，基本用不到）。
  default-nameserver: [223.5.5.5, 119.29.29.29]
  # 固定例外：代理节点自身的地址，直连国内加密 DNS（阿里 + 腾讯）。
  proxy-server-nameserver: {{PROXY_DNS}}
  # 直连网站的解析也按下面的 DNS 规则表走。
  direct-nameserver: {{DIRECT_DNS}}
  direct-nameserver-follow-policy: true
  # DNS 规则表第 4 条：其余所有域名，经 DNS 层节点查境外 DoH。
  nameserver: ['https://1.1.1.1/dns-query#DNS', 'https://8.8.8.8/dns-query#DNS']
  # DNS 规则表（从上往下匹配）
  nameserver-policy:
    'rule-set:ai-exclude': ['https://1.1.1.1/dns-query#DNS', 'https://8.8.8.8/dns-query#DNS']
    # 1. Claude 全系、Google 全系、其他 AI 本体、KYC、Cloudflare 验证码及配套登录验证 → 对应出口节点解析
    'rule-set:claude-core': ['https://1.1.1.1/dns-query#{{CLAUDE_TARGET}}', 'https://8.8.8.8/dns-query#{{CLAUDE_TARGET}}']
    'geosite:anthropic': ['https://1.1.1.1/dns-query#{{CLAUDE_TARGET}}', 'https://8.8.8.8/dns-query#{{CLAUDE_TARGET}}']
    'rule-set:ai-auth': ['https://1.1.1.1/dns-query#{{CLAUDE_TARGET}}', 'https://8.8.8.8/dns-query#{{CLAUDE_TARGET}}']
    'geosite:google': ['https://1.1.1.1/dns-query#AI', 'https://8.8.8.8/dns-query#AI']
    'geosite:youtube': ['https://1.1.1.1/dns-query#AI', 'https://8.8.8.8/dns-query#AI']
    'geosite:google-cn': ['https://1.1.1.1/dns-query#AI', 'https://8.8.8.8/dns-query#AI']
    'geosite:googlefcm': ['https://1.1.1.1/dns-query#AI', 'https://8.8.8.8/dns-query#AI']
    'geosite:google-gemini': ['https://1.1.1.1/dns-query#AI', 'https://8.8.8.8/dns-query#AI']
    'geosite:google-deepmind': ['https://1.1.1.1/dns-query#AI', 'https://8.8.8.8/dns-query#AI']
    'rule-set:ai-core': ['https://1.1.1.1/dns-query#AI', 'https://8.8.8.8/dns-query#AI']
    'rule-set:ai-list': ['https://1.1.1.1/dns-query#AI', 'https://8.8.8.8/dns-query#AI']
    'geosite:category-ai-!cn': ['https://1.1.1.1/dns-query#AI', 'https://8.8.8.8/dns-query#AI']
    # 2. 局域网、私有域名 → 系统或局域网 DNS（带国内加密 DNS 兜底，避免 macOS TUN 下 system 解析器空列表报错）
    'rule-set:loyal-private': [{{PRIVATE_DNS}}]
    'geosite:private': [{{PRIVATE_DNS}}]
    # 3. 国内域名 → 国内加密 DNS 直连
    '+.leigod.com': {{DIRECT_DNS}}
    '+.nn.com': {{DIRECT_DNS}}
    '+.uu.163.com': {{DIRECT_DNS}}
    'rule-set:loyal-direct': {{DIRECT_DNS}}

{{SHARED_SNIFFER}}
YAML
TEMPLATE=${TEMPLATE%$'\n'}

IFS= read -r -d '' SAFE_TEMPLATE <<'YAML' || true
# 安全直连（由 setup-clash-ai.sh 生成）：不使用代理节点（例如离开校园网、热点关闭或不想耗代理流量时用），必须保持「规则」模式并开着 TUN。
# 高风控服务（AI 本体、海外 KYC、Google 全系、Copilot 接口）在 DNS 与连接两层直接 REJECT；普通必应搜索与验证码/Apple ID 正常直连。
# 注意：不要切到 Clash Verge 首页的「直连（Direct）」模式——Mihomo 的 Direct 模式会跳过所有规则，拦不住任何请求。

mode: rule
ipv6: false
unified-delay: true
profile:
  store-selected: true
  store-fake-ip: true

{{SAFE_PROXIES}}proxy-groups:
{{SAFE_GROUP}}  # 广告开关：PASS = 关闭（继续往下匹配），REJECT = 开启。
  - name: 广告拦截
    type: select
    proxies: {{AD_PROXIES}}
  # 万一误切到「全局」模式时的兜底，日常请保持在「规则」模式。
  - name: GLOBAL
    type: select
    proxies: [{{SAFE_TARGET}}, REJECT]

rule-providers:
{{SHARED_CLAUDE_CORE}}
{{SHARED_AI_CORE}}
{{SHARED_AI_EXCLUDE}}
  ai-list:
    type: http
    behavior: domain
    format: yaml
    url: 'https://cdn.jsdelivr.net/gh/MetaCubeX/meta-rules-dat@meta/geo/geosite/category-ai-!cn.yaml'
    path: ./ruleset/meta-ai-noncn.yaml
    interval: 86400{{SAFE_RULE_PROXY}}
  loyal-private:
    type: http
    behavior: domain
    format: yaml
    url: 'https://cdn.jsdelivr.net/gh/Loyalsoldier/clash-rules@release/private.txt'
    path: ./ruleset/loyal-private.yaml
    interval: 86400{{SAFE_RULE_PROXY}}
  loyal-reject:
    type: http
    behavior: domain
    format: yaml
    url: 'https://cdn.jsdelivr.net/gh/Loyalsoldier/clash-rules@release/reject.txt'
    path: ./ruleset/loyal-reject.yaml
    interval: 86400{{SAFE_RULE_PROXY}}
  loyal-lancidr:
    type: http
    behavior: ipcidr
    format: yaml
    url: 'https://cdn.jsdelivr.net/gh/Loyalsoldier/clash-rules@release/lancidr.txt'
    path: ./ruleset/loyal-lancidr.yaml
    interval: 86400{{SAFE_RULE_PROXY}}

rules:
  # 高风控项一律 REJECT（含 TCP 与经 QUIC 嗅探识别的 UDP 443）：防止不挂代理时浏览器后台请求带着 Cookie 用真实 IP 连上 Google / AI / KYC；国内直连应用的 QUIC 正常放行。
  - GEOSITE,google,REJECT
  - GEOSITE,youtube,REJECT
  - GEOSITE,google-cn,REJECT
  - GEOSITE,googlefcm,REJECT
  - GEOSITE,google-gemini,REJECT
  - GEOSITE,google-deepmind,REJECT
  - RULE-SET,claude-core,REJECT
  - RULE-SET,ai-core,REJECT
  - GEOSITE,anthropic,REJECT
  - RULE-SET,ai-exclude,{{SAFE_TARGET}}
  - RULE-SET,ai-list,REJECT
  - GEOSITE,category-ai-!cn,REJECT
  - GEOIP,google,REJECT,no-resolve
  - IP-CIDR,160.79.104.0/21,REJECT,no-resolve
  - IP-CIDR6,2607:6bc0::/32,REJECT,no-resolve
  - IP-ASN,399358,REJECT,no-resolve
  # 局域网、广告拦截与其余全部直连（含普通 cn.bing.com 搜索、Cloudflare 验证码、Apple ID 等；带内置 private 离线兜底）
  - RULE-SET,loyal-private,{{SAFE_TARGET}}
  - GEOSITE,private,{{SAFE_TARGET}}
  - RULE-SET,loyal-reject,广告拦截
  - RULE-SET,loyal-lancidr,{{SAFE_TARGET}},no-resolve
  - GEOIP,private,{{SAFE_TARGET}},no-resolve
  - MATCH,{{SAFE_TARGET}}

dns:
  enable: true
  listen: 127.0.0.1:1053
  ipv6: false
  enhanced-mode: fake-ip
  fake-ip-range: 198.18.0.1/16
{{SHARED_FAKE_IP_FILTER}}
  default-nameserver: [223.5.5.5, 119.29.29.29]
  direct-nameserver: {{SAFE_DNS}}
  direct-nameserver-follow-policy: true
  nameserver: {{SAFE_DNS}}
  nameserver-policy:
    'rule-set:ai-exclude': {{SAFE_DNS}}
    # 高风控域名在 DNS 层也直接拒绝解析，杜绝任何上游 DNS 泄露
    'geosite:google': 'rcode://refused'
    'geosite:youtube': 'rcode://refused'
    'geosite:google-cn': 'rcode://refused'
    'geosite:googlefcm': 'rcode://refused'
    'geosite:google-gemini': 'rcode://refused'
    'geosite:google-deepmind': 'rcode://refused'
    'rule-set:claude-core': 'rcode://refused'
    'rule-set:ai-core': 'rcode://refused'
    'geosite:anthropic': 'rcode://refused'
    'rule-set:ai-list': 'rcode://refused'
    'geosite:category-ai-!cn': 'rcode://refused'
    'rule-set:loyal-private': [{{SAFE_PRIVATE_DNS}}]
    'geosite:private': [{{SAFE_PRIVATE_DNS}}]

{{SHARED_SNIFFER}}
YAML
SAFE_TEMPLATE=${SAFE_TEMPLATE%$'\n'}

RULE_FILES=(meta-ai-noncn.yaml)
RULE_RAW=('https://raw.githubusercontent.com/MetaCubeX/meta-rules-dat/meta/geo/geosite/category-ai-!cn.yaml')
RULE_CDN=('https://cdn.jsdelivr.net/gh/MetaCubeX/meta-rules-dat@meta/geo/geosite/category-ai-!cn.yaml')
for _rn in private reject proxy direct lancidr cncidr telegramcidr; do
    RULE_FILES+=("loyal-$_rn.yaml")
    RULE_RAW+=("https://raw.githubusercontent.com/Loyalsoldier/clash-rules/release/$_rn.txt")
    RULE_CDN+=("https://cdn.jsdelivr.net/gh/Loyalsoldier/clash-rules@release/$_rn.txt")
done
unset _rn

# ───────────── 公共主流程组件 ─────────────
choose_subscriptions() {
    local spec tok n i j m dup msg chosen unknown uniq
    local -a toks=()
    while true; do
        spec=$SUBSCRIPTIONS
        if [[ -z $spec ]]; then ask '要用哪些订阅？输入序号或名字，用逗号分开；同一订阅的多个副本只选一个' 'all'; spec=$REPLY_VAL; fi
        chosen=() unknown=()
        if [[ $spec == all ]]; then
            chosen=("${REMOTE[@]}")
        else
            IFS=',' read -r -a toks <<< "${spec//，/,}"
            for tok in "${toks[@]}"; do
                tok=$(trim "$tok"); [[ -z $tok ]] && continue
                if [[ $tok =~ ^[0-9]+$ ]]; then
                    n=$(( 10#$tok ))
                    if (( n >= 1 && n <= ${#REMOTE[@]} )); then chosen+=("${REMOTE[n - 1]}"); else unknown+=("$tok"); fi
                else
                    m=0; for i in "${REMOTE[@]}"; do [[ ${SUB_NAME[i]} == "$tok" ]] && { chosen+=("$i"); m=1; }; done
                    (( m )) || unknown+=("$tok")
                fi
            done
        fi
        uniq=()
        for i in "${chosen[@]}"; do dup=0; for j in "${uniq[@]}"; do [[ $i == "$j" ]] && dup=1; done; (( dup )) || uniq+=("$i"); done
        CHOSEN=("${uniq[@]}")
        (( ${#unknown[@]} == 0 && ${#CHOSEN[@]} > 0 )) && return 0
        if (( ${#unknown[@]} )); then msg="没有这些订阅：$(join_by '、' "${unknown[@]}")"; else msg='没有选中任何订阅。'; fi
        (( SUBSCRIPTIONS_SET )) && die "$msg"
        say "  $msg" "$YELLOW"; SUBSCRIPTIONS=''
    done
}
key_taken() { local x; for x in "${KEYS[@]}"; do [[ $x == "$1" ]] && return 0; done; return 1; }

select_subscriptions_and_ai() {
    local i j p k n base kw pattern any_ai=0
    local -a kw_list=() nodes=()
    read_subscriptions
    REMOTE=(); for i in "${!SUB_UID[@]}"; do [[ ${SUB_TYPE[i]} == remote ]] && REMOTE+=("$i"); done
    (( ${#REMOTE[@]} )) || die '订阅页里还没有订阅：先在 Clash Verge 的「订阅」页导入至少一个订阅链接。'
    say ''
    say '已导入的订阅：'
    for p in "${!REMOTE[@]}"; do i=${REMOTE[p]}; say "  $(( p + 1 )). ${SUB_NAME[i]}（$(node_names "${SUB_FILE[i]}" | count_lines) 个节点）"; done
    choose_subscriptions
    # 节点来源的名字（也是节点名前缀）不能重名：重名的加序号
    KEYS=()
    for i in "${CHOSEN[@]}"; do
        k=${SUB_NAME[i]}; [[ -z $k || $k == null ]] && k=${SUB_UID[i]}
        base=$k j=2
        while key_taken "$k"; do k="$base $j"; j=$(( j + 1 )); done
        KEYS+=("$k")
    done

    # 每个订阅里怎么认出能用 AI 的节点
    say ''
    say 'AI 层只放能用 AI 的节点。机场注明了哪些节点能用 AI（比如名字带 GPT，或只有某几个地区）时，输入关键词，多个用 | 隔开；直接回车 = 按支持 AI 的地区筛。'
    AI_PARTS=()
    (( AI_KEYWORDS_SET )) && IFS=';' read -r -a kw_list <<< "$AI_KEYWORDS"
    for p in "${!CHOSEN[@]}"; do
        i=${CHOSEN[p]}
        while true; do
            if (( AI_KEYWORDS_SET )); then kw=$(trim "${kw_list[p]:-}"); else ask "订阅「${SUB_NAME[i]}」的 AI 节点关键词（区分大小写）" ''; kw=$REPLY_VAL; fi
            test_regex "$kw" && break
            (( AI_KEYWORDS_SET )) && die "AI 节点关键词「${kw}」不是有效的正则表达式。"
            say "  「${kw}」不是有效的正则表达式，请重新输入" "$YELLOW"
        done
        pattern=${kw:-$REGION_AI}
        AI_PARTS+=("^$(esc_re "[${KEYS[p]}] ").*($pattern)")
        nodes=()
        while IFS= read -r n; do nodes+=("$n"); done < <(node_names "${SUB_FILE[i]}" | re_keep "$pattern" | re_drop "$BLOCK_AI")
        if (( ${#nodes[@]} == 0 )); then say "  ！订阅「${SUB_NAME[i]}」没有节点能进 AI 层，检查关键词" "$YELLOW"
        else any_ai=1; say "  「${SUB_NAME[i]}」能进 AI 层的 ${#nodes[@]} 个节点：$(join_by '、' "${nodes[@]}")"; fi
    done
    (( any_ai )) || die 'AI 层一个节点都没有，请换关键词重新运行。'
}

build_and_validate_profiles() {
    local i p k prov='' payload block use private_dns ad_proxies bind='' ai_filter ai_exclude
    local split_proxy_items='' top_proxies='' chain_groups='' ai_proxies='[REJECT]' claude_target='AI'
    local split_group='' game_group='' game_rules='' direct_target='DIRECT'
    local proxy_dns="['https://223.5.5.5/dns-query', 'https://1.12.12.12/dns-query']"
    local direct_dns="['https://223.5.5.5/dns-query', 'https://1.12.12.12/dns-query']"
    local -a quoted=()
    [[ $DUAL_EXIT == split ]] && bind="      interface-name: $(yq "$CLASH_IF")"$'\n'
    for p in "${!CHOSEN[@]}"; do
        i=${CHOSEN[p]} k=${KEYS[p]}
        payload=$(proxies_payload "${SUB_FILE[i]}")
        [[ -n $payload ]] || die "订阅「${SUB_NAME[i]}」（${SUB_FILE[i]}）里没有读到任何节点：请先在 Clash Verge 订阅页更新一次该订阅。"
        printf -v block "  %s:\n    type: inline\n    # setup-clash-ai source-file: %s\n    exclude-filter: %s\n    exclude-type: 'direct'\n    override:\n      additional-prefix: %s\n%s    payload:\n%s\n" \
            "$(yq "$k")" "${SUB_FILE[i]}" "$(yq "$INFO_FILTER")" "$(yq "[$k] ")" "$bind" "$payload"
        prov="${prov}${block}"
        quoted+=("$(yq "$k")")
    done
    use="[$(join_by ', ' "${quoted[@]}")]"
    if [[ $ADBLOCK == on ]]; then ad_proxies='[REJECT, PASS]'; else ad_proxies='[PASS, REJECT]'; fi
    if [[ $DUAL_EXIT == split ]]; then
        printf -v split_proxy_items "  - name: 直连-默认\n    type: direct\n    interface-name: %s\n  - name: 直连-备用\n    type: direct\n    interface-name: %s\n" \
            "$(yq "$DEFAULT_IF")" "$(yq "$CLASH_IF")"
        printf -v split_group "  # 直连层：优先走默认出口，拔线或断外网后 15 秒内自动切到备用网卡，恢复后自动切回。\n  - name: 直连\n    type: fallback\n    lazy: false\n    proxies: [直连-默认, 直连-备用]\n    url: 'https://223.5.5.5/resolve?name=qq.com&type=A'\n    expected-status: 200\n    interval: 15\n"
        direct_target='直连'
        proxy_dns="['https://223.5.5.5/dns-query#直连-备用', 'https://1.12.12.12/dns-query#直连-备用']"
        direct_dns="['https://223.5.5.5/dns-query#直连', 'https://1.12.12.12/dns-query#直连']"
        private_dns="$(yq "${LAN_DNS}#直连"), 'https://223.5.5.5/dns-query#直连', 'https://1.12.12.12/dns-query#直连'"
    elif [[ $DUAL_EXIT == all ]]; then
        private_dns="$(yq "$LAN_DNS"), 'https://223.5.5.5/dns-query', 'https://1.12.12.12/dns-query'"
    else
        private_dns="'system', 'https://223.5.5.5/dns-query', 'https://1.12.12.12/dns-query'"
    fi
    if [[ -n $split_proxy_items || -n $CHAIN_YAML_ITEMS ]]; then
        top_proxies="proxies:"$'\n'"${split_proxy_items}${CHAIN_YAML_ITEMS}"$'\n'
    fi
    if [[ -n $CHAIN_NAMES_QUOTED ]]; then
        local front_grp claude_grp
        printf -v front_grp "  # 链式前置入口：选一个高速机场节点给独享落地节点做中转（目标网站看到的仍是独享落地 IP；首项 REJECT 防漏）。\n  - name: 链式前置\n    type: select\n    proxies: [REJECT]\n    use: %s\n" "$use"
        if (( ENABLE_CLAUDE_GROUP )); then
            printf -v claude_grp "  # Claude 独占锁死组：仅允许走指定的链式独享落地节点或 REJECT，绝不回退到共享机场节点。\n  - name: Claude\n    type: select\n    proxies: [%s, REJECT]\n" "$CHAIN_NAMES_QUOTED"
            chain_groups="${claude_grp}${front_grp}"
            ai_proxies="[REJECT, Claude, ${CHAIN_NAMES_QUOTED}]"
            claude_target='Claude'
        else
            chain_groups=$front_grp
            ai_proxies="[REJECT, ${CHAIN_NAMES_QUOTED}]"
            claude_target='AI'
        fi
    fi
    if (( GAME_ACCEL )); then
        printf -v game_group "  # 游戏防串流兜底：加速器正常钩住游戏时流量在驱动层直通加速器，不进此处；一旦忘开加速器或漏钩，默认 REJECT 拒连提醒（想裸连可切直连），绝不掉进共享机场节点触发联机封号。\n  - name: 游戏防串流\n    type: select\n    proxies: [REJECT, %s]\n" "$direct_target"
        printf -v game_rules "  # 游戏防串流：加速器漏钩或忘开时拦下游戏连接（保留 80/443 正常浏览官网论坛），防误走共享机场 IP 封号。\n  - DST-PORT,25565,游戏防串流\n  - AND,((DOMAIN-SUFFIX,hypixel.net),(NOT,((OR,((DST-PORT,80),(DST-PORT,443)))))),游戏防串流\n"
    fi
    ai_filter=$(yq "$(join_by '|' "${AI_PARTS[@]}")"); ai_exclude=$(yq "$BLOCK_AI")
    expand_shared "$TEMPLATE"; PROFILE_TEXT=$REPLY_STR
    replace_tok "$PROFILE_TEXT" '{{TOP_PROXIES}}' "$top_proxies"; PROFILE_TEXT=$REPLY_STR
    replace_tok "$PROFILE_TEXT" '{{PROVIDERS}}' "$prov"; PROFILE_TEXT=$REPLY_STR
    replace_tok "$PROFILE_TEXT" '{{CHAIN_GROUPS}}' "$chain_groups"; PROFILE_TEXT=$REPLY_STR
    replace_tok "$PROFILE_TEXT" '{{AI_PROXIES}}' "$ai_proxies"; PROFILE_TEXT=$REPLY_STR
    replace_tok "$PROFILE_TEXT" '{{USE}}' "$use"; PROFILE_TEXT=$REPLY_STR
    replace_tok "$PROFILE_TEXT" '{{AI_FILTER}}' "$ai_filter"; PROFILE_TEXT=$REPLY_STR
    replace_tok "$PROFILE_TEXT" '{{AI_EXCLUDE}}' "$ai_exclude"; PROFILE_TEXT=$REPLY_STR
    replace_tok "$PROFILE_TEXT" '{{AD_PROXIES}}' "$ad_proxies"; PROFILE_TEXT=$REPLY_STR
    replace_tok "$PROFILE_TEXT" '{{GAME_GROUP}}' "$game_group"; PROFILE_TEXT=$REPLY_STR
    replace_tok "$PROFILE_TEXT" '{{SPLIT_GROUP}}' "$split_group"; PROFILE_TEXT=$REPLY_STR
    replace_tok "$PROFILE_TEXT" '{{CLAUDE_TARGET}}' "$claude_target"; PROFILE_TEXT=$REPLY_STR
    replace_tok "$PROFILE_TEXT" '{{DIRECT_TARGET}}' "$direct_target"; PROFILE_TEXT=$REPLY_STR
    replace_tok "$PROFILE_TEXT" '{{GAME_RULES}}' "$game_rules"; PROFILE_TEXT=$REPLY_STR
    replace_tok "$PROFILE_TEXT" '{{PROXY_DNS}}' "$proxy_dns"; PROFILE_TEXT=$REPLY_STR
    replace_tok "$PROFILE_TEXT" '{{DIRECT_DNS}}' "$direct_dns"; PROFILE_TEXT=$REPLY_STR
    replace_tok "$PROFILE_TEXT" '{{PRIVATE_DNS}}' "$private_dns"; PROFILE_TEXT=$REPLY_STR

    # 生成「安全直连」配置（封死 AI / KYC / Google / Copilot，放行普通必应搜索与验证码/Apple ID，其余全部直连）
    local safe_proxies='' safe_group='' safe_target='DIRECT' safe_rule_proxy=''
    local safe_dns="['https://223.5.5.5/dns-query', 'https://1.12.12.12/dns-query']"
    local safe_private_dns="'system', 'https://223.5.5.5/dns-query', 'https://1.12.12.12/dns-query'"
    if [[ $DUAL_EXIT != no ]]; then
        printf -v safe_proxies "# 双出口下显式绑定两块网卡的直连出口：无论插着默认出口还是只连着 Clash 出口（例如离开校园网只用普通 Wi-Fi），「直连」组都会自动选能通的那块。\nproxies:\n  - name: 直连-默认\n    type: direct\n    interface-name: %s\n  - name: 直连-备用\n    type: direct\n    interface-name: %s\n\n" \
            "$(yq "$DEFAULT_IF")" "$(yq "$CLASH_IF")"
        printf -v safe_group "  - name: 直连\n    type: fallback\n    lazy: false\n    proxies: [直连-默认, 直连-备用]\n    url: 'https://223.5.5.5/resolve?name=qq.com&type=A'\n    expected-status: 200\n    interval: 15\n"
        safe_target='直连'
        safe_rule_proxy=$'\n    proxy: 直连'
        safe_dns="['https://223.5.5.5/dns-query#直连', 'https://1.12.12.12/dns-query#直连']"
        safe_private_dns="$(yq "${LAN_DNS}#直连"), 'https://223.5.5.5/dns-query#直连', 'https://1.12.12.12/dns-query#直连'"
    fi
    expand_shared "$SAFE_TEMPLATE"; SAFE_PROFILE_TEXT=$REPLY_STR
    replace_tok "$SAFE_PROFILE_TEXT" '{{SAFE_PROXIES}}' "$safe_proxies"; SAFE_PROFILE_TEXT=$REPLY_STR
    replace_tok "$SAFE_PROFILE_TEXT" '{{SAFE_GROUP}}' "$safe_group"; SAFE_PROFILE_TEXT=$REPLY_STR
    replace_tok "$SAFE_PROFILE_TEXT" '{{AD_PROXIES}}' "$ad_proxies"; SAFE_PROFILE_TEXT=$REPLY_STR
    replace_tok "$SAFE_PROFILE_TEXT" '{{SAFE_TARGET}}' "$safe_target"; SAFE_PROFILE_TEXT=$REPLY_STR
    replace_tok "$SAFE_PROFILE_TEXT" '{{SAFE_RULE_PROXY}}' "$safe_rule_proxy"; SAFE_PROFILE_TEXT=$REPLY_STR
    replace_tok "$SAFE_PROFILE_TEXT" '{{SAFE_DNS}}' "$safe_dns"; SAFE_PROFILE_TEXT=$REPLY_STR
    replace_tok "$SAFE_PROFILE_TEXT" '{{SAFE_PRIVATE_DNS}}' "$safe_private_dns"; SAFE_PROFILE_TEXT=$REPLY_STR

    # 用内核检查生成的两份配置
    local mihomo='' check safe_check out
    mihomo=$(find_mihomo)
    check=$(mktemp "${TMPDIR:-/tmp}/combined-profile.XXXXXX") || die '建不了临时文件。'
    safe_check=$(mktemp "${TMPDIR:-/tmp}/safe-direct.XXXXXX") || { rm -f "$check"; die '建不了临时文件。'; }
    printf '%s\n' "$PROFILE_TEXT" > "$check"
    printf '%s\n' "$SAFE_PROFILE_TEXT" > "$safe_check"
    if [[ -n $mihomo ]]; then
        for k in "$check" "$safe_check"; do
            out=$("$mihomo" -t -d "$VERGE_DIR" -f "$k" 2>&1)
            [[ $out == *'test is successful'* ]] || { rm -f "$check" "$safe_check"; die "内核检查没通过（${k##*/}），什么都没改："$'\n'"$out"; }
        done
        say '内核检查通过（组合配置 + 安全直连）。' "$GREEN"
    else
        say '没找到 verge-mihomo，跳过内核检查（可用 --mihomo 指定内核路径）。' "$YELLOW"
    fi

    if (( DRY_RUN )); then
        local preview="${TMPDIR:-/tmp}/Combined-Profile.preview.yaml" safe_preview="${TMPDIR:-/tmp}/Safe-Direct.preview.yaml"
        mv -f "$check" "$preview"
        mv -f "$safe_check" "$safe_preview"
        say "演练结束，生成的配置在 ${preview} 和 ${safe_preview}，什么都没改。" "$GREEN"
        [[ -n $EXPORT_MOBILE ]] && export_mobile "$EXPORT_MOBILE" "$preview"
        exit 0
    fi
    rm -f "$check" "$safe_check"
}

download_missing_rulesets() {
    mkdir -p "$VERGE_DIR/ruleset"
    local i dest url code
    for i in "${!RULE_FILES[@]}"; do
        dest="$VERGE_DIR/ruleset/${RULE_FILES[i]}"
        [[ -s $dest ]] && continue
        say "  下载规则集 ${RULE_FILES[i]}…"
        for url in "${RULE_RAW[i]}" "${RULE_CDN[i]}"; do
            code=$(curl -s -L --connect-timeout 5 -m 25 -o "$dest" -w '%{http_code}' "$url" 2>/dev/null)
            [[ $code == 200 && -s $dest ]] && break
            rm -f "$dest"
        done
        if [[ -s $dest ]]; then say '    已下载'; else say '    没下到，Clash 启动后会自己经代理下载' "$YELLOW"; fi
    done
}

wait_or_quit_clash() {
    [[ -z $CLASH_DIR ]] && clash_running || return 0
    if (( RESTART_CLASH )); then
        say '正在退出 Clash Verge…'
        quit_clash || die "退不出 Clash Verge：请从${TRAY_NAME}手动退出后重新运行。什么都没改。"
        REOPEN=1
    else
        while clash_running; do
            (( YES )) && die "Clash Verge 还在运行：请先从${TRAY_NAME}退出它，或者加 --restart-clash 让脚本来退出。什么都没改。"
            ask "请从${TRAY_NAME}退出 Clash Verge 然后按回车（输入 q 回车 = 让脚本来退出，改完再帮你打开）" '' || die "Clash Verge 还在运行：请先从${TRAY_NAME}退出它。什么都没改。"
            if [[ $(lower "$REPLY_VAL") == q ]]; then
                quit_clash || die "退不出 Clash Verge：请从${TRAY_NAME}手动退出后重新运行。什么都没改。"
                REOPEN=1
            fi
        done
    fi
}

write_verge_and_profiles() {
    local backup=$1 i first existing=-1 existing_safe=-1 uid='' file='' safe_uid='' safe_file='' cur items_at insert_at gs
    # verge.yaml：关 DNS 覆写、关系统代理
    load_lines "$VERGE_DIR/verge.yaml"
    set_top_key enable_dns_settings false
    set_top_key enable_system_proxy false
    save_lines "$VERGE_DIR/verge.yaml" || die '写 verge.yaml 失败。'

    # 全局扩展覆写配置：整个文件会被替换，原来有别的内容时提醒一下
    local merge_path=$VERGE_DIR/profiles/Merge.yaml
    if [[ -f $merge_path ]] && grep -v -e '^[[:space:]]*#' -e '^[[:space:]]*$' "$merge_path" | grep -qvE '^(profile:|  store-selected:|  store-fake-ip:|interface-name:)'; then
        say "注意：原来的全局扩展覆写配置里有别的内容，已备份到 $backup/profiles，需要的话手动合并回去。" "$YELLOW"
    fi
    {
        printf '# 由 %s 生成（原文件已备份）\nprofile:\n  store-selected: true\n  store-fake-ip: true\n' "$SCRIPT_NAME"
        if (( GAME_ACCEL )); then printf '# setup-clash-ai game-accel: true\n'; fi
        if [[ $DUAL_EXIT != no ]]; then printf '# 双出口的设置（--verify 读这一行，别改）\n# setup-clash-ai dual-exit: mode=%s; clash=%s; default=%s\n' "$DUAL_EXIT" "$CLASH_IF" "$DEFAULT_IF"; fi
        if [[ $DUAL_EXIT == all ]]; then printf '# 双出口 all：Clash 的所有出站都从这块网卡出去\ninterface-name: %s\n' "$CLASH_IF"; fi
    } > "$merge_path" || die '写全局扩展覆写配置失败。'
    gs=$VERGE_DIR/profiles/Script.js
    if [[ -f $gs && $(grep -v '^[[:space:]]*//' "$gs" | tr -d '[:space:]') != 'functionmain(config,profileName){returnconfig;}' ]]; then
        say '注意：全局扩展脚本（profiles/Script.js）不是默认内容，它可能改写规则或 DNS，请检查。' "$YELLOW"
    fi

    # 组合配置与安全直连：已有就原地更新，没有就新建，并将「组合配置」设为当前配置
    read_subscriptions
    for i in "${!SUB_UID[@]}"; do
        [[ ${SUB_TYPE[i]} == local && -n ${SUB_FILE[i]} && -f $VERGE_DIR/profiles/${SUB_FILE[i]} ]] || continue
        first=''; IFS= read -r first < "$VERGE_DIR/profiles/${SUB_FILE[i]}" || true
        first=${first#$'\xef\xbb\xbf'}
        [[ $first == "$PROFILE_MARKER"* && $existing -lt 0 ]] && existing=$i
        [[ $first == "$SAFE_DIRECT_MARKER"* && $existing_safe -lt 0 ]] && existing_safe=$i
    done
    load_lines "$VERGE_DIR/profiles.yaml"
    if (( existing >= 0 )); then
        uid=${SUB_UID[existing]} file=${SUB_FILE[existing]}
        cp -p "$VERGE_DIR/profiles/$file" "$backup/profiles/"
        say "更新已有的组合配置（${file}）"
    else
        uid="L$(LC_ALL=C tr -dc 'A-Za-z0-9' < /dev/urandom | head -c 11)"
        file="$uid.yaml"
        local -a item=("- uid: $uid" '  type: local' "  name: $PROFILE_NAME" "  file: $file" "  desc: 由 ${SCRIPT_NAME} 生成" "  updated: $(date +%s)")
        items_at=-1
        for i in "${!LINES[@]}"; do
            [[ ${LINES[i]} =~ ^items:[[:space:]]*\[\][[:space:]]*$ ]] && LINES[i]='items:'
            [[ ${LINES[i]} == 'items:' ]] && { items_at=$i; break; }
        done
        if (( items_at < 0 )); then LINES+=('items:'); items_at=$(( ${#LINES[@]} - 1 )); fi
        insert_at=${#LINES[@]}
        for (( i = items_at + 1; i < ${#LINES[@]}; i++ )); do [[ ${LINES[i]} =~ ^[A-Za-z_]+: ]] && { insert_at=$i; break; }; done
        LINES=("${LINES[@]:0:insert_at}" "${item[@]}" "${LINES[@]:insert_at}")
        say "新建组合配置（${file}）"
    fi
    printf '%s\n' "$PROFILE_TEXT" > "$VERGE_DIR/profiles/$file" || die '写组合配置失败。'

    if (( existing_safe >= 0 )); then
        safe_uid=${SUB_UID[existing_safe]} safe_file=${SUB_FILE[existing_safe]}
        cp -p "$VERGE_DIR/profiles/$safe_file" "$backup/profiles/"
        say "更新已有的安全直连配置（${safe_file}）"
    else
        while true; do
            safe_uid="L$(LC_ALL=C tr -dc 'A-Za-z0-9' < /dev/urandom | head -c 11)"
            [[ $safe_uid != "$uid" ]] && break
        done
        safe_file="$safe_uid.yaml"
        local -a safe_item=("- uid: $safe_uid" '  type: local' "  name: $SAFE_DIRECT_NAME" "  file: $safe_file" '  desc: 纯直连且封死 AI / KYC / Google（保持规则模式与 TUN 开启）' "  updated: $(date +%s)")
        items_at=-1
        for i in "${!LINES[@]}"; do
            [[ ${LINES[i]} =~ ^items:[[:space:]]*\[\][[:space:]]*$ ]] && LINES[i]='items:'
            [[ ${LINES[i]} == 'items:' ]] && { items_at=$i; break; }
        done
        if (( items_at < 0 )); then LINES+=('items:'); items_at=$(( ${#LINES[@]} - 1 )); fi
        insert_at=${#LINES[@]}
        for (( i = items_at + 1; i < ${#LINES[@]}; i++ )); do [[ ${LINES[i]} =~ ^[A-Za-z_]+: ]] && { insert_at=$i; break; }; done
        LINES=("${LINES[@]:0:insert_at}" "${safe_item[@]}" "${LINES[@]:insert_at}")
        say "新建安全直连配置（${safe_file}）"
    fi
    printf '%s\n' "$SAFE_PROFILE_TEXT" > "$VERGE_DIR/profiles/$safe_file" || die '写安全直连配置失败。'

    cur=-1; for i in "${!LINES[@]}"; do [[ ${LINES[i]} == current:* ]] && { cur=$i; break; }; done
    if (( cur >= 0 )); then LINES[cur]="current: $uid"; else LINES=("current: $uid" "${LINES[@]}"); fi
    save_lines "$VERGE_DIR/profiles.yaml" || die '写 profiles.yaml 失败。'

    [[ -n $EXPORT_MOBILE ]] && export_mobile "$EXPORT_MOBILE" "$VERGE_DIR/profiles/$file"

    # 脚本替用户退出过 Clash Verge 的话，现在重新打开并等待内核加载组合配置
    if (( REOPEN )); then
        reopen_clash
        if clash_running; then
            say '  等 Clash Verge 加载组合配置…'
            for (( i = 0; i < 30; i++ )); do [[ -n $(group_now AI) ]] && break; sleep 1; done
        fi
    fi
}

preflight_and_dispatch() {
    if (( EUID == 0 )) && [[ -z $CLASH_DIR ]]; then
        die '请用普通用户运行，不要加 sudo：配置在你自己的用户目录里，需要管理员的步骤脚本会自己调用 sudo。'
    fi
    [[ -f $VERGE_DIR/profiles.yaml ]] || die "找不到 Clash Verge 的配置目录 ${VERGE_DIR}。请先安装 Clash Verge Rev 并至少打开一次。"
    if (( VERIFY )); then verify; exit $?; fi
    if (( UPDATE_NODES )); then
        update_nodes
        [[ -n $EXPORT_MOBILE ]] && export_mobile "$EXPORT_MOBILE"
        exit 0
    fi
    if [[ -n $EXPORT_MOBILE ]] && (( ! FULL_SETUP_SET )); then
        export_mobile "$EXPORT_MOBILE"
        exit 0
    fi
    say '=== Clash Verge 分流配置：安全连接 AI、合理分流、安全连接代理 ===' "$CYAN"
    (( DRY_RUN )) && say '（演练模式：只生成并检查配置，不改任何东西）' "$YELLOW"
}

ask_adblock_and_dual_exit() {
    [[ -n $ADBLOCK ]] || { ask_choice '广告拦截默认开吗？on / off' off on off; ADBLOCK=$REPLY_VAL; }
    if [[ -z $DUAL_EXIT ]]; then
        say ''
        say '双出口：电脑同时连着两个网络（比如网线和手机热点）时，可以让流量分开走。只有一个网络就选 no。'
        say '  split  直连流量走「默认出口」，代理流量（所有节点）走「Clash 出口」，默认出口断网自动切备用（校园网+手机热点省流量首选）'
        say '  all    开 TUN 时一切经 Clash 从「Clash 出口」出去，关 TUN 时一切走「默认出口」（严格隔离内网首选）'
        ask_choice '用哪种？no / all / split' no no all split yes; DUAL_EXIT=$REPLY_VAL
        [[ $DUAL_EXIT == yes ]] && DUAL_EXIT=all
    fi
}

check_tun_yaml_format() {
    if grep -Eq '^tun:[[:space:]]*[{][[:space:]]*[^}[:space:]]' "$VERGE_DIR/config.yaml" 2>/dev/null; then
        die 'config.yaml 里的 tun 是单行写法，脚本没法安全修改：先在 Clash Verge 的 TUN 设置里改一项再改回来（让它重新保存），然后重新运行。什么都没改。'
    fi
}

create_backup_dir() {
    local k
    BACKUP_DIR="$VERGE_DIR/setup-backup-$(date +%Y%m%d-%H%M%S)"
    mkdir -p "$BACKUP_DIR/profiles" || die "建不了备份目录 ${BACKUP_DIR}，什么都没改。"
    for k in config.yaml verge.yaml profiles.yaml; do
        [[ -f $VERGE_DIR/$k ]] && { cp -p "$VERGE_DIR/$k" "$BACKUP_DIR/" || die "备份 $k 失败，什么都没改。"; }
    done
    [[ -f $VERGE_DIR/profiles/Merge.yaml ]] && { cp -p "$VERGE_DIR/profiles/Merge.yaml" "$BACKUP_DIR/profiles/" || die '备份 Merge.yaml 失败，什么都没改。'; }
}

print_finish_steps() {
    local tun_on=$1
    say ''
    say '=== 配置完成，接下来请手动做三件事 ===' "$GREEN"
    if [[ -n $(group_now AI) ]]; then say '  1. Clash Verge 已经在用「组合配置」。'
    elif clash_running; then say '  1. Clash Verge 在运行：到「订阅」页确认「组合配置」是当前配置（没有的话点一下它）。'
    else say '  1. 打开 Clash Verge（会自动启用「组合配置」）。'; fi
    say '  2. 马上到「代理」页，在 AI 组里选一个节点（AI 组默认是「拒绝」，不选的话 AI 与 Google 全系都连不上）。'
    if [[ -n $CHAIN_NAMES_QUOTED ]]; then
        say "     已配置链式代理：记得同时在「链式前置」组选一个高速机场中转节点$( (( ENABLE_CLAUDE_GROUP )) && printf '，并在「Claude」组确认选好独享落地节点' )。" "$CYAN"
    fi
    say '     「其他」组选日常代理节点即可（Google / Gemini 与 Cloudflare 验证码已归入 AI 组，「其他」组选低倍率或香港节点也不影响 AI）。'
    if (( tun_on )); then say '  3. 确认首页的「虚拟网卡模式」（TUN）开着（现在是开的）。'
    else say '  3. 回首页打开「虚拟网卡模式」（TUN；第一次会要求安装服务）。'; fi
    say '     不使用代理时，在「订阅」页点一下「安全直连」（保持「规则」模式与 TUN 开启，勿切首页的「直连」模式），即可直连上网并封死 AI / KYC / Google 防泄露。'
    say "     日后在 Clash Verge 更新了机场订阅时，运行  bash ${SCRIPT_NAME} --update-nodes  即可同步新节点。"
    say "  然后运行  bash ${SCRIPT_NAME} --verify  检查。"
}

# ───────────── Linux 网络、进程与系统设置 ─────────────
current_timezone() { timedatectl show -p Timezone --value 2>/dev/null || readlink /etc/localtime 2>/dev/null | sed 's#.*/zoneinfo/##'; }
route_metric() { ip -4 route show default dev "$1" 2>/dev/null | awk '{for (i = 1; i < NF; i++) if ($i == "metric") { print $(i + 1); exit }}'; }
detect_dns() {
    local d=''
    if command -v nmcli >/dev/null 2>&1; then d=$(nmcli -g IP4.DNS device show "$1" 2>/dev/null | head -1); d=${d%% *}; fi
    if [[ -z $d ]] && command -v resolvectl >/dev/null 2>&1; then d=$(resolvectl dns "$1" 2>/dev/null | grep -oE '([0-9]{1,3}\.){3}[0-9]{1,3}' | head -1); fi
    [[ -n $d ]] || d=$(ip -4 route show default dev "$1" 2>/dev/null | awk '{for (i = 1; i < NF; i++) if ($i == "via") { print $(i + 1); exit }}')
    printf '%s' "$d"
}
dns_a() {
    if command -v dig >/dev/null 2>&1; then dig +short +time=3 +tries=1 @223.5.5.5 "$1" A 2>/dev/null | grep -E '^[0-9.]+$' | head -1
    elif command -v nslookup >/dev/null 2>&1; then nslookup "$1" 223.5.5.5 2>/dev/null | awk '/^Address: /{print $2}' | grep -E '^[0-9.]+$' | head -1
    else getent ahostsv4 "$1" 2>/dev/null | awk '{print $1; exit}'; fi
}

CLASH_BIN=''
CLASH_ENV=()
clash_running() { pgrep -u "$(id -u)" -x clash-verge >/dev/null 2>&1; }
find_clash_bin() {
    local pid exe env_line k v
    pid=$(pgrep -u "$(id -u)" -x clash-verge 2>/dev/null | head -1)
    if [[ -n $pid && -r /proc/$pid/environ ]]; then
        CLASH_ENV=()
        while IFS= read -r env_line; do
            k=${env_line%%=*}; v=${env_line#*=}
            case $k in
                APPIMAGE) [[ -x $v ]] && { printf '%s' "$v"; return 0; } ;;
                DISPLAY|WAYLAND_DISPLAY|XDG_RUNTIME_DIR|DBUS_SESSION_BUS_ADDRESS|XAUTHORITY|XDG_CURRENT_DESKTOP|XDG_SESSION_TYPE)
                    eval "[[ -z \${$k:-} ]]" && CLASH_ENV+=("$k=$v") ;;
            esac
        done < <(tr '\0' '\n' < "/proc/$pid/environ" 2>/dev/null)
    fi
    if [[ -n $pid ]]; then
        exe=$(readlink -f "/proc/$pid/exe" 2>/dev/null || true)
        [[ -n $exe && $exe != /tmp/.mount_* && -x $exe ]] && { printf '%s' "$exe"; return 0; }
    fi
    for exe in "$(command -v clash-verge 2>/dev/null)" /usr/bin/clash-verge /usr/local/bin/clash-verge /opt/clash-verge/clash-verge; do
        [[ -n $exe && -x $exe ]] && { printf '%s' "$exe"; return 0; }
    done
}
quit_clash() {
    local n
    CLASH_BIN=$(find_clash_bin)
    pkill -TERM -u "$(id -u)" -x clash-verge >/dev/null 2>&1 || true
    for (( n = 0; n < 15; n++ )); do clash_running || return 0; sleep 1; done
    pkill -KILL -u "$(id -u)" -x clash-verge >/dev/null 2>&1 || true
    for (( n = 0; n < 5; n++ )); do clash_running || return 0; sleep 1; done
    return 1
}
REOPEN=0
reopen_clash() {
    local rc=$? bin
    if (( REOPEN )); then
        REOPEN=0
        bin=${CLASH_BIN:-$(find_clash_bin)}
        if [[ -n $bin ]]; then
            nohup env "${CLASH_ENV[@]}" "$bin" >/dev/null 2>&1 </dev/null &
            sleep 1
            if clash_running; then say '已重新打开 Clash Verge。' "$GREEN"
            else say '已尝试启动 Clash Verge；若窗口未出现（如纯 SSH 会话无桌面环境），请在桌面手动打开它。' "$YELLOW"; fi
        else
            say '没能自动找到 Clash Verge 可执行文件，请手动打开它。' "$YELLOW"
        fi
    fi
    return "$rc"
}
trap reopen_clash EXIT

find_mihomo() {
    local k
    if [[ -n $MIHOMO ]]; then
        [[ -x $MIHOMO ]] || die "--mihomo 指定的「$MIHOMO」不能执行。"
        printf '%s' "$MIHOMO"
        return 0
    fi
    for k in "$(command -v verge-mihomo 2>/dev/null)" /usr/bin/verge-mihomo /usr/lib/clash-verge/verge-mihomo /opt/clash-verge/verge-mihomo; do
        [[ -n $k && -x $k ]] && { printf '%s' "$k"; return 0; }
    done
}

nic_rx_bytes() { cat "/sys/class/net/$1/statistics/rx_bytes" 2>/dev/null || echo 0; }
nic_tx_bytes() { cat "/sys/class/net/$1/statistics/tx_bytes" 2>/dev/null || echo 0; }
nic_is_up() { [[ $(cat "/sys/class/net/$1/operstate" 2>/dev/null) == up ]]; }
route_if() { ip -4 route get "$1" 2>/dev/null | awk '{for (i = 1; i < NF; i++) if ($i == "dev") { print $(i + 1); exit }}'; }

verify() {
    VERIFY_OK=0 VERIFY_BAD=0
    local d n tun_if mode='' clash_if='' def_if='' listen v6 v6rt
    tun_if=$(ip -o -4 addr show 2>/dev/null | awk '{split($4, a, "/"); if (a[1] == "198.18.0.1") { print $2; exit }}')
    read_dual_exit_merge
    mode=$DE_MODE clash_if=$DE_CLASH def_if=$DE_DEF
    if [[ -n $mode && -z $def_if ]]; then
        for d in /sys/class/net/*; do
            n=${d##*/}
            [[ -e $d/device && $n != "$clash_if" ]] && nic_is_up "$n" && { def_if=$n; break; }
        done
    fi
    verify_tunnel_probes "$tun_if" "$mode" "$clash_if" "$def_if"
    # 组合配置只走 IPv4：物理网卡上有公网 IPv6 或 IPv6 默认路由时，流量和 WebRTC 可能绕过 Clash
    v6='' v6rt=''
    for d in /sys/class/net/*; do
        n=${d##*/}
        [[ -e $d/device ]] && ip -6 -o addr show dev "$n" scope global 2>/dev/null | grep -q . && { v6=$n; break; }
    done
    v6rt=$(ip -6 route show default 2>/dev/null | awk '{for (i = 1; i < NF; i++) if ($i == "dev") { print $(i + 1); exit }}')
    [[ -n $tun_if && $v6rt == "$tun_if" ]] && v6rt=''
    if [[ -n $v6 ]]; then mark 失败 '没有绕过 Clash 的 IPv6' "$v6 有公网 IPv6，IPv6 流量可能绕过 Clash。关掉它（NetworkManager：nmcli connection modify 连接名 ipv6.method disabled）"
    elif [[ -n $v6rt ]]; then mark 失败 '没有绕过 Clash 的 IPv6' "存在经 $v6rt 出去的 IPv6 默认路由，可能绕过 Clash。请关掉 $v6rt 的 IPv6"
    else mark 通过 '没有绕过 Clash 的 IPv6' '物理网卡上都没有公网 IPv6，且无 IPv6 默认路由'; fi
    local rp_all rp_def fw_hint=''
    rp_all=$(cat /proc/sys/net/ipv4/conf/all/rp_filter 2>/dev/null)
    rp_def=$(cat /proc/sys/net/ipv4/conf/default/rp_filter 2>/dev/null)
    if [[ $rp_all == 2 || ( $rp_all == 0 && $rp_def != 1 ) ]]; then
        mark 通过 '反向路径校验兼容 TUN（rp_filter）' "all=${rp_all:-?}，default=${rp_def:-?}（非严格模式）"
    else
        mark 失败 '反向路径校验兼容 TUN（rp_filter）' "当前 all=${rp_all:-?}、default=${rp_def:-?}（严格模式 1 会丢弃 TUN 与双出口回包，重新运行脚本或设 net.ipv4.conf.all.rp_filter=2）"
    fi
    if command -v firewall-cmd >/dev/null 2>&1 && systemctl is-active --quiet firewalld 2>/dev/null; then
        [[ -n $tun_if && $LAST_DNS_A != 198.18.* && $SAFE_ACTIVE -eq 0 ]] && fw_hint='（检测到 firewalld 运行中：若未放行 Mihomo 接口，运行 sudo firewall-cmd --zone=trusted --add-interface=Mihomo --permanent && sudo firewall-cmd --zone=trusted --add-interface=Mihomo）'
        [[ -n $fw_hint ]] && mark 提醒 'firewalld 检查提示' "$fw_hint"
    fi
    listen=$(ss -H -lun 2>/dev/null | awk '{print $4}' | grep -E ':1053$')
    if [[ -z $listen ]]; then mark 跳过 'DNS 只监听本机' 'Clash 没在运行'
    elif ! grep -vqE '^127\.0\.0\.1:1053$' <<< "$listen"; then mark 通过 'DNS 只监听本机' '只有 127.0.0.1:1053'
    else mark 失败 'DNS 只监听本机' "$(tr '\n' ' ' <<< "$listen")"; fi
    verify_common_configs_and_env "$mode"
    if [[ -n $mode && -n $def_if && -n $clash_if ]]; then
        local mw mf
        mw=$(route_metric "$def_if"); mf=$(route_metric "$clash_if")
        if [[ -n $mw && -n $mf ]] && (( mw >= mf )); then
            mark 提醒 '双出口网卡跃点数顺序' "${def_if}（${mw}）不小于 ${clash_if}（${mf}），关 TUN 时可能走错出口，重新运行脚本可修复"
        fi
    fi
    if command -v gsettings >/dev/null 2>&1; then
        local gmode
        gmode=$(gsettings get org.gnome.system.proxy mode 2>/dev/null | tr -d "'")
        if [[ $gmode == manual || $gmode == auto ]]; then
            mark 提醒 '桌面系统代理残留' "GNOME 系统代理模式为 ${gmode}，纯 TUN 模式下建议设为 none，防残留旧端口断网"
        fi
    fi
    check_chromium_browser Chrome "${XDG_CONFIG_HOME:-$HOME/.config}/google-chrome/Local State" chrome
    check_chromium_browser Chromium "${XDG_CONFIG_HOME:-$HOME/.config}/chromium/Local State" chrome
    check_chromium_browser Edge "${XDG_CONFIG_HOME:-$HOME/.config}/microsoft-edge/Local State" edge
    check_chromium_browser Brave "${XDG_CONFIG_HOME:-$HOME/.config}/BraveSoftware/Brave-Browser/Local State" brave
    check_gecko_browser Firefox "$HOME/.mozilla/firefox" "$HOME/.var/app/org.mozilla.firefox/.mozilla/firefox"
    check_gecko_browser 'Zen Browser' "${XDG_CONFIG_HOME:-$HOME/.config}/zen" "$HOME/.zen" "$HOME/.var/app/app.zen_browser.zen/.zen" "$HOME/.var/app/io.github.zen_browser.zen/.zen"
    say ''
    say "通过 $VERIFY_OK 项，失败 $VERIFY_BAD 项。失效保护需要手动测：AI 组临时选「拒绝」，claude.ai 应该打不开。" "$( (( VERIFY_BAD )) && echo "$RED" || echo "$GREEN")"
    (( VERIFY_BAD == 0 ))
}

NTP_DROPIN=/etc/systemd/timesyncd.conf.d/50-clash-ai.conf
RPFILTER_CONF=/etc/sysctl.d/99-clash-ai-rpfilter.conf
NM_IPV6_DISPATCHER=/etc/NetworkManager/dispatcher.d/99-clash-ai-no-ipv6
NTP_SET=0
RPFILTER_SET=0
FIREWALLD_SET=0
NM_IPV6_HOOK_SET=0

set_timezone() {
    [[ $TIMEZONE == skip ]] && return 0
    if [[ -d /run/systemd/system ]] && command -v timedatectl >/dev/null 2>&1; then
        "${SUDO[@]}" timedatectl set-timezone "$TIMEZONE"
    else
        "${SUDO[@]}" ln -sf "/usr/share/zoneinfo/$TIMEZONE" /etc/localtime &&
            { [[ ! -f /etc/timezone ]] || printf '%s\n' "$TIMEZONE" | "${SUDO[@]}" tee /etc/timezone >/dev/null; }
    fi && say "时区已设为 $TIMEZONE" || say "时区没设好，可以之后手动运行 sudo timedatectl set-timezone $TIMEZONE" "$YELLOW"
}
set_ntp() {
    if systemctl cat systemd-timesyncd.service >/dev/null 2>&1; then
        if "${SUDO[@]}" mkdir -p "${NTP_DROPIN%/*}" &&
            printf '# 由 setup-clash-ai.sh 生成：直连国内 NTP；对时只返回 UTC 时间，不会暴露时区\n[Time]\nNTP=ntp.aliyun.com time.windows.com\n' | "${SUDO[@]}" tee "$NTP_DROPIN" >/dev/null; then
            NTP_SET=1
            "${SUDO[@]}" timedatectl set-ntp true >/dev/null 2>&1
            "${SUDO[@]}" systemctl restart systemd-timesyncd >/dev/null 2>&1
            if systemctl is-active --quiet systemd-timesyncd; then
                say '已开启自动对时（systemd-timesyncd：阿里云、微软 NTP）'
            else
                say '对时服务 systemd-timesyncd 没有跑起来：WSL、容器里由宿主机对时，可以不管；其他情况运行 systemctl status systemd-timesyncd 查原因。' "$YELLOW"
            fi
        else
            say '自动对时没设好，可以之后手动运行 sudo timedatectl set-ntp true' "$YELLOW"
        fi
    elif systemctl is-active --quiet chronyd 2>/dev/null || systemctl is-active --quiet chrony 2>/dev/null; then
        "${SUDO[@]}" timedatectl set-ntp true >/dev/null 2>&1
        say '检测到 chrony，自动对时已开着；想换成阿里云 NTP，在 chrony 的配置里加一行 server ntp.aliyun.com iburst。' "$YELLOW"
    else
        say '没找到 systemd-timesyncd 或 chrony，跳过自动对时。' "$YELLOW"
    fi
}
set_rpfilter() {
    if "${SUDO[@]}" mkdir -p /etc/sysctl.d &&
        printf '# 由 setup-clash-ai.sh 生成：TUN 与双出口需要宽松反向路径校验（rp_filter=2），否则 Fedora 等发行版会丢弃 TUN / 副网卡回包\nnet.ipv4.conf.all.rp_filter = 2\nnet.ipv4.conf.default.rp_filter = 2\n' | "${SUDO[@]}" tee "$RPFILTER_CONF" >/dev/null &&
        "${SUDO[@]}" sysctl -w net.ipv4.conf.all.rp_filter=2 net.ipv4.conf.default.rp_filter=2 >/dev/null 2>&1; then
        RPFILTER_SET=1
        say '已开启宽松反向路径校验（rp_filter = 2，兼容 Fedora 等发行版 TUN 与双出口）'
    else
        say '没能设置 rp_filter=2，若开 TUN 后断网请手动运行 sudo sysctl -w net.ipv4.conf.all.rp_filter=2' "$YELLOW"
    fi
}
set_firewalld_tun() {
    command -v firewall-cmd >/dev/null 2>&1 && systemctl is-active --quiet firewalld 2>/dev/null || return 0
    local changed=0 tun_dev
    for tun_dev in Mihomo Meta; do
        if ! "${SUDO[@]}" firewall-cmd --zone=trusted --query-interface="$tun_dev" >/dev/null 2>&1; then
            "${SUDO[@]}" firewall-cmd --zone=trusted --add-interface="$tun_dev" >/dev/null 2>&1 || true
            "${SUDO[@]}" firewall-cmd --permanent --zone=trusted --add-interface="$tun_dev" >/dev/null 2>&1 && changed=1
        fi
    done
    if (( changed )); then
        FIREWALLD_SET=1
        say '已将 TUN 虚拟网卡（Mihomo / Meta）加入 firewalld trusted 区域'
    else
        say 'firewalld 已放行 TUN 虚拟网卡（Mihomo / Meta）'
    fi
}
disable_ipv6_network() {
    local d n uuid ctype cdev cname method changed=0 left=''
    if command -v nmcli >/dev/null 2>&1; then
        while IFS=':' read -r uuid ctype cdev cname; do
            [[ $ctype == 802-11-wireless || $ctype == 802-3-ethernet ]] || continue
            method=$(nmcli -g ipv6.method connection show uuid "$uuid" 2>/dev/null)
            [[ $method == disabled || $method == ignore ]] && continue
            if "${SUDO[@]}" nmcli connection modify uuid "$uuid" ipv6.method disabled 2>/dev/null || "${SUDO[@]}" nmcli connection modify uuid "$uuid" ipv6.method ignore; then
                [[ -n $cdev && $cdev != -- ]] && { "${SUDO[@]}" nmcli device reapply "$cdev" >/dev/null 2>&1 || true; }
                say "已关闭连接档案「${cname//\\:/:}」的 IPv6"
                changed=1
            fi
        done < <(nmcli -t -f UUID,TYPE,DEVICE,NAME connection show 2>/dev/null)
        for d in /sys/class/net/*; do
            [[ -e $d/device ]] || continue
            "${SUDO[@]}" sysctl -qw "net.ipv6.conf.${d##*/}.disable_ipv6=1" >/dev/null 2>&1 || true
        done
        if "${SUDO[@]}" mkdir -p "${NM_IPV6_DISPATCHER%/*}" &&
            cat <<'HOOK' | "${SUDO[@]}" tee "$NM_IPV6_DISPATCHER" >/dev/null &&
#!/bin/sh
# 由 setup-clash-ai.sh 生成：新连 Wi-Fi / 热点 / USB 物理网卡时自动关闭其 IPv6（不影响 lo ::1 与容器虚拟网桥）
iface=$1 action=$2
[ -n "$iface" ] && [ -e "/sys/class/net/$iface/device" ] || exit 0
case "$action" in
    pre-up|up|dhcp4-change|dhcp6-change)
        sysctl -qw "net.ipv6.conf.$iface.disable_ipv6=1" 2>/dev/null || true
        if [ -n "${CONNECTION_UUID:-}" ] && command -v nmcli >/dev/null 2>&1; then
            m=$(nmcli -g ipv6.method connection show uuid "$CONNECTION_UUID" 2>/dev/null)
            if [ "$m" != "disabled" ] && [ "$m" != "ignore" ]; then
                nmcli connection modify uuid "$CONNECTION_UUID" ipv6.method disabled >/dev/null 2>&1 || true
            fi
        fi
        ;;
esac
exit 0
HOOK
            "${SUDO[@]}" chown root:root "$NM_IPV6_DISPATCHER" &&
            "${SUDO[@]}" chmod 0755 "$NM_IPV6_DISPATCHER"; then
            command -v restorecon >/dev/null 2>&1 && "${SUDO[@]}" restorecon -F "$NM_IPV6_DISPATCHER" >/dev/null 2>&1 || true
            NM_IPV6_HOOK_SET=1
            say '已安装 NetworkManager 物理网卡 IPv6 自动防护钩子（日后连新 Wi-Fi / 热点也会自动关 IPv6，不影响本地 ::1 与容器）'
        fi
        (( changed )) || say '所有有线/无线连接档案的 IPv6 均已关闭'
    else
        say '没有 NetworkManager（nmcli），仅对当前物理网卡临时关闭 IPv6。' "$YELLOW"
        for d in /sys/class/net/*; do
            [[ -e $d/device ]] || continue
            "${SUDO[@]}" sysctl -qw "net.ipv6.conf.${d##*/}.disable_ipv6=1" >/dev/null 2>&1 || true
        done
    fi
    for d in /sys/class/net/*; do
        [[ -e $d/device ]] || continue
        n=${d##*/}
        if ip -6 -o addr show dev "$n" scope global 2>/dev/null | grep -q .; then
            left="${left}${left:+、}${n}"
        fi
    done
    if [[ -n $left ]]; then
        say "注意：$left 上仍有公网 IPv6，请手动关闭它的 IPv6 以防绕过 Clash。" "$YELLOW"
    fi
}
set_dual_exit_network() {
    local conn def_conn mw mf
    if ! command -v nmcli >/dev/null 2>&1; then
        say "没有 NetworkManager（nmcli），双出口的网络设置要手动做：关掉「$CLASH_IF」的 IPv6，并让「$DEFAULT_IF」默认路由的跃点数比它小。" "$YELLOW"
        return 0
    fi
    conn=$(nmcli -g GENERAL.CONNECTION device show "$CLASH_IF" 2>/dev/null)
    if [[ -z $conn || $conn == -- ]]; then
        say "「$CLASH_IF」现在没有连接：连上之后再运行一次脚本，才能改它的 IPv6 和跃点数。" "$YELLOW"
        return 0
    fi
    if { "${SUDO[@]}" nmcli connection modify "$conn" ipv6.method disabled 2>/dev/null || "${SUDO[@]}" nmcli connection modify "$conn" ipv6.method ignore; } &&
        "${SUDO[@]}" nmcli connection modify "$conn" ipv4.route-metric 600; then
        "${SUDO[@]}" nmcli device reapply "$CLASH_IF" >/dev/null 2>&1 || say "  改动要等「$CLASH_IF」重新连接后生效" "$YELLOW"
        say "双出口：Clash 出口的连接「$conn」已关闭 IPv6，默认路由跃点数设为 600"
    else
        say "没改成「$conn」的设置，请在网络设置里手动关掉它的 IPv6" "$YELLOW"
    fi
    mw=$(route_metric "$DEFAULT_IF")
    if [[ -n $mw ]] && (( mw >= 600 )); then
        def_conn=$(nmcli -g GENERAL.CONNECTION device show "$DEFAULT_IF" 2>/dev/null)
        if [[ -n $def_conn && $def_conn != -- ]] && "${SUDO[@]}" nmcli connection modify "$def_conn" ipv4.route-metric 100 2>/dev/null; then
            "${SUDO[@]}" nmcli device reapply "$DEFAULT_IF" >/dev/null 2>&1 || true
            say "双出口：默认出口的连接「$def_conn」（$DEFAULT_IF）原跃点数为 $mw，已调低为 100"
        fi
    fi
    mw=$(route_metric "$DEFAULT_IF"); mf=$(route_metric "$CLASH_IF")
    if [[ -n $mw && -n $mf ]] && (( mw >= mf )); then
        say "注意：「$DEFAULT_IF」默认路由的跃点数（$mw）不比「$CLASH_IF」（$mf）小，TUN 关时可能走「$CLASH_IF」。" "$YELLOW"
    fi
}

main() {
    local i k d dual_text=否 tun_on=0
    local -a names=() nics=()
    preflight_and_dispatch
    select_subscriptions_and_ai

    # 3. 时区
    if [[ -z $TIMEZONE ]]; then
        say ''
        say '时区要和 AI 节点所在地一致（网站会看到系统时区）：'
        for i in "${!TZ_IDS[@]}"; do say "  $(( i + 1 )). ${TZ_LABELS[i]}"; done
        ask_index '选哪个？' "${#TZ_IDS[@]}" 1; TIMEZONE=${TZ_IDS[REPLY_VAL]}
    fi
    if [[ $TIMEZONE != skip && ( $TIMEZONE == *..* || ! -f /usr/share/zoneinfo/$TIMEZONE ) ]]; then
        die "没有这个时区：$TIMEZONE（用 timedatectl list-timezones 查，或填 skip）"
    fi

    # 4–5. 广告拦截与双出口
    ask_adblock_and_dual_exit
    if [[ $DUAL_EXIT != no ]]; then
        local def_wired=0 def_wifi=0 kind def_role clash_role lan_if found
        for d in /sys/class/net/*; do [[ -e $d/device ]] && nics+=("${d##*/}"); done
        if [[ -z $DEFAULT_IF || -z $CLASH_IF ]]; then
            (( ${#nics[@]} >= 2 )) || die "双出口需要两块物理网卡，这台电脑只找到 ${#nics[@]} 块。"
            say '物理网卡：'
            for i in "${!nics[@]}"; do
                if [[ -d /sys/class/net/${nics[i]}/wireless || -e /sys/class/net/${nics[i]}/phy80211 ]]; then
                    kind=无线; (( def_wifi )) || def_wifi=$(( i + 1 ))
                else
                    kind=有线; (( def_wired )) || def_wired=$(( i + 1 ))
                fi
                say "  $(( i + 1 )). ${nics[i]}（$kind，$(cat "/sys/class/net/${nics[i]}/operstate" 2>/dev/null)）"
            done
            (( def_wired )) || def_wired=1; (( def_wifi )) || def_wifi=2
            (( def_wifi != def_wired )) || def_wifi=$(( def_wired == 1 ? 2 : 1 ))
            if [[ $DUAL_EXIT == all ]]; then def_role='关 TUN 时一切走它' clash_role='开 TUN 时一切走它'
            else def_role='直连流量和关 TUN 时都走它' clash_role='代理流量（所有节点）走它'; fi
            [[ -n $DEFAULT_IF ]] || { ask_index "哪块网卡做「默认出口」（$def_role）？" "${#nics[@]}" "$def_wired"; DEFAULT_IF=${nics[REPLY_VAL]}; }
            [[ -n $CLASH_IF ]] || { ask_index "哪块网卡做「Clash 出口」（$clash_role）？" "${#nics[@]}" "$def_wifi"; CLASH_IF=${nics[REPLY_VAL]}; }
        fi
        [[ -e /sys/class/net/$DEFAULT_IF && -e /sys/class/net/$CLASH_IF ]] || die "找不到网卡「$DEFAULT_IF」或「$CLASH_IF」。"
        [[ $DEFAULT_IF != "$CLASH_IF" ]] || die '默认出口和 Clash 出口不能是同一块网卡。'
        if [[ $DUAL_EXIT == all ]]; then lan_if=$CLASH_IF; else lan_if=$DEFAULT_IF; fi
        if [[ -z $LAN_DNS ]]; then
            found=$(detect_dns "$lan_if")
            if [[ -n $found ]]; then ask "局域网域名用的 DNS（从「$lan_if」读到的，回车确认）" "$found"
            else ask "没读到「$lan_if」的 DNS。运行 resolvectl dns 或 nmcli device show，把「$lan_if」的 DNS 填在这里" ''; fi
            LAN_DNS=$REPLY_VAL
        fi
        local re_ip='^([0-9]{1,3}\.){3}[0-9]{1,3}$'
        [[ $LAN_DNS =~ $re_ip ]] || die "局域网 DNS「$LAN_DNS」不是 IPv4 地址。"
    fi

    # 6. 链式代理与独立 Claude 组
    ask_and_resolve_chain_nodes

    # 汇总
    for i in "${CHOSEN[@]}"; do names+=("${SUB_NAME[i]}"); done
    say ''
    say '=== 将要做的事 ===' "$CYAN"
    say "  订阅：$(join_by '、' "${names[@]}")"
    [[ $DUAL_EXIT == all ]] && dual_text="all（开 TUN 时一切走 $CLASH_IF，关 TUN 走 $DEFAULT_IF；局域网 DNS $LAN_DNS）"
    [[ $DUAL_EXIT == split ]] && dual_text="split（直连走 $DEFAULT_IF，代理走 $CLASH_IF；局域网 DNS $LAN_DNS）"
    say "  时区：$TIMEZONE；广告拦截默认：$ADBLOCK；双出口：$dual_text"
    if [[ -n $CHAIN_NAMES_PLAIN ]]; then
        say "  链式代理：${CHAIN_NAMES_PLAIN}（经「链式前置」中转；独立 Claude 锁死组：$( (( ENABLE_CLAUDE_GROUP )) && echo 开启 || echo '关闭，并入 AI 组' )）"
    fi
    if (( SKIP_SYSTEM )); then say '  系统设置：按 --skip-system 不动'
    else say '  系统设置：设时区与对时、rp_filter=2、放行 firewalld TUN 接口，关闭所有有线/无线连接的 IPv6 并安装新网络自动防护钩子'; fi
    if (( ! DRY_RUN && ! YES )); then
        say '  执行时需要先退出 Clash Verge；退出期间 TUN 会断开，所有流量（包括 AI）都会直连。' "$YELLOW"
        ask_choice '确认开始？y / n' y yes no
        [[ $REPLY_VAL == yes ]] || { say '已取消，什么都没改。'; exit 0; }
    fi

    # 生成两份配置并用内核检查（--dry-run 在此结束退出）
    build_and_validate_profiles
    check_tun_yaml_format
    SUDO=()
    if (( ! SKIP_SYSTEM && EUID != 0 )); then
        command -v sudo >/dev/null 2>&1 || die '改时区、对时和网络设置需要 sudo；只想改 Clash 就加 --skip-system。什么都没改。'
        say '改时区、对时、rp_filter、防火墙与关闭物理网卡 IPv6（或双出口网络设置）需要 root 权限，下面可能要你输入密码。'
        sudo -v || die '没拿到 sudo 权限，什么都没改。只想改 Clash 就加 --skip-system。'
        SUDO=(sudo)
    fi

    download_missing_rulesets
    wait_or_quit_clash
    create_backup_dir
    {
        echo "# 时区"; current_timezone
        echo "# rp_filter"; grep -H . /proc/sys/net/ipv4/conf/{all,default}/rp_filter 2>/dev/null
        echo "# 网卡地址"; ip -o addr show 2>/dev/null
        echo "# 路由"; ip route show 2>/dev/null; ip -6 route show 2>/dev/null
        if command -v nmcli >/dev/null 2>&1; then
            echo "# NetworkManager 正在用的连接"; nmcli -t -f NAME,DEVICE,TYPE connection show --active 2>/dev/null
            for d in /sys/class/net/*; do
                [[ -e $d/device ]] || continue
                k=$(nmcli -g GENERAL.CONNECTION device show "${d##*/}" 2>/dev/null)
                [[ -n $k && $k != -- ]] && nmcli -g ipv6.method,ipv4.route-metric connection show "$k" 2>/dev/null | sed "s/^/$k (${d##*/}): /"
            done
        fi
    } > "$BACKUP_DIR/system-state.txt" 2>&1
    say "已备份到 $BACKUP_DIR" "$GREEN"

    if (( SKIP_SYSTEM )); then
        say '按 --skip-system 跳过时区、对时和网络设置' "$YELLOW"
    else
        set_timezone
        set_ntp
        set_rpfilter
        set_firewalld_tun
        disable_ipv6_network
        if [[ $DUAL_EXIT != no ]]; then set_dual_exit_network; fi
    fi

    load_lines "$VERGE_DIR/config.yaml"
    set_top_key mode rule
    set_top_key ipv6 false
    set_tun_key device Mihomo
    set_tun_key stack mixed
    set_tun_key auto-route true
    if (( GAME_ACCEL )); then set_tun_key strict-route false; else set_tun_key strict-route true; fi
    set_tun_list dns-hijack any:53 'tcp://any:53'
    if [[ $DUAL_EXIT == all ]]; then set_tun_key auto-detect-interface false; else set_tun_key auto-detect-interface true; fi
    save_lines "$VERGE_DIR/config.yaml" || die '写 config.yaml 失败。'

    write_verge_and_profiles "$BACKUP_DIR"

    ip -o -4 addr show 2>/dev/null | grep -q ' 198\.18\.0\.1/' && tun_on=1
    print_finish_steps "$tun_on"
    say '  浏览器也要关掉 HTTP/3（chrome://flags/#enable-quic → Disabled）和安全 DNS，不然会出现切任何节点都卡或绕过分流。' "$YELLOW"
    say "  恢复原样：退出 Clash Verge，把 $BACKUP_DIR 里的文件拷回 $VERGE_DIR（原来的时区、rp_filter、IPv6 和网络状态记在同目录的 system-state.txt 里；恢复 IPv6 用 nmcli connection modify '连接名' ipv6.method auto）。"
    (( NTP_SET )) && say "  对时设置在 $NTP_DROPIN，删掉它再运行 sudo systemctl restart systemd-timesyncd 就恢复。"
    (( RPFILTER_SET )) && say "  rp_filter 设置在 $RPFILTER_CONF，删掉它再运行 sudo sysctl --system 就恢复默认。"
    (( NM_IPV6_HOOK_SET )) && say "  新网络自动关 IPv6 钩子在 $NM_IPV6_DISPATCHER，删掉它并用 sudo sysctl -w net.ipv6.conf.网卡名.disable_ipv6=0 即可恢复。"
    (( FIREWALLD_SET )) && say '  firewalld 放行规则恢复：sudo firewall-cmd --permanent --zone=trusted --remove-interface=Mihomo --remove-interface=Meta && sudo firewall-cmd --reload'
    return 0
}

main
