#!/bin/bash
# setup-clash-ai-macos.sh —— macOS 版一键配置（Windows 版是 Setup-ClashAI.ps1，Linux 版是 setup-clash-ai.sh）：生成分流配置，按需调整系统网络设置。
#
# 前提：已安装 Clash Verge Rev，至少打开过一次，并在「订阅」页导入了至少一个订阅。需要 Perl。
# 用法（用普通用户运行，不要加 sudo；需要管理员的步骤脚本会自己调用 sudo）。系统自带的 bash 3.2 就能跑：
#   bash setup-clash-ai-macos.sh                交互式配置：启动时逐项选择
#   bash setup-clash-ai-macos.sh --update-nodes Clash Verge 更新订阅后，原地刷新「组合配置」里的内联节点（不需要 sudo）
#   bash setup-clash-ai-macos.sh --export-mobile ./mobile 从已有「组合配置」导出手机端 Clash Mi 与 Shadowrocket 配置（不需要 sudo）
#   bash setup-clash-ai-macos.sh --dry-run      预览配置和候选节点，不安装配置。与 --update-nodes 互斥。若另加 --export-mobile 仍会导出文件
#   bash setup-clash-ai-macos.sh --verify       默认离线检查本机状态，不实测 AI 出口或拦截效果
# 每个选项也可以用参数直接给出，给了就不再问，例如：
#   bash setup-clash-ai-macos.sh --subscriptions all --ai-keywords ';GPT' --timezone Asia/Singapore --adblock off --dual-exit no --yes
# 其他参数：
#   --ai-keywords 规则/chain-only 按订阅指定 AI 层正则（分号隔开）；传 chain-only 则彻底不纳机场节点、跳过正则筛选，仅用链式独享落地
#   --chain-nodes 文件/链接/keep/none/-  建议用私密文件或 - 从标准输入读一行。已有链默认保留，清除才传 none
#   --claude-group auto|on|off    默认 auto 在有链式节点时建立「Claude」组，首项 REJECT
#   --export-mobile 目录          导出手机端配置（ClashMi-Mobile.yaml 与 Shadowrocket-AI.conf）到指定目录
#   --dual-exit no|all|split      双出口（见下），配合 --default-if 网卡 --clash-if 网卡 --lan-dns 地址（网卡写 en0 这样的设备名）
#   --intranet-domains 域名列表   企业 / 校园网内外网分离域名（多个用逗号隔开，如 example.edu.cn）；联动直连、fake-ip-filter、sniffer 与内网 DNS（可单网卡配合 --lan-dns）
#   --mesh-vpn 列表               异地组网兼容（easytier / tailscale / zerotier，逗号隔开或 all）；可配合 --mesh-cidrs 网段 与 --mesh-domains 自建中继域名
#   --ipv6-mode off|guard         IPv6 策略：off（默认，关闭物理网卡 IPv6）或 guard（保留物理网卡 IPv6 供异地组网 P2P 等直连，TUN 接管 ::/0 并启用 RFC 5180 Fake-IPv6 2001:2::/64 + 兜底 ::/0 REJECT 防泄露）
#   --safe-direct-scope all|claude-only  「安全直连」拒绝范围：all（默认，拒 Google + 全系 AI + Claude）或 claude-only（仅拒 Claude/Anthropic/Persona，适合校园网学术直连）
#   --game-accel              兼容网游加速器：将 TUN strict-route 设为 false 并启用「游戏防串流」策略组。会减弱路由隔离
#   --restart-clash           由脚本退出 Clash Verge，改完再打开（不加就要你自己从菜单栏退出）
#   --clash-dir 目录          Clash Verge 配置目录不在默认位置时
#   --mihomo 路径             内核不在 Clash Verge.app 里时
#   --skip-system             只改 Clash，不动时区、对时和网络设置
#
# 普通境外 DNS 跟随「其他」。旧配置须完整重跑才能移除独立 DNS 组，--update-nodes 只刷新节点。
# 默认关闭局域网代理共享，私有域名只交给内网或系统 DNS。--adblock off 时不生成广告组、列表及规则。
# 订阅中跳过证书校验的节点不纳入候选。导出文件含凭据，使用专用私密目录。小火箭需逐个手动配置 Proxy Via。
# 双出口 all 将组合配置的出站接口设为「Clash 出口」。split 让代理走「Clash 出口」，直连优先走「默认出口」。
# split 的直连组使用按需探测（lazy: true，interval: 120 秒），空闲时可能跳过检查，切换时间不固定。
#
# 会改什么：Clash Verge 的 config.yaml / verge.yaml / profiles.yaml / 全局扩展覆写配置，新增「组合配置」与「安全直连」；
# 系统时区（并关掉「根据位置自动设置时区」）、网络对时服务器，并关闭物理网卡对应网络服务的 IPv6（防 IPv6 绕过 Clash 导致卡顿和泄露）；
# 选了双出口时再调整网络服务顺序。
# 只有和现在不一样的系统设置才会去改，都一样就不要管理员密码。
# 完整安装时将原有 Clash 配置备份到 Clash Verge 配置目录下的 setup-backup-时间 目录。系统设置需另行恢复。
# 不会做：停用任何网络服务、改订阅链接、替你选 AI 节点。

if [ -z "${BASH_VERSION:-}" ]; then echo "请用 bash 运行：bash $0" >&2; exit 1; fi
if [ "$(uname -s)" != Darwin ]; then echo '这是 macOS 版：Linux 用 setup-clash-ai.sh，Windows 用 Setup-ClashAI.ps1' >&2; exit 1; fi
shopt -u patsub_replacement 2>/dev/null || true
set -o pipefail
# 节点名和关键词里有中文：终端是 C 语言环境时，[新台] 这类写法会按字节匹配，所以统一按 UTF-8 处理
case ${LC_ALL:-${LC_CTYPE:-${LANG:-}}} in *[Uu][Tt][Ff]-8|*[Uu][Tt][Ff]8) ;; *) export LC_ALL=en_US.UTF-8 ;; esac

OS_KIND=macos
SCRIPT_NAME=setup-clash-ai-macos.sh
TRAY_NAME=菜单栏图标
VERIFY_UA='Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) Chrome/130 Safari/537.36'
DEFAULT_VERGE_DIR="$HOME/Library/Application Support/io.github.clash-verge-rev.clash-verge-rev"
NTP_SERVER=ntp.aliyun.com
