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
