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

{{BUILD:SH_TEMPLATES}}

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
