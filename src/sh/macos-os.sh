# ───────────── macOS 网络服务、进程与系统设置 ─────────────
# 物理网卡：networksetup 列出的硬件端口里系统里真有的那些（不含雷雳网桥），NIC_DEV / NIC_PORT 是同下标的两个数组
list_nics() {
    NIC_DEV=() NIC_PORT=()
    local l d port=''
    while IFS= read -r l; do
        case $l in
            'Hardware Port: '*) port=${l#Hardware Port: } ;;
            'Device: '*)
                d=${l#Device: }
                [[ $d == bridge* ]] && continue
                ifconfig "$d" >/dev/null 2>&1 || continue
                NIC_DEV+=("$d") NIC_PORT+=("$port") ;;
        esac
    done < <(networksetup -listallhardwareports 2>/dev/null)
}
nic_status() { ifconfig "$1" 2>/dev/null | awk '$1 == "status:" { print $2; exit }'; }
# 网卡收发的字节数：第 7 列是收，第 10 列是发（物理网卡那一行有 MAC 地址，列数是齐的）
nic_bytes() { netstat -ibn -I "$1" 2>/dev/null | awk -v c="$2" '$3 ~ /^<Link/ { print $c; exit }'; }
# 网卡对应的网络服务名（「网络」设置里显示的名字，比如 Wi-Fi）
service_of() {
    networksetup -listnetworkserviceorder 2>/dev/null | awk -v d="$1" '
        /^\([0-9*]+\) / { s = $0; sub(/^\([0-9*]+\) /, "", s); sub(/^\*/, "", s) }
        index($0, "Device: " d ")") { print s; exit }'
}
route_if() { route -n get "$1" 2>/dev/null | awk '$1 == "interface:" { print $2; exit }'; }
service_ipv6_mode() { networksetup -getinfo "$1" 2>/dev/null | sed -n 's/^IPv6:[[:space:]]*//p' | head -1; }
# 列出所有物理网卡对应的已启用网络服务（PHYS_SERVICES）和其中还没关 IPv6 的服务（V6_SERVICES）
collect_ipv6_services() {
    PHYS_SERVICES=() V6_SERVICES=()
    local i s dup x m
    list_nics
    for i in "${!NIC_DEV[@]}"; do
        s=$(service_of "${NIC_DEV[i]}")
        [[ -n $s ]] || continue
        [[ $(networksetup -getnetworkserviceenabled "$s" 2>/dev/null) == Enabled ]] || continue
        dup=0; for x in "${PHYS_SERVICES[@]}"; do [[ $x == "$s" ]] && dup=1; done
        (( dup )) && continue
        PHYS_SERVICES+=("$s")
        m=$(service_ipv6_mode "$s")
        if [[ -n $m && $m != Off && $m != Link-local* ]]; then
            V6_SERVICES+=("$s")
        fi
    done
}
detect_dns() {
    local d
    d=$(ipconfig getoption "$1" domain_name_server 2>/dev/null)
    [[ -n $d ]] || d=$(ipconfig getoption "$1" router 2>/dev/null)
    printf '%s' "$d"
}

APP=''
find_app() {
    local p
    for p in "/Applications/Clash Verge.app" "$HOME/Applications/Clash Verge.app"; do [[ -d $p ]] && { printf '%s' "$p"; return 0; }; done
    p=$(ps -axo comm= 2>/dev/null | grep -m1 '/Contents/MacOS/clash-verge$')
    [[ -n $p ]] && printf '%s' "${p%/Contents/MacOS/*}"
}
clash_running() { pgrep -x clash-verge >/dev/null 2>&1; }
quit_clash() {
    local n
    APP=${APP:-$(find_app)}
    osascript -e 'quit app "Clash Verge"' >/dev/null 2>&1
    for (( n = 0; n < 20; n++ )); do clash_running || return 0; sleep 1; done
    pkill -x clash-verge >/dev/null 2>&1
    for (( n = 0; n < 10; n++ )); do clash_running || return 0; sleep 1; done
    return 1
}
REOPEN=0
reopen_clash() {
    local rc=$?
    if (( REOPEN )); then
        REOPEN=0
        APP=${APP:-$(find_app)}
        if [[ -n $APP ]] && open "$APP" >/dev/null 2>&1; then say '已重新打开 Clash Verge。' "$GREEN"
        else say '没能重新打开 Clash Verge，请手动打开它。' "$YELLOW"; fi
    fi
    return "$rc"
}
trap reopen_clash EXIT

find_mihomo() {
    local k app
    if [[ -n $MIHOMO ]]; then
        [[ -x $MIHOMO ]] || die "--mihomo 指定的「${MIHOMO}」不能执行。"
        printf '%s' "$MIHOMO"
        return 0
    fi
    app=${APP:-$(find_app)}
    for k in "$app/Contents/MacOS/verge-mihomo" "$(command -v verge-mihomo 2>/dev/null)"; do
        [[ -n $k && $k != /Contents/* && -x $k ]] && { printf '%s' "$k"; return 0; }
    done
}

nic_rx_bytes() { nic_bytes "$1" 7; }
nic_tx_bytes() { nic_bytes "$1" 10; }
nic_is_up() { [[ $(nic_status "$1") == active ]]; }

current_timezone() { readlink /etc/localtime 2>/dev/null | sed 's#.*/zoneinfo/##'; }
auto_timezone_on() { [[ $(defaults read /Library/Preferences/com.apple.timezone.auto Active 2>/dev/null) == 1 ]]; }
current_ntp() { awk '$1 == "server" { print $2; exit }' /etc/ntp.conf 2>/dev/null; }

verify() {
    VERIFY_OK=0 VERIFY_BAD=0
    local i tun_if mode='' clash_if='' def_if='' listen v6 v6svc v6rt v6dns
    tun_if=$(ifconfig 2>/dev/null | awk '/^[a-z]/ { i = $1; sub(/:$/, "", i) } /inet 198\.18\.0\.1 / { print i; exit }')
    read_dual_exit_merge
    mode=$DE_MODE clash_if=$DE_CLASH def_if=$DE_DEF
    if [[ -n $mode && -z $def_if ]]; then
        list_nics
        for i in "${!NIC_DEV[@]}"; do
            [[ ${NIC_DEV[i]} != "$clash_if" ]] && nic_is_up "${NIC_DEV[i]}" && { def_if=${NIC_DEV[i]}; break; }
        done
    fi
    verify_local_state "$tun_if"
    # 检查 IPv6：off 模式下物理网卡不应有公网 IPv6/默认路由/IPv6 DNS；guard 模式下确认 TUN 接管公网 IPv6 且无未隔离的外部 IPv6 DNS
    v6='' v6rt='' v6dns=''
    list_nics
    for i in "${!NIC_DEV[@]}"; do
        ifconfig "${NIC_DEV[i]}" 2>/dev/null | awk '$1 == "inet6" { print $2 }' | grep -qE '^[23]' && { v6=${NIC_DEV[i]}; break; }
    done
    v6rt=$(route -n get -inet6 2001:4860:4860::8888 2>/dev/null | awk '$1 == "interface:" { print $2; exit }')
    if (( IPV6_GUARD_ACTIVE )); then
        v6dns=$(scutil --dns 2>/dev/null | awk '/nameserver\[[0-9]+\] : [0-9a-fA-F]*:/ { print $3 }' | grep -vE '^(::1|fdfe:dcba:9876:)' | head -1)
        if [[ -n $v6 ]]; then
            if [[ $v6rt == utun* ]]; then
                mark 通过 'IPv6 守卫与 TUN 接管' "物理网卡 ${v6} 保留公网 IPv6，IPv6 默认路由已进入 ${v6rt} 并启用 ::/0 REJECT 兜底"
            else
                mark 失败 'IPv6 守卫与 TUN 接管' "物理网卡 ${v6} 有公网 IPv6，但 IPv6 默认路由未进入 TUN（当前出口：${v6rt:-无}）！请重载配置或重启 Clash Verge"
            fi
        else
            mark 通过 'IPv6 守卫状态' '当前物理网卡无公网 IPv6；已启用 IPv6 Guard 配置（接入带 IPv6 网络后请重载一次 Clash 让 TUN 接管 IPv6 路由）'
        fi
        if [[ $mode == split && -n $clash_if ]] && ifconfig "$clash_if" 2>/dev/null | awk '$1 == "inet6" { print $2 }' | grep -qE '^[23]'; then
            local clash_v6_svc
            clash_v6_svc=$(service_of "$clash_if")
            mark 提醒 '双出口代理网卡 IPv6' "split 模式下纯代理副网卡 ${clash_if} 存在公网 IPv6（可能污染系统 IPv6 选路与 DNS），建议关闭：sudo networksetup -setv6off '${clash_v6_svc:-网络服务名}'"
        fi
        if [[ -n $v6dns ]]; then
            if grep -Eq '^  strict-route:[[:space:]]*true([[:space:]]|$)' "$VERGE_DIR/config.yaml" 2>/dev/null; then
                mark 提醒 '系统 IPv6 DNS' "检测到外部 IPv6 DNS（${v6dns}）；请核实是否存在 DNS 泄露，必要时在路由器关闭 RDNSS/DHCPv6 DNS 或改用 --ipv6-mode off"
            else
                mark 失败 '系统 IPv6 DNS' "检测到外部 IPv6 DNS（${v6dns}）且未启用 strict-route，IPv6 DNS 可能绕过 TUN 泄露！"
            fi
        else
            mark 通过 '系统 IPv6 DNS' '未检出外部 IPv6 DNS 服务器'
        fi
    else
        [[ $v6rt == utun* ]] && v6rt=''
        v6dns=$(scutil --dns 2>/dev/null | awk '/nameserver\[[0-9]+\] : [0-9a-fA-F]*:/ { print $3 }' | grep -vE '^(::1|fe80:)' | head -1)
        if [[ -n $v6 ]]; then
            v6svc=$(service_of "$v6")
            mark 失败 '没有绕过 Clash 的 IPv6' "$v6 有公网 IPv6，流量会绕过 Clash 导致卡顿与真实地区泄露。关掉它：sudo networksetup -setv6off '${v6svc:-网络服务名}'，或改用 --ipv6-mode guard"
        elif [[ -n $v6rt ]]; then
            v6svc=$(service_of "$v6rt")
            mark 失败 '没有绕过 Clash 的 IPv6' "存在经 $v6rt 出去的 IPv6 默认路由，可能绕过 Clash。关掉它：sudo networksetup -setv6off '${v6svc:-网络服务名}'，或改用 --ipv6-mode guard"
        elif [[ -n $v6dns ]]; then
            mark 失败 '没有绕过 Clash 的 IPv6' "系统 DNS 里还有 IPv6 服务器（$v6dns），可能绕过 IPv4 TUN。请对当前网络服务执行：sudo networksetup -setv6off 'Wi-Fi'"
        else
            mark 通过 '没有绕过 Clash 的 IPv6' '无公网 IPv6、无 IPv6 默认路由、无 IPv6 DNS'
        fi
    fi
    listen=$(netstat -anv -p udp 2>/dev/null | awk '$4 ~ /[.:]1053$/ { print $4 }')
    if [[ -z $listen ]]; then mark 失败 'DNS 只监听本机' '未检测到预期监听端口，无法确认'
    elif ! grep -vqE '^127\.0\.0\.1[.:]1053$' <<< "$listen"; then mark 通过 'DNS 只监听本机' '只有 127.0.0.1:1053'
    else mark 失败 'DNS 只监听本机' "$(tr '\n' ' ' <<< "$listen")"; fi
    verify_common_configs_and_env "$mode"
    if [[ -n $mode && -n $def_if && -n $clash_if ]]; then
        local ord_res
        ord_res=$(networksetup -listnetworkserviceorder 2>/dev/null | awk -v d="$def_if" -v c="$clash_if" '
            index($0, "Device: " d ")") { dp = NR }
            index($0, "Device: " c ")") { cp = NR }
            END { if (dp > 0 && cp > 0 && dp >= cp) print "bad" }')
        if [[ $ord_res == bad ]]; then
            mark 提醒 '双出口网络服务顺序' "${def_if} 未排在 ${clash_if} 之前，关 TUN 时可能走错出口，重新运行脚本可修复"
        fi
        if [[ $mode == split ]]; then
            local def_gw clash_gw
            def_gw=$(netstat -rn -f inet 2>/dev/null | awk -v i="$def_if" '$1 == "default" && $4 == i && $2 ~ /^[0-9.]+$/ { print $2; exit }')
            clash_gw=$(netstat -rn -f inet 2>/dev/null | awk -v i="$clash_if" '$1 == "default" && $4 == i && $2 ~ /^[0-9.]+$/ { print $2; exit }')
            if [[ -n $def_gw && -n $clash_gw ]]; then
                if [[ $def_gw == "$clash_gw" ]]; then
                    mark 失败 '双出口独立网络' "${def_if} 与 ${clash_if} 当前位于同一网关（${def_gw}）！split 模式下代理副网卡可能连回了同一受限网络，请将其切回独立代理出口（如手机热点）并关闭受限 Wi-Fi 的自动连接"
                else
                    mark 通过 '双出口独立网络' "${def_if}（网关 ${def_gw}）与 ${clash_if}（网关 ${clash_gw}）处于不同网络"
                fi
            fi
        fi
    fi
    if scutil --proxy 2>/dev/null | awk '/HTTPEnable : 1|HTTPSEnable : 1|SOCKSEnable : 1/{f=1} END{exit !f}'; then
        mark 提醒 'macOS 系统代理残留' '系统网络设置里仍开着 HTTP/HTTPS/SOCKS 代理，纯 TUN 模式下建议关掉，防残留旧端口断网'
    fi
    check_chromium_browser Chrome "$HOME/Library/Application Support/Google/Chrome/Local State" chrome
    check_chromium_browser Edge "$HOME/Library/Application Support/Microsoft Edge/Local State" edge
    check_chromium_browser Brave "$HOME/Library/Application Support/BraveSoftware/Brave-Browser/Local State" brave
    check_gecko_browser Firefox "$HOME/Library/Application Support/Firefox/Profiles"
    check_gecko_browser 'Zen Browser' "$HOME/Library/Application Support/zen/Profiles"
    if auto_timezone_on; then
        mark 失败 '时区不会被自动改掉' "「根据位置自动设置时区」开着，现在是 $(current_timezone)。关掉它：sudo defaults write /Library/Preferences/com.apple.timezone.auto Active -bool false"
    else
        mark 通过 '时区不会被自动改掉' "现在是 $(current_timezone)，没开「根据位置自动设置时区」"
    fi
    say ''
    say "本地检查通过 $VERIFY_OK 项，失败 $VERIFY_BAD 项。实际拦截、DNS 和出口路径尚未验证。" "$( (( VERIFY_BAD )) && echo "$RED" || echo "$GREEN")"
    say '提示：若 Google 搜索仍显示真实城市，看页面底部来源小字：「根据你的设备」= 在「系统设置 → 隐私与安全性 → 定位服务」关掉浏览器的定位权限（防 Wi-Fi 周边定位）；用 Safari 时请关掉 iCloud 专用代理和 HTTP/3。' "$CYAN"
    (( VERIFY_BAD == 0 ))
}

set_timezone() {
    [[ $TIMEZONE == skip ]] && return 0
    if auto_timezone_on; then
        if "${SUDO[@]}" defaults write /Library/Preferences/com.apple.timezone.auto Active -bool false; then
            say '已关闭「根据位置自动设置时区」'
        else
            say '没关掉「根据位置自动设置时区」，请在「系统设置 → 通用 → 日期与时间」里手动关掉，不然时区会被改回去' "$YELLOW"
        fi
    fi
    [[ $(current_timezone) == "$TIMEZONE" ]] && { say "时区已经是 $TIMEZONE"; return 0; }
    "${SUDO[@]}" systemsetup -settimezone "$TIMEZONE" >/dev/null 2>&1 ||
        "${SUDO[@]}" ln -sf "/var/db/timezone/zoneinfo/$TIMEZONE" /etc/localtime
    if [[ $(current_timezone) == "$TIMEZONE" ]]; then say "时区已设为 $TIMEZONE"
    else say "时区没设好，可以之后手动运行 sudo systemsetup -settimezone $TIMEZONE" "$YELLOW"; fi
}
set_ntp() {
    if "${SUDO[@]}" systemsetup -setnetworktimeserver "$NTP_SERVER" >/dev/null 2>&1 &&
        "${SUDO[@]}" systemsetup -setusingnetworktime on >/dev/null 2>&1; then
        say "已开启自动对时（${NTP_SERVER}）"
    else
        say "自动对时没设好：在「系统设置 → 通用 → 日期与时间」里打开「自动设置时间和日期」，来源填 $NTP_SERVER" "$YELLOW"
    fi
}
disable_ipv6_services() {
    local s
    if (( ${#V6_SERVICES[@]} == 0 )); then
        say '物理网卡的 IPv6 已经关闭（或仅本地链接）'
        return 0
    fi
    for s in "${V6_SERVICES[@]}"; do
        if "${SUDO[@]}" networksetup -setv6off "$s" >/dev/null 2>&1; then
            say "已关闭「${s}」的 IPv6（防绕过 Clash 泄露与超时卡顿）"
        elif "${SUDO[@]}" networksetup -setv6linklocal "$s" >/dev/null 2>&1; then
            say "已将「${s}」的 IPv6 设为仅本地链接（防公网 IPv6 绕过 Clash）"
        else
            say "没关掉「${s}」的 IPv6，请手动运行：sudo networksetup -setv6off '${s}'" "$YELLOW"
        fi
    done
}
set_dual_exit_network() {
    local def_svc clash_svc s
    local -a order=()
    def_svc=$(service_of "$DEFAULT_IF"); clash_svc=$(service_of "$CLASH_IF")
    if [[ -z $def_svc || -z $clash_svc ]]; then
        say "没找到「${DEFAULT_IF}」或「${CLASH_IF}」对应的网络服务，双出口的网络设置要手动做：在「系统设置 → 网络」的服务顺序里把默认出口排第一、Clash 出口排最后。" "$YELLOW"
        return 0
    fi
    order=("$def_svc")
    while IFS= read -r s; do
        s=${s#\*}
        [[ -z $s || $s == "$def_svc" || $s == "$clash_svc" ]] || order+=("$s")
    done < <(networksetup -listallnetworkservices 2>/dev/null | tail -n +2)
    order+=("$clash_svc")
    if "${SUDO[@]}" networksetup -ordernetworkservices "${order[@]}"; then
        say "双出口：网络服务顺序改为 $(join_by ' > ' "${order[@]}")"
    else
        say "没改成网络服务顺序，请在「系统设置 → 网络 → 设定服务顺序」里把「${def_svc}」排第一、「${clash_svc}」排最后" "$YELLOW"
    fi
}

main() {
    local i k dual_text=否 tun_on=0
    local -a names=()
    preflight_and_dispatch
    select_subscriptions_and_ai

    # 3. 时区
    if [[ -z $TIMEZONE ]]; then
        say ''
        say "时区要和 AI 节点所在地一致（网站会看到系统时区；现在是 $(current_timezone)）："
        for i in "${!TZ_IDS[@]}"; do say "  $(( i + 1 )). ${TZ_LABELS[i]}"; done
        ask_index '选哪个？' "${#TZ_IDS[@]}" 1; TIMEZONE=${TZ_IDS[REPLY_VAL]}
    fi
    if [[ $TIMEZONE != skip && ( $TIMEZONE == *..* || ! -f /usr/share/zoneinfo/$TIMEZONE ) ]]; then
        die "没有这个时区：${TIMEZONE}（用 sudo systemsetup -listtimezones 查，或填 skip）"
    fi

    # 4–5. 广告拦截与双出口
    ask_adblock_and_dual_exit
    if [[ $DUAL_EXIT != no ]]; then
        local def_wired=0 def_wifi=0 kind def_role clash_role lan_if found
        list_nics
        if [[ -z $DEFAULT_IF || -z $CLASH_IF ]]; then
            (( ${#NIC_DEV[@]} >= 2 )) || die "双出口需要两块物理网卡，这台电脑只找到 ${#NIC_DEV[@]} 块。"
            say '物理网卡：'
            for i in "${!NIC_DEV[@]}"; do
                if [[ ${NIC_PORT[i]} == Wi-Fi* ]]; then kind=无线; (( def_wifi )) || def_wifi=$(( i + 1 ))
                else kind=有线; (( def_wired )) || def_wired=$(( i + 1 )); fi
                say "  $(( i + 1 )). ${NIC_DEV[i]}（${NIC_PORT[i]}，${kind}，$(nic_status "${NIC_DEV[i]}")）"
            done
            (( def_wired )) || def_wired=1; (( def_wifi )) || def_wifi=2
            (( def_wifi != def_wired )) || def_wifi=$(( def_wired == 1 ? 2 : 1 ))
            if [[ $DUAL_EXIT == all ]]; then def_role='关 TUN 时一切走它' clash_role='开 TUN 时一切走它'
            else def_role='直连流量和关 TUN 时都走它' clash_role='代理流量（所有节点）走它'; fi
            [[ -n $DEFAULT_IF ]] || { ask_index "哪块网卡做「默认出口」（${def_role}）？" "${#NIC_DEV[@]}" "$def_wired"; DEFAULT_IF=${NIC_DEV[REPLY_VAL]}; }
            [[ -n $CLASH_IF ]] || { ask_index "哪块网卡做「Clash 出口」（${clash_role}）？" "${#NIC_DEV[@]}" "$def_wifi"; CLASH_IF=${NIC_DEV[REPLY_VAL]}; }
        fi
        ifconfig "$DEFAULT_IF" >/dev/null 2>&1 && ifconfig "$CLASH_IF" >/dev/null 2>&1 || die "找不到网卡「${DEFAULT_IF}」或「${CLASH_IF}」。"
        [[ $DEFAULT_IF =~ ^[a-zA-Z0-9_][a-zA-Z0-9_.-]*$ && $CLASH_IF =~ ^[a-zA-Z0-9_][a-zA-Z0-9_.-]*$ ]] || die '网卡名称包含无效字符。'
        [[ $DEFAULT_IF != "$CLASH_IF" ]] || die '默认出口和 Clash 出口不能是同一块网卡。'
        if [[ $DUAL_EXIT == all ]]; then lan_if=$CLASH_IF; else lan_if=$DEFAULT_IF; fi
        if [[ -z $LAN_DNS ]]; then
            found=$(detect_dns "$lan_if")
            if [[ -n $found ]]; then ask "局域网域名用的 DNS（从「${lan_if}」读到的，回车确认）" "$found"
            else ask "没读到「${lan_if}」的 DNS。运行 ipconfig getpacket ${lan_if}，把 domain_name_server 那一项填在这里" ''; fi
            LAN_DNS=$REPLY_VAL
        fi
        is_valid_ipv4 "$LAN_DNS" || die "局域网 DNS「${LAN_DNS}」不是合法的 IPv4 地址。"
    fi

    # 6. 链式代理与独立 Claude 组
    ask_and_resolve_chain_nodes

    # 系统设置里哪些要改：和现在一样的不动，一样都不用改就不要管理员密码
    local need_tz=0 need_ntp=0 need_v6=0 cur_ntp
    cur_ntp=$(current_ntp)
    collect_ipv6_services
    if (( ! SKIP_SYSTEM )); then
        [[ $TIMEZONE != skip ]] && { [[ $(current_timezone) != "$TIMEZONE" ]] || auto_timezone_on; } && need_tz=1
        [[ $cur_ntp != "$NTP_SERVER" ]] && need_ntp=1
        [[ $IPV6_MODE == off ]] && (( ${#V6_SERVICES[@]} )) && need_v6=1
    fi

    # 汇总
    for i in "${CHOSEN[@]}"; do names+=("${SUB_NAME[i]}"); done
    say ''
    say '=== 将要做的事 ===' "$CYAN"
    say "  订阅：$(join_by '、' "${names[@]}")"
    [[ $DUAL_EXIT == all ]] && dual_text="all（开 TUN 时一切走 ${CLASH_IF}，关 TUN 走 ${DEFAULT_IF}；局域网 DNS ${LAN_DNS}）"
    [[ $DUAL_EXIT == split ]] && dual_text="split（直连走 ${DEFAULT_IF}，代理走 ${CLASH_IF}；局域网 DNS ${LAN_DNS}）"
    say "  时区：${TIMEZONE}；广告拦截默认：${ADBLOCK}；双出口：$dual_text"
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
    if (( SKIP_SYSTEM )); then say '  系统设置：按 --skip-system 不动'
    else
        local -a sys_text=()
        (( need_tz )) && sys_text+=("时区（现在 $(current_timezone)$(auto_timezone_on && echo '，开着自动设置时区')）")
        (( need_ntp )) && sys_text+=("对时服务器（现在 ${cur_ntp:-没设}，改成 ${NTP_SERVER}）")
        (( need_v6 )) && sys_text+=("关闭物理网卡 IPv6（$(join_by '、' "${V6_SERVICES[@]}")）")
        [[ $DUAL_EXIT != no ]] && sys_text+=('双出口网络服务顺序')
        if (( ${#sys_text[@]} )); then say "  系统设置要改：$(join_by '、' "${sys_text[@]}")"; else say '  系统设置：时区、对时和 IPv6 都已经是要的设置，不用改'; fi
    fi
    if (( ! DRY_RUN && ! YES )); then
        say '  执行时需要先退出 Clash Verge；退出期间 TUN 会断开，所有流量（包括 AI）都会直连。' "$YELLOW"
        ask_choice '确认开始？y / n' n yes no
        [[ $REPLY_VAL == yes ]] || { say '已取消，什么都没改。'; exit 0; }
    fi

    APP=$(find_app)
    build_and_validate_profiles
    check_tun_yaml_format
    SUDO=()
    if (( need_tz || need_ntp || need_v6 )) || [[ $DUAL_EXIT != no && $SKIP_SYSTEM == 0 ]]; then
        if (( EUID != 0 )); then
            say '改时区、对时、关闭物理网卡 IPv6（或双出口网络顺序）需要管理员权限，下面可能要你输入开机密码。'
            sudo -v || die '没拿到管理员权限，什么都没改。只想改 Clash 就加 --skip-system。'
            SUDO=(sudo)
        fi
    fi

    wait_or_quit_clash
    create_backup_dir
    download_missing_rulesets
    {
        echo "# 时区"; current_timezone
        echo "# 根据位置自动设置时区（1 = 开）"; defaults read /Library/Preferences/com.apple.timezone.auto Active 2>/dev/null
        echo "# /etc/ntp.conf"; cat /etc/ntp.conf 2>/dev/null
        echo "# 网络服务顺序"; networksetup -listnetworkserviceorder 2>/dev/null
        for k in "${PHYS_SERVICES[@]}"; do
            echo "# 网络服务「${k}」"; networksetup -getinfo "$k" 2>/dev/null
        done
        echo "# 网卡地址"; ifconfig 2>/dev/null
        echo "# 路由"; netstat -rn 2>/dev/null
    } > "$BACKUP_DIR/system-state.txt" 2>&1
    say "已备份到 $BACKUP_DIR" "$GREEN"

    if (( SKIP_SYSTEM )); then
        say '按 --skip-system 跳过时区、对时和网络设置' "$YELLOW"
    else
        if (( need_tz )); then set_timezone; elif [[ $TIMEZONE != skip ]]; then say "时区已经是 $TIMEZONE"; fi
        if (( need_ntp )); then set_ntp; else say "对时服务器已经是 $NTP_SERVER"; fi
        if [[ $IPV6_MODE == guard ]]; then
            local svc_m clash_svc_guard=''
            local -a off_svcs=()
            if [[ $DUAL_EXIT == split && -n $CLASH_IF ]]; then
                clash_svc_guard=$(service_of "$CLASH_IF")
                if [[ -n $clash_svc_guard ]]; then
                    svc_m=$(service_ipv6_mode "$clash_svc_guard")
                    if [[ $svc_m != Off && $svc_m != Link-local* ]]; then
                        "${SUDO[@]}" networksetup -setv6off "$clash_svc_guard" >/dev/null 2>&1 &&
                            say "双出口 split（guard 模式）：已关闭纯代理副网卡「${clash_svc_guard}」的 IPv6（防止热点 IPv6 污染直连路径）" ||
                            say "没关掉「${clash_svc_guard}」的 IPv6，请手动运行：sudo networksetup -setv6off '${clash_svc_guard}'" "$YELLOW"
                    fi
                fi
            fi
            for k in "${PHYS_SERVICES[@]}"; do
                [[ -n $clash_svc_guard && $k == "$clash_svc_guard" ]] && continue
                svc_m=$(service_ipv6_mode "$k")
                [[ $svc_m == Off || $svc_m == Link-local* ]] && off_svcs+=("$k")
            done
            if (( ${#off_svcs[@]} )); then
                say "物理网卡 IPv6（guard 模式）：保留不关闭。检测到「$(join_by '、' "${off_svcs[@]}")」当前未开启 IPv6，如需启用请运行：sudo networksetup -setv6automatic '${off_svcs[0]}'" "$YELLOW"
            else
                say '物理网卡 IPv6（guard 模式）：主网卡保留启用状态（国内 IPv6 直连，境外/NAT64 IPv6 由 TUN 拦截）'
            fi
        else
            disable_ipv6_services
        fi
        if [[ $DUAL_EXIT != no ]]; then set_dual_exit_network; fi
    fi

    load_lines "$VERGE_DIR/config.yaml"
    set_top_key mode rule
    set_top_key allow-lan false
    if [[ $IPV6_MODE == guard ]]; then set_top_key ipv6 true; else set_top_key ipv6 false; fi
    set_tun_key stack mixed
    set_tun_key auto-route true
    if (( GAME_ACCEL )); then set_tun_key strict-route false; else set_tun_key strict-route true; fi
    set_tun_list dns-hijack any:53 'tcp://any:53'
    if [[ $DUAL_EXIT == all ]]; then set_tun_key auto-detect-interface false; else set_tun_key auto-detect-interface true; fi
    save_lines "$VERGE_DIR/config.yaml" || die '写 config.yaml 失败。'

    write_verge_and_profiles "$BACKUP_DIR"

    ifconfig 2>/dev/null | grep -q 'inet 198\.18\.0\.1 ' && tun_on=1
    print_finish_steps "$tun_on"
    say '  请按需核实浏览器 DNS 和 WebRTC 的出口。遇到 UDP 443 受限导致的延迟时，可测试关闭 HTTP/3。' "$YELLOW"
    say "  恢复原样：退出 Clash Verge，把 $BACKUP_DIR 里的文件拷回 ${VERGE_DIR}（原来的时区、对时、IPv6 和网络服务顺序记在同目录的 system-state.txt 里；恢复 IPv6 用 sudo networksetup -setv6automatic '网络服务名'）。"
    return 0
}

main
