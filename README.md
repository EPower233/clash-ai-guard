# Clash AI Guard 分流配置

为桌面端 **Clash Verge Rev**（Windows / macOS / Linux）生成「组合配置」和「安全直连」，也可导出给 **Clash Mi / FlClash / Shadowrocket** 使用。「组合配置」将命中规则的 AI、Google、验证服务与日常流量分组，可指定链式落地节点。规则只对被客户端接管的流量生效，无法保证账号可用、出口固定或所有请求都被识别。

## 快速开始

**准备工作**　安装并至少启动一次 Clash Verge Rev，准备一个可信订阅。macOS / Linux 需要 Bash 和 Perl。首次运行前建议先预览，尤其要检查时区、网卡和已有策略组。

1. **导入订阅**：Clash Verge 订阅页 → New → Remote，粘贴链接。导入后不要启用，也别删。
2. **运行脚本**　下载并检查对应脚本的原始文件（[Windows](Setup-ClashAI.ps1) / [macOS](setup-clash-ai-macos.sh) / [Linux](setup-clash-ai.sh)）。如需保留系统时区和网络设置，加 `-SkipSystem` 或 `--skip-system`。
   - Windows：在脚本所在文件夹打开**管理员** PowerShell，运行（加 `-RestartClash` 可让脚本自动退出并重开 Clash Verge）

     ```powershell
     powershell -ExecutionPolicy Bypass -File .\Setup-ClashAI.ps1
     ```

   - macOS：打开「终端」，cd 到脚本所在文件夹，用普通用户运行（系统自带的 bash 就行），需要管理员的步骤脚本会自己调用 sudo（加 `--restart-clash` 可让脚本自动退出并重开 Clash Verge）

     ```bash
     bash setup-clash-ai-macos.sh
     ```

   - Linux：用普通用户运行，需要 root 的步骤脚本会自己调用 sudo（加 `--restart-clash` 可让脚本自动退出并重开 Clash Verge）

     ```bash
     bash setup-clash-ai.sh
     ```

3. **选节点、开 TUN**　确认已启用「组合配置」和「规则」模式。在代理页选择「其他」和 `AI` 节点。有链式代理时先选「链式前置」，再选 `Claude` 组的落地节点（如有）。`AI`、`Claude` 和「链式前置」的首项为 `REJECT`，客户端可能恢复以前的选择。核对后再打开 TUN。

4. **检查本机状态**　重新运行脚本，Windows 加 `-Verify`，macOS / Linux 加 `--verify`。默认离线检查，不主动访问 AI、Google 等服务。请核对当前生效的配置、规则模式、TUN、策略组选择及代理端口的 TCP / UDP 监听地址。即使本地检查全部通过，也无法据此确认实际出口、地区或拦截效果。超时、空响应和 TLS 错误都不能证明命中了拒绝规则。浏览器另见[浏览器防泄露](#浏览器防泄露)。

**升级旧版**　先保存手动修改，再完整运行新脚本重建并重载配置，才能应用新版模板并移除独立 DNS 组。手机端需重新导出、导入。执行 `-UpdateNodes`（Windows）或 `--update-nodes`（macOS / Linux）只刷新「组合配置」里的内联节点，不更新 DNS、广告列表、组顺序或其他规则。日常同步节点时，先在 Clash Verge「订阅」页更新订阅，再执行该命令。

想把配好的分流（含链式代理节点）复用到手机上的 **Clash Mi / FlClash / CMFA** 或 **iOS Shadowrocket（小火箭）**：运行脚本加 `-ExportMobile .\mobile`（Windows）或 `--export-mobile ./mobile`（macOS / Linux，不需要管理员或 `sudo`），详见[手机多设备复用](#手机多设备复用clash-mi--shadowrocket)。

**预览**　运行时加 `-DryRun` 或 `--dry-run`，不会安装配置。预览与更新节点互斥。只想预览时请单独使用预览参数，显式指定手机导出仍可能写出含凭据的文件。

---

以下是详细说明。

## 它做了什么

以下是「组合配置」在规则模式下的主要去向。TUN 关闭时，未使用系统代理或应用代理的程序可能直接联网。

```mermaid
flowchart LR
    T["TUN 接管的请求"] --> R{"匹配规则"}
    R -->|"Google 和其他 AI"| A["AI"]
    R -->|"Claude、Persona、ai-auth"| C{"建了 Claude 组？"}
    C -->|"是"| D["Claude"]
    C -->|"否"| A
    R -->|"国内和局域网直连规则"| L["直连"]
    R -->|"其他代理流量"| O["其他"]
```

| 策略组 | 用途 |
| --- | --- |
| AI | Google、YouTube、Gemini、ChatGPT、其他匹配的 AI 服务与身份核验。按节点名筛选的候选仍需人工确认可用性 |
| Claude（可选） | 配有独立组时，`claude-core`、Anthropic 及 `ai-auth` 指向这里，包括 Persona、部分验证码、Apple 登录、支付和遥测。未建该组时跟随 AI |
| 链式前置（可选） | 选择连接落地节点所用的中转节点 |
| 其他 | 其余需要代理的流量，包括 GitHub、HuggingFace、Telegram 和必应搜索等，也承载内核发起的普通境外 DoH 查询 |
| GLOBAL | 「组合配置」全局模式默认跟随「其他」。切换全局模式会绕过常规分流规则 |
| 广告拦截（可选） | `REJECT` 拦截，`PASS` 继续匹配。脚本默认不生成此组，手动模板保留开关 |

- **节点来源**　脚本将订阅中的 `proxies` 内联到 `proxy-providers`，避免服务模式下找不到外部订阅文件。跳过 TLS 证书校验的订阅条目不纳入候选。若没有可用节点，请核实订阅或联系提供方修正证书配置。
- **直连与 QUIC**　局域网和命中直连规则的国内流量通常直连。配置拒绝命中相关规则的 UDP 443 流量，部分应用会回退到 TCP。
- **代理域名解析**　桌面端采用 fake-ip，DNS 监听 `127.0.0.1:1053`。当 Mihomo 能取得目标域名且代理协议支持传递域名时，优先交给代理端解析。应用只提供 IP 或内核需先获知真实地址时，解析路径可能不同。
- **国内 IP 判断**　`loyal-cncidr` 使用 `no-resolve`，只判断已有的 IP，不为尚未匹配的域名主动查询。国内域名列表未覆盖、只能靠解析结果识别的站点可能走「其他」。这类站点可以在通用规则前按域名补充直连规则。
- **内核查询**　只有内核需要向上游查询时，才会按配置发起 DoH 请求。普通境外域名及 `ai-exclude` 经 `#其他`，无需单独选择 DNS 节点。Google 和 AI 匹配项经 `#AI`，Claude 与 `ai-auth` 经 `#Claude`（未建独立组时经 `#AI`）。直连域名和代理服务器名称分别保留 `direct-nameserver` 与 `proxy-server-nameserver` 设置。
- **内网例外**　命中 `loyal-private` 或 `geosite:private` 的名称只使用指定内网 DNS 或 `system`。系统解析器仍可能配置了公网 DNS，请检查系统上游。自定义内网后缀需单独配置。
- **安全直连**　需要暂停代理时，保持规则模式与 TUN，在订阅页切换到「安全直连」。默认 `all` 模式下 `GLOBAL` 仅保留 `REJECT`，规则模式拒绝匹配的 Google、全系 AI 和部分 KYC 请求，并对命中拒绝策略的 DNS 查询返回 `REFUSED`；若所在高校/科研网络支持直连 Google Scholar / GitHub 且只想锁死 Claude，可用 `-SafeDirectScope claude-only` / `--safe-direct-scope claude-only` 仅拦截 Claude / Anthropic / Persona，其余流量直连。首页「直连」模式会跳过规则。

## 脚本选项

| 启动时问的 | 默认 | 参数（Windows / macOS、Linux） |
| --- | --- | --- |
| 用哪些订阅（序号或名字，逗号分开） | 全部 | `-Subscriptions` / `--subscriptions` |
| 每个订阅的 AI 节点关键词，区分大小写，如 `GPT`、`新加坡\|台湾`；传 `chain-only` 彻底不纳机场节点、跳过正则筛选，仅用链式独享落地 | 按地区关键词筛选 | `-AiKeywords` / `--ai-keywords`，按订阅顺序用分号隔开（或单填 `chain-only`） |
| 时区 | 新加坡 | `-TimeZone 'Singapore Standard Time'` / `--timezone Asia/Singapore` |
| 是否生成广告拦截组、规则及 `loyal-reject` 列表 | off | `-AdBlock on` / `--adblock on` 开启 |
| 双出口 | no | `-DualExit no\|all\|split` / `--dual-exit`，见[双出口](#双出口可选) |
| 链式落地节点（文件、分享链接、`keep` 或 `none`） | 已有链建议显式传 `keep`，清除才用 `none` | `-ChainNodes` / `--chain-nodes` |
| 有链式节点时是否单独建 `Claude` 组 | auto（有链式节点默认开启） | `-ClaudeGroup auto\|on\|off` / `--claude-group` |

其他参数：
- `-ExportMobile <目录>` / `--export-mobile <目录>`：从「组合配置」一键导出手机端 `ClashMi-Mobile.yaml` 与 `Shadowrocket-AI.conf`（有链式落地节点时同步导出 `Shadowrocket-ChainNodes.txt`）；可单独运行（无需管理员 / `sudo`，也不用退出 Clash Verge），也可与 `-UpdateNodes` 或完整安装搭配使用。
- `-IntranetDomains <域名列表>` / `--intranet-domains <域名列表>`：为企业 / 校园网内外网分离域名（多个用逗号隔开，如 `example.edu.cn,corp.internal`）自动联动写入直连规则（`DIRECT`，走系统路由表不硬绑单网卡）、`fake-ip-filter`、`sniffer.skip-domain` 与内网 `nameserver-policy`（可单网卡配合 `-LanDns` / `--lan-dns` 指定内网 DNS，否则用 `system`），同时作用于「组合配置」与「安全直连」，导出手机端配置时自动剥离。
- `-MeshVpn <列表>` / `--mesh-vpn <列表>`：异地组网兼容开关，支持 `easytier`、`tailscale`、`zerotier`（多个用逗号隔开，或 `all`）；可搭配 `-MeshCidrs` / `--mesh-cidrs`（自定义虚拟网段，如 `10.0.0.0/24`，走系统路由表 `DIRECT,no-resolve` 避免在双出口 `split` 下命中物理网卡直连组）与 `-MeshDomains` / `--mesh-domains`（自建中继 / STUN 域名，联动直连、国内 DoH、`fake-ip-filter` 与 `sniffer.skip-domain`）。同时作用于「组合配置」与「安全直连」，导出手机端时自动剥离。
- `-Ipv6Mode off|guard` / `--ipv6-mode off|guard`：IPv6 策略。默认 `off`（关闭物理网卡 IPv6 并设顶层 `ipv6: false`）；选 `guard` 时保留主直连物理网卡 IPv6（适合配合 `-MeshVpn easytier` 等利用宿主机公网 IPv6 进行 P2P 直连打洞；双出口 `split` 模式下会自动关闭纯代理副网卡的 IPv6，避免热点 IPv6 与 RDNSS DNS 污染直连路径），在 `config.yaml` 与桌面配置启用顶层 `ipv6: true` 与 `tcp-concurrent: true` 让 TUN 接管 `::/0`、配置 RFC 5180 公网测试段 Fake-IPv6 池（`dns.ipv6: true` + `fake-ip-range6: 2001:2::/64`，避免浏览器 LNA/PNA 拦图与 Windows `strict-route` 空 AAAA 回退卡顿；Windows 下同时自动将 `2001:2::/64` 前缀优先级设为 `10 < IPv4 35`，保持全系统默认 IPv4 优先），并在规则中前置放行回环/链路本地/`fc00::/7` 且抢在 `loyal-lancidr` 之前阻断 NAT64（`64:ff9b::/96`），而在国内 IPv6 直连（组合配置 `loyal-cncidr`、安全直连 `GEOIP,CN`，避免微信等国内 CDN IPv6 字面量卡死）之后注入 `IP-CIDR6,::/0,REJECT,no-resolve` 兜底拦截未白名单的境外裸公网 IPv6（Linux 下同步对主连接设 `ipv6.ignore-auto-dns yes`）。导出手机端时自动剥离桌面 IPv6 守卫块与 `fake-ip-range6` 并恢复 `ipv6: false` 与 `dns.ipv6: false`。注意：Mihomo 启动时若宿主机尚未拿到公网 IPv6，会跳过 TUN IPv6 路由；后续接入带 IPv6 的网络后需重载一次配置并运行 `-Verify` / `--verify` 确认接管。
- `-SafeDirectScope all|claude-only` / `--safe-direct-scope all|claude-only`：设置「安全直连」的拒绝范围。默认 `all`（拦截 Google 全系 + 全系 AI + Claude / Persona）；选 `claude-only` 时仅在规则与 DNS 层死锁 Claude / Anthropic / Persona（`GLOBAL` 仍为 `REJECT`），适合具备校园/科研网络直连 Google Scholar 或 GitHub 的环境。
- `-GameAccel` / `--game-accel` 用于排查网游加速器兼容问题。它启用「游戏防串流」组并关闭 TUN 的 `strict-route`，会减弱路由隔离，尤其要复查多网卡 DNS。日常使用建议保留严格路由。
- `-UpdateNodes` / `--update-nodes`：在 Clash Verge 更新机场订阅后，原地刷新「组合配置」里的内联节点（不需要管理员 / `sudo`，也不用重答问题）；若节点无变化则自动跳过，且仅保留最近 5 份节点同步备份（`setup-backup-nodes-*`）。
- `--auto-sync on|off|status`（仅 Linux）：安装 / 卸载 / 查看 `systemd --user` 路径监听单元（`clash-ai-auto-sync.path` + `.service`，不需要 `sudo`）。只监听「组合配置」引用的原始订阅文件（绝不监听组合配置自身，杜绝循环触发），并将脚本副本安装到 `~/.local/share/clash-ai-guard/setup-clash-ai.sh`（不依赖 U 盘或外置备份盘挂载）。每当 Clash Verge 自动或手动更新机场订阅，后台自动防抖 2 秒并加锁执行 `--update-nodes`（通过 `verge-mihomo -t` 校验才原子替换，绝不强杀或重启 Clash Verge 以防 TUN 断流泄露，变动时发桌面通知提醒在订阅页点击激活）。可单独运行，也可附加在完整安装命令中。
- `-Yes` / `--yes`：执行前不再确认。
- `-SkipSystem` / `--skip-system`：只改 Clash，不动时区和网卡。
- `-ClashDir` / `--clash-dir` 指定配置目录，自动跳过系统设置和客户端重启。修改便携版的在用配置前请先退出客户端，完成后手动重新打开。验证通过本机命名管道或 Unix socket 读取内核状态，不发送控制器密钥。仅配置 TCP 控制器或找不到对应本地接口时，运行状态可能无法确认。
- `--mihomo`（macOS、Linux）：检查配置用的内核不在默认位置（Linux 是 `/usr/bin`，macOS 是 Clash Verge.app 里）时用。
- `-RestartClash` / `--restart-clash`：由脚本自动退出 Clash Verge，改完配置后再重新打开（交互运行时也可以直接在提示处输入 `q` 回车）。

**会改什么**：
- Clash Verge 的 `config.yaml` 默认关闭局域网代理共享（`allow-lan: false`）和 IPv6（`-Ipv6Mode guard` / `--ipv6-mode guard` 时启用顶层 `ipv6: true` 与 `dns.fake-ip-range6: 2001:2::/64` 让 TUN 接管 `::/0` 并由 `IP-CIDR6,::/0,REJECT,no-resolve` 兜底），采用 `rule` 模式与 `mixed` TUN 栈，启用自动路由和严格路由（游戏兼容模式例外），DNS 劫持包含 `any:53` 和 `tcp://any:53`。Linux 使用 `Mihomo` 设备名。重载后若代理端口仍绑定 `0.0.0.0` 或 `::`，检查客户端覆写和防火墙入站范围。
- `verge.yaml`：关 DNS 覆写、关系统代理。
- 全局扩展覆写配置（`Merge.yaml`）：重写（仅在 `all` 双出口下写全局 `interface-name`；`split` 模式不在全局覆写里锁死网卡）。
- 「组合配置」与「安全直连」：新建或更新，并将「组合配置」设为当前配置。
- 系统设置涉及时区、自动对时和物理网卡 IPv6。双出口还涉及网卡跃点数或网络服务顺序。加 `-SkipSystem` / `--skip-system` 可略过这些改动。

完整安装和节点更新会在配置目录下创建 `setup-backup-*` 备份。恢复时先退出 Clash Verge，再还原对应文件。系统时区、路由和网卡设置需单独恢复。备份可能含订阅地址和节点凭据，请限制访问权限。

**Windows**　保留脚本的 UTF-8 BOM，避免 Windows PowerShell 5.1 误读中文。若网卡原先启用了 IPv6，可用 `Enable-NetAdapterBinding -Name '网卡名' -ComponentID ms_tcpip6` 恢复。

**macOS**：
- 配置目录是 `~/Library/Application Support/io.github.clash-verge-rev.clash-verge-rev`。
- 时区用 systemsetup 设置，并关掉「根据位置自动设置时区」，不然系统会按所在地把时区改回去；对时服务器改成 ntp.aliyun.com，并开启自动对时；用 networksetup 关掉物理网卡对应网络服务的 IPv6（恢复用 `sudo networksetup -setv6automatic '网络服务名'`）。和现在一样的设置不会去改，都一样时不要管理员密码。
- 双出口调整网络服务顺序，默认出口排第一，Clash 出口排最后。私有域名解析失败时，先核实系统解析器和当前网络提供的内网 DNS。

**Linux**：
- 配置目录是 `~/.local/share/io.github.clash-verge-rev.clash-verge-rev`。
- 时区用 `timedatectl` 设置；对时写入 `/etc/systemd/timesyncd.conf.d/50-clash-ai.conf`。恢复时先核对原有对时配置。
- 通过 NetworkManager 按活动连接 UUID 关闭 IPv6。单出口仅处理当前默认出口，双出口仅处理指定的两个出口并调整路由跃点数。换网络后，先用 `nmcli connection show --active` 确认活动连接。恢复时按备份中 `system-state.txt` 记录的 UUID 和原值，还原该连接的 `ipv6.method` 和 `ipv4.route-metric`。
- 默认不调整全局 `rp_filter`，不向 `firewalld` 的 `trusted` 区域添加接口，也不安装自动关闭新连接 IPv6 的钩子。升级时请单独核查旧版本留下的防火墙配置、`/etc/sysctl.d/99-clash-ai-rpfilter.conf` 和 `/etc/NetworkManager/dispatcher.d/99-clash-ai-no-ipv6`。

## 双出口（可选）

电脑同时连着两个网络时，可以让流量分开走。比如网线接的校园网连不上代理节点，手机热点能连上。你可以为每个出口指定一块网卡。

**默认出口**通常承载系统直连，**Clash 出口**用于连接代理节点。以下说明适用于开启 TUN 的「组合配置」。关闭 TUN 后，未被应用代理接管的流量遵循系统路由。

| 模式 | 出站接口 | 需要注意 |
| --- | --- | --- |
| `all` | 关闭 `auto-detect-interface`，全局 `Merge.yaml` 的 `interface-name` 指向 Clash 出口 | 直连也会消耗该出口流量，可能无法访问另一侧局域网 |
| `split` | 保持 `auto-detect-interface: true`，不写全局 `interface-name`。代理节点通过 `override.interface-name` 绑定 Clash 出口，直连优先走默认出口 | 默认出口失效时，直连可能转到 Clash 出口并消耗其流量。代理节点依赖 Clash 出口 |

`split` 的「直连」组按 `直连-默认`、`直连-备用` 的顺序使用 Mihomo `fallback`。探测地址是 `https://223.5.5.5/resolve?name=qq.com&type=A`，预期 HTTP 状态为 200。`lazy: true` 配合 `interval: 120` 表示按需启动探测，组有使用记录时进行周期检查，空闲时可能跳过。**120 秒是检查间隔，故障发现和恢复没有固定时限**。探测地址可达也无法代表所有目标可达。代理节点域名经 `#直连-备用` 解析。

系统设置会影响默认路由。Windows 调整网卡跃点数，Linux 修改选定活动连接的路由跃点数，macOS 调整服务顺序。Wi-Fi 断开后可能自动连接其他已保存的网络。建议分别断开两侧网络并恢复，结合连接日志与网卡流量确认实际出口。离线验证不做这项切换测试。

### Windows 网卡事件监听（可选）

需要更快响应插拔网线、切换热点等变化时，先在 Clash Verge 激活本项目生成的双出口 `split` 配置，并取消手动固定的「直连」选择。在完整仓库目录下用普通 Windows PowerShell 运行以下命令。只下载单文件安装器时不包含这个功能。

```powershell
.\Manage-DirectLinkEvents.ps1 -Action Install
.\Manage-DirectLinkEvents.ps1 -Action Check
```

脚本用 Windows 自带的 .NET Framework 编译器构建 [事件监听程序](src/windows/DirectLinkEvents.cs)，安装到 `%LOCALAPPDATA%\ClashAIGuard\DirectLinkEvents.exe`，立即启动，并写入当前用户的登录启动项 `HKCU\Software\Microsoft\Windows\CurrentVersion\Run`，名称为 `ClashAIGuard.DirectLinkEvents`。它使用 Clash Verge 默认的数据目录，不支持自定义目录。检查命令核对启动项、进程、就绪信号和当前双出口组，不发起外网探测。

监听器订阅 Windows 地址、可用性、接口和路由事件，合并短时间内的重复通知。仅当物理网卡状态、地址或网关发生变化，且本机管道中的组与提供器匹配时，才请内核执行「直连」组的健康检查。通常至少间隔 5 秒，手动固定时跳过。它不主动轮询网卡，不开新的 TCP 端口。

上游断网时本地网卡可能完全没有变化，[Mihomo 对 direct 出站的失败处理](https://github.com/MetaCubeX/mihomo/blob/v1.19.35/adapter/outboundgroup/groupbase.go#L251-L282)也不会触发这类重测。因此保留上面的 120 秒按需检查。Linux 和 macOS 仅使用内核检查。安装监听器会额外占用一个常驻进程，是否启用可按切换频率决定。

如需手动触发一次外网检测，运行 `.\Manage-DirectLinkEvents.ps1 -Action Probe`。[接口返回成功](https://github.com/MetaCubeX/mihomo/blob/v1.19.35/hub/route/provider.go#L58-L62)仅代表检查执行完毕，需在客户端确认两条链路的可用性。执行 `.\Manage-DirectLinkEvents.ps1 -Action Uninstall` 会停止监听、注销启动项并移除程序，保留内核的按需检查。

## 手机多设备复用（Clash Mi / Shadowrocket）

桌面端的「组合配置」针对电脑做了网卡绑定（`interface-name`）、内联 `proxy-providers`、进程名规则（`PROCESS-NAME`）、固定本地 DNS 端口与校园网/局域网专属 DNS，直接拷到手机客户端往往导入报错或在蜂窝数据下断网；而 iOS 的 Shadowrocket 使用的是 Surge 体系的 `.conf` 语法，无法直接导入 Mihomo YAML。

单独导出无需管理员权限，也无需退出 Clash Verge。请使用仓库和共享目录之外、仅本人可访问的专用目录。**导出文件可能包含订阅节点密码、UUID 和完整的分享链接**。先同步最新订阅节点。若旧配置仍有跳过证书校验的条目，请先更新节点或完整重建。

```powershell
# Windows（也可加 -UpdateNodes 先刷新订阅节点再导出）
powershell -ExecutionPolicy Bypass -File .\Setup-ClashAI.ps1 -ExportMobile C:\path\to\mobile-export
```

```bash
# macOS / Linux
bash setup-clash-ai-macos.sh --export-mobile ~/mobile-export
bash setup-clash-ai.sh --export-mobile ~/mobile-export
```

**导出前后**　核对脚本报告的实际路径。Windows 遇到非空的普通目录时可能改用 `ClashAI-Mobile` 子目录。若旧导出文件与其他文件混放，改用新的专用目录。在同一目录成功重导无链配置后，旧的 `Shadowrocket-ChainNodes.txt` 会被移除。请另行检查其他目录、备份与手机上的旧副本。

### Clash Mi / FlClash / CMFA

将 `ClashMi-Mobile.yaml` 私密传给手机，然后本地导入。文件把内联节点与链式落地合并到 `proxies`，保留 `dialer-proxy`，去掉桌面网卡绑定、进程规则、`IP-ASN` 与桌面专用内网 DNS。启用后检查「链式前置」、`Claude`（如有）、`AI` 和「其他」的实际选择。桌面内核校验无法证明手机上的 DNS、蜂窝网络或断链行为。

### Shadowrocket

`Shadowrocket-AI.conf` 按导出时的 AI 候选还原订阅中的原始节点名，再生成名称筛选规则。重名、客户端改名或订阅更新都可能改变匹配结果。名称无法验证节点身份、证书设置或实际出口。原始订阅单独导入，务必复核手机上的节点。更新后请重新导出。Shadowrocket 沿用原有的 DNS 配置，不另设 DNS 策略组。`#proxy` 无法保证查询与桌面 `AI` 或 `Claude` 使用相同出口。

1. 导入可信订阅及 `Shadowrocket-AI.conf`，启用该配置，首页全局路由选「配置（Config）」。检查 `AI`、`Claude` 和「链式前置」等适用组，先维持 `REJECT`。
2. 使用链式代理时，从本次导出的 `Shadowrocket-ChainNodes.txt` 导入落地节点。**分享链接不携带前置绑定**。在每个落地节点的 `ⓘ` 页面点「代理通过（Proxy Via）」，选「链式前置」并保存。
3. 逐个核对绑定，再选中转节点、落地节点和 `AI` 节点。无法确认绑定时保持拒绝。

## 浏览器防泄露

浏览器配置与实际流量路径可能不同。以下设置可用来排查特定问题，请保留原值，按需逐项测试。关闭浏览器 DoH 前，先确认系统解析请求能进入可信的 DNS 通道。限制 WebRTC 可能影响网页通话。

### 一、各浏览器设置方法

#### 1. Chrome / Edge / Brave（Chromium 内核）

1. **需要统一由 Clash 解析时，检查浏览器 DoH**
   - Chrome：`设置 → 隐私和安全 → 安全 → 使用安全 DNS` 关闭；
   - Edge：`设置 → 隐私、搜索和服务 → 安全性 → 使用安全的 DNS` 关闭。
   - *原因*：浏览器独立发起 DoH 可能绕过 Clash 的 Fake-IP 分流，并可能开启 ECH 隐藏域名。
2. **UDP 443 受限且出现卡顿时，测试关闭 HTTP/3**
   - 地址栏打开 `chrome://flags/#enable-quic`（Edge 用 `edge://flags/#enable-quic`，Brave 用 `brave://flags/#enable-quic`），设为 **`Disabled`** 并重启浏览器。
   - *原因*：部分 UDP 443 请求会被拒绝，浏览器等待回退 TCP 时可能出现延迟。
3. **限制 WebRTC**：
   - 安装 Google 官方扩展 **WebRTC Network Limiter**，在扩展选项里选 **`Disable non-proxied UDP`**（需要网页视频通话时可临时切回默认）。

#### 2. Firefox / Zen Browser（Gecko 内核）

1. **需要统一由 Clash 解析时，检查浏览器 DoH**
   - `设置 → 隐私与安全 → 基于 HTTPS 的 DNS` 选 **`关闭`**（或在 `about:config` 将 `network.trr.mode` 设为 **`5`**）。
2. **UDP 443 受限且出现卡顿时，测试关闭 HTTP/3**
   - 地址栏输入 `about:config` 回车接受风险提示 → 搜索 `network.http.http3.enable` → 双击改为 **`false`**。
3. **关闭或限制 WebRTC（重点避坑）**：
   - 在 TUN 模式下，浏览器可能没有显式的代理设置。限制非代理 UDP 的扩展未必能阻止直连 STUN 查询。
   - 不依赖网页通话时，可在 `about:config` 将 `media.peerconnection.enabled` 设为 `false`。需要通话时，可保留 WebRTC，将 `media.peerconnection.ice.default_address_only` 和 `media.peerconnection.ice.no_host` 设为 `true`，再单独验证实际出口。

#### 3. 通用项与 macOS / Safari 特别注意

- 按需检查网站的定位权限。macOS 还可在「系统设置 → 隐私与安全性 → 定位服务」中查看浏览器的授权。
- 检查浏览器自带 VPN、代理扩展以及 Safari 的 iCloud 专用代理。若出口与预期不同，可临时停用相关功能进行对比，测试后恢复原设置。

#### 4. 检查账号与登录授权

同一个浏览器配置文件可能保存已有登录状态、Cookie 与网站权限。可按用途区分浏览器配置文件，检查当前账号和第三方登录授权。分流不会清除已有登录状态。

### 二、配置完测一遍

以下是可选的联网测试，第三方网站会收到测试请求。先确认 TUN、规则模式和策略组选择，再根据需要访问。

- [ ] **WebRTC**　用 [BrowserLeaks](https://browserleaks.com/webrtc) 检查是否出现非预期的公网地址。
- [ ] **DNS**　用 [DNS 测试页](https://browserleaks.com/dns) 对照预期解析器。浏览器测试无法覆盖私网后缀的 DNS 规则。
- [ ] **IPv6**　用 [test-ipv6.com](https://test-ipv6.com) 检查是否存在预期之外的 IPv6 连接。
- [ ] **HTTP/3**　用 [QUIC 测试页](https://cloudflare-quic.com) 检查该站点的连接协议。

测试站与 AI 服务可能命中不同策略组。请在 Clash 连接日志中核对命中的规则及策略链，不能据测试站看到的地区推断 AI 的实际出口。

## 手动配置

不用脚本时照下面做，命令以 Windows 为例。

1. **时区和对时**：在管理员 PowerShell 里运行，时区 ID 换成 AI 节点所在地（`Get-TimeZone -ListAvailable` 能查）：

   ```powershell
   Set-TimeZone -Id 'Singapore Standard Time'
   Set-Service w32time -StartupType Automatic; Start-Service w32time
   w32tm /config /manualpeerlist:"ntp.aliyun.com,0x8 time.windows.com,0x8" /syncfromflags:manual /update
   w32tm /resync
   ```

2. **Clash Verge 与系统网络设置**：
   - TUN 打开 Auto Route 与 Strict Route（仅遇到加速器兼容问题时再考虑关闭 Strict Route），TUN Stack 设为 `mixed`，DNS 劫持设为 `any:53` + `tcp://any:53`；仅双出口 `all` 模式关掉 Auto Detect Interface。
   - 关掉「允许局域网连接」（`allow-lan: false`）、Clash IPv6、DNS 覆写和首页「系统代理」。按前述系统说明检查目标物理网卡 IPv6。
   - 全局扩展覆写配置（`profiles\Merge.yaml`）改成：

     ```yaml
     profile:
       store-selected: true
       store-fake-ip: true
     ```

3. **组合配置**：把 [`Combined-Profile.template.yaml`](Combined-Profile.template.yaml) 另存为 `Combined-Profile.yaml`，然后：
   - 打开你的订阅文件（订阅页右键订阅 → 打开文件），把 `proxies:` 下面的节点列表复制到模板 `proxy-providers` 对应项的 `payload:` 下（缩进 6 个空格；若配置自建链式落地节点，请确保落地节点本身启用有效 TLS 证书，勿设 `skip-cert-verify: true`）。
   - 订阅数量不一样时，增删「订阅B」那一段，以及所有 `use` 里的名字；
   - 机场注明了哪些节点能用 AI 的，把 AI 层的 `filter` 改窄。

   改好后在订阅页 → New → Local 导入它，并点一下启用。需要不挂代理的安全直连模式时，再把 [`Safe-Direct.template.yaml`](Safe-Direct.template.yaml) 另存为 `Safe-Direct.yaml` 一并导入备用。
4. **选节点、开 TUN**：和快速开始第 3 步一样。
5. **双出口**（可选，原理见上文[双出口](#双出口可选)）：
   - `all` 模式：关掉 TUN 的 Auto Detect Interface，在 `Merge.yaml` 加 `interface-name: Clash 出口的网卡名`。
   - `split` 模式保持 Auto Detect Interface 开启，移除全局 `interface-name`。创建分别绑定两块网卡的 `直连-默认` / `直连-备用` 两个 `direct` 节点和「直连」`fallback` 组，设 `lazy: true`、`interval: 120`、`url: 'https://223.5.5.5/resolve?name=qq.com&type=A'`、`expected-status: 200`。将直连规则目标改为「直连」，国内 DoH 加 `#直连`，`proxy-server-nameserver` 加 `#直连-备用`，各 `proxy-providers` 的 `override` 加 `interface-name: Clash 出口的网卡名`。
   - `'rule-set:loyal-private'` 和 `'geosite:private'` 只配置内网 DNS（`split` 使用 `#直连-默认` 锁定默认网卡，避免默认网卡断开时把内网 DNS 查询漏到代理副网卡）或经过核对的 `system`，不要混入公共 DoH。按需设置跃点数和 IPv6。

     ```powershell
     Set-NetIPInterface -InterfaceAlias '默认出口网卡名' -AutomaticMetric Disabled -InterfaceMetric 1
     Set-NetIPInterface -InterfaceAlias 'Clash 出口网卡名' -AutomaticMetric Disabled -InterfaceMetric 500
     Disable-NetAdapterBinding -Name 'Clash 出口网卡名' -ComponentID ms_tcpip6
     ```

6. **进阶：自建 / 静态独享落地节点 + 链式代理（`dialer-proxy`）与独立 `Claude` 组**（可选，脚本加 `-ChainNodes` / `--chain-nodes` 可一键生成）：
   - 建议用仅本人可读的节点文件传给 `-ChainNodes` / `--chain-nodes`，避免分享链接出现在命令历史里。支持 vmess、vless、trojan、ss、hysteria2、socks5。非交互重跑已有链时建议明确传 `keep`，例如 `-ChainNodes keep`。脚本会保留已有链或要求明确选择。要删除才传 `none`。
   - 在 `proxies` 的落地节点中指定 `dialer-proxy: 链式前置`。建立 `type: select` 的「链式前置」组，设 `proxies: [REJECT]` 及 `use: [订阅A, ...]`。链路依次经过本机、中转节点、落地节点、目标服务。
   - 独立 `Claude` 组使用 `proxies: [REJECT, 自建落地]`，不加入普通订阅节点。将 `claude-core`、`geosite:anthropic`、`ai-auth` 等相关规则及 DNS 策略指向 `Claude`。其余 Google 和 AI 匹配项仍走 `AI`。如需合并，可用 `-ClaudeGroup off` / `--claude-group off`。选择丢失、节点超时和前置中断应分别验证。
   - `-UpdateNodes` / `--update-nodes` 仅原地替换 `proxy-providers` 下的机场 `payload:` 节点块，**不会覆盖**已有的 `proxies:`、`dialer-proxy`、自定义策略组和规则。

7. **网游加速器兼容**（可选）　若启用 TUN 后出现 `Permission denied: getsockopt` 等错误，可以单独测试 `-GameAccel` / `--game-accel`。手动配置时，将 `strict-route` 设为 `false`，启用模板中的「游戏防串流」组及 `25565` / `hypixel.net` 规则。此改动可能影响多网卡 DNS 与路由隔离。若 Java 启动器只支持 IPv4，可仅为对应游戏进程添加 `-Djava.net.preferIPv4Stack=true`，避免改动所有程序继承的 `JAVA_TOOL_OPTIONS`。

## 已知限制

| 情况 | 怎么办 |
| --- | --- |
| 关闭 TUN 后，AI 可能直连 | 保持规则模式与 TUN 开启。暂停代理时切换到「安全直连」并核对该版本的拒绝范围 |
| 机场更新了节点列表，「组合配置」里还是旧节点 | 先在 Clash Verge「订阅」页更新订阅，再运行脚本加 `-UpdateNodes`（Windows）或 `--update-nodes`（macOS / Linux）同步（Linux 还可运行 `--auto-sync on` 开启 `systemd --user` 自动监听同步）；若删除并重新导入过订阅（底层文件名已变），不带该参数完整重跑一次脚本即可 |
| 换了 Wi-Fi、手机热点或 USB 网络共享 | 检查活动网卡和 IPv6。Linux 新连接不会由本版安装器自动处理。网卡名或活动 UUID 变化时重新核对绑定 |
| 机场改名或移除节点 | 核对实际策略组选择，必要时手动选回 `REJECT`，同步节点并检查筛选规则 |
| 更换 AI 节点 | 核实所选节点及相关 DNS、验证服务的策略链是否符合预期 |
| 某个程序在 TUN 下连不上，或者企业/校园网纯内网域名打不开 | 企业/校园网内外网分离域名可直接传 `-IntranetDomains 'example.edu.cn'`（macOS/Linux 用 `--intranet-domains`），配合 `-LanDns` / `--lan-dns` 由脚本一键联动写入 `rules`（`DIRECT`）、`fake-ip-filter`、`sniffer.skip-domain` 和 `nameserver-policy`。若手动修改，请确保四处同步（尤其是纯内网非 `.cn` 域名，若只加 `fake-ip-filter` 而不放进 `rules`/`sniffer.skip-domain`，嗅探 `override-destination: true` 会把内网 IP 还原回域名并误走代理） |
| 切换「其他」、AI 或 Claude 节点后仍看到旧解析结果 | 检查 DNS 缓存和已有连接，必要时重新激活配置 |
| 广告拦截影响网页 | 已生成广告组时，切到 `PASS` 可临时关闭。完整重建时选择 `off` 可省去广告组和列表 |
| Gemini 无法打开或地区不符 | 核对规则模式、TUN、AI 选择、策略链和浏览器定位权限。离线验证无法确定服务方认定的地区 |
| 开 TUN 后网游、异地组网或容器网络异常 | 异地组网（EasyTier / Tailscale / ZeroTier）可直接传 `-MeshVpn` / `--mesh-vpn`（配合 `-MeshCidrs` / `-MeshDomains`）让虚拟网段走系统路由表 `DIRECT` 并跳过 Fake-IP；若需保留宿主机公网 IPv6 供异地组网 P2P 打洞，再加 `-Ipv6Mode guard` / `--ipv6-mode guard` 由 TUN 兜底拦截其余公网 IPv6；其余容器或网游冲突先定位受严格路由影响的网段，按需配置 `route-exclude-address`，游戏兼容设置的影响见手动配置第 7 步 |
| YouTube 或 Google 更新消耗较多流量 | 这些服务与 Gemini 均可能匹配 AI 组，选节点时注意可用流量 |

## 维护与构建

根目录下的 [Windows 脚本](Setup-ClashAI.ps1)、[Linux 脚本](setup-clash-ai.sh)、[macOS 脚本](setup-clash-ai-macos.sh)、[组合模板](Combined-Profile.template.yaml) 与 [安全直连模板](Safe-Direct.template.yaml) 均由 [src/](src) 组装生成。修改源码后运行 `bash build.sh` 同步产物，用 `bash build.sh --check` 检查同步状态、编码与语法。

提交前请阅读[贡献指南](CONTRIBUTING.md)。凭据泄露处理与私下报告方式见[安全说明](SECURITY.md)。

## 规则来源

- [Loyalsoldier/clash-rules](https://github.com/Loyalsoldier/clash-rules)：通用分流规则
- [MetaCubeX/meta-rules-dat](https://github.com/MetaCubeX/meta-rules-dat)：AI 服务列表 `category-ai-!cn`
- Net.Coffee 的「Claude Code 域名分流规则大全」：内置的 Claude 域名清单
- [Clash Verge Rev](https://github.com/clash-verge-rev/clash-verge-rev)、[Mihomo](https://github.com/MetaCubeX/mihomo)
