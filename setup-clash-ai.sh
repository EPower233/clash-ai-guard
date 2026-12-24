#!/usr/bin/env bash
# setup-clash-ai.sh —— Linux 版一键配置（Windows 版是 Setup-ClashAI.ps1，macOS 版是 setup-clash-ai-macos.sh）：生成分流配置，按需调整系统网络设置。
#
# 前提：已安装 Clash Verge Rev（deb / rpm / AppImage），至少打开过一次，并在「订阅」页导入了至少一个订阅。需要 Perl。
# 用法（用普通用户运行，不要加 sudo；需要 root 的步骤脚本会自己调用 sudo）：
#   bash setup-clash-ai.sh                交互式配置：启动时逐项选择
#   bash setup-clash-ai.sh --update-nodes Clash Verge 更新订阅后，原地刷新「组合配置」里的内联节点（不需要 sudo）
#   bash setup-clash-ai.sh --auto-sync on|off|status 开启/关闭/查看 systemd --user 订阅自动同步（无需 sudo，监听原始订阅文件变更后自动执行 --update-nodes）
#   bash setup-clash-ai.sh --export-mobile ./mobile 从已有「组合配置」导出手机端 Clash Mi 与 Shadowrocket 配置（不需要 sudo）
#   bash setup-clash-ai.sh --dry-run      预览配置和候选节点，不安装配置。与 --update-nodes 互斥。若另加 --export-mobile 仍会导出文件
#   bash setup-clash-ai.sh --verify       默认离线检查本机状态，不实测 AI 出口或拦截效果
# 每个选项也可以用参数直接给出，给了就不再问，例如：
#   bash setup-clash-ai.sh --subscriptions all --ai-keywords ';GPT' --timezone Asia/Singapore --adblock off --dual-exit no --yes
# 其他参数：
#   --ai-keywords 规则/chain-only 按订阅指定 AI 层正则（分号隔开）；传 chain-only 则彻底不纳机场节点、跳过正则筛选，仅用链式独享落地
#   --chain-nodes 文件/链接/keep/none/-  建议用私密文件或 - 从标准输入读一行。已有链默认保留，清除才传 none
#   --claude-group auto|on|off    默认 auto 在有链式节点时建立「Claude」组，首项 REJECT
#   --export-mobile 目录          导出手机端配置（ClashMi-Mobile.yaml 与 Shadowrocket-AI.conf）到指定目录
#   --dual-exit no|all|split      双出口（见下），配合 --default-if 网卡 --clash-if 网卡 --lan-dns 地址
#   --intranet-domains 域名列表   企业 / 校园网内外网分离域名（多个用逗号隔开，如 example.edu.cn）；联动直连、fake-ip-filter、sniffer 与内网 DNS（可单网卡配合 --lan-dns）
#   --mesh-vpn 列表               异地组网兼容（easytier / tailscale / zerotier，逗号隔开或 all）；可配合 --mesh-cidrs 网段 与 --mesh-domains 自建中继域名
#   --ipv6-mode off|guard         IPv6 策略：off（默认，关闭物理网卡 IPv6）或 guard（保留物理网卡 IPv6 供异地组网 P2P 等直连，TUN 接管 ::/0 并启用 RFC 5180 Fake-IPv6 2001:2::/64 + 兜底 ::/0 REJECT 防泄露）
#   --safe-direct-scope all|claude-only  「安全直连」拒绝范围：all（默认，拒 Google + 全系 AI + Claude）或 claude-only（仅拒 Claude/Anthropic/Persona，适合校园网学术直连）
#   --game-accel              兼容网游加速器：将 TUN strict-route 设为 false 并启用「游戏防串流」策略组。会减弱路由隔离
#   --restart-clash           由脚本退出 Clash Verge，改完再自动重新打开（不加就要你自己从托盘图标退出）
#   --clash-dir 目录          Clash Verge 配置目录不在默认位置时
#   --mihomo 路径             内核不在 /usr/bin/verge-mihomo 时
#   --skip-system             只改 Clash，不动时区、对时和网络设置
#
# 普通境外 DNS 跟随「其他」。旧配置须完整重跑才能移除独立 DNS 组，--update-nodes 只刷新节点。
# 默认关闭局域网代理共享，私有域名只交给内网或系统 DNS。--adblock off 时不生成广告组、列表及规则。
# 订阅中跳过证书校验的节点不纳入候选。导出文件含凭据，使用专用私密目录。小火箭需逐个手动配置 Proxy Via。
# 双出口 all 将组合配置的出站接口设为「Clash 出口」。split 让代理走「Clash 出口」，直连优先走「默认出口」。
# split 的直连组使用按需探测（lazy: true，interval: 120 秒），空闲时可能跳过检查，切换时间不固定。
#
# 会改什么：Clash Verge 的 config.yaml / verge.yaml / profiles.yaml / 全局扩展覆写配置，新增「组合配置」与「安全直连」；
# 设置时区与自动对时。按 NetworkManager 活动连接 UUID 关闭当前默认出口或指定双出口的 IPv6，双出口时调整路由跃点数。
# 默认不改全局 rp_filter 和 firewalld，也不安装 IPv6 钩子。更换网络后请复查活动连接。
# 完整安装时将原有 Clash 配置备份到 Clash Verge 配置目录下的 setup-backup-时间 目录。系统设置需另行恢复。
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
umask 077
DRY_RUN=0 VERIFY=0 UPDATE_NODES=0 FROM_AUTO_SYNC=0 SKIP_SYSTEM=0 YES=0 RESTART_CLASH=0 GAME_ACCEL=0
SUBSCRIPTIONS='' AI_KEYWORDS='' TIMEZONE='' ADBLOCK='' DUAL_EXIT='' AUTO_SYNC=''
DEFAULT_IF='' CLASH_IF='' LAN_DNS='' INTRANET_DOMAINS='' CLASH_DIR='' MIHOMO=''
MESH_VPN='' MESH_CIDRS='' MESH_DOMAINS=''
INTRANET_LIST=() MESH_VPN_LIST=() MESH_CIDR_LIST=() MESH_DOMAIN_LIST=()
CHAIN_NODES='' CLAUDE_GROUP='auto' EXPORT_MOBILE='' SAFE_DIRECT_SCOPE='all' IPV6_MODE='off'
SUBSCRIPTIONS_SET=0 AI_KEYWORDS_SET=0 AI_CHAIN_ONLY=0 CHAIN_NODES_SET=0 FULL_SETUP_SET=0

usage() { awk 'NR == 1 { next } /^$/ { exit } { sub(/^# ?/, ""); print }' "$0"; }

while (( $# )); do
    opt=$1 val='' has_val=0
    if [[ $opt == --*=* ]]; then val=${opt#*=}; opt=${opt%%=*}; has_val=1; fi
    case $opt in
        --dry-run) DRY_RUN=1 FULL_SETUP_SET=1 ;;
        --verify) VERIFY=1 ;;
        --update-nodes) UPDATE_NODES=1 ;;
        --from-auto-sync) FROM_AUTO_SYNC=1 UPDATE_NODES=1 ;;
        --skip-system) SKIP_SYSTEM=1 FULL_SETUP_SET=1 ;;
        --game-accel) GAME_ACCEL=1 FULL_SETUP_SET=1 ;;
        --restart-clash) RESTART_CLASH=1 FULL_SETUP_SET=1 ;;
        -y|--yes) YES=1 ;;
        -h|--help) usage; exit 0 ;;
        --subscriptions|--ai-keywords|--timezone|--adblock|--dual-exit|--default-if|--wired|--clash-if|--wifi|--lan-dns|--gateway|--intranet-domains|--mesh-vpn|--mesh-cidrs|--mesh-domains|--ipv6-mode|--safe-direct-scope|--chain-nodes|--claude-group|--export-mobile|--auto-sync|--clash-dir|--mihomo)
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
                --intranet-domains) INTRANET_DOMAINS=$val FULL_SETUP_SET=1 ;;
                --mesh-vpn) MESH_VPN=$val FULL_SETUP_SET=1 ;;
                --mesh-cidrs) MESH_CIDRS=$val FULL_SETUP_SET=1 ;;
                --mesh-domains) MESH_DOMAINS=$val FULL_SETUP_SET=1 ;;
                --ipv6-mode) IPV6_MODE=$val FULL_SETUP_SET=1 ;;
                --safe-direct-scope) SAFE_DIRECT_SCOPE=$val FULL_SETUP_SET=1 ;;
                --chain-nodes) CHAIN_NODES=$val CHAIN_NODES_SET=1 FULL_SETUP_SET=1 ;;
                --claude-group) CLAUDE_GROUP=$val FULL_SETUP_SET=1 ;;
                --export-mobile) EXPORT_MOBILE=$val ;;
                --auto-sync) AUTO_SYNC=$val ;;
                --clash-dir) CLASH_DIR=$val ;;
                --mihomo) MIHOMO=$val ;;
            esac ;;
        *) echo "不认识的参数：$1（用 --help 查看用法）" >&2; exit 2 ;;
    esac
    shift
done
if (( DRY_RUN && UPDATE_NODES )); then echo '--dry-run 与 --update-nodes 不能同时使用' >&2; exit 2; fi
if (( VERIFY )) && [[ -n $AUTO_SYNC ]]; then echo '--verify 与 --auto-sync 不能同时使用' >&2; exit 2; fi
if (( UPDATE_NODES )) && [[ -n $AUTO_SYNC ]]; then echo '--update-nodes 与 --auto-sync 不能同时使用' >&2; exit 2; fi
[[ -z $AUTO_SYNC || $AUTO_SYNC == on || $AUTO_SYNC == off || $AUTO_SYNC == status ]] || { echo '--auto-sync 只能是 on、off 或 status' >&2; exit 2; }
[[ -z $ADBLOCK || $ADBLOCK == on || $ADBLOCK == off ]] || { echo '--adblock 只能是 on 或 off' >&2; exit 2; }
[[ -z $DUAL_EXIT || $DUAL_EXIT =~ ^(no|all|split|yes)$ ]] || { echo '--dual-exit 只能是 no、all 或 split' >&2; exit 2; }
[[ $CLAUDE_GROUP =~ ^(auto|on|off)$ ]] || { echo '--claude-group 只能是 auto、on 或 off' >&2; exit 2; }
[[ $SAFE_DIRECT_SCOPE =~ ^(all|claude-only)$ ]] || { echo '--safe-direct-scope 只能是 all 或 claude-only' >&2; exit 2; }
[[ $IPV6_MODE =~ ^(off|guard)$ ]] || { echo '--ipv6-mode 只能是 off 或 guard' >&2; exit 2; }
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
is_valid_ipv4() {
    local ip=$1 a b c d extra
    [[ $ip =~ ^[0-9]{1,3}\.[0-9]{1,3}\.[0-9]{1,3}\.[0-9]{1,3}$ ]] || return 1
    IFS='.' read -r a b c d extra <<< "$ip"
    [[ -z ${extra:-} ]] || return 1
    [[ $a != 0[0-9]* && $b != 0[0-9]* && $c != 0[0-9]* && $d != 0[0-9]* ]] || return 1
    (( 10#$a <= 255 && 10#$b <= 255 && 10#$c <= 255 && 10#$d <= 255 ))
}
is_valid_ipv4_cidr() {
    local cidr=$1 ip prefix
    [[ $cidr == */* ]] || return 1
    ip=${cidr%%/*} prefix=${cidr#*/}
    [[ $prefix =~ ^[0-9]{1,2}$ && $prefix != 0[0-9]* ]] || return 1
    is_valid_ipv4 "$ip" || return 1
    (( 10#$prefix >= 8 && 10#$prefix <= 32 ))
}
parse_domain_list() {
    local spec=$1 label=$2 normalized tok dom existing dup
    local re_dom='^[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?(\.[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?)+$'
    PARSED_DOMAINS=()
    [[ -n $spec ]] || return 0
    normalized=$(printf '%s\n' "$spec" | tr ',;\r\t ' '\n\n\n\n\n')
    while IFS= read -r tok; do
        tok=$(trim "$tok")
        [[ -n $tok ]] || continue
        dom=$(lower "$tok")
        dom=${dom#+}
        dom=${dom#\*}
        dom=${dom#.}
        (( ${#dom} <= 253 )) && [[ $dom =~ $re_dom ]] || die "${label}「${tok}」格式无效：请填写标准多级域名（如 example.edu.cn）。"
        dup=0
        if (( ${#PARSED_DOMAINS[@]} )); then
            for existing in "${PARSED_DOMAINS[@]}"; do
                [[ $existing == "$dom" ]] && { dup=1; break; }
            done
        fi
        (( dup )) || PARSED_DOMAINS+=("$dom")
    done <<< "$normalized"
}
resolve_mesh_options() {
    MESH_VPN_LIST=() MESH_CIDR_LIST=() MESH_DOMAIN_LIST=()
    local normalized tok item existing dup
    if [[ -n $MESH_VPN ]]; then
        normalized=$(printf '%s\n' "$MESH_VPN" | tr ',;\r\t ' '\n\n\n\n\n')
        while IFS= read -r tok; do
            tok=$(lower "$(trim "$tok")")
            [[ -n $tok ]] || continue
            if [[ $tok == all ]]; then
                for item in easytier tailscale zerotier; do
                    dup=0
                    if (( ${#MESH_VPN_LIST[@]} )); then
                        for existing in "${MESH_VPN_LIST[@]}"; do [[ $existing == "$item" ]] && { dup=1; break; }; done
                    fi
                    (( dup )) || MESH_VPN_LIST+=("$item")
                done
            elif [[ $tok == easytier || $tok == tailscale || $tok == zerotier ]]; then
                dup=0
                if (( ${#MESH_VPN_LIST[@]} )); then
                    for existing in "${MESH_VPN_LIST[@]}"; do [[ $existing == "$tok" ]] && { dup=1; break; }; done
                fi
                (( dup )) || MESH_VPN_LIST+=("$tok")
            else
                die "不支持的 --mesh-vpn 项「${tok}」：仅支持 easytier、tailscale、zerotier 或 all。"
            fi
        done <<< "$normalized"
    fi
    if [[ -n $MESH_CIDRS ]]; then
        normalized=$(printf '%s\n' "$MESH_CIDRS" | tr ',;\r\t ' '\n\n\n\n\n')
        while IFS= read -r tok; do
            tok=$(trim "$tok")
            [[ -n $tok ]] || continue
            is_valid_ipv4_cidr "$tok" || die "组网网段「${tok}」格式无效：请填写合法 IPv4 CIDR（掩码 /8 到 /32，如 10.126.126.0/24）。"
            dup=0
            if (( ${#MESH_CIDR_LIST[@]} )); then
                for existing in "${MESH_CIDR_LIST[@]}"; do [[ $existing == "$tok" ]] && { dup=1; break; }; done
            fi
            (( dup )) || MESH_CIDR_LIST+=("$tok")
        done <<< "$normalized"
    fi
    if [[ -n $MESH_DOMAINS ]]; then
        parse_domain_list "$MESH_DOMAINS" '组网中继域名'
        MESH_DOMAIN_LIST=("${PARSED_DOMAINS[@]}")
    fi
}
if [[ -n $LAN_DNS ]]; then is_valid_ipv4 "$LAN_DNS" || die "局域网 DNS「${LAN_DNS}」不是合法的 IPv4 地址。"; fi
parse_domain_list "$INTRANET_DOMAINS" '内网域名'
INTRANET_LIST=("${PARSED_DOMAINS[@]}")
resolve_mesh_options

# 结果放在 REPLY_VAL；读不到输入（EOF）时返回 1 并用默认值
ask() {
    local a
    if [[ -n ${2:-} ]]; then read -r -p "$1 [$2] " a || { REPLY_VAL=${2:-}; return 1; }
    else read -r -p "$1 " a || { REPLY_VAL=''; return 1; }; fi
    a=$(trim "$a")
    REPLY_VAL=${a:-${2:-}}
}
ask_secret() {
    local value=''
    IFS= read -r -s -p "$1 " value || true
    [[ -t 0 ]] && printf '\n'
    value=$(trim "$value")
    REPLY_VAL=${value:-$2}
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
    re_keep() { perl -CSDA -ne 'BEGIN { $re = shift @ARGV } print if /$re/' -- "$1"; }
    re_drop() { perl -CSDA -ne 'BEGIN { $re = shift @ARGV } print unless /$re/' -- "$1"; }
    test_regex() { perl -CSDA -e 'my $p = shift; exit(defined(eval { qr/$p/ }) ? 0 : 1)' -- "$1" 2>/dev/null; }
else
    re_keep() { grep -E -- "$1"; }
    re_drop() { grep -v -E -- "$1"; }
    test_regex() { local rc=0; grep -E -- "$1" </dev/null >/dev/null 2>&1 || rc=$?; (( rc != 2 )); }
fi
yq() { printf "'%s'" "${1//\'/\'\'}"; }
esc_re() { printf '%s' "$1" | sed 's/[][\\^$.|?*+(){}]/\\&/g'; }

# 按行读写文件（去掉 CR），读进全局数组 FILE_LINES，兼容无 nameref 的 Bash 3.2
load_lines() { local l; FILE_LINES=(); while IFS= read -r l || [[ -n $l ]]; do FILE_LINES+=("${l%$'\r'}"); done < "$1"; }
save_lines() { printf '%s\n' "${FILE_LINES[@]}" | atomic_write "$1"; }
set_top_key() {
    local k=$1 v=$2 i
    for i in "${!FILE_LINES[@]}"; do [[ ${FILE_LINES[i]} == "$k:"* ]] && { FILE_LINES[i]="$k: $v"; return; }; done
    FILE_LINES+=("$k: $v")
}
set_tun_key() {
    local k=$1 v=$2 i t=-1
    for i in "${!FILE_LINES[@]}"; do [[ ${FILE_LINES[i]} == 'tun:' ]] && { t=$i; break; }; done
    if (( t < 0 )); then for i in "${!FILE_LINES[@]}"; do [[ ${FILE_LINES[i]} == 'tun: {}' ]] && { FILE_LINES[i]='tun:'; t=$i; break; }; done; fi
    if (( t < 0 )); then FILE_LINES+=('tun:'); t=$(( ${#FILE_LINES[@]} - 1 )); fi
    for (( i = t + 1; i < ${#FILE_LINES[@]}; i++ )); do
        [[ ${FILE_LINES[i]} == [[:space:]]* ]] || break
        [[ ${FILE_LINES[i]} == "  $k:"* ]] && { FILE_LINES[i]="  $k: $v"; return; }
    done
    FILE_LINES=("${FILE_LINES[@]:0:t+1}" "  $k: $v" "${FILE_LINES[@]:t+1}")
}
set_tun_list() {
    local k=$1 i t=-1 end v
    shift
    local -a items=()
    for v in "$@"; do items+=("  - $v"); done
    for i in "${!FILE_LINES[@]}"; do [[ ${FILE_LINES[i]} == 'tun:' ]] && { t=$i; break; }; done
    if (( t < 0 )); then for i in "${!FILE_LINES[@]}"; do [[ ${FILE_LINES[i]} == 'tun: {}' ]] && { FILE_LINES[i]='tun:'; t=$i; break; }; done; fi
    if (( t < 0 )); then FILE_LINES+=('tun:'); t=$(( ${#FILE_LINES[@]} - 1 )); fi
    for (( i = t + 1; i < ${#FILE_LINES[@]}; i++ )); do
        [[ ${FILE_LINES[i]} == [[:space:]]* ]] || break
        if [[ ${FILE_LINES[i]} == "  $k:"* ]]; then
            end=$(( i + 1 ))
            while (( end < ${#FILE_LINES[@]} )) && [[ ${FILE_LINES[end]} =~ ^[[:space:]]+-[[:space:]] ]]; do
                end=$(( end + 1 ))
            done
            FILE_LINES=("${FILE_LINES[@]:0:i}" "  $k:" "${items[@]}" "${FILE_LINES[@]:end}")
            return
        fi
    done
    FILE_LINES=("${FILE_LINES[@]:0:t+1}" "  $k:" "${items[@]}" "${FILE_LINES[@]:t+1}")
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
                file)
                    SUB_FILE[i]=$(unquote "${BASH_REMATCH[2]}")
                    case ${SUB_FILE[i]} in
                        */*|*\\*|.|..) die '订阅 file 字段必须是单个文件名。' ;;
                    esac
                    [[ ! -L $VERGE_DIR/profiles/${SUB_FILE[i]} ]] || die '拒绝读取指向符号链接的订阅配置。'
                    ;;
                updated) SUB_UPDATED[i]=$(unquote "${BASH_REMATCH[2]}") ;;
            esac
        elif (( i >= 0 )) && [[ $l =~ $re_opt ]]; then
            ov=$(unquote "${BASH_REMATCH[2]}")
            [[ -n $ov && $ov != null ]] && SUB_OPTS[i]="${SUB_OPTS[i]}${SUB_OPTS[i]:+ }${ov}"
        fi
    done < "$VERGE_DIR/profiles.yaml"
}

# 预览、写入、更新及校验使用完全相同的过滤结果。文件名只接受 profiles 目录内的单个文件。
filtered_proxies() {
    [[ -n $1 && $1 != */* && $1 != *\\* && $1 != . && $1 != .. && -f $VERGE_DIR/profiles/$1 && ! -L $VERGE_DIR/profiles/$1 ]] || return 1
    perl -e "$MOBILE_CHAIN_PL" -- filter-proxies "$VERGE_DIR/profiles/$1"
}
node_names() {
    local l n
    local re_flow="^- +[{][[:space:]]*name:[[:space:]]*(\"[^\"]*\"|'[^']*'|[^,}]+)" re_block='^(- |  )name:[[:space:]]*(.+)$'
    filtered_proxies "$1" | while IFS= read -r l; do
        if [[ $l =~ $re_flow ]]; then n=${BASH_REMATCH[1]}
        elif [[ $l =~ $re_block ]]; then n=${BASH_REMATCH[2]}
        else continue; fi
        unquote "$n"; printf '\n'
    done | re_drop "$INFO_FILTER"
}
proxies_payload() {
    filtered_proxies "$1" | sed 's/^/      /'
}

# 逐块比较内联节点和当前订阅，忽略 CRLF 差异，不输出含凭据的差异文本。
check_payloads() {
    local l src='' expected='' actual='' in_payload=0 count=0 section=0 providers=0 re_provider='^  [^[:space:]#]'
    while IFS= read -r l || [[ -n $l ]]; do
        l=${l%$'\r'}
        if (( in_payload )); then
            if [[ $l == '      '* ]]; then actual="$actual$l"$'\n'; continue; fi
            [[ ${actual%$'\n'} == "$expected" ]] || return 1
            in_payload=0
        fi
        if [[ $l == 'proxy-providers:' ]]; then
            (( section == 0 && providers == 0 )) || return 1
            section=1
            continue
        fi
        (( section )) || continue
        if [[ $l =~ ^[^[:space:]#] ]]; then section=0; continue; fi
        if [[ $l =~ $re_provider ]]; then
            [[ $l == *: && -z $src && $providers == "$count" ]] || return 1
            providers=$(( providers + 1 ))
        elif [[ $l == '    # setup-clash-ai source-file: '* ]]; then
            [[ -z $src && $providers -gt $count ]] || return 1
            src=${l#*source-file: }
        elif [[ $l == '    payload:' ]]; then
            [[ -n $src ]] || return 1
            expected=$(proxies_payload "$src") || return 1
            [[ -n $expected ]] || return 1
            src='' actual='' in_payload=1 count=$(( count + 1 ))
        fi
    done < "$1"
    if (( in_payload )); then [[ ${actual%$'\n'} == "$expected" ]] || return 1; fi
    [[ -z $src && $count -gt 0 && $providers == "$count" ]]
}

# 同目录的私有临时文件保证 rename 原子替换，避免沿用原文件宽松的权限。
atomic_write() (
    local tmp
    [[ ! -L $1 && ! -d $1 ]] || exit 1
    tmp=$(mktemp "$1.tmp.XXXXXX") || exit 1
    trap 'rm -f "$tmp"' EXIT
    cat > "$tmp" && mv -f "$tmp" "$1"
)

# 100% 字面量模板替换（结果写入 REPLY_STR，不吃末尾换行，也不受 bash 3.2 下 \ / & 转义影响）
replace_tok() {
    local s=$1 k=$2 v=$3 out=''
    while [[ $s == *"$k"* ]]; do
        out="${out}${s%%"$k"*}${v}"
        s=${s#*"$k"}
    done
    REPLY_STR="${out}${s}"
}

# Mihomo 的本地 IPC 无需密钥。只读受信任属主的 Unix socket，不回退到 TCP。
api() {
    local method=GET path=$1
    if (( $# >= 2 )); then method=$1; path=$2; fi
    local sock cfg_sock
    local -a socks=()
    if [[ -z $CLASH_DIR ]]; then
        socks+=("/run/clash-verge-service/users/$(id -u)/verge-mihomo.sock" "/var/run/clash-verge-service/users/$(id -u)/verge-mihomo.sock")
    fi
    cfg_sock=$(unquote "$(sed -n 's/^external-controller-unix:[[:space:]]*//p' "$VERGE_DIR/config.yaml" 2>/dev/null | head -1)")
    if [[ $cfg_sock == /* && ( -z $CLASH_DIR || $cfg_sock == "$VERGE_DIR/"* ) && $cfg_sock != */../* ]]; then
        socks+=("$cfg_sock")
    fi
    socks+=("$VERGE_DIR/verge-mihomo.sock")
    for sock in "${socks[@]}"; do
        [[ -S $sock && ! -L $sock ]] || continue
        perl -e 'my @s = lstat $ARGV[0]; exit !(@s && -S _ && ($s[4] == 0 || $s[4] == $<))' "$sock" || continue
        if [[ $method == GET ]]; then
            curl -q --noproxy '*' -sf -m 3 --unix-socket "$sock" "http://localhost$path" 2>/dev/null && return 0
        else
            curl -q --noproxy '*' -sf -m 3 -X "$method" --unix-socket "$sock" "http://localhost$path" >/dev/null 2>&1 && return 0
        fi
    done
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

export_mobile() (
    local out_dir=$1 src_prof=${2:-} abs_out meta chain_cnt has_cg mihomo out
    [[ -n $src_prof ]] || src_prof=$(find_combined_profile_path)
    [[ -n $src_prof && -f $src_prof ]] || die '找不到已生成的「组合配置」：请先完整运行一次脚本生成组合配置，再导出移动端配置。'
    command -v perl >/dev/null 2>&1 || die '导出移动端配置需要系统自带的 perl。'
    check_payloads "$src_prof" || die '组合配置与当前过滤后的订阅内容不一致，或缺少来源标记。请先同步节点或完整重跑。'
    [[ $out_dir == /* ]] || out_dir=$PWD/$out_dir
    [[ ! -L ${out_dir%/} ]] && mkdir -p "$out_dir" || die '无法创建独立导出目录。'
    abs_out=$(cd "$out_dir" && pwd -P) || die '导出目录不可用。'
    local stage name
    stage=$(mktemp -d "$abs_out/.mobile.XXXXXX") || die '无法创建私有临时目录。'
    trap 'rm -f "$stage/ClashMi-Mobile.yaml" "$stage/Shadowrocket-AI.conf" "$stage/Shadowrocket-ChainNodes.txt"; rmdir "$stage"' EXIT
    meta=$(perl -e "$MOBILE_CHAIN_PL" -- export-mobile "$src_prof" "$stage" "$SCRIPT_NAME") || exit 1
    chain_cnt=${meta%% *}; has_cg=${meta#* }
    [[ $chain_cnt =~ ^[0-9]+$ && $has_cg =~ ^[01]$ ]] || die '导出结果无效。'
    for name in ClashMi-Mobile.yaml Shadowrocket-AI.conf Shadowrocket-ChainNodes.txt; do
        [[ ! -d $abs_out/$name && ! -L $abs_out/$name ]] || die '目标文件是目录或符号链接，已停止导出。'
        [[ $name == Shadowrocket-ChainNodes.txt && $chain_cnt == 0 ]] && continue
        [[ -s $stage/$name ]] && chmod 600 "$stage/$name" || die '移动配置生成不完整。'
    done
    mihomo=$(find_mihomo)
    [[ -n $mihomo && -x $mihomo ]] || die '移动导出必须通过内核检查，请用 --mihomo 指定内核路径。'
    out=$("$mihomo" -t -d "$VERGE_DIR" -f "$stage/ClashMi-Mobile.yaml" 2>&1) &&
        [[ $out == *'test is successful'* ]] || die 'ClashMi-Mobile.yaml 内核检查未通过，未发布。'
    for name in ClashMi-Mobile.yaml Shadowrocket-AI.conf Shadowrocket-ChainNodes.txt; do
        if [[ $name == Shadowrocket-ChainNodes.txt && $chain_cnt == 0 ]]; then
            rm -f "$abs_out/$name" || die '旧的链式凭据文件未能清除。'
        else
            mv -f "$stage/$name" "$abs_out/$name" || die "发布 $name 失败，请检查导出目录。"
        fi
    done
    say "已导出移动端配置到 ${abs_out} ：" "$GREEN"
    say "  - Clash Mi / FlClash / CMFA（含全部内联节点$( (( chain_cnt > 0 )) && printf '与链式代理' )，直接导入即用）：${abs_out}/ClashMi-Mobile.yaml" "$GREEN"
    say "  - Shadowrocket 分流配置（需在设备上核验 DNS 和分流$( (( has_cg )) && printf '、Claude 锁死组' )）：${abs_out}/Shadowrocket-AI.conf" "$GREEN"
    if (( chain_cnt > 0 )); then
        say "  - Shadowrocket 链式落地节点一键导入链接（含私人密钥，勿公开）：${abs_out}/Shadowrocket-ChainNodes.txt" "$YELLOW"
    fi
)

ask_and_resolve_chain_nodes() {
    CHAIN_NAMES_QUOTED='' CHAIN_NAMES_PLAIN='' CHAIN_YAML_ITEMS='' ENABLE_CLAUDE_GROUP=0
    local ex_prof ex_names parsed l line_no=0 low_spec
    ex_prof=$(find_combined_profile_path)
    ex_names=''
    if [[ -n $ex_prof && -z $(trim "$CHAIN_NODES") ]]; then
        ex_names=$(perl -e "$MOBILE_CHAIN_PL" -- detect-existing "$ex_prof") || die '无法读取已有链式节点。'
        if [[ -z $ex_names ]] && grep -Eq 'dialer-proxy:|^  - name: Claude$' "$ex_prof"; then
            die '检测到无法解析的链式配置，请明确提供新节点或用 --chain-nodes none 清除。'
        fi
        [[ -z $ex_names ]] || CHAIN_NODES=keep
    fi
    if (( ! CHAIN_NODES_SET && ! YES )); then
        say ''
        say '链式代理（可选进阶）：有自建 VPS 或独享静态住宅节点时，可借机场节点做高速前置中转（dialer-proxy），目标网站看到的始终是独享落地 IP。'
        if [[ -n $ex_names ]]; then
            ask_secret "检测到已有链式落地节点（${ex_names}）：回车保留（keep），输入 none 清除，或粘贴新节点链接/文件路径" 'keep'
            CHAIN_NODES=$REPLY_VAL
        else
            ask_secret '链式落地节点（粘贴 vmess/vless/trojan/ss/hy2/socks5 链接或文件路径，多个用逗号隔开；没有就直接回车跳过）' ''
            CHAIN_NODES=$REPLY_VAL
        fi
    fi
    low_spec=$(lower "$(trim "$CHAIN_NODES")")
    if [[ -n $low_spec && $low_spec != none && $low_spec != off && $low_spec != no ]]; then
        command -v perl >/dev/null 2>&1 || die '解析链式代理节点需要系统自带的 perl。'
        parsed=$(perl -e "$MOBILE_CHAIN_PL" -- parse-chain-stdin "$ex_prof" <<< "$CHAIN_NODES") || exit 1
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
        [[ -n $CHAIN_NAMES_QUOTED ]] || die '没有解析出可用链式节点。'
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

notify_auto_sync() {
    (( FROM_AUTO_SYNC )) && [[ $OS_KIND == linux ]] && command -v notify-send >/dev/null 2>&1 || return 0
    notify-send -a 'Clash AI Guard' -u "$1" "$2" "$3" >/dev/null 2>&1 || true
}

# 原地刷新已有「组合配置」中的内联订阅节点（不需要 sudo，也不用重答问题）
update_nodes() (
    local debounce lock_file
    if (( FROM_AUTO_SYNC )); then
        debounce=${CLASH_AI_SYNC_DEBOUNCE:-2}
        [[ $debounce =~ ^[0-9]+$ ]] || debounce=2
        (( debounce > 0 )) && sleep "$debounce"
    fi
    if command -v flock >/dev/null 2>&1; then
        if [[ -n ${XDG_RUNTIME_DIR:-} && -d $XDG_RUNTIME_DIR && -w $XDG_RUNTIME_DIR ]]; then
            lock_file=$XDG_RUNTIME_DIR/clash-ai-update-nodes.lock
        else
            lock_file=$VERGE_DIR/.update-nodes.lock
        fi
        if [[ ! -L $lock_file ]]; then
            exec 9>"$lock_file" && flock -w 30 9 || die '等待其他节点同步任务超时。'
        fi
    fi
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
            if [[ -z $pl ]]; then
                notify_auto_sync normal 'Clash AI Guard：节点自动同步跳过' "订阅文件 ${cur_src} 缺失或没有可用节点，原组合配置未改动。"
                die "订阅文件 $cur_src 不存在或没有节点：请先在 Clash Verge 订阅页更新订阅；若已删除或重新导入过订阅（底层文件名已变），请不带 --update-nodes 重新运行一次脚本。"
            fi
            out_lines+=('    payload:' "$pl")
            cur_src='' in_payload=1 count=$(( count + 1 ))
        else
            [[ $l != '    '* ]] && cur_src=''
            out_lines+=("$l")
        fi
    done < "$prof_path"
    (( count > 0 )) || die '当前「组合配置」还是旧版 type: file 格式，请完整重新运行一次脚本升级到内联格式。'
    [[ ! -L $prof_path && ${SUB_FILE[existing]} != */* ]] || die '组合配置路径异常。'
    check=$(mktemp "$prof_path.tmp.XXXXXX") || die '建不了临时文件。'
    trap 'rm -f "$check"' EXIT
    printf '%s\n' "${out_lines[@]}" > "$check" || die '写入临时配置失败。'
    if cmp -s "$check" "$prof_path"; then
        say "「组合配置」（${SUB_FILE[existing]}）中的节点已是最新，无需更新。" "$GREEN"
        return 0
    fi
    if ! check_payloads "$check"; then
        notify_auto_sync normal 'Clash AI Guard：节点自动同步未通过校验' '订阅内容无法核对，原组合配置未改动。'
        die '订阅内容无法核对，未改动原文件。'
    fi
    mihomo=$(find_mihomo)
    if [[ -n $mihomo ]]; then
        if ! out=$("$mihomo" -t -d "$VERGE_DIR" -f "$check" 2>&1) || [[ $out != *'test is successful'* ]]; then
            notify_auto_sync normal 'Clash AI Guard：节点自动同步未通过内核检查' '新节点未通过 verge-mihomo 语法检查，原组合配置未改动。'
            die '刷新节点后内核检查未通过，未改动原文件。'
        fi
    fi
    local backup kept=0 old_b
    backup=$(mktemp -d "$VERGE_DIR/setup-backup-nodes-$(date +%Y%m%d-%H%M%S).XXXXXX") &&
        mkdir "$backup/profiles" && cp "$prof_path" "$backup/profiles/" || die '备份失败，未改动原文件。'
    chmod 600 "$check" 2>/dev/null || true
    mv -f "$check" "$prof_path" || die '替换组合配置失败。'
    while IFS= read -r old_b; do
        [[ -n $old_b && -d $old_b && ! -L $old_b ]] || continue
        kept=$(( kept + 1 ))
        if (( kept > 5 )); then rm -rf "$old_b" 2>/dev/null || true; fi
    done < <(ls -1dt "$VERGE_DIR"/setup-backup-nodes-* 2>/dev/null || true)
    say "原配置已备份到 $backup/profiles（自动保留最近 5 份节点同步备份）"
    say "已从 $count 个订阅文件同步最新节点到「组合配置」（${SUB_FILE[existing]}）。在 Clash Verge「订阅」页点一下重新激活即可生效。" "$GREEN"
    notify_auto_sync normal 'Clash AI Guard：已同步最新机场节点' "已从 ${count} 个订阅同步节点到「组合配置」（内核校验通过）。在 Clash Verge「订阅」页点一下「组合配置」即可热生效。"
)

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
    else mark 提醒 "${name} 未检测到禁用 HTTP/3 的设置（QUIC）" "若 UDP 443 受限且网页加载慢，可对比关闭 QUIC 前后的表现。打开 ${scheme}://flags/#enable-quic 设为 Disabled 并重启浏览器"; fi
    if [[ $d == off ]]; then mark 通过 "${name} 已关安全 DNS（DoH）" 'dns_over_https = off'
    else mark 提醒 "${name} 未检测到禁用安全 DNS 的设置（DoH）" "当前模式为 ${d}。核实浏览器解析路径，独立 DoH 可能绕过 Fake-IP"; fi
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
        mark 提醒 "${name} 未检测到禁用 HTTP/3 的设置（QUIC）" '若 UDP 443 受限且网页加载慢，可在 about:config 将 network.http.http3.enable 设为 false'
    fi
    if grep -Eq '^user_pref\("network\.trr\.mode",[[:space:]]*5\);' "$pfile" 2>/dev/null; then
        mark 通过 "${name} 已关安全 DNS（DoH）" 'network.trr.mode = 5'
    else
        mark 提醒 "${name} 未显式关闭安全 DNS（DoH）" '请核实浏览器解析路径。若需要统一交给 Clash 解析，可检查 network.trr.mode'
    fi
    if grep -Eq '^user_pref\("media\.peerconnection\.enabled",[[:space:]]*false\);' "$pfile" 2>/dev/null || [[ $ext_flat == *'"network.peerConnectionEnabled":'*'"value":false'* ]]; then
        rtc_off=1
    fi
    if [[ $ext_flat == *'jid0-oFxt2GoakYukFl7Yp42Kq@jetpack'* ]] && (( ! rtc_off )); then
        mark 提醒 "${name} 检测到 WebRTC Control 记录" '无法从扩展记录确认实际保护效果。请核实 STUN 的出口和通话需求'
    elif (( rtc_off )); then
        mark 通过 "${name} 已关闭 WebRTC" 'media.peerconnection.enabled = false'
    elif grep -Eq '^user_pref\("media\.peerconnection\.ice\.default_address_only",[[:space:]]*true\);' "$pfile" 2>/dev/null && grep -Eq '^user_pref\("media\.peerconnection\.ice\.no_host",[[:space:]]*true\);' "$pfile" 2>/dev/null; then
        mark 通过 "${name} 已限制 WebRTC 网卡暴露" 'default_address_only + no_host（注意国内 STUN 仍可能走直连，高风控场景建议关 media.peerconnection.enabled）'
    else
        mark 提醒 "${name} 未关闭 WebRTC" '请核实 STUN 出口。若无需网页通话，可将 media.peerconnection.enabled 设为 false'
    fi
}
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

read_ipv6_guard_state() {
    IPV6_GUARD_MERGE=0 IPV6_GUARD_PROFILE=0 IPV6_GUARD_ACTIVE=0
    local merge=$VERGE_DIR/profiles/Merge.yaml
    if [[ -f $merge ]] && grep -Eq '^# setup-clash-ai ipv6-mode:[[:space:]]*guard([[:space:]]|$)' "$merge" 2>/dev/null; then
        IPV6_GUARD_MERGE=1
    fi
    if [[ -n ${CUR_FILE:-} && -f $VERGE_DIR/profiles/$CUR_FILE ]] && grep -Eq '^[[:space:]]*#[[:space:]]*setup-clash-ai:[[:space:]]*ipv6-guard-begin([[:space:]]|$)' "$VERGE_DIR/profiles/$CUR_FILE" 2>/dev/null; then
        IPV6_GUARD_PROFILE=1
    fi
    if (( IPV6_GUARD_MERGE || IPV6_GUARD_PROFILE )); then IPV6_GUARD_ACTIVE=1; fi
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
        if check_payloads "$comb_path"; then mark 通过 '订阅内容' '内联节点与过滤后的订阅一致'
        else mark 失败 '订阅内容' '缺少来源、节点内容不同或含不安全配置，请同步节点或完整重跑'; fi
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
            fi
        done < <(sed -n 's/^    # setup-clash-ai source-file:[[:space:]]*//p' "$comb_path" 2>/dev/null)
    fi
}

check_active_groups() {
    local now
    if (( SAFE_ACTIVE )); then
        [[ $(group_now GLOBAL) == REJECT ]] || mark 失败 '安全直连 GLOBAL' '未确认运行中 GLOBAL 选中 REJECT'
        return
    fi
    if grep -q '^  - name: Claude$' "$VERGE_DIR/profiles/$CUR_FILE"; then
        [[ -n $(group_now Claude) && -n $(group_now "$GROUP_CHAIN_FRONT") ]] ||
            mark 失败 '链式策略组' '无法读取运行中的 Claude 或链式前置选择'
    fi
    now=$(group_now Claude)
    if [[ -n $now ]]; then
        if [[ $now == REJECT || $now == DIRECT || $now == PASS ]]; then mark 失败 'Claude 专属组选的节点' 'Claude 组还停在「拒绝」：到 Clash Verge 代理页给 Claude 组选一个链式落地节点'
        else mark 信息 'Claude 专属组选的节点' "$now"; fi
    fi
    now=$(group_now "$GROUP_CHAIN_FRONT")
    if [[ -n $now ]]; then
        if [[ $now == REJECT || $now == DIRECT || $now == PASS ]]; then mark 失败 '「链式前置」选的中转节点' '「链式前置」还停在「拒绝」，链式落地节点无法连通：请给它选一个高速机场中转节点'
        else mark 信息 '「链式前置」选的中转节点' "$now"; fi
    fi
    now=$(group_now "$GROUP_CLAUDE_FRONT")
    if [[ -n $now ]]; then
        if [[ $now == REJECT || $now == DIRECT || $now == PASS ]]; then mark 失败 '「Claude 前置入口」选的中转节点' '「Claude 前置入口」还停在「拒绝」，链式落地节点无法连通：请给它选一个高速机场中转节点'
        else mark 信息 '「Claude 前置入口」选的中转节点' "$now"; fi
    fi
    now=$(group_now AI)
    if [[ -z $now ]]; then mark 失败 'AI 组选的节点' '读不到：Clash 没在运行，或者当前配置不是「组合配置」'
    elif [[ $now == REJECT || $now == DIRECT || $now == PASS ]]; then mark 失败 'AI 组选的节点' 'AI 组还停在「拒绝」：到 Clash Verge 的代理页给 AI 组选一个节点'
    else mark 信息 'AI 组选的节点' "$now"; fi
    now=$(group_now "$GROUP_OTHER")
    [[ -n $now ]] && mark 信息 '「其他」组选的节点' "$now"
}

verify_common_configs_and_env() {
    local mode_arg=$1
    if [[ ! -f $VERGE_DIR/config.yaml ]]; then mark 失败 '基础配置' '文件缺失'
    else
        local re_valid_stack='^(system|gvisor|mixed)$' mode_val tun_stack
        mode_val=$(unquote "$(sed -n 's/^mode:[[:space:]]*//p' "$VERGE_DIR/config.yaml" 2>/dev/null | head -1)")
        if [[ $mode_val == rule ]]; then mark 通过 '基础配置模式' rule
        else mark 失败 '基础配置模式' '不是 rule，或无法读取'; fi
        grep -Eq '^allow-lan:[[:space:]]*false[[:space:]]*$' "$VERGE_DIR/config.yaml" ||
            mark 失败 '局域网共享' '无法确认基础配置明确关闭 allow-lan'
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
        if (( IPV6_GUARD_ACTIVE )); then
            if grep -Eq '^ipv6:[[:space:]]*true([[:space:]]|$)' "$VERGE_DIR/config.yaml" 2>/dev/null; then
                mark 通过 '基础配置 IPv6（guard 模式）' 'ipv6 = true'
            else
                mark 失败 '基础配置 IPv6（guard 模式）' 'guard 模式下 config.yaml 的 ipv6 必须为 true，否则 TUN 无法接管 ::/0'
            fi
            if ! grep -Eq '^  strict-route:[[:space:]]*true([[:space:]]|$)' "$VERGE_DIR/config.yaml" 2>/dev/null; then
                mark 提醒 'IPv6 守卫与严格路由' 'guard 模式下未确认 strict-route: true，多网卡 IPv6 DNS 与路由隔离能力会减弱'
            fi
        elif grep -Eq '^ipv6:[[:space:]]*true([[:space:]]|$)' "$VERGE_DIR/config.yaml" 2>/dev/null; then
            mark 提醒 '基础配置 IPv6' '未启用 ipv6-guard 规则但 config.yaml 开启了 ipv6: true，建议改为 false 或加 --ipv6-mode guard 重跑'
        fi
    fi
    if [[ ! -f $VERGE_DIR/verge.yaml ]]; then mark 失败 'Verge 配置' '文件缺失'
    else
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
        [[ -n $ev_val ]] && env_px="${env_px}${env_px:+；}${ev}"
    done
    [[ -n $env_px ]] && mark 提醒 '环境变量代理残留' "检测到 ${env_px}，纯 TUN 模式下可能导致命令行或客户端连不上旧端口"
    check_overrides_and_sub_freshness
}

# 仅查询本地控制接口与文件。离线检查不能证明实际网络出口或请求拦截。
verify_local_state() {
    local tun_if=$1 profile runtime
    read_active_profile_state
    read_ipv6_guard_state
    say "离线检查：当前配置 ${CUR_NAME:-未知}，TUN ${tun_if:-未检测到}$( (( IPV6_GUARD_ACTIVE )) && printf '，IPv6 策略 guard' )。不发起外网请求。" "$CYAN"
    [[ -n $tun_if ]] || mark 失败 'TUN' '未检测到预期虚拟网卡'
    runtime=$(api /configs) && perl -MJSON::PP -0777 -e '
        my $c = decode_json(<STDIN>);
        exit !(($c->{mode} // "") eq "rule" && defined $c->{"allow-lan"} && !$c->{"allow-lan"} && $c->{tun}{enable});
    ' <<< "$runtime" 2>/dev/null &&
        mark 通过 '本地控制接口' 'rule、TUN 开启、allow-lan 关闭' ||
        mark 失败 '本地控制接口' '无法确认运行中的模式、TUN 或共享设置'
    if (( IPV6_GUARD_ACTIVE )) && [[ -n $runtime ]]; then
        if perl -MJSON::PP -0777 -e 'my $c = decode_json(<STDIN>); exit !($c->{ipv6});' <<< "$runtime" 2>/dev/null; then
            mark 通过 '内核运行态 IPv6 接管' 'ipv6 = true'
        else
            mark 失败 '内核运行态 IPv6 接管' '运行中的内核 ipv6 不是 true，TUN 不会接管 IPv6，请重载配置或重启 Clash Verge'
        fi
    fi
    profile=$VERGE_DIR/profiles/$CUR_FILE
    if (( ! SAFE_ACTIVE && ! COMBINED_ACTIVE )); then
        mark 失败 '当前配置' '没有识别到组合配置或安全直连'
        return
    fi
    if ! grep -q '^mode: rule$' "$profile" || ! grep -q '^allow-lan: false$' "$profile"; then
        mark 失败 '当前配置' '模式或局域网共享设置不符，请完整重跑'
    fi
    if (( IPV6_GUARD_ACTIVE )); then
        local prof_dns_v6 prof_fip6 merged_file=$VERGE_DIR/clash-verge.yaml merged_dns_v6='' merged_fip6=''
        prof_dns_v6=$(awk '/^dns:/ { f=1; next } f && /^[^[:space:]#]/ { f=0 } f && /^  ipv6:/ { sub(/^  ipv6:[[:space:]]*/, ""); sub(/[[:space:]]*(#.*)?$/, ""); print; exit }' "$profile" 2>/dev/null)
        prof_fip6=$(unquote "$(awk '/^dns:/ { f=1; next } f && /^[^[:space:]#]/ { f=0 } f && /^  fake-ip-range6:/ { sub(/^  fake-ip-range6:[[:space:]]*/, ""); sub(/[[:space:]]*(#.*)?$/, ""); print; exit }' "$profile" 2>/dev/null)")
        if grep -Eq '^ipv6:[[:space:]]*true([[:space:]]|$)' "$profile" && [[ $prof_dns_v6 == true && ( $prof_fip6 == '2001:2::/64' || $prof_fip6 == '2001:2::0/64' ) ]] &&
           (( IPV6_GUARD_PROFILE )) && grep -qx '  - IP-CIDR6,64:ff9b::/96,REJECT,no-resolve' "$profile" && grep -qx '  - IP-CIDR6,::/0,REJECT,no-resolve' "$profile"; then
            mark 通过 '当前配置 IPv6 守卫规则' 'ipv6: true、dns.ipv6: true、fake-ip-range6: 2001:2::/64、NAT64 阻断 + 国内 IPv6 后置 ::/0 REJECT'
        else
            mark 失败 '当前配置 IPv6 守卫规则' '缺少最新 IPv6 守卫规则（NAT64 阻断 + 国内 IPv6 后置 ::/0 REJECT），请加 --ipv6-mode guard 完整重跑'
        fi
        if [[ -f $merged_file ]]; then
            merged_dns_v6=$(awk '/^dns:/ { f=1; next } f && /^[^[:space:]#]/ { f=0 } f && /^  ipv6:/ { sub(/^  ipv6:[[:space:]]*/, ""); sub(/[[:space:]]*(#.*)?$/, ""); print; exit }' "$merged_file" 2>/dev/null)
            merged_fip6=$(unquote "$(awk '/^dns:/ { f=1; next } f && /^[^[:space:]#]/ { f=0 } f && /^  fake-ip-range6:/ { sub(/^  fake-ip-range6:[[:space:]]*/, ""); sub(/[[:space:]]*(#.*)?$/, ""); print; exit }' "$merged_file" 2>/dev/null)")
            if grep -Eq '^ipv6:[[:space:]]*true([[:space:]]|$)' "$merged_file" && [[ $merged_dns_v6 == true && ( $merged_fip6 == '2001:2::/64' || $merged_fip6 == '2001:2::0/64' ) ]] &&
               grep -Eq '^[[:space:]]*-[[:space:]]*IP-CIDR6,64:ff9b::/96,REJECT,no-resolve([[:space:]]|$)' "$merged_file" &&
               grep -Eq '^[[:space:]]*-[[:space:]]*IP-CIDR6,::/0,REJECT,no-resolve([[:space:]]|$)' "$merged_file"; then
                mark 通过 '合并文件 IPv6 守卫设置' 'clash-verge.yaml 已启用 ipv6: true、fake-ip-range6: 2001:2::/64、NAT64 阻断与 ::/0 REJECT'
            else
                mark 失败 '合并文件 IPv6 守卫设置' 'clash-verge.yaml 的 ipv6、fake-ip-range6、NAT64 阻断或 ::/0 REJECT 规则不符，请检查覆写并重载配置'
            fi
        fi
    fi
    local dns_state
    if dns_state=$(perl -e "$MOBILE_CHAIN_PL" -- check-dns-group "$profile"); then
        case $dns_state in
            legacy) mark 提醒 '旧版 DNS 策略组' '完整重跑即可让普通境外解析跟随「其他」。--update-nodes 仅刷新节点。' ;;
            dangling) mark 失败 'DNS 策略组' '存在没有对应策略组的 DNS 出口引用，请完整重跑。' ;;
        esac
    else
        mark 失败 'DNS 策略组' '无法核对 DNS 出口引用'
    fi
    if (( SAFE_ACTIVE )); then
        if grep -q '^[[:space:]]*#[[:space:]]*setup-clash-ai safe-direct-scope:[[:space:]]*claude-only' "$profile"; then
            grep -q '^  - RULE-SET,claude-core,REJECT$' "$profile" &&
            grep -q '^  - GEOSITE,anthropic,REJECT$' "$profile" &&
            grep -q '^  - IP-CIDR,160\.79\.104\.0/21,REJECT,no-resolve$' "$profile" &&
            grep -q '^  - IP-CIDR6,2607:6bc0::/32,REJECT,no-resolve$' "$profile" &&
            grep -q '^  - IP-ASN,399358,REJECT,no-resolve$' "$profile" &&
            grep -A2 '^  - name: GLOBAL$' "$profile" | grep -q '^    proxies: \[REJECT\]$' &&
                mark 通过 '安全直连关键规则' 'claude-only 模式（仅拦截 Claude / Anthropic / Persona，其余直连）' ||
                mark 失败 '安全直连关键规则' '不符合 claude-only 安全直连配置，请完整重跑'
        else
            grep -q '^  - GEOSITE,google,REJECT$' "$profile" &&
            grep -q '^  - RULE-SET,claude-core,REJECT$' "$profile" &&
            grep -q '^  - RULE-SET,ai-core,REJECT$' "$profile" &&
            grep -A2 '^  - name: GLOBAL$' "$profile" | grep -q '^    proxies: \[REJECT\]$' ||
                mark 失败 '安全直连关键规则' '不符合通用安全直连配置，定制版本需单独验收'
        fi
    else
        local target=AI
        grep -q '^  - name: Claude$' "$profile" && target=Claude
        grep -qx "  - RULE-SET,claude-core,$target" "$profile" &&
        grep -qx "  - RULE-SET,ai-auth,$target" "$profile" &&
        grep -qx '  - GEOSITE,google,AI' "$profile" ||
            mark 失败 '组合配置关键规则' '目标组不符合当前版本，请完整重跑'
    fi
    check_active_groups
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
    - 'mc.*.cn'
    - 'play.*.cn'
    - '+.natfrp.com'
    - '+.sakurafrp.com'
    - '+.openfrp.net'
    - '+.of.gs'
    - '+.chmlfrp.cn'
    - '+.chmlfrp.net'
    - '+.locyanfrp.cn'
    - '+.hayfrp.com'
    - '+.mefrp.com'
    - '+.stellarfrp.top'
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

umask 0077;

# Fail closed for ambiguous YAML merge/escaped keys; enforce strict TLS cert verify on dedicated chained landing nodes.
sub unsafe_yaml_syntax {
    for (@_) {
        next if /^\s*#/;
        return 1 if /(?:^|[\s,{])(?:<<\s*:|"(?:[^"\\]|\\.)*\\[xXuU][^"]*"\s*:)/;
    }
    return 0;
}

sub unsafe_certificate {
    return 1 if unsafe_yaml_syntax(@_);
    for (@_) {
        next if /^\s*#/;
        return 1 if /skip-cert-verify['"]?\s*:(?!\s*(?:false|0|'false'|"false")\s*(?:[,}]|#|$))/i;
    }
    return 0;
}

sub check_tls_flags {
    my ($fields, $idx) = @_;
    for my $k (keys %$fields) {
        next unless $k =~ /^(?:insecure|allowInsecure|skip-cert-verify)$/i;
        fail("第 $idx 个节点禁止跳过证书校验。") unless ($fields->{$k} // '') =~ /^(?:false|0)$/i;
    }
}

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
    fail('节点字段含换行或控制字符。') if $s =~ /[\x00-\x1F\x7F\x{2028}\x{2029}]/;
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
    fail('请使用空的私密暂存目录。') if -e $path || -l $path;
    open my $fh, '>:encoding(UTF-8)', $path or fail("写入文件失败：$path ($!)");
    print $fh $text or fail('写入移动配置失败。');
    close $fh or fail('保存移动配置失败。');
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
        my $j = eval { JSON::PP->new->decode($json_str) };
        fail("无法解析 vmess JSON（第 $idx 个节点）") unless ref($j) eq 'HASH';
        check_tls_flags($j, $idx);
        my $name = trim($j->{ps} // '') || "chain-vmess-$idx";
        my $srv  = trim($j->{add} // '');
        $srv =~ s/^\[|\]$//g;
        my $port = int($j->{port} // 0);
        my $uuid = trim($j->{id} // '');
        fail("vmess 链接缺少服务器、端口或 UUID（第 $idx 个节点）") unless $srv ne '' && $port > 0 && $uuid ne '';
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
            fail("无法解析 ss 链接（第 $idx 个节点）") unless $dec =~ /^(.+)@(\[[^\]]+\]|[^:\/?#]+):(\d+)\/?$/;
            ($userinfo, $srv, $port) = ($1, $2, int($3));
        }
        $srv =~ s/^\[|\]$//g;
        my ($method, $pass) = split /:/, $userinfo, 2;
        fail("ss 链接缺少加密方式或密码（第 $idx 个节点）") unless defined($method) && defined($pass);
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
        check_tls_flags($q, $idx);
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
            if (($q->{obfs} // '') ne '') {
                push @l, "    obfs: " . yq($q->{obfs});
                push @l, "    obfs-password: " . yq($q->{'obfs-password'}) if ($q->{'obfs-password'} // '') ne '';
            }
        } elsif ($scheme eq 'trojan') {
            push @l, "    type: trojan", "    server: " . yq($srv), "    port: $port", "    password: " . yq(url_unescape($user_raw)), "    udp: true";
            my $sni = ($q->{sni} // '') ne '' ? $q->{sni} : ($q->{peer} // '');
            push @l, "    sni: " . yq($sni) if $sni ne '';
            push @l, "    client-fingerprint: " . yq($q->{fp}) if ($q->{fp} // '') ne '';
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
    fail("不支持或格式有误的代理节点链接（第 $idx 个节点）（支持 vmess / vless / trojan / ss / hysteria2 / socks5）");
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
            fail('原链式节点跳过证书校验，请更换节点。') if unsafe_certificate(@{$p->{norm}});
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

# 只匹配 DNS 配置中的解析器 URL 片段，节点名称和凭据可能包含相同文字。
my $dns_route = qr{(?<=/dns-query)#DNS(?=['"\s,\]&]|$)};
if ($cmd eq 'check-dns-group') {
    my ($section, $legacy, $reference, $other, $other_ref) = ('', 0, 0, 0, 0);
    for my $l (read_utf8_lines($ARGV[0])) {
        next if $l =~ /^\s*#/;
        if ($l =~ /^([\w-]+):/) { $section = $1; next; }
        if ($section eq 'proxy-groups' && $l =~ /^  -\s+name:\s*(['"]?)(DNS|其他)\1\s*(?:#.*)?$/) {
            if ($2 eq 'DNS') { $legacy = 1; } else { $other = 1; }
        } elsif ($section eq 'dns') {
            $reference = 1 if $l =~ /$dns_route/;
            $other_ref = 1 if $l =~ m{/dns-query#其他(?=['"\s,\]&]|$)};
        }
    }
    print (($reference && !$legacy || $other_ref && !$other) ? 'dangling' : $legacy ? 'legacy' : 'current');
    exit 0;
}

if ($cmd eq 'detect-existing') {
    my ($prof_path) = @ARGV;
    my @chains = extract_existing_chains($prof_path, '链式前置');
    print join('、', map { $_->{name} } @chains);
    exit 0;
}

if ($cmd eq 'filter-proxies') {
    my @section;
    my $inside = 0;
    for my $line (read_utf8_lines($ARGV[0])) {
        if (!$inside) {
            $inside = 1 if $line =~ /^proxies:\s*(?:#.*)?$/;
            next;
        }
        last if $line =~ /^[^\s#-]/;
        push @section, $line;
    }
    my @payload;
    my $removed = 0;
    for my $p (split_yaml_proxy_items(\@section)) {
        if (unsafe_yaml_syntax(@{$p->{norm}})) { $removed++; next; }
        fail('订阅节点格式无法解析，请使用标准节点列表。') unless length($p->{fields}{name} // '') && length($p->{fields}{type} // '');
        push @payload, @{$p->{norm}};
    }
    print STDERR "已过滤 $removed 个含异常 YAML 合并或转义键的节点。\n" if $removed;
    fail('订阅没有可用的节点。') unless @payload;
    print join("\n", @payload), "\n";
    exit 0;
}

if ($cmd eq 'parse-chain-stdin') {
    my ($existing_prof) = @ARGV;
    my $spec = eval { local $/; decode_utf8(scalar(<STDIN>) // '', 1) };
    fail('链式节点输入必须为 UTF-8。') if $@;
    $spec = trim($spec // '');
    exit 0 if $spec eq '' || lc($spec) =~ /^(none|off|no)$/;

    my @res;
    if (lc($spec) eq 'keep') {
        @res = extract_existing_chains($existing_prof, '链式前置');
        fail('指定了 --chain-nodes keep，但已有「组合配置」中没有检测到任何带 dialer-proxy 的链式落地节点。') unless @res;
    } else {
        my $content = ($spec !~ m{://|[\r\n\x00]} && -f $spec) ? join("\n", read_utf8_lines($spec)) : $spec;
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
                fail('链式节点禁止跳过证书校验。') if unsafe_certificate(@{$p->{norm}});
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
                my $it = eval {
                    local $SIG{__WARN__} = sub { die "invalid node" };
                    convert_uri_to_proxy($tok, $idx, '链式前置');
                };
                fail("第 $idx 个节点的编码或字段无效。") if $@ || !$it;
                $idx++;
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
    fail('未解析到可用的链式节点。') unless @res;
    print "NAMES:" . join(', ', map { yq($_->{name}) } @res) . "\n";
    print "PLAIN:" . join('、', map { $_->{name} } @res) . "\n";
    print join("\n", map { $_->{yaml} } @res) . "\n";
    exit 0;
}

if ($cmd eq 'export-mobile') {
    my ($prof_path, $out_dir, $script_name) = @ARGV;
    $script_name ||= 'setup-clash-ai.sh';
    fail('找不到已生成的「组合配置」：请先完整运行一次脚本生成组合配置，再导出移动端配置。') unless defined($prof_path) && -f $prof_path;

    my @lines = read_utf8_lines($prof_path);
    fail('组合配置含无法确认安全的 YAML 合并或转义键，请同步订阅并重新生成。') if unsafe_yaml_syntax(@lines);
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
    my (%used_names, %raw_name, %name_count, %resolved_group);
    my @chained_list;

    if ($sections{proxies}) {
        for my $p (split_yaml_proxy_items($sections{proxies})) {
            next if ($p->{fields}{type} // '') eq 'direct' || ($p->{fields}{name} // '') eq '';
            my $nm = $p->{fields}{name};
            $used_names{$nm} = 1;
            $raw_name{$nm} = $nm;
            $name_count{lc $nm}++;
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
                    $name_count{lc $raw_name}++ if $raw_name ne '';
                    my $ptype = lc($it->{fields}{type} // '');
                    next if $raw_name eq '' || $ptype eq 'direct' || $ex_types{$ptype};
                    next if $ex_filter ne '' && $raw_name =~ /$ex_filter/;
                    my $full = $prefix . $raw_name;
                    my $base = $full;
                    my $dup = 2;
                    while ($used_names{$full}) { $full = "$base $dup"; $dup++; }
                    $used_names{$full} = 1;
                    $raw_name{$full} = $raw_name;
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
                elsif ($k eq 'type') { $cur_g->{type} = unquote_yaml($v); $cur_g->{explicit_type} = 1; }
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

    # 仅迁移旧模板的两个默认解析出口。其他自定义引用仍然需要原组。
    my @dns_groups = grep { $_->{name} eq 'DNS' } @groups;
    my $dns_group = $dns_groups[0];
    my $legacy_dns = @dns_groups == 1 && !exists $used_names{DNS} &&
                     $dns_group->{explicit_type} && $dns_group->{type} eq 'select' &&
                     @{$dns_group->{proxies}} == 1 && $dns_group->{proxies}[0] eq '其他' &&
                     @{$dns_group->{use}} && !length($dns_group->{filter}) && !length($dns_group->{exclude_filter}) &&
                     (grep { $_->{name} eq '其他' } @groups);
    if ($legacy_dns) {
        for my $line (@{$sections{dns} // []}) {
            next unless $line =~ /^  (?:nameserver:|  ['"]?rule-set:ai-exclude['"]?:)[ \t]*\[/;
            $line =~ s/$dns_route/#其他/g;
        }
        my $referenced =
            (grep { grep { $_ eq 'DNS' } @{$_->{proxies}} } @groups) ||
            (grep { $_->{dialer} eq 'DNS' } @chained_list) ||
            (grep { /(?:^|[\s,{])dialer-proxy:\s*['"]?DNS['"]?(?=[\s,}]|$)/m } @flat_proxies) ||
            (grep { /#DNS(?=['"\s,\]&]|$)/ } @{$sections{dns} // []}) ||
            (grep { /,\s*DNS(?:,no-resolve)?['"]?\s*(?:#.*)?$/ } @{$sections{rules} // []}) ||
            (grep { /(?:^|[\s,{])proxy:\s*['"]?DNS['"]?(?=[\s,}]|$)/ } @{$sections{'rule-providers'} // []});
        $drop_groups{DNS} = 1 unless $referenced;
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
        if ($g->{name} =~ /^(?:Claude|AI|链式前置)$/) {
            @resolved = ('REJECT', grep { $_ ne 'REJECT' } @resolved);
        }
        push @resolved, 'REJECT' unless @resolved;
        $resolved_group{$g->{name}} = [@resolved];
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
    my $skip_block = '';
    for my $l (@{$sections{rules} // []}) {
        if ($l =~ /^\s*#\s*setup-clash-ai:\s*(intranet|mesh|ipv6-guard)-begin\b/) { $skip_block = $1; next; }
        if ($skip_block ne '') { $skip_block = '' if $l =~ /^\s*#\s*setup-clash-ai:\s*\Q$skip_block\E-end\b/; next; }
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
    $skip_block = '';
    for my $l (@{$sections{dns} // []}) {
        if ($l =~ /^\s*#\s*setup-clash-ai:\s*(intranet|mesh|ipv6-guard)-begin\b/) { $skip_block = $1; next; }
        if ($skip_block ne '') { $skip_block = '' if $l =~ /^\s*#\s*setup-clash-ai:\s*\Q$skip_block\E-end\b/; next; }
        next if $l =~ /^\s*listen:\s*/;
        next if $l =~ /^\s*fake-ip-range6:\s*/;
        my $dl = $l;
        $dl = '  ipv6: false' if $dl =~ /^\s*ipv6:\s*(?:true|false)\s*(?:#.*)?$/;
        if ($legacy_dns && $dl =~ /^\s*# DNS 规则表第 4 条：.*经 DNS 层节点/) {
            $dl =~ s/经 DNS 层节点/经「其他」组/;
        } elsif ($dl !~ /^\s*#/ && $dl =~ /$dns_route/) {
            fail('找不到 DNS 出口对应的策略组，请完整重跑。') unless $dns_group || exists $used_names{DNS};
        }
        $dl =~ s/#直连-备用//g;
        $dl =~ s/#直连-默认//g;
        $dl =~ s/#直连//g;
        if ($dl =~ /^(\s*['"]?(?:rule-set:loyal-private|geosite:private)['"]?:)\s*(.*)$/) {
            my ($key, $value) = ($1, $2);
            fail('无法安全转换私网 DNS，请重新生成组合配置。') unless $value =~ /^\[.*\]\s*(?:#.*)?$/;
            $dl = $key . " ['system']";
        }
        push @clean_dns, $dl;
    }

    my @clean_sniffer;
    $skip_block = '';
    for my $l (@{$sections{sniffer} // []}) {
        if ($l =~ /^\s*#\s*setup-clash-ai:\s*(intranet|mesh|ipv6-guard)-begin\b/) { $skip_block = $1; next; }
        if ($skip_block ne '') { $skip_block = '' if $l =~ /^\s*#\s*setup-clash-ai:\s*\Q$skip_block\E-end\b/; next; }
        push @clean_sniffer, $l;
    }
    my $sniffer_block = @clean_sniffer ? ("sniffer:\n" . join("\n", @clean_sniffer)) : "sniffer:\n  enable: true";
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
    my $front_grp = (@chained_list && ($chained_list[0]{dialer} // '') ne '') ? $chained_list[0]{dialer} : '链式前置';
    my @sr_groups;
    # Shadowrocket sees the original subscription names, without desktop prefixes.
    # Exclude ambiguous names, including collisions with chain nodes.
    my $add_group = sub {
        my ($group) = @_;
        my @alts;
        for my $full (@{$resolved_group{$group} // []}) {
            next unless exists $raw_name{$full};
            my $name = $raw_name{$full};
            next unless $name_count{lc $name} == 1;
            next if $name =~ /^(?:DIRECT|REJECT|PASS|GLOBAL|AI|Claude|链式前置|其他)$/i;
            my $literal = esc_re($name);
            $literal =~ s/,/\\x2C/g;
            $literal =~ s/#/\\x23/g;
            $literal =~ s/;/\\x3B/g;
            $literal =~ s/=/\\x3D/g;
            push @alts, $literal;
        }
        my $choices = 'REJECT';
        $choices .= ', Claude' if $group eq 'AI' && $has_claude_grp && grep { $_ eq 'Claude' } @{$resolved_group{AI} // []};
        my $filter = @alts ? ', policy-regex-filter=^(' . join('|', @alts) . ')$' : '';
        push @sr_groups, "$group = select, $choices$filter";
    };
    $add_group->('Claude') if $has_claude_grp;
    $add_group->($front_grp) if @chained_list;
    $add_group->('AI');
    $add_group->('其他');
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
        "# Shadowrocket 分流配置（由 $script_name 自动导出）",
        "# DNS 未按 AI 或 Claude 绑定出口，不能保证与桌面端同出口。",
        "# 按订阅原名精确匹配，已排除重名。名称不能验证节点身份，订阅更新后请重新导出。",
        "# 1. 导入订阅并启用本配置，全局路由选「配置」。先确认各组停在 REJECT，包括历史选择。",
    );
    if (@chained_list) {
        push @sr_hdr, "# 2. 导入 Shadowrocket-ChainNodes.txt 的链接。链接不含 Proxy Via 绑定。",
                      "# 3. 逐个打开落地节点 (i)，将「代理通过 (Proxy Via)」设为「$front_grp」并保存。",
                      "# 4. 核实全部绑定后选择前置、落地和其他节点，检查实际出口再使用。";
    } else {
        push @sr_hdr, "# 2. 逐组核实节点身份和证书设置后选择节点，检查实际出口再使用。";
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
        "dns-direct-system = true",
        "icmp-auto-reply = true",
        "always-reject-url-rewrite = false",
        "private-ip-answer = true",
        "dns-direct-fallback-proxy = false",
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
        my @ul = (
            "# 私有链式节点凭证，勿公开。",
            @sr_hdr[3..$#sr_hdr],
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

fail("未知命令。");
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
# 组合配置（由 setup-clash-ai.sh 生成）。订阅只提供节点，代理侧的 DNS 查询跟随对应策略组。
# 端口和 TUN 由 Clash Verge 的基础设置提供，这里不写。

mode: rule
allow-lan: false
ipv6: {{IPV6_ENABLED}}
unified-delay: true
tcp-concurrent: true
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
{{AI_PROVIDERS_BLOCK}}  # 其他层：其余所有需要代理的流量。
  - name: 其他
    type: select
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
  # 通用验证码、Apple 登录、Stripe 支付与前端遥测：配置独立 Claude 组时跟随 Claude，其他情况跟随 AI；切「安全直连」时放行直连不误伤日常网站。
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
      - DOMAIN-SUFFIX,datadoghq.com
      - DOMAIN-SUFFIX,datadoghq.eu
      - DOMAIN-SUFFIX,sift.com
      - DOMAIN-SUFFIX,siftscience.com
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
{{MESH_RULES}}{{INTRANET_RULES}}{{IPV6_GUARD_PRE_RULES}}  # 网游加速器（雷神 / UU 等）自身中转进程与控制域名直连，避免加速器加密隧道再被套进机场代理。
  - PROCESS-NAME,leishenSdk.exe,{{DIRECT_TARGET}}
  - PROCESS-NAME,leigod.exe,{{DIRECT_TARGET}}
  - PROCESS-NAME,uu.exe,{{DIRECT_TARGET}}
  - PROCESS-NAME,uupersistent.exe,{{DIRECT_TARGET}}
  - DOMAIN-SUFFIX,leigod.com,{{DIRECT_TARGET}}
  - DOMAIN-SUFFIX,nn.com,{{DIRECT_TARGET}}
  - DOMAIN-SUFFIX,uu.163.com,{{DIRECT_TARGET}}
  # 国内 MC 联机穿透（樱花 / OpenFRP / ChmlFrp 等）与国内 / 局域网 / Radmin(26.0.0.0/8) MC 服（含 25565、基岩版 19132 及 SRV/FRP 任意自定义端口）优先直连：
  # 仅对游戏进程与 MC 端口解析目的 IP 判断是否在国内，不影响下方日常浏览器的 no-resolve 策略，也避免被下方海外「游戏防串流」误拦。
  - DOMAIN-SUFFIX,natfrp.com,{{DIRECT_TARGET}}
  - DOMAIN-SUFFIX,sakurafrp.com,{{DIRECT_TARGET}}
  - DOMAIN-SUFFIX,openfrp.net,{{DIRECT_TARGET}}
  - DOMAIN-SUFFIX,of.gs,{{DIRECT_TARGET}}
  - DOMAIN-SUFFIX,chmlfrp.cn,{{DIRECT_TARGET}}
  - DOMAIN-SUFFIX,chmlfrp.net,{{DIRECT_TARGET}}
  - DOMAIN-SUFFIX,locyanfrp.cn,{{DIRECT_TARGET}}
  - DOMAIN-SUFFIX,hayfrp.com,{{DIRECT_TARGET}}
  - DOMAIN-SUFFIX,mefrp.com,{{DIRECT_TARGET}}
  - DOMAIN-SUFFIX,stellarfrp.top,{{DIRECT_TARGET}}
  - IP-CIDR,26.0.0.0/8,{{DIRECT_TARGET}},no-resolve
  - AND,((OR,((PROCESS-NAME,javaw.exe),(PROCESS-NAME,java.exe),(PROCESS-NAME,java),(PROCESS-NAME,Minecraft.Windows.exe),(DST-PORT,25565),(DST-PORT,19132))),(OR,((RULE-SET,loyal-private),(GEOSITE,private),(RULE-SET,loyal-direct),(RULE-SET,loyal-lancidr),(GEOIP,private),(IP-CIDR,26.0.0.0/8,no-resolve),(RULE-SET,loyal-cncidr),(GEOIP,CN)))),{{DIRECT_TARGET}}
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
  # 已知目的 IP 仍按国内网段直连，未知域名不为此规则额外解析。
  - RULE-SET,loyal-cncidr,{{DIRECT_TARGET}},no-resolve
{{IPV6_GUARD_POST_RULES}}  # 其余未命中直连规则的未知境外 QUIC 一律拒绝，改走普通 HTTPS 进「其他」层。
  - AND,((NETWORK,UDP),(DST-PORT,443)),REJECT
  - MATCH,其他

dns:
  enable: true
  listen: 127.0.0.1:1053
  ipv6: {{DNS_IPV6}}
  enhanced-mode: fake-ip
  fake-ip-range: 198.18.0.1/16{{DNS_FAKE_IP_RANGE6}}
{{SHARED_FAKE_IP_FILTER}}{{INTRANET_FAKE_IP}}{{MESH_FAKE_IP}}
  # 只用来解析下面 DoH 地址里的域名（这里写的全是 IP，基本用不到）。
  default-nameserver: [223.5.5.5, 119.29.29.29]
  # 固定例外：代理节点自身的地址，直连国内加密 DNS（阿里 + 腾讯）。
  proxy-server-nameserver: {{PROXY_DNS}}
  # 直连网站的解析也按下面的 DNS 规则表走。
  direct-nameserver: {{DIRECT_DNS}}
  direct-nameserver-follow-policy: true
  # 需要内核查询时，普通境外域名经「其他」访问 DoH。
  nameserver: ['https://1.1.1.1/dns-query#其他', 'https://8.8.8.8/dns-query#其他']
  # DNS 规则表（从上往下匹配）
  nameserver-policy:
    'rule-set:ai-exclude': ['https://1.1.1.1/dns-query#其他', 'https://8.8.8.8/dns-query#其他']
    # 1. AI、KYC 和登录验证的内核查询通过对应代理组访问 DoH。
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
    # 2. 局域网、私有域名仅查询指定内网或系统 DNS，不并发提交给公共 DoH
{{INTRANET_DNS_POLICY}}{{MESH_DNS_POLICY}}    'rule-set:loyal-private': [{{PRIVATE_DNS}}]
    'geosite:private': [{{PRIVATE_DNS}}]
    # 3. 国内域名 → 国内加密 DNS 直连
    '+.leigod.com': {{DIRECT_DNS}}
    '+.nn.com': {{DIRECT_DNS}}
    '+.uu.163.com': {{DIRECT_DNS}}
    '+.natfrp.com': {{DIRECT_DNS}}
    '+.sakurafrp.com': {{DIRECT_DNS}}
    '+.openfrp.net': {{DIRECT_DNS}}
    '+.of.gs': {{DIRECT_DNS}}
    '+.chmlfrp.net': {{DIRECT_DNS}}
    '+.hayfrp.com': {{DIRECT_DNS}}
    '+.mefrp.com': {{DIRECT_DNS}}
    '+.stellarfrp.top': {{DIRECT_DNS}}
    'rule-set:loyal-direct': {{DIRECT_DNS}}

{{SHARED_SNIFFER}}{{INTRANET_SNIFFER_SKIP}}{{MESH_SNIFFER_SKIP}}
YAML
TEMPLATE=${TEMPLATE%$'\n'}

IFS= read -r -d '' SAFE_TEMPLATE <<'YAML' || true
# 安全直连（由 setup-clash-ai.sh 生成）：不使用代理节点（例如离开校园网、热点关闭或不想耗代理流量时用），必须保持「规则」模式并开着 TUN。
# 高风控服务（AI 本体、海外 KYC、Google 全系、Copilot 接口）在 DNS 与连接两层直接 REJECT；普通必应搜索与验证码/Apple ID 正常直连。
# 注意：不要切到 Clash Verge 首页的「直连（Direct）」模式——Mihomo 的 Direct 模式会跳过所有规则，拦不住任何请求。

mode: rule
allow-lan: false
ipv6: {{IPV6_ENABLED}}
unified-delay: true
tcp-concurrent: true
profile:
  store-selected: true
  store-fake-ip: true

{{SAFE_PROXIES}}proxy-groups:
{{SAFE_GROUP}}  # 广告开关：PASS = 关闭（继续往下匹配），REJECT = 开启。
  - name: 广告拦截
    type: select
    proxies: {{AD_PROXIES}}
  # 误切全局时拒绝全部，直连模式仍会绕开规则。
  - name: GLOBAL
    type: select
    proxies: [REJECT]

rule-providers:
{{SHARED_CLAUDE_CORE}}
{{SAFE_SCOPE_PROVIDERS}}  loyal-private:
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

rules:
{{SAFE_BLOCK_RULES}}{{MESH_RULES}}{{INTRANET_RULES}}{{IPV6_GUARD_PRE_RULES}}  # 局域网、广告拦截与其余全部直连（含普通 cn.bing.com 搜索、Cloudflare 验证码、Apple ID 等；带内置 private 离线兜底）
  - RULE-SET,loyal-private,{{SAFE_TARGET}}
  - GEOSITE,private,{{SAFE_TARGET}}
  - RULE-SET,loyal-reject,广告拦截
{{IPV6_GUARD_SAFE_POST_RULES}}  - MATCH,{{SAFE_TARGET}}

dns:
  enable: true
  listen: 127.0.0.1:1053
  ipv6: {{DNS_IPV6}}
  enhanced-mode: fake-ip
  fake-ip-range: 198.18.0.1/16{{DNS_FAKE_IP_RANGE6}}
{{SHARED_FAKE_IP_FILTER}}{{INTRANET_FAKE_IP}}{{MESH_FAKE_IP}}
  default-nameserver: [223.5.5.5, 119.29.29.29]
  direct-nameserver: {{SAFE_DNS}}
  direct-nameserver-follow-policy: true
  nameserver: {{SAFE_DNS}}
  nameserver-policy:
{{SAFE_BLOCK_DNS}}{{INTRANET_DNS_POLICY}}{{MESH_DNS_POLICY}}    'rule-set:loyal-private': [{{SAFE_PRIVATE_DNS}}]
    'geosite:private': [{{SAFE_PRIVATE_DNS}}]

{{SHARED_SNIFFER}}{{INTRANET_SNIFFER_SKIP}}{{MESH_SNIFFER_SKIP}}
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
    AI_PARTS=()
    AI_CHAIN_ONLY=0
    if (( AI_KEYWORDS_SET )) && [[ $(lower "$(trim "$AI_KEYWORDS")") == chain-only ]]; then
        AI_CHAIN_ONLY=1
        say ''
        say '  AI 层：纯自建落地模式（chain-only），不纳入任何机场订阅节点，彻底跳过正则筛选。'
    else
        say ''
        say 'AI 层只放能用 AI 的节点。机场注明了哪些节点能用 AI（比如名字带 GPT，或只有某几个地区）时，输入关键词，多个用 | 隔开；直接回车 = 按支持 AI 的地区筛（也可填 chain-only 仅用独享链式落地）。'
        (( AI_KEYWORDS_SET )) && IFS=';' read -r -a kw_list <<< "$AI_KEYWORDS"
        for p in "${!CHOSEN[@]}"; do
            i=${CHOSEN[p]}
            while true; do
                if (( AI_KEYWORDS_SET )); then kw=$(trim "${kw_list[p]:-}"); else ask "订阅「${SUB_NAME[i]}」的 AI 节点关键词（区分大小写）" ''; kw=$REPLY_VAL; fi
                if [[ $(lower "$kw") == chain-only ]]; then
                    AI_CHAIN_ONLY=1
                    AI_PARTS=()
                    say '  AI 层：纯自建落地模式（chain-only），不纳入任何机场订阅节点，彻底跳过正则筛选。'
                    break 2
                fi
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
        (( AI_CHAIN_ONLY || any_ai )) || die 'AI 层一个节点都没有，请换关键词重新运行。'
    fi
}

without_adblock() {
    awk '
        /^  # .*广告拦截/ || /^  # 广告开关/ || /^  - RULE-SET,loyal-reject,/ { next }
        /^  - name: 广告拦截$/ || /^  loyal-reject:$/ { skip=1; next }
        skip && /^    / { next }
        { skip=0; print }
    '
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
    ad_proxies='[REJECT, PASS]'
    if [[ $DUAL_EXIT == split ]]; then
        printf -v split_proxy_items "  - name: 直连-默认\n    type: direct\n    interface-name: %s\n  - name: 直连-备用\n    type: direct\n    interface-name: %s\n" \
            "$(yq "$DEFAULT_IF")" "$(yq "$CLASH_IF")"
        printf -v split_group "  # 直连层：优先走默认出口，使用时每 120 秒检测，切换与恢复可能有延迟。\n  - name: 直连\n    type: fallback\n    lazy: true\n    proxies: [直连-默认, 直连-备用]\n    url: 'https://223.5.5.5/resolve?name=qq.com&type=A'\n    expected-status: 200\n    interval: 120\n"
        direct_target='直连'
        proxy_dns="['https://223.5.5.5/dns-query#直连-备用', 'https://1.12.12.12/dns-query#直连-备用']"
        direct_dns="['https://223.5.5.5/dns-query#直连', 'https://1.12.12.12/dns-query#直连']"
        private_dns="$(yq "${LAN_DNS}#直连-默认")"
    elif [[ $DUAL_EXIT == all ]]; then
        private_dns="$(yq "$LAN_DNS")"
    elif [[ -n $LAN_DNS ]]; then
        private_dns="$(yq "$LAN_DNS")"
    else
        private_dns="'system'"
    fi
    if [[ -n $split_proxy_items || -n $CHAIN_YAML_ITEMS ]]; then
        top_proxies="proxies:"$'\n'"${split_proxy_items}${CHAIN_YAML_ITEMS}"$'\n'
    fi
    if [[ -n $CHAIN_NAMES_QUOTED ]]; then
        local front_grp claude_grp
        printf -v front_grp "  # 链式前置入口：选一个高速机场节点给独享落地节点做中转（目标网站看到的仍是独享落地 IP；首项 REJECT 防漏）。\n  - name: 链式前置\n    type: select\n    proxies: [REJECT]\n    use: %s\n" "$use"
        if (( ENABLE_CLAUDE_GROUP )); then
            printf -v claude_grp "  # Claude 独占锁死组：仅允许走指定的链式独享落地节点或 REJECT，绝不回退到共享机场节点。\n  - name: Claude\n    type: select\n    proxies: [REJECT, %s]\n" "$CHAIN_NAMES_QUOTED"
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
        printf -v game_rules "  # 海外游戏防串流：加速器漏钩或忘开时拦下非国内/局域网的海外 MC / Hypixel 连接（保留 80/443 正常浏览官网论坛），防误走共享机场 IP 封号。\n  - AND,((DOMAIN-SUFFIX,hypixel.net),(NOT,((OR,((DST-PORT,80),(DST-PORT,443)))))),游戏防串流\n  - DST-PORT,25565,游戏防串流\n"
    fi
    local intranet_rules='' intranet_fake_ip='' intranet_dns_policy='' intranet_sniffer_skip=''
    if (( ${#INTRANET_LIST[@]} )); then
        local intranet_dns="'system'" d
        [[ -n $LAN_DNS ]] && intranet_dns="$(yq "${LAN_DNS}#DIRECT")"
        intranet_rules=$'  # setup-clash-ai: intranet-begin\n  # 企业 / 校园网内外网分离域名：走系统路由表 DIRECT（避免命中绑定单网卡的直连组）\n'
        intranet_fake_ip=$'\n    # setup-clash-ai: intranet-begin'
        intranet_dns_policy=$'    # setup-clash-ai: intranet-begin\n'
        intranet_sniffer_skip=$'\n    # setup-clash-ai: intranet-begin'
        for d in "${INTRANET_LIST[@]}"; do
            intranet_rules+="  - DOMAIN-SUFFIX,${d},DIRECT"$'\n'
            intranet_fake_ip+=$'\n'"    - '+.${d}'"
            intranet_dns_policy+="    '+.${d}': [${intranet_dns}]"$'\n'
            intranet_sniffer_skip+=$'\n'"    - '+.${d}'"
        done
        intranet_rules+=$'  # setup-clash-ai: intranet-end\n'
        intranet_fake_ip+=$'\n    # setup-clash-ai: intranet-end'
        intranet_dns_policy+=$'    # setup-clash-ai: intranet-end\n'
        intranet_sniffer_skip+=$'\n    # setup-clash-ai: intranet-end'
    fi
    build_mesh_blocks() {
        local d_target=$1 d_dns=$2
        MESH_RULES_OUT='' MESH_FAKE_IP_OUT='' MESH_DNS_POLICY_OUT='' MESH_SNIFFER_SKIP_OUT=''
        (( ${#MESH_VPN_LIST[@]} || ${#MESH_CIDR_LIST[@]} || ${#MESH_DOMAIN_LIST[@]} )) || return 0
        local -a m_cidrs=() m_procs=() m_doms=() m_sys_doms=()
        local m c d ex dup
        _add_uniq() {
            local val=$1; shift
            local x
            for x in "$@"; do [[ $x == "$val" ]] && return 1; done
            return 0
        }
        if (( ${#MESH_VPN_LIST[@]} )); then
            for m in "${MESH_VPN_LIST[@]}"; do
                case $m in
                    easytier)
                        _add_uniq '10.126.126.0/24' "${m_cidrs[@]}" && m_cidrs+=('10.126.126.0/24')
                        for d in easytier-core.exe easytier-cli.exe easytier-core easytier-cli; do
                            _add_uniq "$d" "${m_procs[@]}" && m_procs+=("$d")
                        done
                        for d in easytier.cn easytier.top; do
                            _add_uniq "$d" "${m_doms[@]}" && m_doms+=("$d")
                        done ;;
                    tailscale)
                        _add_uniq '100.64.0.0/10' "${m_cidrs[@]}" && m_cidrs+=('100.64.0.0/10')
                        _add_uniq 'ts.net' "${m_sys_doms[@]}" && m_sys_doms+=('ts.net') ;;
                    zerotier)
                        for d in zerotier-one_x64.exe zerotier-one; do
                            _add_uniq "$d" "${m_procs[@]}" && m_procs+=("$d")
                        done ;;
                esac
            done
        fi
        if (( ${#MESH_CIDR_LIST[@]} )); then
            for c in "${MESH_CIDR_LIST[@]}"; do
                _add_uniq "$c" "${m_cidrs[@]}" && m_cidrs+=("$c")
            done
        fi
        if (( ${#MESH_DOMAIN_LIST[@]} )); then
            for d in "${MESH_DOMAIN_LIST[@]}"; do
                _add_uniq "$d" "${m_doms[@]}" && m_doms+=("$d")
            done
        fi

        if (( ${#m_cidrs[@]} || ${#m_procs[@]} || ${#m_doms[@]} || ${#m_sys_doms[@]} )); then
            MESH_RULES_OUT=$'  # setup-clash-ai: mesh-begin\n  # 异地组网（Mesh VPN）：虚拟网段走系统路由表 DIRECT（避免命中绑定物理网卡的直连组），控制进程与公共打洞/中继域名直连\n'
            if (( ${#m_cidrs[@]} )); then
                for c in "${m_cidrs[@]}"; do MESH_RULES_OUT+="  - IP-CIDR,${c},DIRECT,no-resolve"$'\n'; done
            fi
            if (( ${#m_procs[@]} )); then
                for d in "${m_procs[@]}"; do MESH_RULES_OUT+="  - PROCESS-NAME,${d},${d_target}"$'\n'; done
            fi
            if (( ${#m_doms[@]} )); then
                for d in "${m_doms[@]}"; do MESH_RULES_OUT+="  - DOMAIN-SUFFIX,${d},${d_target}"$'\n'; done
            fi
            if (( ${#m_sys_doms[@]} )); then
                for d in "${m_sys_doms[@]}"; do MESH_RULES_OUT+="  - DOMAIN-SUFFIX,${d},DIRECT"$'\n'; done
            fi
            MESH_RULES_OUT+=$'  # setup-clash-ai: mesh-end\n'
        fi

        if (( ${#m_doms[@]} || ${#m_sys_doms[@]} )); then
            MESH_FAKE_IP_OUT=$'\n    # setup-clash-ai: mesh-begin'
            MESH_DNS_POLICY_OUT=$'    # setup-clash-ai: mesh-begin\n'
            MESH_SNIFFER_SKIP_OUT=$'\n    # setup-clash-ai: mesh-begin'
            if (( ${#m_doms[@]} )); then
                for d in "${m_doms[@]}"; do
                    MESH_FAKE_IP_OUT+=$'\n'"    - '+.${d}'"
                    MESH_DNS_POLICY_OUT+="    '+.${d}': ${d_dns}"$'\n'
                    MESH_SNIFFER_SKIP_OUT+=$'\n'"    - '+.${d}'"
                done
            fi
            if (( ${#m_sys_doms[@]} )); then
                for d in "${m_sys_doms[@]}"; do
                    MESH_FAKE_IP_OUT+=$'\n'"    - '+.${d}'"
                    MESH_DNS_POLICY_OUT+="    '+.${d}': ['system']"$'\n'
                    MESH_SNIFFER_SKIP_OUT+=$'\n'"    - '+.${d}'"
                done
            fi
            MESH_FAKE_IP_OUT+=$'\n    # setup-clash-ai: mesh-end'
            MESH_DNS_POLICY_OUT+=$'    # setup-clash-ai: mesh-end\n'
            MESH_SNIFFER_SKIP_OUT+=$'\n    # setup-clash-ai: mesh-end'
        fi
    }
    build_mesh_blocks "$direct_target" "$direct_dns"
    local comb_mesh_rules=$MESH_RULES_OUT comb_mesh_fake_ip=$MESH_FAKE_IP_OUT comb_mesh_dns_policy=$MESH_DNS_POLICY_OUT comb_mesh_sniffer=$MESH_SNIFFER_SKIP_OUT
    local ipv6_enabled='false' dns_ipv6='false' dns_fake_ip_range6='' ipv6_guard_pre_rules='' ipv6_guard_post_rules=''
    if [[ $IPV6_MODE == guard ]]; then
        ipv6_enabled='true'
        dns_ipv6='true'
        dns_fake_ip_range6=$'\n  fake-ip-range6: 2001:2::/64'
        ipv6_guard_pre_rules=$'  # setup-clash-ai: ipv6-guard-begin\n  # IPv6 防泄露守卫前置（ipv6-mode=guard）：放行回环/链路本地/ULA（RFC 4193 fc00::/7）/组播直连，并抢在 lancidr 之前阻断 NAT64（64:ff9b::/96）\n  - IP-CIDR6,::1/128,DIRECT,no-resolve\n  - IP-CIDR6,fe80::/10,DIRECT,no-resolve\n  - IP-CIDR6,fc00::/7,DIRECT,no-resolve\n  - IP-CIDR6,ff00::/8,DIRECT,no-resolve\n  - IP-CIDR6,64:ff9b::/96,REJECT,no-resolve\n  - IP-CIDR6,64:ff9b:1::/48,REJECT,no-resolve\n  # setup-clash-ai: ipv6-guard-end\n'
        ipv6_guard_post_rules=$'  # setup-clash-ai: ipv6-guard-begin\n  # IPv6 防泄露守卫兜底：国内 IPv6（loyal-cncidr）已放行直连，其余未命中代理/国内规则的裸公网 IPv6 一律 REJECT\n  - IP-CIDR6,::/0,REJECT,no-resolve\n  # setup-clash-ai: ipv6-guard-end\n'
    fi

    local ai_providers_block=''
    if (( AI_CHAIN_ONLY )); then
        [[ -n $CHAIN_NAMES_QUOTED ]] || die '--ai-keywords chain-only 需要配合链式独享落地节点（--chain-nodes）使用，否则 AI 组没有可用节点。'
    else
        ai_filter=$(yq "$(join_by '|' "${AI_PARTS[@]}")"); ai_exclude=$(yq "$BLOCK_AI")
        printf -v ai_providers_block '    use: %s\n    filter: %s\n    exclude-filter: %s\n' "$use" "$ai_filter" "$ai_exclude"
    fi
    expand_shared "$TEMPLATE"; PROFILE_TEXT=$REPLY_STR
    replace_tok "$PROFILE_TEXT" '{{IPV6_ENABLED}}' "$ipv6_enabled"; PROFILE_TEXT=$REPLY_STR
    replace_tok "$PROFILE_TEXT" '{{DNS_IPV6}}' "$dns_ipv6"; PROFILE_TEXT=$REPLY_STR
    replace_tok "$PROFILE_TEXT" '{{DNS_FAKE_IP_RANGE6}}' "$dns_fake_ip_range6"; PROFILE_TEXT=$REPLY_STR
    replace_tok "$PROFILE_TEXT" '{{TOP_PROXIES}}' "$top_proxies"; PROFILE_TEXT=$REPLY_STR
    replace_tok "$PROFILE_TEXT" '{{PROVIDERS}}' "$prov"; PROFILE_TEXT=$REPLY_STR
    replace_tok "$PROFILE_TEXT" '{{CHAIN_GROUPS}}' "$chain_groups"; PROFILE_TEXT=$REPLY_STR
    replace_tok "$PROFILE_TEXT" '{{AI_PROXIES}}' "$ai_proxies"; PROFILE_TEXT=$REPLY_STR
    replace_tok "$PROFILE_TEXT" '{{AI_PROVIDERS_BLOCK}}' "$ai_providers_block"; PROFILE_TEXT=$REPLY_STR
    replace_tok "$PROFILE_TEXT" '{{USE}}' "$use"; PROFILE_TEXT=$REPLY_STR
    replace_tok "$PROFILE_TEXT" '{{AD_PROXIES}}' "$ad_proxies"; PROFILE_TEXT=$REPLY_STR
    replace_tok "$PROFILE_TEXT" '{{GAME_GROUP}}' "$game_group"; PROFILE_TEXT=$REPLY_STR
    replace_tok "$PROFILE_TEXT" '{{SPLIT_GROUP}}' "$split_group"; PROFILE_TEXT=$REPLY_STR
    replace_tok "$PROFILE_TEXT" '{{CLAUDE_TARGET}}' "$claude_target"; PROFILE_TEXT=$REPLY_STR
    replace_tok "$PROFILE_TEXT" '{{DIRECT_TARGET}}' "$direct_target"; PROFILE_TEXT=$REPLY_STR
    replace_tok "$PROFILE_TEXT" '{{MESH_RULES}}' "$comb_mesh_rules"; PROFILE_TEXT=$REPLY_STR
    replace_tok "$PROFILE_TEXT" '{{IPV6_GUARD_PRE_RULES}}' "$ipv6_guard_pre_rules"; PROFILE_TEXT=$REPLY_STR
    replace_tok "$PROFILE_TEXT" '{{IPV6_GUARD_POST_RULES}}' "$ipv6_guard_post_rules"; PROFILE_TEXT=$REPLY_STR
    replace_tok "$PROFILE_TEXT" '{{GAME_RULES}}' "$game_rules"; PROFILE_TEXT=$REPLY_STR
    replace_tok "$PROFILE_TEXT" '{{INTRANET_RULES}}' "$intranet_rules"; PROFILE_TEXT=$REPLY_STR
    replace_tok "$PROFILE_TEXT" '{{INTRANET_FAKE_IP}}' "$intranet_fake_ip"; PROFILE_TEXT=$REPLY_STR
    replace_tok "$PROFILE_TEXT" '{{MESH_FAKE_IP}}' "$comb_mesh_fake_ip"; PROFILE_TEXT=$REPLY_STR
    replace_tok "$PROFILE_TEXT" '{{PROXY_DNS}}' "$proxy_dns"; PROFILE_TEXT=$REPLY_STR
    replace_tok "$PROFILE_TEXT" '{{DIRECT_DNS}}' "$direct_dns"; PROFILE_TEXT=$REPLY_STR
    replace_tok "$PROFILE_TEXT" '{{INTRANET_DNS_POLICY}}' "$intranet_dns_policy"; PROFILE_TEXT=$REPLY_STR
    replace_tok "$PROFILE_TEXT" '{{MESH_DNS_POLICY}}' "$comb_mesh_dns_policy"; PROFILE_TEXT=$REPLY_STR
    replace_tok "$PROFILE_TEXT" '{{PRIVATE_DNS}}' "$private_dns"; PROFILE_TEXT=$REPLY_STR
    replace_tok "$PROFILE_TEXT" '{{INTRANET_SNIFFER_SKIP}}' "$intranet_sniffer_skip"; PROFILE_TEXT=$REPLY_STR
    replace_tok "$PROFILE_TEXT" '{{MESH_SNIFFER_SKIP}}' "$comb_mesh_sniffer"; PROFILE_TEXT=$REPLY_STR

    # 生成「安全直连」配置（封死 AI / KYC / Google / Copilot，放行普通必应搜索与验证码/Apple ID，其余全部直连）
    local safe_proxies='' safe_group='' safe_target='DIRECT' safe_rule_proxy=''
    local safe_dns="['https://223.5.5.5/dns-query', 'https://1.12.12.12/dns-query']"
    local safe_private_dns="'system'"
    if [[ $DUAL_EXIT != no ]]; then
        printf -v safe_proxies "# 双出口下显式绑定两块网卡的直连出口：无论插着默认出口还是只连着 Clash 出口（例如离开校园网只用普通 Wi-Fi），「直连」组都会自动选能通的那块。\nproxies:\n  - name: 直连-默认\n    type: direct\n    interface-name: %s\n  - name: 直连-备用\n    type: direct\n    interface-name: %s\n\n" \
            "$(yq "$DEFAULT_IF")" "$(yq "$CLASH_IF")"
        printf -v safe_group "  - name: 直连\n    type: fallback\n    lazy: true\n    proxies: [直连-默认, 直连-备用]\n    url: 'https://223.5.5.5/resolve?name=qq.com&type=A'\n    expected-status: 200\n    interval: 120\n"
        safe_target='直连'
        safe_rule_proxy=$'\n    proxy: 直连'
        safe_dns="['https://223.5.5.5/dns-query#直连', 'https://1.12.12.12/dns-query#直连']"
        safe_private_dns="$(yq "${LAN_DNS}#直连-默认")"
    elif [[ -n $LAN_DNS ]]; then
        safe_private_dns="$(yq "$LAN_DNS")"
    fi
    local safe_scope_providers='' safe_block_rules='' safe_block_dns=''
    if [[ $SAFE_DIRECT_SCOPE == claude-only ]]; then
        IFS= read -r -d '' safe_block_rules <<'YAML' || true
  # setup-clash-ai safe-direct-scope: claude-only
  # 仅拒绝 Claude / Anthropic 本体、Persona KYC 与 Anthropic IP/ASN（含 TCP 与经 QUIC 嗅探识别的 UDP 443）；Google、其他 AI 与学术直连均放行。
  - RULE-SET,claude-core,REJECT
  - GEOSITE,anthropic,REJECT
  - IP-CIDR,160.79.104.0/21,REJECT,no-resolve
  - IP-CIDR6,2607:6bc0::/32,REJECT,no-resolve
  - IP-ASN,399358,REJECT,no-resolve
YAML
        IFS= read -r -d '' safe_block_dns <<'YAML' || true
    # 仅在 DNS 层拒绝 Claude / Anthropic 域名，其余域名走直连解析
    'rule-set:claude-core': 'rcode://refused'
    'geosite:anthropic': 'rcode://refused'
YAML
    else
        IFS= read -r -d '' safe_scope_providers <<'YAML' || true
{{SHARED_AI_CORE}}
{{SHARED_AI_EXCLUDE}}
  ai-list:
    type: http
    behavior: domain
    format: yaml
    url: 'https://cdn.jsdelivr.net/gh/MetaCubeX/meta-rules-dat@meta/geo/geosite/category-ai-!cn.yaml'
    path: ./ruleset/meta-ai-noncn.yaml
    interval: 86400{{SAFE_RULE_PROXY}}
YAML
        IFS= read -r -d '' safe_block_rules <<'YAML' || true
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
YAML
        IFS= read -r -d '' safe_block_dns <<'YAML' || true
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
YAML
    fi
    local ipv6_guard_safe_post_rules=''
    if [[ $IPV6_MODE == guard ]]; then
        printf -v ipv6_guard_safe_post_rules '  # setup-clash-ai: ipv6-guard-begin\n  # IPv6 防泄露守卫兜底：放行国内 IPv6（GEOIP,CN，避免微信等国内 CDN IPv6 字面量卡死），其余未白名单境外裸公网 IPv6 一律 REJECT\n  - GEOIP,CN,%s,no-resolve\n  - IP-CIDR6,::/0,REJECT,no-resolve\n  # setup-clash-ai: ipv6-guard-end\n' "$safe_target"
    fi
    build_mesh_blocks "$safe_target" "$safe_dns"
    replace_tok "$SAFE_TEMPLATE" '{{IPV6_ENABLED}}' "$ipv6_enabled"; SAFE_PROFILE_TEXT=$REPLY_STR
    replace_tok "$SAFE_PROFILE_TEXT" '{{DNS_IPV6}}' "$dns_ipv6"; SAFE_PROFILE_TEXT=$REPLY_STR
    replace_tok "$SAFE_PROFILE_TEXT" '{{DNS_FAKE_IP_RANGE6}}' "$dns_fake_ip_range6"; SAFE_PROFILE_TEXT=$REPLY_STR
    replace_tok "$SAFE_PROFILE_TEXT" '{{SAFE_SCOPE_PROVIDERS}}' "$safe_scope_providers"; SAFE_PROFILE_TEXT=$REPLY_STR
    replace_tok "$SAFE_PROFILE_TEXT" '{{SAFE_BLOCK_RULES}}' "$safe_block_rules"; SAFE_PROFILE_TEXT=$REPLY_STR
    replace_tok "$SAFE_PROFILE_TEXT" '{{SAFE_BLOCK_DNS}}' "$safe_block_dns"; SAFE_PROFILE_TEXT=$REPLY_STR
    expand_shared "$SAFE_PROFILE_TEXT"; SAFE_PROFILE_TEXT=$REPLY_STR
    replace_tok "$SAFE_PROFILE_TEXT" '{{SAFE_PROXIES}}' "$safe_proxies"; SAFE_PROFILE_TEXT=$REPLY_STR
    replace_tok "$SAFE_PROFILE_TEXT" '{{SAFE_GROUP}}' "$safe_group"; SAFE_PROFILE_TEXT=$REPLY_STR
    replace_tok "$SAFE_PROFILE_TEXT" '{{AD_PROXIES}}' "$ad_proxies"; SAFE_PROFILE_TEXT=$REPLY_STR
    replace_tok "$SAFE_PROFILE_TEXT" '{{SAFE_TARGET}}' "$safe_target"; SAFE_PROFILE_TEXT=$REPLY_STR
    replace_tok "$SAFE_PROFILE_TEXT" '{{SAFE_RULE_PROXY}}' "$safe_rule_proxy"; SAFE_PROFILE_TEXT=$REPLY_STR
    replace_tok "$SAFE_PROFILE_TEXT" '{{MESH_RULES}}' "$MESH_RULES_OUT"; SAFE_PROFILE_TEXT=$REPLY_STR
    replace_tok "$SAFE_PROFILE_TEXT" '{{IPV6_GUARD_PRE_RULES}}' "$ipv6_guard_pre_rules"; SAFE_PROFILE_TEXT=$REPLY_STR
    replace_tok "$SAFE_PROFILE_TEXT" '{{IPV6_GUARD_SAFE_POST_RULES}}' "$ipv6_guard_safe_post_rules"; SAFE_PROFILE_TEXT=$REPLY_STR
    replace_tok "$SAFE_PROFILE_TEXT" '{{INTRANET_RULES}}' "$intranet_rules"; SAFE_PROFILE_TEXT=$REPLY_STR
    replace_tok "$SAFE_PROFILE_TEXT" '{{INTRANET_FAKE_IP}}' "$intranet_fake_ip"; SAFE_PROFILE_TEXT=$REPLY_STR
    replace_tok "$SAFE_PROFILE_TEXT" '{{MESH_FAKE_IP}}' "$MESH_FAKE_IP_OUT"; SAFE_PROFILE_TEXT=$REPLY_STR
    replace_tok "$SAFE_PROFILE_TEXT" '{{SAFE_DNS}}' "$safe_dns"; SAFE_PROFILE_TEXT=$REPLY_STR
    replace_tok "$SAFE_PROFILE_TEXT" '{{INTRANET_DNS_POLICY}}' "$intranet_dns_policy"; SAFE_PROFILE_TEXT=$REPLY_STR
    replace_tok "$SAFE_PROFILE_TEXT" '{{MESH_DNS_POLICY}}' "$MESH_DNS_POLICY_OUT"; SAFE_PROFILE_TEXT=$REPLY_STR
    replace_tok "$SAFE_PROFILE_TEXT" '{{SAFE_PRIVATE_DNS}}' "$safe_private_dns"; SAFE_PROFILE_TEXT=$REPLY_STR
    replace_tok "$SAFE_PROFILE_TEXT" '{{INTRANET_SNIFFER_SKIP}}' "$intranet_sniffer_skip"; SAFE_PROFILE_TEXT=$REPLY_STR
    replace_tok "$SAFE_PROFILE_TEXT" '{{MESH_SNIFFER_SKIP}}' "$MESH_SNIFFER_SKIP_OUT"; SAFE_PROFILE_TEXT=$REPLY_STR

    if [[ $ADBLOCK != on ]]; then
        PROFILE_TEXT=$(without_adblock <<< "$PROFILE_TEXT") || die '移除广告规则失败。'
        SAFE_PROFILE_TEXT=$(without_adblock <<< "$SAFE_PROFILE_TEXT") || die '移除广告规则失败。'
    fi
    # 用内核检查生成的两份配置
    validate_profiles || exit 1
    (( DRY_RUN )) && exit 0
    return 0
}

validate_profiles() (
    local mihomo check safe_check='' out k
    mihomo=$(find_mihomo)
    check=$(mktemp "${TMPDIR:-/tmp}/combined-profile.XXXXXX") || die '建不了临时文件。'
    trap 'rm -f "$check" "$safe_check"' EXIT
    safe_check=$(mktemp "${TMPDIR:-/tmp}/safe-direct.XXXXXX") || die '建不了临时文件。'
    printf '%s\n' "$PROFILE_TEXT" > "$check" && printf '%s\n' "$SAFE_PROFILE_TEXT" > "$safe_check" || die '临时配置写入失败。'
    if [[ -n $mihomo ]]; then
        for k in "$check" "$safe_check"; do
            out=$("$mihomo" -t -d "$VERGE_DIR" -f "$k" 2>&1) &&
                [[ $out == *'test is successful'* ]] || die '内核检查未通过，未发布配置。'
        done
        say '内核检查通过（组合配置 + 安全直连）。' "$GREEN"
    else
        say '没找到 verge-mihomo，跳过内核检查（可用 --mihomo 指定内核路径）。' "$YELLOW"
    fi
    if (( DRY_RUN )); then
        if [[ -n $EXPORT_MOBILE ]]; then export_mobile "$EXPORT_MOBILE" "$check" || exit 1; fi
        say '演练结束，未写入 Clash 配置，退出时清理临时文件。' "$GREEN"
    fi
)

download_missing_rulesets() {
    mkdir -p "$VERGE_DIR/ruleset"
    local i dest url code tmp
    for i in "${!RULE_FILES[@]}"; do
        [[ $ADBLOCK != on && ${RULE_FILES[i]} == loyal-reject.yaml ]] && continue
        dest="$VERGE_DIR/ruleset/${RULE_FILES[i]}"
        [[ -s $dest ]] && continue
        say "  下载规则集 ${RULE_FILES[i]}…"
        for url in "${RULE_RAW[i]}" "${RULE_CDN[i]}"; do
            tmp=$(mktemp "$dest.tmp.XXXXXX") || die '无法创建规则集临时文件。'
            if code=$(curl -q -s -L --proto '=https' --connect-timeout 5 -m 25 -o "$tmp" -w '%{http_code}' "$url" 2>/dev/null) &&
               [[ $code == 200 && -s $tmp && ! -L $dest && ! -d $dest ]] && mv -f "$tmp" "$dest"; then
                break
            fi
            rm -f "$tmp"
        done
        if [[ -s $dest ]]; then say '    已下载'; else say '    没下到，Clash 启动后会自己经代理下载' "$YELLOW"; fi
    done
}

# Clash Verge 退出时会把内存里的 profiles 写回磁盘；若它启动时没读进 profiles.yaml，就会写成 items: null，
# 把订阅列表清空。退出前先留快照，退出后订阅条目变少就恢复，保证后续写入基于脚本刚读到的那份。
RE_ITEMS_EMPTY='^items:[[:space:]]*(\[\]|null|Null|NULL|~)?[[:space:]]*$'
profile_item_count() { local n; n=$(grep -c '^- uid:' "$1" 2>/dev/null) || true; printf '%s' "${n:-0}"; }
restore_profiles_after_quit() {
    local snap=$1 pf=$VERGE_DIR/profiles.yaml before after
    [[ -n $snap && -f $snap ]] || return 0
    before=$(profile_item_count "$snap")
    after=$(profile_item_count "$pf")
    if [[ ! -s $pf ]] || (( after < before )); then
        atomic_write "$pf" < "$snap" || { rm -f "$snap"; die '恢复 profiles.yaml 失败。'; }
        say "Clash Verge 退出时把 profiles.yaml 写成了不完整的内容（条目 ${before} → ${after}），已恢复退出前的版本。" "$YELLOW"
    fi
    rm -f "$snap"
}
wait_or_quit_clash() {
    [[ -z $CLASH_DIR ]] && clash_running || return 0
    local prequit_snap=''
    if [[ -f $VERGE_DIR/profiles.yaml ]]; then
        prequit_snap=$(mktemp "$VERGE_DIR/.profiles-prequit.XXXXXX") || die '无法为 profiles.yaml 建立退出前快照。什么都没改。'
        cat "$VERGE_DIR/profiles.yaml" > "$prequit_snap" || { rm -f "$prequit_snap"; die '无法为 profiles.yaml 建立退出前快照。什么都没改。'; }
    fi
    if (( RESTART_CLASH )); then
        say '正在退出 Clash Verge…'
        quit_clash || { rm -f "$prequit_snap"; die "退不出 Clash Verge：请从${TRAY_NAME}手动退出后重新运行。什么都没改。"; }
        REOPEN=1
    else
        while clash_running; do
            (( YES )) && { rm -f "$prequit_snap"; die "Clash Verge 还在运行：请先从${TRAY_NAME}退出它，或者加 --restart-clash 让脚本来退出。什么都没改。"; }
            ask "请从${TRAY_NAME}退出 Clash Verge 然后按回车（输入 q 回车 = 让脚本来退出，改完再帮你打开）" '' || { rm -f "$prequit_snap"; die "Clash Verge 还在运行：请先从${TRAY_NAME}退出它。什么都没改。"; }
            if [[ $(lower "$REPLY_VAL") == q ]]; then
                quit_clash || { rm -f "$prequit_snap"; die "退不出 Clash Verge：请从${TRAY_NAME}手动退出后重新运行。什么都没改。"; }
                REOPEN=1
            fi
        done
    fi
    restore_profiles_after_quit "$prequit_snap"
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
        if [[ $IPV6_MODE == guard ]]; then printf '# setup-clash-ai ipv6-mode: guard\n'; fi
        if [[ $DUAL_EXIT != no ]]; then printf '# 双出口的设置（--verify 读这一行，别改）\n# setup-clash-ai dual-exit: mode=%s; clash=%s; default=%s\n' "$DUAL_EXIT" "$CLASH_IF" "$DEFAULT_IF"; fi
        if [[ $DUAL_EXIT == all ]]; then printf '# 双出口 all：Clash 的所有出站都从这块网卡出去\ninterface-name: %s\n' "$CLASH_IF"; fi
    } | atomic_write "$merge_path" || die '写全局扩展覆写配置失败。'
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
        [[ $first == "$SAFE_DIRECT_MARKER（由 $SCRIPT_NAME 生成）"* && $existing_safe -lt 0 ]] && existing_safe=$i
    done
    load_lines "$VERGE_DIR/profiles.yaml"
    if (( existing >= 0 )); then
        uid=${SUB_UID[existing]} file=${SUB_FILE[existing]}
        cp "$VERGE_DIR/profiles/$file" "$backup/profiles/" || die '备份配置失败。'
        say "更新已有的组合配置（${file}）"
    else
        uid="L$(LC_ALL=C tr -dc 'A-Za-z0-9' < /dev/urandom | head -c 11)"
        file="$uid.yaml"
        local -a item=("- uid: $uid" '  type: local' "  name: $PROFILE_NAME" "  file: $file" "  desc: 由 ${SCRIPT_NAME} 生成" "  updated: $(date +%s)")
        items_at=-1
        for i in "${!FILE_LINES[@]}"; do
            [[ ${FILE_LINES[i]} =~ $RE_ITEMS_EMPTY ]] && FILE_LINES[i]='items:'
            [[ ${FILE_LINES[i]} == 'items:' ]] && { items_at=$i; break; }
        done
        if (( items_at < 0 )); then FILE_LINES+=('items:'); items_at=$(( ${#FILE_LINES[@]} - 1 )); fi
        insert_at=${#FILE_LINES[@]}
        for (( i = items_at + 1; i < ${#FILE_LINES[@]}; i++ )); do [[ ${FILE_LINES[i]} =~ ^[A-Za-z_]+: ]] && { insert_at=$i; break; }; done
        FILE_LINES=("${FILE_LINES[@]:0:insert_at}" "${item[@]}" "${FILE_LINES[@]:insert_at}")
        say "新建组合配置（${file}）"
    fi
    printf '%s\n' "$PROFILE_TEXT" | atomic_write "$VERGE_DIR/profiles/$file" || die '写组合配置失败。'

    if (( existing_safe >= 0 )); then
        safe_uid=${SUB_UID[existing_safe]} safe_file=${SUB_FILE[existing_safe]}
        cp "$VERGE_DIR/profiles/$safe_file" "$backup/profiles/" || die '备份配置失败。'
        say "更新已有的安全直连配置（${safe_file}）"
    else
        while true; do
            safe_uid="L$(LC_ALL=C tr -dc 'A-Za-z0-9' < /dev/urandom | head -c 11)"
            [[ $safe_uid != "$uid" ]] && break
        done
        safe_file="$safe_uid.yaml"
        local safe_desc='拒绝规则覆盖的 AI / KYC / Google 请求，其他流量直连（保持规则模式与 TUN 开启）'
    [[ $SAFE_DIRECT_SCOPE == claude-only ]] && safe_desc='仅拒绝 Claude / Anthropic / Persona 请求，其余流量直连（保持规则模式与 TUN 开启）'
    local -a safe_item=("- uid: $safe_uid" '  type: local' "  name: $SAFE_DIRECT_NAME" "  file: $safe_file" "  desc: $safe_desc" "  updated: $(date +%s)")
        items_at=-1
        for i in "${!FILE_LINES[@]}"; do
            [[ ${FILE_LINES[i]} =~ $RE_ITEMS_EMPTY ]] && FILE_LINES[i]='items:'
            [[ ${FILE_LINES[i]} == 'items:' ]] && { items_at=$i; break; }
        done
        if (( items_at < 0 )); then FILE_LINES+=('items:'); items_at=$(( ${#FILE_LINES[@]} - 1 )); fi
        insert_at=${#FILE_LINES[@]}
        for (( i = items_at + 1; i < ${#FILE_LINES[@]}; i++ )); do [[ ${FILE_LINES[i]} =~ ^[A-Za-z_]+: ]] && { insert_at=$i; break; }; done
        FILE_LINES=("${FILE_LINES[@]:0:insert_at}" "${safe_item[@]}" "${FILE_LINES[@]:insert_at}")
        say "新建安全直连配置（${safe_file}）"
    fi
    printf '%s\n' "$SAFE_PROFILE_TEXT" | atomic_write "$VERGE_DIR/profiles/$safe_file" || die '写安全直连配置失败。'

    cur=-1; for i in "${!FILE_LINES[@]}"; do [[ ${FILE_LINES[i]} == current:* ]] && { cur=$i; break; }; done
    if (( cur >= 0 )); then FILE_LINES[cur]="current: $uid"; else FILE_LINES=("current: $uid" "${FILE_LINES[@]}"); fi
    save_lines "$VERGE_DIR/profiles.yaml" || die '写 profiles.yaml 失败。'

    if [[ -n $EXPORT_MOBILE ]]; then export_mobile "$EXPORT_MOBILE" "$VERGE_DIR/profiles/$file" || exit 1; fi

    # 脚本替用户退出过 Clash Verge 的话，现在重新打开并等待内核加载组合配置
    if (( REOPEN )); then
        reopen_clash
        if clash_running; then
            say '  等 Clash Verge 加载组合配置…'
            local loaded=0
            for (( i = 0; i < 30; i++ )); do [[ -n $(group_now AI) ]] && { loaded=1; break; }; sleep 1; done
            if (( loaded )) && [[ $IPV6_MODE == guard && -z $CLASH_DIR ]]; then
                if api POST '/cache/fakeip/flush'; then
                    say '  已清空 Mihomo Fake-IP 缓存（避免旧网段残留）。'
                fi
            fi
        fi
    fi
}

preflight_and_dispatch() {
    if (( EUID == 0 )) && [[ -z $CLASH_DIR ]]; then
        die '请用普通用户运行，不要加 sudo：配置在你自己的用户目录里，需要管理员的步骤脚本会自己调用 sudo。'
    fi
    [[ -f $VERGE_DIR/profiles.yaml ]] || die "找不到 Clash Verge 的配置目录 ${VERGE_DIR}。请先安装 Clash Verge Rev 并至少打开一次。"
    # 自定义目录与系统设置隔离，避免测试目录意外改动宿主机。
    if [[ -n $CLASH_DIR ]]; then
        SKIP_SYSTEM=1
        [[ $VERGE_DIR == /* ]] || VERGE_DIR=$PWD/$VERGE_DIR
        if (( EUID == 0 )) && [[ ! -O $VERGE_DIR ]]; then die '请使用配置目录所属的普通用户运行。'; fi
    fi
    local path
    for path in "${VERGE_DIR%/}" "$VERGE_DIR"/{profiles,ruleset,profiles.yaml,config.yaml,verge.yaml,profiles/Merge.yaml,profiles/Script.js} "$VERGE_DIR"/ruleset/*.yaml; do
        [[ ! -L $path ]] || die '检测到配置或规则集符号链接，已停止。'
    done
    perl -MEncode -MJSON::PP -MMIME::Base64 -e 1 >/dev/null 2>&1 || die '需要安装 Perl、Encode、JSON::PP 与 MIME::Base64。'
    if [[ $CHAIN_NODES == - ]]; then
        CHAIN_NODES=''
        IFS= read -r -s CHAIN_NODES || [[ -n $CHAIN_NODES ]] || die '标准输入没有提供链式节点。'
        [[ -n $(trim "$CHAIN_NODES") ]] || die '标准输入没有提供链式节点。'
    fi
    read_subscriptions
    if (( VERIFY )); then verify; exit $?; fi
    if (( UPDATE_NODES )); then
        update_nodes || exit 1
        if [[ -n $EXPORT_MOBILE ]]; then export_mobile "$EXPORT_MOBILE" || exit 1; fi
        exit 0
    fi
    if [[ -n $AUTO_SYNC && $OS_KIND != linux ]]; then
        die '--auto-sync 目前仅支持 Linux（systemd --user）；macOS 请在更新订阅后手动运行 --update-nodes。'
    fi
    if [[ -n $AUTO_SYNC ]] && (( ! FULL_SETUP_SET )); then
        manage_auto_sync "$AUTO_SYNC"
        exit $?
    fi
    if [[ -n $EXPORT_MOBILE ]] && (( ! FULL_SETUP_SET )); then
        export_mobile "$EXPORT_MOBILE" || exit 1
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
    BACKUP_DIR=$(mktemp -d "$VERGE_DIR/setup-backup-$(date +%Y%m%d-%H%M%S).XXXXXX") || die '创建备份目录失败。'
    mkdir -p "$BACKUP_DIR/profiles" || die "建不了备份目录 ${BACKUP_DIR}，什么都没改。"
    for k in config.yaml verge.yaml profiles.yaml; do
        [[ -f $VERGE_DIR/$k ]] && { cp "$VERGE_DIR/$k" "$BACKUP_DIR/" || die "备份 $k 失败，什么都没改。"; }
    done
    [[ -f $VERGE_DIR/profiles/Merge.yaml ]] && { cp "$VERGE_DIR/profiles/Merge.yaml" "$BACKUP_DIR/profiles/" || die '备份 Merge.yaml 失败，什么都没改。'; }
}

print_finish_steps() {
    local tun_on=$1
    say ''
    say '=== 配置完成，接下来请手动做三件事 ===' "$GREEN"
    if [[ -n $(group_now AI) ]]; then say '  1. Clash Verge 已经在用「组合配置」。'
    elif clash_running; then say '  1. Clash Verge 在运行：到「订阅」页确认「组合配置」是当前配置（没有的话点一下它）。'
    else say '  1. 打开 Clash Verge（会自动启用「组合配置」）。'; fi
    if [[ $OS_KIND == linux ]] && command -v systemctl >/dev/null 2>&1 && systemctl is-active --quiet clash-verge-service 2>/dev/null && ! clash_running; then
        say '     检测到后台 clash-verge-service 服务仍在运行：无桌面会话（如 SSH）下只写入磁盘不会重载旧配置，请在桌面打开 Clash Verge 重新激活「组合配置」（或重启系统）。' "$YELLOW"
    fi
    say '  2. 马上到「代理」页，在 AI 组里选一个节点（AI 组默认是「拒绝」，不选的话 AI 与 Google 全系都连不上）。'
    if [[ -n $CHAIN_NAMES_QUOTED ]]; then
        say "     已配置链式代理：记得同时在「链式前置」组选一个高速机场中转节点$( (( ENABLE_CLAUDE_GROUP )) && printf '，并在「Claude」组确认选好独享落地节点' )。" "$CYAN"
    fi
    say '     「其他」组选日常代理节点即可（Google / Gemini 与 Cloudflare 验证码已归入 AI 组，「其他」组选低倍率或香港节点也不影响 AI）。'
    if (( tun_on )); then say '  3. 确认首页的「虚拟网卡模式」（TUN）开着（现在是开的）。'
    else say '  3. 回首页打开「虚拟网卡模式」（TUN；第一次会要求安装服务）。'; fi
    say '     不使用代理时，在「订阅」页点一下「安全直连」（保持「规则」模式与 TUN 开启，勿切首页的「直连」模式），它只拦截匹配拒绝规则的请求。'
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
ipv4_gw_of() { ip -4 route show default dev "$1" 2>/dev/null | awk '$1 == "default" && $2 == "via" && $3 ~ /^[0-9.]+$/ { print $3; exit }'; }
ipv4_subnet_of() { ip -4 route show proto kernel scope link dev "$1" 2>/dev/null | awk '$1 ~ /^[0-9.]+\/[0-9]+$/ { print $1; exit }'; }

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
    verify_local_state "$tun_if"
    # 检查 IPv6：off 模式下物理网卡不应有公网 IPv6 或默认路由；guard 模式下确认 TUN 接管公网 IPv6 且无未隔离的外部 IPv6 DNS
    v6='' v6rt=''
    for d in /sys/class/net/*; do
        n=${d##*/}
        [[ -e $d/device ]] && ip -6 -o addr show dev "$n" scope global 2>/dev/null | grep -q . && { v6=$n; break; }
    done
    if (( IPV6_GUARD_ACTIVE )); then
        local tun_v6_if='' tun_v6_tbl=0 v6dns=''
        tun_v6_if=$(ip -6 route get 2001:4860:4860::8888 2>/dev/null | awk '{for (i = 1; i < NF; i++) if ($i == "dev") { print $(i + 1); exit }}')
        if [[ -n $tun_if ]] && ip -6 route show table all dev "$tun_if" 2>/dev/null | grep -qE '^(default|::/1|8000::/1|2000::/3)\b'; then
            tun_v6_tbl=1
        fi
        if [[ -n $v6 ]]; then
            if [[ -n $tun_if ]] && { [[ $tun_v6_if == "$tun_if" ]] || (( tun_v6_tbl )); }; then
                mark 通过 'IPv6 守卫与 TUN 接管' "物理网卡 ${v6} 保留公网 IPv6，TUN（${tun_if}）已接管 IPv6 路由并启用 ::/0 REJECT 兜底"
            else
                mark 失败 'IPv6 守卫与 TUN 接管' "物理网卡 ${v6} 有公网 IPv6，但 TUN（${tun_if:-未检测到}）未接管 IPv6 路由（当前出口：${tun_v6_if:-无}）！请重载配置或重启 Clash Verge"
            fi
        else
            mark 通过 'IPv6 守卫状态' '当前物理网卡无公网 IPv6；已启用 IPv6 Guard 配置（接入带 IPv6 网络后请重载一次 Clash 让 TUN 接管 IPv6 路由）'
        fi
        if command -v nmcli >/dev/null 2>&1; then
            for d in /sys/class/net/*; do
                n=${d##*/}
                [[ -e $d/device ]] || continue
                v6dns=$(nmcli -g IP6.DNS device show "$n" 2>/dev/null | tr ' |' '\n\n' | grep ':' | grep -vE '^(::1|fdfe:dcba:9876:)' | head -1)
                [[ -n $v6dns ]] && break
            done
        fi
        if [[ -z $v6dns && -r /etc/resolv.conf ]]; then
            v6dns=$(awk '$1 == "nameserver" && $2 ~ /:/ { print $2 }' /etc/resolv.conf 2>/dev/null | grep -vE '^(::1|fdfe:dcba:9876:)' | head -1)
        fi
        if [[ $mode == split && -n $clash_if ]] && ip -6 -o addr show dev "$clash_if" scope global 2>/dev/null | grep -q .; then
            local clash_uuid='' clash_v6_tip=''
            if command -v nmcli >/dev/null 2>&1; then
                clash_uuid=$(nmcli -g GENERAL.CON-UUID device show "$clash_if" 2>/dev/null)
            fi
            if [[ $clash_uuid =~ ^[a-fA-F0-9-]{36}$ ]]; then
                clash_v6_tip="：sudo nmcli connection modify uuid ${clash_uuid} ipv6.method disabled && sudo nmcli device reapply ${clash_if}"
            else
                clash_v6_tip='（在 NetworkManager 将该连接设为 ipv6.method disabled）'
            fi
            mark 提醒 '双出口代理网卡 IPv6' "split 模式下纯代理副网卡 ${clash_if} 存在全局 IPv6 地址（含 ULA，可能污染系统 IPv6 选路与 DNS），建议关闭${clash_v6_tip}"
        fi
        if [[ -n $v6dns ]]; then
            if grep -Eq '^  strict-route:[[:space:]]*true([[:space:]]|$)' "$VERGE_DIR/config.yaml" 2>/dev/null; then
                mark 提醒 '系统 IPv6 DNS' "检测到外部 IPv6 DNS（${v6dns}）；建议在 NetworkManager 中设置 ipv6.ignore-auto-dns yes 避免绕过风险"
            else
                mark 失败 '系统 IPv6 DNS' "检测到外部 IPv6 DNS（${v6dns}）且未启用 strict-route，IPv6 DNS 可能绕过 TUN 泄露！请设置 ipv6.ignore-auto-dns yes"
            fi
        else
            mark 通过 '系统 IPv6 DNS' '未检出外部 IPv6 DNS 服务器'
        fi
    else
        v6rt=$(ip -6 route show default 2>/dev/null | awk '{for (i = 1; i < NF; i++) if ($i == "dev") { print $(i + 1); exit }}')
        [[ -n $tun_if && $v6rt == "$tun_if" ]] && v6rt=''
        if [[ -n $v6 ]]; then mark 失败 '没有绕过 Clash 的 IPv6' "$v6 有公网 IPv6，IPv6 流量可能绕过 Clash。关掉它（NetworkManager：nmcli connection modify 连接名 ipv6.method disabled），或改用 --ipv6-mode guard"
        elif [[ -n $v6rt ]]; then mark 失败 '没有绕过 Clash 的 IPv6' "存在经 $v6rt 出去的 IPv6 默认路由，可能绕过 Clash。请关掉 $v6rt 的 IPv6，或改用 --ipv6-mode guard"
        else mark 通过 '没有绕过 Clash 的 IPv6' '物理网卡上都没有公网 IPv6，且无 IPv6 默认路由'; fi
    fi
    if [[ -n $tun_if && $(cat "/proc/sys/net/ipv4/conf/$tun_if/rp_filter" 2>/dev/null) == 1 ]]; then
        mark 提醒 '反向路径校验' '若遇丢包，请检查 TUN 接口的严格反向路径校验，脚本不修改全局策略'
    fi
    if [[ -f /etc/NetworkManager/dispatcher.d/99-clash-ai-no-ipv6 || -f /etc/sysctl.d/99-clash-ai-rpfilter.conf ]]; then
        mark 提醒 '旧版系统设置' '发现旧版网络钩子或全局 rp_filter 配置，请按原备份核对'
    fi
    listen=$(ss -H -lun 2>/dev/null | awk '{print $4}' | grep -E ':1053$')
    if [[ -z $listen ]]; then mark 失败 'DNS 只监听本机' '未检测到预期监听端口，无法确认'
    elif ! grep -vqE '^127\.0\.0\.1:1053$' <<< "$listen"; then mark 通过 'DNS 只监听本机' '只有 127.0.0.1:1053'
    else mark 失败 'DNS 只监听本机' "$(tr '\n' ' ' <<< "$listen")"; fi
    verify_common_configs_and_env "$mode"
    if [[ -n $mode && -n $def_if && -n $clash_if ]]; then
        local mw mf
        mw=$(route_metric "$def_if"); mf=$(route_metric "$clash_if")
        if [[ -n $mw && -n $mf ]] && (( mw >= mf )); then
            mark 提醒 '双出口网卡跃点数顺序' "${def_if}（${mw}）不小于 ${clash_if}（${mf}），关 TUN 时可能走错出口，重新运行脚本可修复"
        fi
        if [[ $mode == split ]]; then
            local def_gw clash_gw def_sub clash_sub same_net='' clash_con=''
            def_gw=$(ipv4_gw_of "$def_if"); clash_gw=$(ipv4_gw_of "$clash_if")
            def_sub=$(ipv4_subnet_of "$def_if"); clash_sub=$(ipv4_subnet_of "$clash_if")
            if [[ -n $def_gw && -n $clash_gw && $def_gw == "$clash_gw" ]]; then
                same_net="网关 ${def_gw}"
            elif [[ -n $def_sub && -n $clash_sub && $def_sub == "$clash_sub" ]]; then
                same_net="网段 ${def_sub}"
            fi
            if [[ -n $same_net ]]; then
                if command -v nmcli >/dev/null 2>&1; then
                    clash_con=$(nmcli -g GENERAL.CONNECTION device show "$clash_if" 2>/dev/null)
                fi
                mark 失败 '双出口独立网络' "${def_if} 与 ${clash_if} 当前位于同一网络（${same_net}）！split 模式下代理副网卡可能自动连回了受限网络/同一 Wi-Fi${clash_con:+（当前：${clash_con}）}，导致外网节点无法连通。请将 ${clash_if} 切回独立代理出口（如手机热点）并关闭受限 Wi-Fi 的自动连接"
            elif [[ -n $def_gw && -n $clash_gw ]]; then
                mark 通过 '双出口独立网络' "${def_if}（网关 ${def_gw}）与 ${clash_if}（网关 ${clash_gw}）处于不同网络"
            fi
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
    verify_auto_sync_unit
    say ''
    say "本地检查通过 $VERIFY_OK 项，失败 $VERIFY_BAD 项。实际拦截、DNS 和出口路径尚未验证。" "$( (( VERIFY_BAD )) && echo "$RED" || echo "$GREEN")"
    (( VERIFY_BAD == 0 ))
}

NTP_DROPIN=/etc/systemd/timesyncd.conf.d/50-clash-ai.conf
NTP_SET=0

systemd_escape_path() {
    local p=$1
    [[ $p != *$'\n'* && $p != *$'\r'* ]] || die '路径包含换行符，无法写入 systemd 单元。'
    printf '%s' "${p//%/%%}"
}

systemd_quote_arg() {
    local s=$1
    [[ $s != *$'\n'* && $s != *$'\r'* ]] || die '参数包含换行符，无法写入 systemd 单元。'
    s=${s//\\/\\\\}
    s=${s//\"/\\\"}
    s=${s//%/%%}
    printf '"%s"' "$s"
}

find_combined_profile_sources() {
    AUTO_SYNC_SOURCES=()
    AUTO_SYNC_COMBINED_FILE=''
    read_subscriptions
    local i existing=-1 first prof_path src dup s
    for i in "${!SUB_UID[@]}"; do
        [[ ${SUB_TYPE[i]} == local && -n ${SUB_FILE[i]} && -f $VERGE_DIR/profiles/${SUB_FILE[i]} ]] || continue
        first=''; IFS= read -r first < "$VERGE_DIR/profiles/${SUB_FILE[i]}" || true
        first=${first#$'\xef\xbb\xbf'}
        if [[ $first == "$PROFILE_MARKER"* ]]; then existing=$i; break; fi
    done
    (( existing >= 0 )) || return 1
    AUTO_SYNC_COMBINED_FILE=${SUB_FILE[existing]}
    prof_path=$VERGE_DIR/profiles/$AUTO_SYNC_COMBINED_FILE
    while IFS= read -r src; do
        src=$(trim "${src%$'\r'}")
        [[ -n $src && $src != */* && $src != *\\* && $src != . && $src != .. ]] || continue
        [[ -f $VERGE_DIR/profiles/$src && ! -L $VERGE_DIR/profiles/$src ]] || continue
        dup=0
        for s in "${AUTO_SYNC_SOURCES[@]}"; do [[ $s == "$src" ]] && { dup=1; break; }; done
        (( dup )) || AUTO_SYNC_SOURCES+=("$src")
    done < <(sed -n 's/^    # setup-clash-ai source-file:[[:space:]]*//p' "$prof_path" 2>/dev/null)
    (( ${#AUTO_SYNC_SOURCES[@]} > 0 ))
}

verify_auto_sync_unit() {
    local unit_dir="${XDG_CONFIG_HOME:-$HOME/.config}/systemd/user"
    local path_unit="$unit_dir/clash-ai-auto-sync.path"
    local svc_unit="$unit_dir/clash-ai-auto-sync.service"
    [[ -f $path_unit || -f $svc_unit ]] || return 0
    if [[ ! -f $path_unit || ! -f $svc_unit ]]; then
        mark 提醒 '订阅自动同步（systemd）' '单元文件不完整，请运行 --auto-sync on 重新安装'
        return 0
    fi
    if ! find_combined_profile_sources; then
        mark 提醒 '订阅自动同步（systemd）' '未能从当前组合配置读取订阅源文件，请先完整运行一次脚本再执行 --auto-sync on'
        return 0
    fi
    local sf expected missing=0
    for sf in "${AUTO_SYNC_SOURCES[@]}"; do
        expected="PathChanged=$(systemd_escape_path "$VERGE_DIR/profiles/$sf")"
        grep -Fqx "$expected" "$path_unit" 2>/dev/null || missing=$(( missing + 1 ))
    done
    if (( missing > 0 )); then
        mark 提醒 '订阅自动同步（systemd）' "有 ${missing} 个订阅源文件未在监听列表中（可能重建或新增了订阅），请运行 --auto-sync on 刷新"
        return 0
    fi
    if [[ -z $CLASH_DIR ]] && command -v systemctl >/dev/null 2>&1 && systemctl --user show-environment >/dev/null 2>&1; then
        if systemctl --user is-active --quiet clash-ai-auto-sync.path 2>/dev/null; then
            mark 通过 '订阅自动同步（systemd）' "clash-ai-auto-sync.path 运行中，监听 ${#AUTO_SYNC_SOURCES[@]} 个订阅文件（仅同步节点、不重启 Clash）"
        else
            mark 提醒 '订阅自动同步（systemd）' '单元已安装但未启动，请运行 systemctl --user enable --now clash-ai-auto-sync.path'
        fi
    else
        mark 通过 '订阅自动同步（systemd）' "单元文件已就绪（监听 ${#AUTO_SYNC_SOURCES[@]} 个订阅文件，桌面登录后由 systemd --user 自动拉起）"
    fi
}

manage_auto_sync() {
    local action=$1
    local unit_dir="${XDG_CONFIG_HOME:-$HOME/.config}/systemd/user"
    local path_unit="$unit_dir/clash-ai-auto-sync.path"
    local svc_unit="$unit_dir/clash-ai-auto-sync.service"
    local wants_dir="$unit_dir/default.target.wants"
    local wants_link="$wants_dir/clash-ai-auto-sync.path"
    local script_dir="${XDG_DATA_HOME:-$HOME/.local/share}/clash-ai-guard"
    local local_script="$script_dir/setup-clash-ai.sh"

    case $action in
        on)
            find_combined_profile_sources || die '还没有生成过「组合配置」或未找到内联订阅源文件：请先完整运行一次脚本。'
            local self_src=$0 src_real='' dst_real=''
            if [[ $self_src != /* ]]; then self_src=$PWD/$self_src; fi
            if [[ -f $self_src && -r $self_src ]] && grep -q 'PROFILE_MARKER=' "$self_src" 2>/dev/null; then
                self_src=$(cd "$(dirname "$self_src")" && printf '%s/%s' "$(pwd -P)" "$(basename "$self_src")")
            else
                die '无法定位 setup-clash-ai.sh 源文件以安装本地副本：请先将脚本保存到本地文件后再运行 --auto-sync on。'
            fi
            [[ ! -L $script_dir && ! -L $local_script && ! -L $unit_dir && ! -L $path_unit && ! -L $svc_unit ]] ||
                die '检测到自动同步目标目录或单元文件为符号链接，已停止。'
            mkdir -p "$script_dir" "$unit_dir" || die '创建自动同步目录失败。'
            src_real=$(readlink -f "$self_src" 2>/dev/null || printf '%s' "$self_src")
            dst_real=$(readlink -f "$local_script" 2>/dev/null || printf '%s' "$local_script")
            if [[ $src_real != "$dst_real" ]]; then
                atomic_write "$local_script" < "$self_src" || die "复制本地脚本到 $local_script 失败。"
            fi
            chmod 700 "$local_script" || die "设置 $local_script 权限失败。"

            local sf path_lines='' exec_line
            for sf in "${AUTO_SYNC_SOURCES[@]}"; do
                path_lines="${path_lines}PathChanged=$(systemd_escape_path "$VERGE_DIR/profiles/$sf")"$'\n'
            done
            exec_line="/usr/bin/env bash $(systemd_quote_arg "$local_script") --from-auto-sync"
            [[ -n $CLASH_DIR ]] && exec_line="${exec_line} --clash-dir $(systemd_quote_arg "$VERGE_DIR")"
            [[ -n $MIHOMO ]] && exec_line="${exec_line} --mihomo $(systemd_quote_arg "$MIHOMO")"

            {
                printf '# 由 setup-clash-ai.sh --auto-sync on 生成：仅监听组合配置引用的原始订阅文件（绝不监听组合配置自身，杜绝循环触发）\n'
                printf '[Unit]\n'
                printf 'Description=Watch Clash Verge subscription files for clash-ai-guard auto-sync\n\n'
                printf '[Path]\n'
                printf '%s' "$path_lines"
                printf 'Unit=clash-ai-auto-sync.service\n\n'
                printf '[Install]\n'
                printf 'WantedBy=default.target\n'
            } | atomic_write "$path_unit" || die "写入 $path_unit 失败。"
            chmod 600 "$path_unit" 2>/dev/null || true

            {
                printf '# 由 setup-clash-ai.sh --auto-sync on 生成：机场订阅更新后自动运行 --update-nodes（无变更跳过、校验失败不改动、不重启 Clash）\n'
                printf '[Unit]\n'
                printf 'Description=Sync updated Clash Verge subscriptions into clash-ai-guard combined profile\n\n'
                printf '[Service]\n'
                printf 'Type=oneshot\n'
                printf 'Nice=10\n'
                printf 'ExecStart=%s\n' "$exec_line"
            } | atomic_write "$svc_unit" || die "写入 $svc_unit 失败。"
            chmod 600 "$svc_unit" 2>/dev/null || true

            if [[ -z $CLASH_DIR ]] && command -v systemctl >/dev/null 2>&1 && systemctl --user daemon-reload >/dev/null 2>&1; then
                if systemctl --user enable --now clash-ai-auto-sync.path >/dev/null 2>&1 &&
                   systemctl --user restart clash-ai-auto-sync.path >/dev/null 2>&1; then
                    say "已启用订阅自动同步（systemd --user）：监听 ${#AUTO_SYNC_SOURCES[@]} 个订阅文件 -> 自动同步到「组合配置」（本地副本：$local_script）。" "$GREEN"
                    say '  查看状态：systemctl --user status clash-ai-auto-sync.path；查看日志：journalctl --user -u clash-ai-auto-sync -n 20'
                else
                    [[ ! -L $wants_dir ]] && mkdir -p "$wants_dir" && ln -sf ../clash-ai-auto-sync.path "$wants_link"
                    say "已写入 systemd 用户单元，但未能即时启动；请手动执行：systemctl --user daemon-reload && systemctl --user enable --now clash-ai-auto-sync.path" "$YELLOW"
                fi
            else
                [[ ! -L $wants_dir ]] && mkdir -p "$wants_dir" && ln -sf ../clash-ai-auto-sync.path "$wants_link"
                if [[ -n $CLASH_DIR ]]; then
                    say "已按 --clash-dir 隔离模式写入 systemd 用户单元到 $unit_dir（未调用宿主 systemctl --user；监听 ${#AUTO_SYNC_SOURCES[@]} 个订阅文件）。" "$GREEN"
                else
                    say "已写入并预启用 systemd 用户单元（$path_unit，监听 ${#AUTO_SYNC_SOURCES[@]} 个订阅文件）；桌面登录或用户总线就绪后将自动生效，也可手动执行：systemctl --user daemon-reload && systemctl --user enable --now clash-ai-auto-sync.path" "$GREEN"
                fi
            fi
            return 0
            ;;
        off)
            if [[ -z $CLASH_DIR ]] && command -v systemctl >/dev/null 2>&1; then
                systemctl --user disable --now clash-ai-auto-sync.path clash-ai-auto-sync.service >/dev/null 2>&1 || true
            fi
            rm -f "$wants_link" "$path_unit" "$svc_unit" "$local_script"
            rmdir "$script_dir" 2>/dev/null || true
            if [[ -z $CLASH_DIR ]] && command -v systemctl >/dev/null 2>&1; then
                systemctl --user daemon-reload >/dev/null 2>&1 || true
            fi
            say '已停用并清理订阅自动同步（clash-ai-auto-sync.path / .service 及本地副本）。' "$GREEN"
            return 0
            ;;
        status)
            if [[ ! -f $path_unit || ! -f $svc_unit ]]; then
                say '订阅自动同步（systemd --user）：未安装。运行 --auto-sync on 即可开启。' "$YELLOW"
                return 1
            fi
            say '=== 订阅自动同步状态（systemd --user）===' "$CYAN"
            say "  监听单元：$path_unit"
            say "  服务单元：$svc_unit"
            say "  本地脚本：$local_script$( [[ -x $local_script ]] && echo '（存在且可执行）' || echo '（缺失或不可执行！）' )"
            local line
            while IFS= read -r line; do
                say "  监听文件：${line#PathChanged=}"
            done < <(grep '^PathChanged=' "$path_unit" 2>/dev/null || true)
            local ok_status=0
            if [[ ! -x $local_script ]]; then ok_status=1; fi
            if find_combined_profile_sources; then
                local sf expected
                for sf in "${AUTO_SYNC_SOURCES[@]}"; do
                    expected="PathChanged=$(systemd_escape_path "$VERGE_DIR/profiles/$sf")"
                    if ! grep -Fqx "$expected" "$path_unit" 2>/dev/null; then
                        say "  [警告] 组合配置引用的 ${sf} 不在监听列表中，请运行 --auto-sync on 刷新。" "$YELLOW"
                        ok_status=1
                    fi
                done
            fi
            if [[ -z $CLASH_DIR ]] && command -v systemctl >/dev/null 2>&1 && systemctl --user show-environment >/dev/null 2>&1; then
                local act ts
                act=$(systemctl --user is-active clash-ai-auto-sync.path 2>/dev/null || true)
                ts=$(systemctl --user show -p ExecMainStartTimestamp --value clash-ai-auto-sync.service 2>/dev/null || true)
                say "  运行状态：${act:-unknown}$( [[ -n $ts ]] && printf '（最近触发：%s）' "$ts" )"
                [[ $act == active ]] || ok_status=1
            else
                say "  运行状态：当前环境未连上 systemd --user 总线（预启用链接：$( [[ -L $wants_link ]] && echo 存在 || echo 无 )）"
            fi
            return "$ok_status"
            ;;
    esac
}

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
# 只修改当前默认出口或用户选定双出口的活动物理连接。按 UUID 记录原值。
configure_active_links() {
    local dev uuid method ignore_v6_dns metric wanted mw
    local -a devices=() changes=()
    if ! command -v nmcli >/dev/null 2>&1; then
        say '未找到 NetworkManager，跳过连接设置，请检查当前网络 IPv6 和路由优先级。' "$YELLOW"
        return
    fi
    if [[ $DUAL_EXIT == no ]]; then
        devices=("$(ip -4 route show default | awk 'NR==1 {for (i=1;i<NF;i++) if ($i=="dev") {print $(i+1); exit}}')")
    else
        devices=("$DEFAULT_IF" "$CLASH_IF")
    fi
    if [[ $DUAL_EXIT == split && -n $DEFAULT_IF && -n $CLASH_IF ]]; then
        local dg cg ds cs
        dg=$(ipv4_gw_of "$DEFAULT_IF"); cg=$(ipv4_gw_of "$CLASH_IF")
        ds=$(ipv4_subnet_of "$DEFAULT_IF"); cs=$(ipv4_subnet_of "$CLASH_IF")
        if { [[ -n $dg && -n $cg && $dg == "$cg" ]]; } || { [[ -n $ds && -n $cs && $ds == "$cs" ]]; }; then
            say "提醒：$DEFAULT_IF 与 $CLASH_IF 当前位于同一网络（网关 ${dg:-未知} / 网段 ${ds:-未知}），split 模式下请将 $CLASH_IF 切到独立代理出口（如手机热点）并关闭受限 Wi-Fi 的自动连接。" "$YELLOW"
        fi
    fi
    for dev in "${devices[@]}"; do
        if [[ -z $dev || ! -e /sys/class/net/$dev/device ]]; then
            say '未找到活动物理出口，跳过网络设置，请检查 IPv6。' "$YELLOW"
            continue
        fi
        uuid=$(nmcli -g GENERAL.CON-UUID device show "$dev" 2>/dev/null)
        if [[ ! $uuid =~ ^[a-fA-F0-9-]{36}$ ]]; then
            say "$dev 没有可确定的活动连接，跳过修改。" "$YELLOW"
            continue
        fi
        method=$(nmcli -g ipv6.method connection show uuid "$uuid" 2>/dev/null)
        ignore_v6_dns=$(nmcli -g ipv6.ignore-auto-dns connection show uuid "$uuid" 2>/dev/null)
        metric=$(nmcli -g ipv4.route-metric connection show uuid "$uuid" 2>/dev/null)
        if [[ -z $method || ! $metric =~ ^-?[0-9]+$ ]]; then
            say "$dev 无法备份完整原值，跳过修改。" "$YELLOW"
            continue
        fi
        wanted=$metric
        if [[ $DUAL_EXIT != no ]]; then
            mw=$(route_metric "$dev")
            if [[ $dev == "$CLASH_IF" ]]; then wanted=600
            elif [[ -n $mw ]] && (( mw >= 600 )); then wanted=100; fi
        fi
        changes=()
        if [[ $IPV6_MODE == guard ]]; then
            if [[ $DUAL_EXIT == split && $dev == "$CLASH_IF" ]]; then
                [[ $method == disabled ]] || changes+=(ipv6.method disabled)
            else
                if [[ $method == disabled ]]; then
                    say "$dev 当前连接的 ipv6.method 为 disabled（guard 模式保留不改动）；如需启用宿主机 IPv6，可运行：sudo nmcli connection modify uuid $uuid ipv6.method auto && sudo nmcli device reapply $dev" "$YELLOW"
                fi
                [[ $ignore_v6_dns == yes ]] || changes+=(ipv6.ignore-auto-dns yes)
            fi
        else
            [[ $method == disabled ]] || changes+=(ipv6.method disabled)
        fi
        [[ $metric == "$wanted" ]] || changes+=(ipv4.route-metric "$wanted")
        (( ${#changes[@]} )) || continue
        printf 'device=%s uuid=%s ipv6.method=%s ipv6.ignore-auto-dns=%s ipv4.route-metric=%s\n' "$dev" "$uuid" "$method" "${ignore_v6_dns:-no}" "$metric" >> "$BACKUP_DIR/system-state.txt" ||
            die '不能备份活动连接，停止修改网络。'
        if [[ $(nmcli -g GENERAL.CON-UUID device show "$dev") != "$uuid" ]] ||
           ! "${SUDO[@]}" nmcli connection modify uuid "$uuid" "${changes[@]}" ||
           [[ $(nmcli -g ipv4.route-metric connection show uuid "$uuid") != "$wanted" ]] ||
           { [[ $IPV6_MODE == guard && $DUAL_EXIT == split && $dev == "$CLASH_IF" ]] && [[ $(nmcli -g ipv6.method connection show uuid "$uuid") != disabled ]]; } ||
           { [[ $IPV6_MODE == guard ]] && ! [[ $DUAL_EXIT == split && $dev == "$CLASH_IF" ]] && [[ $(nmcli -g ipv6.ignore-auto-dns connection show uuid "$uuid") != yes ]]; } ||
           { [[ $IPV6_MODE != guard ]] && [[ $(nmcli -g ipv6.method connection show uuid "$uuid") != disabled ]]; }; then
            say "$dev 活动连接改变或写入无法确认，请核对备份。" "$YELLOW"
            continue
        fi
        if [[ $(nmcli -g GENERAL.CON-UUID device show "$dev") == "$uuid" ]] &&
           "${SUDO[@]}" nmcli device reapply "$dev" >/dev/null 2>&1; then
            if [[ $IPV6_MODE == guard && $DUAL_EXIT == split && $dev == "$CLASH_IF" ]]; then
                say "$dev 当前连接已更新（split + guard 模式已关闭纯代理副网卡 IPv6，IPv4 跃点数 $wanted）。"
            elif [[ $IPV6_MODE == guard ]]; then
                say "$dev 当前连接已更新（guard 模式保留 ipv6.method=${method}，已设 ipv6.ignore-auto-dns=yes，IPv4 跃点数 $wanted）。"
            else
                say "$dev 当前连接已更新，IPv6 设为 disabled，IPv4 跃点数 $wanted。"
            fi
        else
            say "$dev 连接档案已更新，重新连接后再验证。" "$YELLOW"
        fi
    done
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
        [[ $DEFAULT_IF =~ ^[a-zA-Z0-9_][a-zA-Z0-9_.-]*$ && $CLASH_IF =~ ^[a-zA-Z0-9_][a-zA-Z0-9_.-]*$ ]] || die '网卡名称包含无效字符。'
        [[ $DEFAULT_IF != "$CLASH_IF" ]] || die '默认出口和 Clash 出口不能是同一块网卡。'
        if [[ $DUAL_EXIT == all ]]; then lan_if=$CLASH_IF; else lan_if=$DEFAULT_IF; fi
        if [[ -z $LAN_DNS ]]; then
            found=$(detect_dns "$lan_if")
            if [[ -n $found ]]; then ask "局域网域名用的 DNS（从「$lan_if」读到的，回车确认）" "$found"
            else ask "没读到「$lan_if」的 DNS。运行 resolvectl dns 或 nmcli device show，把「$lan_if」的 DNS 填在这里" ''; fi
            LAN_DNS=$REPLY_VAL
        fi
        is_valid_ipv4 "$LAN_DNS" || die "局域网 DNS「$LAN_DNS」不是合法的 IPv4 地址。"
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
    if (( ${#INTRANET_LIST[@]} )); then
        say "  内网分离域名：$(join_by '、' "${INTRANET_LIST[@]}")（DNS：${LAN_DNS:-system}）"
    fi
    if (( ${#MESH_VPN_LIST[@]} || ${#MESH_CIDR_LIST[@]} || ${#MESH_DOMAIN_LIST[@]} )); then
        local -a mesh_parts=()
        (( ${#MESH_VPN_LIST[@]} )) && mesh_parts+=("预设 $(join_by '、' "${MESH_VPN_LIST[@]}")")
        (( ${#MESH_CIDR_LIST[@]} )) && mesh_parts+=("网段 $(join_by '、' "${MESH_CIDR_LIST[@]}")")
        (( ${#MESH_DOMAIN_LIST[@]} )) && mesh_parts+=("中继域 $(join_by '、' "${MESH_DOMAIN_LIST[@]}")")
        say "  异地组网兼容：$(join_by '；' "${mesh_parts[@]}")"
    fi
    if [[ $IPV6_MODE == guard ]]; then
        say '  IPv6 策略：guard（保留物理网卡 IPv6 供白名单进程直连，TUN 接管 ::/0，RFC 5180 Fake-IPv6 2001:2::/64 + 兜底 ::/0 REJECT）'
    fi
    if [[ $SAFE_DIRECT_SCOPE == claude-only ]]; then
        say '  安全直连范围：claude-only（仅拒绝 Claude / Anthropic / Persona，放行 Google 与其他直连）'
    fi
    if [[ $AUTO_SYNC == on ]]; then
        say '  订阅自动同步：开启（安装 systemd --user 路径监听，机场订阅更新后自动运行 --update-nodes）'
    elif [[ $AUTO_SYNC == off ]]; then
        say '  订阅自动同步：关闭（移除已有 clash-ai-auto-sync systemd --user 单元）'
    fi
    if (( SKIP_SYSTEM )); then say '  系统设置：按 --skip-system 不动'
    elif [[ $IPV6_MODE == guard ]]; then say '  系统设置：设时区与对时，保留活动连接 IPv6 并关闭其自动 IPv6 DNS（guard 模式由 TUN 兜底拦截），双出口调整跃点数'
    else say '  系统设置：设时区与对时，仅关闭当前默认出口或选中双出口活动档案的 IPv6，双出口调整跃点数'; fi
    if (( ! DRY_RUN && ! YES )); then
        say '  执行时需要先退出 Clash Verge；退出期间 TUN 会断开，所有流量（包括 AI）都会直连。' "$YELLOW"
        ask_choice '确认开始？y / n' n yes no
        [[ $REPLY_VAL == yes ]] || { say '已取消，什么都没改。'; exit 0; }
    fi

    # 生成两份配置并用内核检查（--dry-run 在此结束退出）
    build_and_validate_profiles
    check_tun_yaml_format
    SUDO=()
    if (( ! SKIP_SYSTEM && EUID != 0 )); then
        command -v sudo >/dev/null 2>&1 || die '改时区、对时和网络设置需要 sudo；只想改 Clash 就加 --skip-system。什么都没改。'
        say '改时区、对时与活动连接设置需要 root 权限，下面可能要你输入密码。'
        sudo -v || die '没拿到 sudo 权限，什么都没改。只想改 Clash 就加 --skip-system。'
        SUDO=(sudo)
    fi

    wait_or_quit_clash
    create_backup_dir
    download_missing_rulesets
    {
        echo "# 时区"; current_timezone
        echo "# rp_filter"; grep -H . /proc/sys/net/ipv4/conf/{all,default}/rp_filter 2>/dev/null
        echo "# 网卡地址"; ip -o addr show 2>/dev/null
        echo "# 路由"; ip route show 2>/dev/null; ip -6 route show 2>/dev/null
        if command -v nmcli >/dev/null 2>&1; then
            echo "# NetworkManager 正在用的连接"; nmcli -t -f NAME,DEVICE,TYPE connection show --active 2>/dev/null
        fi
    } > "$BACKUP_DIR/system-state.txt" 2>&1
    say "已备份到 $BACKUP_DIR" "$GREEN"

    if (( SKIP_SYSTEM )); then
        say '按 --skip-system 跳过时区、对时和网络设置' "$YELLOW"
    else
        set_timezone
        set_ntp
        configure_active_links
    fi

    load_lines "$VERGE_DIR/config.yaml"
    set_top_key mode rule
    set_top_key allow-lan false
    if [[ $IPV6_MODE == guard ]]; then set_top_key ipv6 true; else set_top_key ipv6 false; fi
    set_tun_key device Mihomo
    set_tun_key stack mixed
    set_tun_key auto-route true
    if (( GAME_ACCEL )); then set_tun_key strict-route false; else set_tun_key strict-route true; fi
    set_tun_list dns-hijack any:53 'tcp://any:53'
    if [[ $DUAL_EXIT == all ]]; then set_tun_key auto-detect-interface false; else set_tun_key auto-detect-interface true; fi
    save_lines "$VERGE_DIR/config.yaml" || die '写 config.yaml 失败。'

    write_verge_and_profiles "$BACKUP_DIR"

    if [[ $AUTO_SYNC == on ]]; then
        manage_auto_sync on
    elif [[ $AUTO_SYNC == off ]]; then
        manage_auto_sync off
    elif [[ -z $AUTO_SYNC && -f "${XDG_CONFIG_HOME:-$HOME/.config}/systemd/user/clash-ai-auto-sync.path" ]]; then
        manage_auto_sync on
    fi

    ip -o -4 addr show 2>/dev/null | grep -q ' 198\.18\.0\.1/' && tun_on=1
    print_finish_steps "$tun_on"
    say '  请按需核实浏览器 DNS 和 WebRTC 的出口。遇到 UDP 443 受限导致的延迟时，可测试关闭 HTTP/3。' "$YELLOW"
    say "  恢复原样：退出 Clash Verge，把 $BACKUP_DIR 里的文件拷回 $VERGE_DIR（原来的时区、rp_filter、IPv6 和网络状态记在同目录的 system-state.txt 里；按 UUID 用 nmcli connection modify uuid 连接UUID 恢复记录的原值）。"
    (( NTP_SET )) && say "  对时设置在 $NTP_DROPIN，删掉它再运行 sudo systemctl restart systemd-timesyncd 就恢复。"
    return 0
}

main
