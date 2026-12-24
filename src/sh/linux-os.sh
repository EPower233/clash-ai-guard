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
