<#
  Setup-ClashAI.ps1 —— 按《Clash Verge 分流方案复现指南》一键配置：安全连接 AI、合理分流、安全连接代理。

  前提：已安装 Clash Verge Rev，并在「订阅」页导入了至少一个订阅。
  用法（在脚本所在文件夹打开管理员 PowerShell）：
    powershell -ExecutionPolicy Bypass -File .\Setup-ClashAI.ps1              交互式配置：启动时逐项选择
    powershell -ExecutionPolicy Bypass -File .\Setup-ClashAI.ps1 -UpdateNodes Clash Verge 更新订阅后，原地刷新「组合配置」里的内联节点（不需要管理员）
    powershell -ExecutionPolicy Bypass -File .\Setup-ClashAI.ps1 -ExportMobile .\mobile  从已有「组合配置」导出手机端 Clash Mi 与 Shadowrocket 配置（不需要管理员）
    powershell -ExecutionPolicy Bypass -File .\Setup-ClashAI.ps1 -DryRun      只生成并检查配置、预览各层节点，不改任何东西（不需要管理员）
    powershell -ExecutionPolicy Bypass -File .\Setup-ClashAI.ps1 -Verify      配好之后跑一遍验证清单（不需要管理员）
  本文件必须保存为带 BOM 的 UTF-8，否则 Windows PowerShell 5.1 会把中文读乱。
  每个选项也可以用参数直接给出，给了就不再问，例如：
    -Subscriptions 'all' -AiKeywords ';GPT' -TimeZone 'Singapore Standard Time' -AdBlock off -DualExit no -RestartClash -Yes

  其他参数：
    -AiKeywords    按订阅指定 AI 层正则（分号隔开）；传 chain-only 则彻底不纳机场节点、跳过正则筛选，仅用链式独享落地
    -ChainNodes    链式代理（dialer-proxy）独享落地节点：填分享链接（vmess/vless/trojan/ss/hy2/socks5，多个用逗号隔开）、节点文件路径，或 keep（保留已有链式节点）
    -ClaudeGroup   auto|on|off：配了链式节点时是否单独建「Claude」锁死组（默认 auto = 有链式节点时自动开启，Claude 全系仅走该落地 IP）
    -IntranetDomains 企业 / 校园网内外网分离域名（多个用逗号隔开，如 example.edu.cn）；联动直连、fake-ip-filter、sniffer 与内网 DNS（可单网卡配合 -LanDns）
    -MeshVpn       异地组网兼容（easytier / tailscale / zerotier，逗号隔开或 all）；可配合 -MeshCidrs 网段 与 -MeshDomains 自建中继域名
    -Ipv6Mode      off|guard：IPv6 策略：off（默认，关闭物理网卡 IPv6）或 guard（保留物理网卡 IPv6 供异地组网 P2P 等直连，TUN 接管 ::/0 并启用 RFC 5180 Fake-IPv6 2001:2::/64 + 兜底 ::/0 REJECT 防泄露）
    -SafeDirectScope all|claude-only：「安全直连」拒绝范围：all（默认，拒 Google + 全系 AI + Claude）或 claude-only（仅拒 Claude/Anthropic/Persona，适合校园网学术直连）
    -ExportMobile  导出手机端配置到指定目录（生成 ClashMi-Mobile.yaml、Shadowrocket-AI.conf，有链式节点时附带 Shadowrocket-ChainNodes.txt）
    -GameAccel     兼容雷神 / UU 等内核驱动网游加速器：将 TUN strict-route 设为 false（消除 WFP 抢流导致的 Permission denied: getsockopt），并启用「游戏防串流」策略组防漏钩掉进共享机场节点被封号
    -RestartClash  由脚本退出 Clash Verge，改完再自动重新打开（不加就要你自己从托盘图标退出）
    -SkipSystem    只改 Clash，不动时区、对时和网卡
    -ClashDir      Clash Verge 配置目录不在默认位置时（例如便携版）用它指定

  双出口（-DualExit）：all = 开 TUN 时一切经 Clash 从「Clash 出口」出去，关 TUN 时一切走「默认出口」；
  split = 直连流量走「默认出口」，代理流量（所有节点）走「Clash 出口」。两个出口各是哪块网卡由你选。

  会改什么：Clash Verge 的 config.yaml / verge.yaml / profiles.yaml / 全局扩展覆写配置，新增「组合配置」与「安全直连」，
  系统时区与自动对时，并关闭物理网卡的 IPv6（防 IPv6 流量绕过 Clash 导致卡顿和泄露）；选了双出口时再改两块网卡的跃点数。
  改之前全部备份到 Clash Verge 配置目录下的 setup-backup-时间 目录。
  仅在默认配置目录执行明确的系统设置。自定义目录跳过系统级改动；-Verify 仅作本地检查。
#>
[CmdletBinding()]
param(
    [switch]$Verify,
    [switch]$UpdateNodes,
    [switch]$DryRun,
    [string]$Subscriptions,
    [string]$AiKeywords,
    [string]$TimeZone,
    [ValidateSet('off', 'on')][string]$AdBlock,
    [ValidateSet('no', 'all', 'split', 'yes')][string]$DualExit,   # yes 是旧写法，等于 all
    [Alias('WiredAdapter')][string]$DefaultAdapter,              # 默认出口：关 TUN 时一切走它；split 时直连也走它
    [Alias('WifiAdapter')][string]$ClashAdapter,                 # Clash 出口：all 时开 TUN 一切走它；split 时只有节点连接走它
    [Alias('HotspotGateway')][string]$LanDns,                    # 局域网 / 内网域名用的 DNS（双出口必填，单出口配合 -IntranetDomains 可选）
    [string]$IntranetDomains,                                    # 企业 / 校园网内外网分离域名（多个用逗号或空格隔开）
    [string]$MeshVpn,                                            # 异地组网预设：easytier / tailscale / zerotier（逗号隔开或 all）
    [string]$MeshCidrs,                                          # 异地组网自定义虚拟网段（IPv4 CIDR，掩码 /8 到 /32，多个用逗号隔开）
    [string]$MeshDomains,                                        # 异地组网自定义中继/打洞域名（多个用逗号隔开）
    [ValidateSet('off', 'guard')][string]$Ipv6Mode = 'off',      # IPv6 策略：off（默认关闭物理网卡 IPv6）或 guard（保留物理网卡 IPv6 + TUN ::/0 守卫拦截）
    [ValidateSet('all', 'claude-only')][string]$SafeDirectScope = 'all', # 安全直连拒绝范围：all（默认）或 claude-only（仅拒绝 Claude）
    [string]$ChainNodes,                                         # 链式代理落地节点：分享链接、文件路径或 keep
    [ValidateSet('auto', 'on', 'off')][string]$ClaudeGroup = 'auto', # 是否为链式落地节点单独建立 Claude 锁死组
    [string]$ExportMobile,                                       # 导出手机端 Clash Mi 与 Shadowrocket 配置到该目录
    [string]$ClashDir,       # Clash Verge 配置目录不在默认位置时（例如便携版）用它指定
    [switch]$GameAccel,      # 兼容雷神 / UU 等 WFP 驱动网游加速器：strict-route 设为 false 并启用「游戏防串流」兜底
    [switch]$RestartClash,   # 由脚本退出 Clash Verge，改完再自动打开
    [switch]$SkipSystem,     # 只改 Clash，不动时区、对时和网卡
    [switch]$Yes
)

$ErrorActionPreference = 'Stop'
$OldOutputEncoding = [Console]::OutputEncoding
try { [Console]::OutputEncoding = [System.Text.Encoding]::UTF8 } catch {}
$Utf8 = New-Object System.Text.UTF8Encoding($false)
$VergeDir = if ($ClashDir) { $ClashDir } else { Join-Path $env:APPDATA 'io.github.clash-verge-rev.clash-verge-rev' }
$ProfileName = '组合配置'
$ProfileMarker = '# 组合配置'
$SafeDirectName = '安全直连'
$SafeDirectMarker = '# 安全直连'
$script:ReopenClash = $false
$script:ClashExe = $null

# 默认筛选规则（三端与文档里的模板一致）
$RegionAI   = '新加坡|狮城|台湾|日本|韩国|美国|加拿大|英国|德国|法国|荷兰|澳大利亚|Singapore|Taiwan|Japan|Korea|United States|USA|Canada|United Kingdom|Germany|France|Netherlands|Australia'
$BlockAI    = '香港|澳门|中国|俄罗斯|伊朗|朝鲜|Hong Kong|HongKong|Macau|China|Russia'
$InfoFilter = '剩余|到期|套餐|官网|客服|邮箱|重置|过期|支持AI|Traffic|Expire|Reset'

$TimeZones = @(
    @{ Label = '新加坡'; Id = 'Singapore Standard Time' },
    @{ Label = '台北'; Id = 'Taipei Standard Time' },
    @{ Label = '东京'; Id = 'Tokyo Standard Time' },
    @{ Label = '首尔'; Id = 'Korea Standard Time' },
    @{ Label = '美国西部'; Id = 'Pacific Standard Time' },
    @{ Label = '美国东部'; Id = 'Eastern Standard Time' },
    @{ Label = '伦敦'; Id = 'GMT Standard Time' },
    @{ Label = '不改时区'; Id = 'skip' }
)

function Say([string]$m, [string]$c = 'Gray') { Write-Host $m -ForegroundColor $c }
function Ask([string]$prompt, [string]$default) {
    $a = Read-Host $(if ($default) { "$prompt [$default]" } else { $prompt })
    if ([string]::IsNullOrWhiteSpace($a)) { return $default }
    return $a.Trim()
}
# 问到输入合法为止：几个选项之一（y / n 当作 yes / no）
function Ask-Choice([string]$prompt, [string[]]$choices, [string]$default) {
    while ($true) {
        $a = (Ask $prompt $default).ToLower()
        if ($a -eq 'y') { $a = 'yes' } elseif ($a -eq 'n') { $a = 'no' }
        if ($choices -contains $a) { return $a }
        Say ("  请输入 {0}" -f ($choices -join ' / ')) 'Yellow'
    }
}
# 问到输入合法为止：1 到 count 的序号，返回下标
function Ask-Index([string]$prompt, [int]$count, [string]$default) {
    while ($true) {
        $n = 0
        if ([int]::TryParse((Ask $prompt $default), [ref]$n) -and $n -ge 1 -and $n -le $count) { return $n - 1 }
        Say "  请输入 1 到 $count 之间的序号" 'Yellow'
    }
}
function Test-Regex([string]$re) { try { [void][regex]::new($re); return $true } catch { return $false } }
function Pause-End { if (-not $Yes) { [void](Read-Host '按回车关闭') } }
function Test-Admin {
    $p = New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
    return $p.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}
function YQ([string]$s) { return "'" + $s.Replace("'", "''") + "'" }
function EscRe([string]$s) { return [regex]::Replace($s, '([\\^$.|?*+()\[\]{}])', '\$1') }
function Read-Text([string]$p) { return [System.IO.File]::ReadAllText($p, [System.Text.Encoding]::UTF8) }
function Write-Text([string]$p, [string]$t) { [System.IO.File]::WriteAllText($p, $t.Replace("`r`n", "`n"), $Utf8) }
function Unquote-Yaml([string]$s) {
    if ($null -eq $s) { return '' }
    $t = $s.Trim()
    if ($t.Length -ge 2 -and $t.StartsWith("'") -and $t.EndsWith("'")) { return $t.Substring(1, $t.Length - 2).Replace("''", "'") }
    if ($t.Length -ge 2 -and $t.StartsWith('"') -and $t.EndsWith('"')) {
        $inner = $t.Substring(1, $t.Length - 2)
        return $inner.Replace('\"', '"').Replace('\\', '\')
    }
    $t = $t -replace '\s+#.*$', ''
    return $t.Trim()
}
function Split-YamlFlowList([string]$raw) {
    $t = $raw.Trim()
    if ($t.StartsWith('[')) { $t = $t.Substring(1) }
    if ($t.EndsWith(']')) { $t = $t.Substring(0, $t.Length - 1) }
    $res = New-Object System.Collections.Generic.List[string]
    $cur = New-Object System.Text.StringBuilder
    $inSq = $false; $inDq = $false
    for ($i = 0; $i -lt $t.Length; $i++) {
        $ch = $t[$i]
        if ($inSq) {
            if ($ch -eq "'" -and ($i + 1 -lt $t.Length) -and $t[$i + 1] -eq "'") { [void]$cur.Append("''"); $i++; continue }
            if ($ch -eq "'") { $inSq = $false }
            [void]$cur.Append($ch)
        } elseif ($inDq) {
            if ($ch -eq '\' -and ($i + 1 -lt $t.Length)) { [void]$cur.Append($ch).Append($t[$i + 1]); $i++; continue }
            if ($ch -eq '"') { $inDq = $false }
            [void]$cur.Append($ch)
        } else {
            if ($ch -eq "'") { $inSq = $true; [void]$cur.Append($ch) }
            elseif ($ch -eq '"') { $inDq = $true; [void]$cur.Append($ch) }
            elseif ($ch -eq ',') {
                $v = Unquote-Yaml ($cur.ToString())
                if ($v -ne '') { $res.Add($v) }
                [void]$cur.Clear()
            } else { [void]$cur.Append($ch) }
        }
    }
    $last = Unquote-Yaml ($cur.ToString())
    if ($last -ne '') { $res.Add($last) }
    return @($res)
}

# ───────────── Clash Verge 进程与本地控制接口 ─────────────
function Find-ClashExe {
    $p = Get-Process -Name 'clash-verge' -ErrorAction SilentlyContinue | Where-Object { $_.Path } | Select-Object -First 1
    if ($p) { return $p.Path }
    foreach ($cand in "$env:ProgramFiles\Clash Verge\clash-verge.exe", "$env:LOCALAPPDATA\Programs\Clash Verge\clash-verge.exe") {
        if (Test-Path -LiteralPath $cand) { return $cand }
    }
    return $null
}

function Stop-ClashVerge {
    $script:ClashExe = Find-ClashExe
    Stop-Process -Name 'clash-verge' -Force -ErrorAction SilentlyContinue
    for ($w = 0; $w -lt 20; $w++) {
        if (-not (Get-Process -Name 'clash-verge' -ErrorAction SilentlyContinue)) {
            if (-not (Get-Process -Name 'clash-verge-service' -ErrorAction SilentlyContinue)) {
                Stop-Process -Name 'verge-mihomo' -Force -ErrorAction SilentlyContinue
            }
            return $true
        }
        Start-Sleep -Milliseconds 500
    }
    return $false
}

function Invoke-ReopenClash {
    if (-not $script:ReopenClash) { return }
    $script:ReopenClash = $false
    $exe = if ($script:ClashExe) { $script:ClashExe } else { Find-ClashExe }
    if ($exe -and (Test-Path -LiteralPath $exe)) {
        try {
            Start-Process -FilePath $exe -WorkingDirectory ([IO.Path]::GetDirectoryName($exe)) | Out-Null
            Say '已重新打开 Clash Verge。' 'Green'
            return
        } catch {}
    }
    Say '没能重新打开 Clash Verge，请手动打开它。' 'Yellow'
}

function Invoke-MihomoPipeGet([string]$pipeName, [string]$path) {
    $client = New-Object System.IO.Pipes.NamedPipeClientStream('.', $pipeName, [System.IO.Pipes.PipeDirection]::InOut)
    try {
        $client.Connect(800)
        $req = [System.Text.Encoding]::ASCII.GetBytes("GET $path HTTP/1.0`r`nHost: localhost`r`n`r`n")
        $client.Write($req, 0, $req.Length)
        $client.Flush()
        $sr = New-Object System.IO.StreamReader($client, [System.Text.Encoding]::UTF8)
        $read = $sr.ReadToEndAsync()
        if (-not $read.Wait(1500)) { return $null }
        $resp = $read.Result
        if ($resp -match '^HTTP/1\.[01] 200\b') {
            $parts = $resp -split "`r`n`r`n", 2
            if ($parts.Count -eq 2) { return $parts[1] }
        }
    } catch {} finally {
        $client.Dispose()
    }
    return $null
}

function Get-MihomoPipeName {
    $cfgFile = Join-Path $VergeDir 'config.yaml'
    if (-not (Test-Path -LiteralPath $cfgFile)) { return '' }
    $cfgText = Read-Text $cfgFile
    if ($cfgText -notmatch '(?m)^external-controller-pipe:[ \t]*([^\r\n]+)') { return '' }
    $rawPipe = (Unquote-Yaml $Matches[1]) -replace '^\\\\\.\\pipe\\', ''
    if ($rawPipe -notmatch '^verge-mihomo[\w.-]*-([0-9a-f]{16,})$') { return '' }
    $suffix = '-' + $Matches[1]
    try {
        $pipes = @([IO.Directory]::GetFiles('\\.\pipe\') | ForEach-Object { $_ -replace '^\\\\\.\\pipe\\', '' } |
            Where-Object { $_ -match '^verge-mihomo[\w.-]+$' -and $_.EndsWith($suffix, [StringComparison]::OrdinalIgnoreCase) })
    } catch { return '' }
    # 拒绝多个模糊匹配，绝不向其他实例或 TCP 控制器传送密钥。
    if ($pipes -contains $rawPipe) { return $rawPipe }
    if ($pipes.Count -eq 1) { return $pipes[0] }
    return ''
}

function Invoke-MihomoPipePost([string]$pipeName, [string]$path) {
    $client = New-Object System.IO.Pipes.NamedPipeClientStream('.', $pipeName, [System.IO.Pipes.PipeDirection]::InOut)
    try {
        $client.Connect(800)
        $req = [System.Text.Encoding]::ASCII.GetBytes("POST $path HTTP/1.0`r`nHost: localhost`r`nContent-Length: 0`r`n`r`n")
        $client.Write($req, 0, $req.Length)
        $client.Flush()
        $sr = New-Object System.IO.StreamReader($client, [System.Text.Encoding]::UTF8)
        $read = $sr.ReadToEndAsync()
        if (-not $read.Wait(1500)) { return $false }
        return ($read.Result -match '^HTTP/1\.[01] 2\d\d\b')
    } catch {} finally {
        $client.Dispose()
    }
    return $false
}

function Get-MihomoGroupNow([string]$group) {
    $pipe = Get-MihomoPipeName
    if (-not $pipe) { return '' }
    $body = Invoke-MihomoPipeGet $pipe ('/proxies/' + [uri]::EscapeDataString($group))
    if ($body) {
        try { return [string](($body | ConvertFrom-Json).now) } catch {}
    }
    return ''
}

function Test-ProfileFileName([string]$file) {
    return ($file -match '^[^\\/:*?"<>|\x00-\x1f]+(?:\.ya?ml|\.js)$' -and
        $file -notmatch '^(?:CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9])(?:\.|$)')
}

function Get-ProfileFilePath([string]$file) {
    if (-not (Test-ProfileFileName $file) -or $file -notmatch '\.ya?ml$') { throw '配置文件名无效，拒绝访问。' }
    $dir = Join-Path $VergeDir 'profiles'
    $path = Join-Path $dir $file
    foreach ($p in $dir, $path) {
        if ((Test-Path -LiteralPath $p) -and ((Get-Item -LiteralPath $p -Force).Attributes -band [IO.FileAttributes]::ReparsePoint)) {
            throw '拒绝读取重定向的订阅目录或文件。'
        }
    }
    return $path
}

# 订阅列表：Clash Verge 的 profiles.yaml 里的条目
function Get-Subscriptions {
    $items = @(); $cur = $null
    foreach ($l in [System.IO.File]::ReadAllLines((Join-Path $VergeDir 'profiles.yaml'), [System.Text.Encoding]::UTF8)) {
        if ($l -match '^- uid:\s*(\S+)') {
            if ($cur) { $items += [pscustomobject]$cur }
            $cur = @{ Uid = $Matches[1]; Type = ''; Name = ''; File = ''; Updated = ''; Opts = @() }
        }
        elseif ($cur -and $l -match '^  (type|name|file|updated):\s*(.*)$') {
            $cur[(Get-Culture).TextInfo.ToTitleCase($Matches[1])] = $Matches[2].Trim().Trim("'").Trim('"')
        }
        elseif ($cur -and $l -match '^    (merge|script|rules|proxies|groups):\s*(\S+)') {
            $ov = $Matches[2].Trim().Trim("'").Trim('"')
            if ($ov -and $ov -ne 'null') { $cur.Opts += $ov }
        }
    }
    if ($cur) { $items += [pscustomobject]$cur }
    foreach ($item in $items) {
        if ($item.File -eq 'null') { $item.File = '' }
        if ($item.File -and -not (Test-ProfileFileName $item.File)) { throw '订阅列表含无效文件名。' }
    }
    return $items
}

# 预览、生成、刷新及导出共用同一组候选。
function Get-SubscriptionProxyItems([string]$file) {
    if (-not $file) { return }
    $path = Get-ProfileFilePath $file
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { return }
    $section = New-Object System.Collections.Generic.List[string]
    $inside = $false
    foreach ($line in [IO.File]::ReadAllLines($path, [Text.Encoding]::UTF8)) {
        if ($line -match '^proxies:\s*(#.*)?$') {
            if ($inside) { throw '订阅含重复的 proxies 段。' }
            $inside = $true
            continue
        }
        if (-not $inside) { continue }
        if ($line -match '^[^\s#-]') { break }
        $section.Add($line)
    }
    foreach ($item in (Split-YamlProxyItems $section.ToArray())) {
        $fields = $item.Fields
        if (-not $fields.name -or -not $fields.type -or $fields.type -eq 'direct' -or $fields.name -cmatch $InfoFilter) { continue }
        if (Test-UnsafeYamlSyntax $item.NormLines) { continue }
        $item
    }
}

function Get-NodeNames([string]$file) {
    foreach ($item in (Get-SubscriptionProxyItems $file)) { $item.Fields.name }
}

function Get-ProxiesPayload([string]$file) {
    $out = New-Object System.Collections.Generic.List[string]
    foreach ($item in (Get-SubscriptionProxyItems $file)) {
        foreach ($line in $item.NormLines) { $out.Add('      ' + $line) }
    }
    return ($out -join "`n")
}

# 只处理生成器的内联 provider 格式。每个 provider 必须各有一个来源和 payload。
function Get-SyncedProfileText([string]$text) {
    $files = @(Get-Subscriptions | Where-Object { $_.Type -eq 'remote' -and $_.File } | ForEach-Object File)
    $result = New-Object System.Collections.Generic.List[string]
    $section = $false; $seen = $false; $inside = $false
    $providers = 0; $completed = 0; $source = ''; $inline = $false
    foreach ($line in ($text.Replace("`r`n", "`n") -split "`n")) {
        if ($inside -and $line.StartsWith('      ')) { continue }
        $inside = $false
        if ($line -match '^proxy-providers:\s*$') {
            if ($seen) { throw '组合配置包含多个 proxy-providers 段。' }
            $seen = $true; $section = $true
            $result.Add($line)
            continue
        } elseif ($line -match '^[^\s#]') { $section = $false }
        if ($section -and $line -match '^  [^ #].*:\s*$') {
            if ($providers -ne $completed) { throw '订阅条目缺少节点或来源。' }
            $providers++; $inline = $false; $source = ''
        } elseif ($section -and $line -eq '    type: inline') {
            if ($inline -or $providers -eq $completed) { throw '内联订阅类型重复或位置异常。' }
            $inline = $true
        } elseif ($section -and $line -match '^    # setup-clash-ai source-file:\s*(\S+)\s*$') {
            if ($source -or $providers -eq $completed -or $files -notcontains $Matches[1]) { throw '订阅来源无效或重复，请重新生成组合配置。' }
            $source = $Matches[1]
        } elseif ($section -and $line -eq '    payload:') {
            if (-not $inline -or -not $source -or $providers -eq $completed) { throw '无法确认内联订阅来源。' }
            $payload = Get-ProxiesPayload $source
            if (-not $payload) { throw '订阅文件缺失或筛选后没有可用节点，请更新订阅。' }
            $result.Add($line)
            $result.Add($payload)
            $inside = $true; $completed++
            continue
        } elseif ($section -and $line -notmatch '^(?:\s*(?:#.*)?|    (?:exclude-filter|exclude-type|override):.*|      (?:additional-prefix|interface-name):.*)$') {
            throw '无法识别订阅结构，请完整重新生成组合配置。'
        }
        $result.Add($line)
    }
    $markerCount = [regex]::Matches($text, '(?m)^[ \t]*# setup-clash-ai source-file:').Count
    if (-not $providers -or $providers -ne $completed -or $markerCount -ne $completed) { throw '无法核对所有内联订阅，请重新生成组合配置。' }
    return ($result -join "`n")
}

function Assert-PayloadSynced([string]$profilePath) {
    $text = (Read-Text $profilePath).Replace("`r`n", "`n")
    $expected = Get-SyncedProfileText $text
    if (-not [string]::Equals($text, $expected, [StringComparison]::Ordinal)) {
        throw '组合配置与筛选后的订阅内容不同，请先运行 -UpdateNodes 再导出。'
    }
}

function Invoke-UpdateNodes {
    $profPath = Find-CombinedProfilePath
    if (-not $profPath) { throw '未找到组合配置，请先运行完整配置。' }
    $original = Read-Text $profPath
    $updated = Get-SyncedProfileText $original
    if (Test-UnsafeYamlSyntax ($updated -split "`n")) { throw '仍含无法确认安全的 YAML 合并或转义键，请检查节点并重建。' }
    $mihomo = @("$env:ProgramFiles\Clash Verge\verge-mihomo.exe", "$env:LOCALAPPDATA\Programs\Clash Verge\verge-mihomo.exe") | Where-Object { Test-Path -LiteralPath $_ -PathType Leaf } | Select-Object -First 1
    if (-not $mihomo) { throw '找不到 Mihomo 内核，未刷新节点。' }
    $id = [guid]::NewGuid().ToString('N')
    $backupDir = Join-Path $VergeDir ("setup-backup-nodes-" + $id)
    New-PrivateDirectory $backupDir
    $checkFile = Join-Path $backupDir 'candidate.check.yaml'
    $backup = Join-Path $backupDir ([IO.Path]::GetFileName($profPath))
    try {
        Write-Text $checkFile $updated
        try { $out = & $mihomo -t -d $VergeDir -f $checkFile 2>&1 | Out-String }
        catch { throw '内核检查失败，未改动原文件。' }
        if ($LASTEXITCODE -ne 0 -or $out -notmatch 'test is successful') { throw '内核检查未通过，未改动原文件。' }
        if (-not [string]::Equals($updated, (Read-Text $checkFile), [StringComparison]::Ordinal)) { throw '临时文件在检查期间发生变化，已取消刷新。' }
        Assert-PayloadSynced $checkFile
        if (-not [string]::Equals($original, (Read-Text $profPath), [StringComparison]::Ordinal)) { throw '组合配置在检查期间发生变化，已取消刷新。' }
        # NTFS 的替换备份可能保留原文件的 ACL，先向私有目录写入可核对的原文。
        [IO.File]::Copy($profPath, $backup)
        if (-not [string]::Equals($original, (Read-Text $backup), [StringComparison]::Ordinal)) { throw '备份与读取的原文不一致，已取消刷新。' }
        [IO.File]::Replace($checkFile, $profPath, [NullString]::Value)
    } finally {
        if ([IO.File]::Exists($checkFile)) { [IO.File]::Delete($checkFile) }
    }
    Say "组合配置已更新，原文件备份到 $backup 。在订阅页重新激活后生效。" 'Green'
}

function Test-LocalProfileMarker($item, [string]$marker) {
    if ($item.Type -ne 'local' -or $item.File -notmatch '\.ya?ml$') { return $false }
    $path = Get-ProfileFilePath $item.File
    return ((Test-Path -LiteralPath $path -PathType Leaf) -and (Read-Text $path).StartsWith($marker))
}

function Find-CombinedProfilePath {
    $all = @(Get-Subscriptions | Where-Object { $_.Type -eq 'local' -and $_.File })
    $cm = Select-String -LiteralPath (Join-Path $VergeDir 'profiles.yaml') -Pattern '^current:\s*(\S+)' | Select-Object -First 1
    $uid = if ($cm) { Unquote-Yaml $cm.Matches[0].Groups[1].Value } else { '' }
    foreach ($item in ($all | Sort-Object { $_.Uid -ne $uid })) {
        $path = Get-ProfileFilePath $item.File
        if ((Test-Path -LiteralPath $path -PathType Leaf) -and (Read-Text $path).StartsWith($ProfileMarker)) { return $path }
    }
    return ''
}

# ───────────── 链式代理（dialer-proxy）解析与移动端（Clash Mi / Shadowrocket）导出 ─────────────
function Decode-Base64Utf8([string]$b64) {
    $s = ($b64 -replace '\s+', '').Replace('-', '+').Replace('_', '/')
    switch ($s.Length % 4) {
        2 { $s += '==' }
        3 { $s += '=' }
        1 { throw '无效的 Base64 内容。' }
    }
    return [System.Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($s))
}

function Test-UnsafeYamlSyntax([string[]]$lines) {
    foreach ($line in $lines) {
        if ($line -match '^\s*#') { continue }
        if ($line -match '(?:^|[\s,{])(?:<<\s*:|"(?:[^"\\]|\\.)*\\[xXuU][^"]*"\s*:)') { return $true }
    }
    return $false
}

function Test-UnsafeProxyCertificate([string[]]$lines) {
    # 仅用于自建/独享链式落地节点：同时拒绝跳过证书校验及合并、转义键。机场中转订阅节点由内层 HTTPS / 链式落地端到端 TLS 保证安全。
    if (Test-UnsafeYamlSyntax $lines) { return $true }
    foreach ($line in $lines) {
        if ($line -match '^\s*#') { continue }
        if ($line -match 'skip-cert-verify[''"]?\s*:(?!\s*(?:false|0|''false''|"false")\s*(?:[,}]|#|$))') { return $true }
    }
    return $false
}

function Parse-UriQuery([string]$q) {
    $h = @{}
    if ([string]::IsNullOrWhiteSpace($q)) { return $h }
    foreach ($kv in ($q.TrimStart('?') -split '&')) {
        if (-not $kv) { continue }
        $parts = $kv -split '=', 2
        $k = [uri]::UnescapeDataString($parts[0])
        $v = if ($parts.Count -gt 1) { [uri]::UnescapeDataString($parts[1]) } else { '' }
        if ($k -in 'insecure','allowInsecure','skip-cert-verify' -and $v -notin 'false','0') { throw '禁止跳过证书校验。' }
        $h[$k] = $v
    }
    return $h
}

function Convert-ShareUriToProxy([string]$rawUri, [int]$idx, [string]$dialerGroup = '链式前置') {
    try {
        $node = Convert-ShareUriFields $rawUri $idx $dialerGroup
        if ($node.Name -match '[\x00-\x1F\x7F\u2028\u2029]' -or (Test-UnsafeProxyCertificate ($node.Yaml -split "\n"))) { throw '节点字段无效。' }
        return $node
    } catch {
        throw "第 $idx 个节点的编码、地址、认证字段或证书校验选项无效。"
    }
}

function Convert-ShareUriFields([string]$rawUri, [int]$idx, [string]$dialerGroup) {
    $u = $rawUri.Trim()
    if ($u -match '(?i)%(?:00|0a|0d)') { throw '节点字段含控制字符。' }
    if ($u -match '^vmess://(.+)$') {
        $payload = $Matches[1].Trim()
        $j = (Decode-Base64Utf8 $payload) | ConvertFrom-Json -ErrorAction Stop
        foreach ($prop in $j.PSObject.Properties) {
            if ($prop.Name -in 'insecure','allowInsecure','skip-cert-verify' -and [string]$prop.Value -notin 'false','0') { throw '禁止跳过证书校验。' }
            if ([string]$prop.Value -match '[\x00-\x1F\x7F\u2028\u2029]') { throw '节点字段含控制字符。' }
        }
        $name = if ($j.ps -and ([string]$j.ps).Trim()) { ([string]$j.ps).Trim() } else { "chain-vmess-$idx" }
        $srv = ([string]$j.add).Trim().Trim('[', ']')
        $port = [int]$j.port
        $uuid = ([string]$j.id).Trim()
        if (-not $srv -or -not $port -or -not $uuid) { throw "vmess 链接缺少服务器、端口或 UUID（第 $idx 个节点）" }
        $aid = 0; [void][int]::TryParse([string]$j.aid, [ref]$aid)
        $cipher = if ($j.scy -and ([string]$j.scy).Trim()) { ([string]$j.scy).Trim() } else { 'auto' }
        $tls = (([string]$j.tls) -eq 'tls' -or ([string]$j.tls) -eq 'true')
        $net = if ($j.net) { ([string]$j.net).Trim().ToLower() } else { 'tcp' }
        $hostHdr = if ($j.host) { ([string]$j.host).Trim() } else { '' }
        $sni = if ($j.sni -and ([string]$j.sni).Trim()) { ([string]$j.sni).Trim() } elseif ($tls -and $hostHdr -and $hostHdr -notmatch ',') { $hostHdr } else { '' }
        $lines = New-Object System.Collections.Generic.List[string]
        $lines.Add("  - name: $(YQ $name)")
        $lines.Add("    type: vmess")
        $lines.Add("    server: $(YQ $srv)")
        $lines.Add("    port: $port")
        $lines.Add("    uuid: $(YQ $uuid)")
        $lines.Add("    alterId: $aid")
        $lines.Add("    cipher: $(YQ $cipher)")
        $lines.Add("    udp: true")
        if ($tls) {
            $lines.Add("    tls: true")
            if ($sni) { $lines.Add("    servername: $(YQ $sni)") }
            if ($j.fp -and ([string]$j.fp).Trim()) { $lines.Add("    client-fingerprint: $(YQ ([string]$j.fp).Trim())") }
            if ($j.alpn -and ([string]$j.alpn).Trim()) {
                $alpns = @(([string]$j.alpn -split ',') | ForEach-Object { $_.Trim() } | Where-Object { $_ } | ForEach-Object { YQ $_ })
                if ($alpns.Count) { $lines.Add("    alpn: [$($alpns -join ', ')]") }
            }
        }
        if ($net -eq 'ws') {
            $wsPath = if ($j.path -and ([string]$j.path).Trim()) { ([string]$j.path).Trim() } else { '/' }
            $lines.Add("    network: ws")
            $lines.Add("    ws-opts:")
            $lines.Add("      path: $(YQ $wsPath)")
            if ($hostHdr) {
                $lines.Add("      headers:")
                $lines.Add("        Host: $(YQ $hostHdr)")
            }
        } elseif ($net -eq 'grpc') {
            $lines.Add("    network: grpc")
            if ($j.path -and ([string]$j.path).Trim()) {
                $lines.Add("    grpc-opts:")
                $lines.Add("      grpc-service-name: $(YQ ([string]$j.path).Trim())")
            }
        }
        if ($dialerGroup) { $lines.Add("    dialer-proxy: $(YQ $dialerGroup)") }
        return [pscustomobject]@{ Name = $name; Yaml = ($lines -join "`n") }
    }

    if ($u -match '^ss://([^#]+)(?:#(.*))?$') {
        $body = $Matches[1].Trim()
        $frag = if ($Matches[2]) { [uri]::UnescapeDataString($Matches[2].Trim()) } else { "chain-ss-$idx" }
        $qPart = ''
        if ($body -match '^([^\?]+)\?(.*)$') { $body = $Matches[1]; $qPart = $Matches[2] }
        if ($body -match '^([^@]+)@(\[[^\]]+\]|[^:/?#]+):(\d+)/?$') {
            $userInfo = $Matches[1]; $srv = $Matches[2].Trim('[', ']'); $port = [int]$Matches[3]
            if ($userInfo -notmatch ':') { $userInfo = Decode-Base64Utf8 $userInfo }
            else { $userInfo = [uri]::UnescapeDataString($userInfo) }
        } else {
            $decoded = Decode-Base64Utf8 $body
            if ($decoded -notmatch '^(.+)@(\[[^\]]+\]|[^:/?#]+):(\d+)/?$') { throw "无法解析 ss 链接（第 $idx 个节点）" }
            $userInfo = $Matches[1]; $srv = $Matches[2].Trim('[', ']'); $port = [int]$Matches[3]
        }
        $mp = $userInfo -split ':', 2
        if ($mp.Count -lt 2) { throw "ss 链接缺少加密方式或密码（第 $idx 个节点）" }
        $lines = New-Object System.Collections.Generic.List[string]
        $lines.Add("  - name: $(YQ $frag)")
        $lines.Add("    type: ss")
        $lines.Add("    server: $(YQ $srv)")
        $lines.Add("    port: $port")
        $lines.Add("    cipher: $(YQ $mp[0])")
        $lines.Add("    password: $(YQ $mp[1])")
        $lines.Add("    udp: true")
        if ($dialerGroup) { $lines.Add("    dialer-proxy: $(YQ $dialerGroup)") }
        return [pscustomobject]@{ Name = $frag; Yaml = ($lines -join "`n") }
    }

    if ($u -match '^(?<scheme>vless|trojan|hysteria2|hy2|socks5|socks)://(?:(?<user>[^@/?#]*)@)?(?<host>\[[^\]]+\]|[^:?/#]+):(?<port>\d+)/?(?:\?(?<query>[^#]*))?(?:#(?<frag>.*))?$') {
        $scheme = $Matches.scheme.ToLower()
        $userRaw = if ($Matches.user) { $Matches.user } else { '' }
        $srv = $Matches.host.Trim('[', ']')
        $port = [int]$Matches.port
        $q = Parse-UriQuery $Matches.query
        $name = if ($Matches.frag -and $Matches.frag.Trim()) { [uri]::UnescapeDataString($Matches.frag.Trim()) } else { "chain-$scheme-$idx" }
        $lines = New-Object System.Collections.Generic.List[string]
        $lines.Add("  - name: $(YQ $name)")

        if ($scheme -in 'socks5', 'socks') {
            $lines.Add("    type: socks5")
            $lines.Add("    server: $(YQ $srv)")
            $lines.Add("    port: $port")
            if ($userRaw) {
                $up = $userRaw -split ':', 2
                if ($up.Count -eq 2) {
                    $lines.Add("    username: $(YQ ([uri]::UnescapeDataString($up[0])))")
                    $lines.Add("    password: $(YQ ([uri]::UnescapeDataString($up[1])))")
                } else {
                    $dec = try { Decode-Base64Utf8 $userRaw } catch { '' }
                    if ($dec -match '^([^:]+):(.*)$') {
                        $lines.Add("    username: $(YQ $Matches[1])")
                        $lines.Add("    password: $(YQ $Matches[2])")
                    }
                }
            }
            if ($q['tls'] -in '1', 'true', 'tls') { $lines.Add("    tls: true") }
            $lines.Add("    udp: true")
        } elseif ($scheme -in 'hysteria2', 'hy2') {
            $lines.Add("    type: hysteria2")
            $lines.Add("    server: $(YQ $srv)")
            $lines.Add("    port: $port")
            $lines.Add("    password: $(YQ ([uri]::UnescapeDataString($userRaw)))")
            if ($q['sni']) { $lines.Add("    sni: $(YQ $q['sni'])") }
            if ($q['obfs']) {
                $lines.Add("    obfs: $(YQ $q['obfs'])")
                if ($q['obfs-password']) { $lines.Add("    obfs-password: $(YQ $q['obfs-password'])") }
            }
        } elseif ($scheme -eq 'trojan') {
            $lines.Add("    type: trojan")
            $lines.Add("    server: $(YQ $srv)")
            $lines.Add("    port: $port")
            $lines.Add("    password: $(YQ ([uri]::UnescapeDataString($userRaw)))")
            $lines.Add("    udp: true")
            $sni = if ($q['sni']) { $q['sni'] } elseif ($q['peer']) { $q['peer'] } else { '' }
            if ($sni) { $lines.Add("    sni: $(YQ $sni)") }
            if ($q['fp']) { $lines.Add("    client-fingerprint: $(YQ $q['fp'])") }
            $net = if ($q['type']) { $q['type'].ToLower() } else { 'tcp' }
            if ($net -eq 'ws') {
                $lines.Add("    network: ws")
                $lines.Add("    ws-opts:")
                $lines.Add("      path: $(YQ $(if ($q['path']) { $q['path'] } else { '/' }))")
                if ($q['host']) { $lines.Add("      headers:"); $lines.Add("        Host: $(YQ $q['host'])") }
            } elseif ($net -eq 'grpc') {
                $lines.Add("    network: grpc")
                $gSvc = if ($q['serviceName']) { $q['serviceName'] } else { $q['path'] }
                if ($gSvc) { $lines.Add("    grpc-opts:"); $lines.Add("      grpc-service-name: $(YQ $gSvc)") }
            }
        } elseif ($scheme -eq 'vless') {
            $lines.Add("    type: vless")
            $lines.Add("    server: $(YQ $srv)")
            $lines.Add("    port: $port")
            $lines.Add("    uuid: $(YQ ([uri]::UnescapeDataString($userRaw)))")
            $lines.Add("    udp: true")
            $sec = if ($q['security']) { $q['security'].ToLower() } else { '' }
            if ($sec -in 'tls', 'reality') {
                $lines.Add("    tls: true")
                $sni = if ($q['sni']) { $q['sni'] } elseif ($q['peer']) { $q['peer'] } else { '' }
                if ($sni) { $lines.Add("    servername: $(YQ $sni)") }
                if ($q['fp']) { $lines.Add("    client-fingerprint: $(YQ $q['fp'])") }
                if ($q['flow']) { $lines.Add("    flow: $(YQ $q['flow'])") }
                if ($sec -eq 'reality' -and $q['pbk']) {
                    $lines.Add("    reality-opts:")
                    $lines.Add("      public-key: $(YQ $q['pbk'])")
                    if ($q['sid']) { $lines.Add("      short-id: $(YQ $q['sid'])") }
                }
            }
            $net = if ($q['type']) { $q['type'].ToLower() } else { 'tcp' }
            if ($net -eq 'ws') {
                $lines.Add("    network: ws")
                $lines.Add("    ws-opts:")
                $lines.Add("      path: $(YQ $(if ($q['path']) { $q['path'] } else { '/' }))")
                if ($q['host']) { $lines.Add("      headers:"); $lines.Add("        Host: $(YQ $q['host'])") }
            } elseif ($net -eq 'grpc') {
                $lines.Add("    network: grpc")
                $gSvc = if ($q['serviceName']) { $q['serviceName'] } else { $q['path'] }
                if ($gSvc) { $lines.Add("    grpc-opts:"); $lines.Add("      grpc-service-name: $(YQ $gSvc)") }
            }
        }
        if ($dialerGroup) { $lines.Add("    dialer-proxy: $(YQ $dialerGroup)") }
        return [pscustomobject]@{ Name = $name; Yaml = ($lines -join "`n") }
    }
    throw "不支持或格式有误的代理节点链接（第 $idx 个节点）（支持 vmess / vless / trojan / ss / hysteria2 / socks5）"
}

function Parse-ProxyItemLines([string[]]$itemLines, [int]$baseIndent) {
    $norm = @($itemLines | ForEach-Object { if ($_.Length -ge $baseIndent) { $_.Substring($baseIndent) } else { $_.TrimStart() } })
    $first = $norm[0]
    $fields = @{}
    $isFlow = ($first -match '^-\s*\{(.*)\}\s*(#.*)?$')
    if ($isFlow) {
        $flowBody = $Matches[1]
        foreach ($k in 'name', 'type', 'server', 'port', 'uuid', 'alterId', 'cipher', 'tls', 'servername', 'sni', 'password', 'username', 'network', 'flow', 'client-fingerprint', 'skip-cert-verify', 'dialer-proxy', 'obfs', 'obfs-password') {
            if ($flowBody -match ('(?:^|,)\s*' + [regex]::Escape($k) + ':\s*(''(?:''''|[^''])*''|"(?:\\.|[^"])*"|[^,}\[\]]+)')) {
                $fields[$k] = Unquote-Yaml $Matches[1]
            }
        }
        if ($flowBody -match 'ws-opts:\s*\{([^}]*(?:\{[^}]*\}[^}]*)*)\}') {
            $wsb = $Matches[1]
            if ($wsb -match 'path:\s*(''(?:''''|[^''])*''|"(?:\\.|[^"])*"|[^,}]+)') { $fields['ws_path'] = Unquote-Yaml $Matches[1] }
            if ($wsb -match 'Host:\s*(''(?:''''|[^''])*''|"(?:\\.|[^"])*"|[^,}]+)') { $fields['ws_host'] = Unquote-Yaml $Matches[1] }
        }
        if ($flowBody -match 'grpc-service-name:\s*(''(?:''''|[^''])*''|"(?:\\.|[^"])*"|[^,}]+)') { $fields['grpc_service'] = Unquote-Yaml $Matches[1] }
        if ($flowBody -match 'public-key:\s*(''(?:''''|[^''])*''|"(?:\\.|[^"])*"|[^,}]+)') { $fields['pbk'] = Unquote-Yaml $Matches[1] }
        if ($flowBody -match 'short-id:\s*(''(?:''''|[^''])*''|"(?:\\.|[^"])*"|[^,}]+)') { $fields['sid'] = Unquote-Yaml $Matches[1] }
    } else {
        $subSec = ''
        foreach ($nl in $norm) {
            if ($nl -match '^(?:-\s+|  )([a-zA-Z0-9_-]+):\s*(.*)$') {
                $k = $Matches[1]; $v = $Matches[2].Trim()
                if ($v -eq '' -or $v.StartsWith('#')) { $subSec = $k }
                else { $subSec = ''; $fields[$k] = Unquote-Yaml $v }
            } elseif ($subSec -eq 'ws-opts') {
                if ($nl -match '^\s{4}path:\s*(.+)$') { $fields['ws_path'] = Unquote-Yaml $Matches[1] }
                elseif ($nl -match '^\s{6}Host:\s*(.+)$') { $fields['ws_host'] = Unquote-Yaml $Matches[1] }
            } elseif ($subSec -eq 'grpc-opts' -and $nl -match '^\s{4}grpc-service-name:\s*(.+)$') {
                $fields['grpc_service'] = Unquote-Yaml $Matches[1]
            } elseif ($subSec -eq 'reality-opts') {
                if ($nl -match '^\s{4}public-key:\s*(.+)$') { $fields['pbk'] = Unquote-Yaml $Matches[1] }
                elseif ($nl -match '^\s{4}short-id:\s*(.+)$') { $fields['sid'] = Unquote-Yaml $Matches[1] }
            }
        }
    }
    return [pscustomobject]@{ IsFlow = $isFlow; NormLines = $norm; Fields = $fields }
}

function Format-ProxyItemForTopLevel($parsed, [string]$overrideName = '', [string]$overrideDialer = '', [switch]$StripInterface) {
    $finalName = if ($overrideName) { $overrideName } else { $parsed.Fields['name'] }
    if ($parsed.IsFlow) {
        $line = $parsed.NormLines[0]
        if ($overrideName) {
            $reN = [regex]::new('(^-\s*\{\s*|,\s*)name:\s*(''(?:''''|[^''])*''|"(?:\\.|[^"])*"|[^,}]+)')
            $line = $reN.Replace($line, { param($m) "$($m.Groups[1].Value)name: $(YQ $finalName)" }, 1)
        }
        if ($StripInterface) {
            $line = $line -replace ',\s*interface-name:\s*(''(?:''''|[^''])*''|"(?:\\.|[^"])*"|[^,}]+)', ''
            $line = $line -replace '(\{\s*)interface-name:\s*(''(?:''''|[^''])*''|"(?:\\.|[^"])*"|[^,}]+)\s*,\s*', '$1'
        }
        if ($overrideDialer) {
            if ($line -match '(?:^|\{|,)\s*dialer-proxy:\s*') {
                $line = $line -replace '((?:^|\{|,)\s*dialer-proxy:\s*)(''(?:''''|[^''])*''|"(?:\\.|[^"])*"|[^,}]+)', ('${1}' + (YQ $overrideDialer))
            } else {
                $line = $line -replace '\}\s*(#.*)?$', (", dialer-proxy: $(YQ $overrideDialer) }")
            }
        }
        return ('  ' + $line)
    } else {
        $out = New-Object System.Collections.Generic.List[string]
        $hasDialer = $false
        foreach ($nl in $parsed.NormLines) {
            if ($StripInterface -and $nl -match '^(?:-\s+|  )interface-name:\s*') { continue }
            if ($overrideName -and $nl -match '^(-\s+|  )name:\s*(.+)$') {
                $out.Add('  ' + $Matches[1] + 'name: ' + (YQ $finalName))
                continue
            }
            if ($overrideDialer -and $nl -match '^(-\s+|  )dialer-proxy:\s*(.+)$') {
                $out.Add('  ' + $Matches[1] + 'dialer-proxy: ' + (YQ $overrideDialer))
                $hasDialer = $true
                continue
            }
            $out.Add('  ' + $nl)
        }
        if ($overrideDialer -and -not $hasDialer) { $out.Add("    dialer-proxy: $(YQ $overrideDialer)") }
        return ($out -join "`n")
    }
}

function Convert-ProxyFieldsToUri([hashtable]$f) {
    $t = if ($f['type']) { $f['type'].ToLower() } else { '' }
    $name = if ($f['name']) { $f['name'] } else { 'node' }
    $srv = if ($f['server']) { $f['server'] } else { '' }
    $port = if ($f['port']) { $f['port'] } else { '' }
    if (-not $srv -or -not $port) { return '' }
    $hostPart = if ($srv -match ':' -and -not $srv.StartsWith('[')) { "[$srv]" } else { $srv }
    $frag = [uri]::EscapeDataString($name)

    if ($t -eq 'vmess') {
        $tlsVal = if ($f['tls'] -in 'true', 'tls', '1') { 'tls' } else { '' }
        $netVal = if ($f['network']) { $f['network'] } else { 'tcp' }
        $sniVal = if ($f['servername']) { $f['servername'] } elseif ($f['sni']) { $f['sni'] } else { '' }
        $hostVal = if ($f['ws_host']) { $f['ws_host'] } elseif ($netVal -eq 'ws' -and $sniVal) { $sniVal } else { '' }
        $pathVal = if ($f['ws_path']) { $f['ws_path'] } elseif ($f['grpc_service']) { $f['grpc_service'] } elseif ($netVal -eq 'ws') { '/' } else { '' }
        $obj = [ordered]@{
            v    = '2'
            ps   = [string]$name
            add  = [string]$srv
            port = [string]$port
            id   = [string]$f['uuid']
            aid  = [string]$(if ($f['alterId']) { $f['alterId'] } else { '0' })
            scy  = [string]$(if ($f['cipher']) { $f['cipher'] } else { 'auto' })
            net  = [string]$netVal
            type = 'none'
            host = [string]$hostVal
            path = [string]$pathVal
            tls  = [string]$tlsVal
            sni  = [string]$sniVal
            alpn = ''
            fp   = [string]$(if ($f['client-fingerprint']) { $f['client-fingerprint'] } else { '' })
        }
        $jsonBytes = [System.Text.Encoding]::UTF8.GetBytes(($obj | ConvertTo-Json -Compress))
        return 'vmess://' + [Convert]::ToBase64String($jsonBytes)
    }
    if ($t -eq 'ss') {
        $rawAuth = "$($f['cipher']):$($f['password'])"
        $b64 = [Convert]::ToBase64String([System.Text.Encoding]::UTF8.GetBytes($rawAuth)).TrimEnd('=')
        return "ss://${b64}@${hostPart}:${port}#${frag}"
    }
    if ($t -in 'vless', 'trojan', 'hysteria2') {
        $cred = if ($t -eq 'vless') { $f['uuid'] } else { $f['password'] }
        $qp = New-Object System.Collections.Generic.List[string]
        $sniVal = if ($f['servername']) { $f['servername'] } elseif ($f['sni']) { $f['sni'] } else { '' }
        if ($t -eq 'vless') {
            $qp.Add('encryption=none')
            if ($f['pbk']) {
                $qp.Add('security=reality')
                $qp.Add("pbk=$([uri]::EscapeDataString($f['pbk']))")
                if ($f['sid']) { $qp.Add("sid=$([uri]::EscapeDataString($f['sid']))") }
            } elseif ($f['tls'] -in 'true', 'tls', '1') {
                $qp.Add('security=tls')
            }
            if ($f['flow']) { $qp.Add("flow=$([uri]::EscapeDataString($f['flow']))") }
        }
        if ($sniVal) { $qp.Add("sni=$([uri]::EscapeDataString($sniVal))") }
        if ($f['client-fingerprint']) { $qp.Add("fp=$([uri]::EscapeDataString($f['client-fingerprint']))") }
        if ($t -eq 'hysteria2' -and $f['obfs']) {
            $qp.Add("obfs=$([uri]::EscapeDataString($f['obfs']))")
            if ($f['obfs-password']) { $qp.Add("obfs-password=$([uri]::EscapeDataString($f['obfs-password']))") }
        }
        if ($f['network'] -eq 'ws') {
            $qp.Add('type=ws')
            if ($f['ws_path']) { $qp.Add("path=$([uri]::EscapeDataString($f['ws_path']))") }
            if ($f['ws_host']) { $qp.Add("host=$([uri]::EscapeDataString($f['ws_host']))") }
        } elseif ($f['network'] -eq 'grpc') {
            $qp.Add('type=grpc')
            if ($f['grpc_service']) { $qp.Add("serviceName=$([uri]::EscapeDataString($f['grpc_service']))") }
        }
        $qs = if ($qp.Count) { '?' + ($qp -join '&') } else { '' }
        return "${t}://$([uri]::EscapeDataString($cred))@${hostPart}:${port}${qs}#${frag}"
    }
    if ($t -eq 'socks5') {
        $auth = if ($f['username']) { "$([uri]::EscapeDataString($f['username'])):$([uri]::EscapeDataString($f['password']))@" } else { '' }
        return "socks5://${auth}${hostPart}:${port}#${frag}"
    }
    return ''
}

function Split-YamlProxyItems([string[]]$sectionLines) {
    $items = New-Object System.Collections.ArrayList
    $ind = -1
    $curLines = New-Object System.Collections.Generic.List[string]
    foreach ($raw in $sectionLines) {
        $l = $raw.TrimEnd("`r")
        if ([string]::IsNullOrWhiteSpace($l) -or $l -match '^\s*#') { continue }
        if ($l -match '^(\s*)-\s+(.*)$') {
            $thisInd = $Matches[1].Length
            if ($ind -lt 0) { $ind = $thisInd }
            if ($thisInd -eq $ind) {
                if ($curLines.Count -gt 0) {
                    [void]$items.Add((Parse-ProxyItemLines $curLines.ToArray() $ind))
                    $curLines.Clear()
                }
                $curLines.Add($l)
                continue
            }
        }
        if ($curLines.Count -gt 0) { $curLines.Add($l) }
    }
    if ($curLines.Count -gt 0 -and $ind -ge 0) { [void]$items.Add((Parse-ProxyItemLines $curLines.ToArray() $ind)) }
    return @($items.ToArray())
}

function Test-SafeLeafPath([string]$p) {
    if ([string]::IsNullOrWhiteSpace($p) -or $p.Length -gt 248) { return $false }
    if ($p -match '^[a-zA-Z][a-zA-Z0-9+.-]*://' -or $p -match '[\r\n?*<>|"]') { return $false }
    try { return [bool](Test-Path -LiteralPath $p -PathType Leaf -ErrorAction SilentlyContinue) } catch { return $false }
}

function Get-ExistingChainNodes([string]$profPath, [string]$targetDialer = '链式前置') {
    $res = New-Object System.Collections.ArrayList
    if (-not (Test-SafeLeafPath $profPath)) { return @() }
    $lines = [System.IO.File]::ReadAllLines($profPath, [System.Text.Encoding]::UTF8)
    $start = -1
    for ($i = 0; $i -lt $lines.Count; $i++) { if ($lines[$i].TrimEnd("`r") -match '^proxies:\s*(#.*)?$') { $start = $i; break } }
    if ($start -lt 0) { return @() }
    $sec = New-Object System.Collections.Generic.List[string]
    for ($i = $start + 1; $i -lt $lines.Count; $i++) {
        $l = $lines[$i].TrimEnd("`r")
        if ($l -match '^[^\s#-]') { break }
        $sec.Add($l)
    }
    foreach ($p in (Split-YamlProxyItems $sec.ToArray())) {
        if ($p.Fields['type'] -ne 'direct' -and $p.Fields['dialer-proxy']) {
            $yaml = Format-ProxyItemForTopLevel $p '' $targetDialer -StripInterface
            [void]$res.Add([pscustomobject]@{ Name = $p.Fields['name']; Dialer = $p.Fields['dialer-proxy']; Yaml = $yaml; Fields = $p.Fields })
        }
    }
    return @($res.ToArray())
}

function Resolve-ChainNodes([string]$spec, [string]$existingProfPath) {
    $res = New-Object System.Collections.ArrayList
    if ([string]::IsNullOrWhiteSpace($spec)) { return @() }
    $trimmed = $spec.Trim()
    if ($trimmed.ToLower() -in 'none', 'off', 'no') { return @() }
    if ($trimmed.ToLower() -eq 'keep') {
        $kept = @(Get-ExistingChainNodes $existingProfPath '链式前置')
        if ($kept.Count -eq 0) { throw '指定了 -ChainNodes keep，但已有「组合配置」中没有检测到任何带 dialer-proxy 的链式落地节点。' }
        foreach ($node in $kept) {
            if (Test-UnsafeProxyCertificate ($node.Yaml -split "\n")) { throw '原链式节点跳过证书校验，请更换节点。' }
        }
        return $kept
    }
    $rawContent = if (Test-SafeLeafPath $trimmed) { Read-Text $trimmed } else { $trimmed }
    if ($rawContent -match '(?m)^\s*(proxies:\s*$|-\s*\{?\s*name:\s*)') {
        $yLines = @($rawContent -split "`r?`n")
        $pStart = 0
        for ($i = 0; $i -lt $yLines.Count; $i++) { if ($yLines[$i] -match '^proxies:\s*(#.*)?$') { $pStart = $i + 1; break } }
        $sec = New-Object System.Collections.Generic.List[string]
        for ($i = $pStart; $i -lt $yLines.Count; $i++) {
            if ($pStart -gt 0 -and $yLines[$i] -match '^[^\s#-]') { break }
            $sec.Add($yLines[$i])
        }
        $seen = @{}
        foreach ($p in (Split-YamlProxyItems $sec.ToArray())) {
            if ($p.Fields['type'] -eq 'direct' -or -not $p.Fields['name']) { continue }
            if (Test-UnsafeProxyCertificate $p.NormLines) { throw '链式节点禁止跳过证书校验。' }
            $nm = $p.Fields['name']; $base = $nm; $n = 2
            while ($seen.ContainsKey($nm)) { $nm = "$base-$n"; $n++ }
            $seen[$nm] = $true
            [void]$res.Add([pscustomobject]@{ Name = $nm; Dialer = '链式前置'; Yaml = (Format-ProxyItemForTopLevel $p $nm '链式前置' -StripInterface); Fields = $p.Fields })
        }
        if ($res.Count -eq 0) { throw '提供的节点 YAML 文件中没有解析到有效代理节点。' }
        return @($res.ToArray())
    }
    $tokens = @($rawContent -split '[\r\n,;]+' | ForEach-Object { $_.Trim() } | Where-Object { $_ -and -not $_.StartsWith('#') })
    $seen = @{}
    if (-not $tokens.Count) { throw '未解析到可用的链式节点。' }
    $idx = 1
    foreach ($tok in $tokens) {
        $item = Convert-ShareUriToProxy $tok $idx '链式前置'
        $nm = $item.Name; $base = $nm; $n = 2
        while ($seen.ContainsKey($nm)) { $nm = "$base-$n"; $n++ }
        if ($nm -ne $item.Name) {
            $parsedTmp = (Split-YamlProxyItems ($item.Yaml -split "`n"))[0]
            $item = [pscustomobject]@{ Name = $nm; Yaml = (Format-ProxyItemForTopLevel $parsedTmp $nm '链式前置') }
        }
        $seen[$nm] = $true
        [void]$res.Add($item)
        $idx++
    }
    return @($res.ToArray())
}

function New-PrivateDirectory([string]$stage) {
    if (Test-Path -LiteralPath $stage) { throw '拒绝复用已有的临时目录或备份目录。' }
    $sid = [Security.Principal.WindowsIdentity]::GetCurrent().User
    $acl = [Security.AccessControl.DirectorySecurity]::new()
    $acl.SetAccessRuleProtection($true, $false)
    $acl.AddAccessRule([Security.AccessControl.FileSystemAccessRule]::new($sid,'FullControl','ContainerInherit,ObjectInherit','None','Allow'))
    [void][IO.Directory]::CreateDirectory($stage)
    Set-Acl -LiteralPath $stage -AclObject $acl -ErrorAction Stop
    $actual = Get-Acl -LiteralPath $stage -ErrorAction Stop
    $rules = @($actual.GetAccessRules($true, $true, [Security.Principal.SecurityIdentifier]))
    if (-not $actual.AreAccessRulesProtected -or $rules.Count -ne 1 -or $rules[0].IdentityReference -ne $sid) {
        throw '无法确保私有目录仅本人可读。'
    }
}

function Publish-MobileFiles([string]$outDir, $files) {
    $mihomo = @("$env:ProgramFiles\Clash Verge\verge-mihomo.exe", "$env:LOCALAPPDATA\Programs\Clash Verge\verge-mihomo.exe") |
        Where-Object { Test-Path -LiteralPath $_ -PathType Leaf } | Select-Object -First 1
    if (-not $mihomo) { throw '未找到 verge-mihomo.exe，无法校验，未发布移动配置。' }

    $names = @('ClashMi-Mobile.yaml','Shadowrocket-AI.conf','Shadowrocket-ChainNodes.txt')
    $dest = [IO.DirectoryInfo]::new($ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($outDir))
    # 仅替换专用导出目录。不更改现有目录的 ACL，不删除或移动无关文件。
    for ($attempt = 0; $attempt -lt 2; $attempt++) {
        if (-not $dest.Exists) { break }
        if ($dest.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw '导出目录不能是链接。' }
        $entries = @($dest.GetFileSystemInfos())
        $known = @($entries | Where-Object { $_.Name -in $names })
        if ($known.Count -eq $entries.Count -and $dest.Parent -and $dest.FullName -ne $PWD.Path) {
            foreach ($item in $known) {
                if ($item -is [IO.DirectoryInfo] -or ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)) { throw '导出文件不能是目录或链接。' }
            }
            break
        }
        if ($known.Count -or $attempt) { throw '请先将无关文件移出专用导出目录。' }
        $dest = [IO.DirectoryInfo]::new((Join-Path $dest.FullName 'ClashAI-Mobile'))
    }
    [void]$dest.Parent.Create()
    $stage = Join-Path $dest.Parent.FullName ('.mobile-' + [guid]::NewGuid().ToString('N'))
    $old = $stage + '.old'
    New-PrivateDirectory $stage
    try {
        foreach ($name in $files.Keys) { Write-Text (Join-Path $stage $name) $files[$name] }
        $candidate = Join-Path $stage 'ClashMi-Mobile.yaml'
        try {
            $result = & $mihomo -t -d $VergeDir -f $candidate 2>&1 | Out-String
            if ($LASTEXITCODE -ne 0 -or $result -notmatch 'test is successful') { throw '校验未通过。' }
        } catch { throw 'Clash Mi 内核检查失败，未发布移动配置。' }

        # 同卷重命名，旧清单在无链重导时随旧目录一并撤下。发布失败则恢复原目录。
        if ($dest.Exists) { [IO.Directory]::Move($dest.FullName, $old) }
        try { [IO.Directory]::Move($stage, $dest.FullName) }
        catch {
            if ([IO.Directory]::Exists($old)) { [IO.Directory]::Move($old, $dest.FullName) }
            throw
        }
        if ([IO.Directory]::Exists($old)) {
            foreach ($name in $names) { [IO.File]::Delete((Join-Path $old $name)) }
            [IO.Directory]::Delete($old)
        }
    } finally {
        if ([IO.Directory]::Exists($stage)) {
            foreach ($name in $names) { [IO.File]::Delete((Join-Path $stage $name)) }
            [IO.Directory]::Delete($stage)
        }
    }
    return $dest.FullName
}

function Invoke-ExportMobile([string]$outDir, [string]$sourceProfile = '') {
    $profPath = if ($sourceProfile) { $sourceProfile } else { Find-CombinedProfilePath }
    if (-not $profPath -or -not (Test-Path -LiteralPath $profPath)) {
        throw '找不到已生成的「组合配置」：请先完整运行一次脚本生成组合配置，再导出移动端配置。'
    }
    Assert-PayloadSynced $profPath
    $sourceLines = [System.IO.File]::ReadAllLines($profPath, [System.Text.Encoding]::UTF8)
    if (Test-UnsafeYamlSyntax $sourceLines) { throw '组合配置含无法确认安全的 YAML 合并或转义键，请重新生成。' }

    # 按顶层键拆分 YAML 段落
    $sections = @{}
    $curKey = ''
    foreach ($raw in $sourceLines) {
        $l = $raw.TrimStart([char]0xFEFF).TrimEnd("`r")
        if ($l -match '^([a-zA-Z0-9_-]+):\s*(#.*)?$') {
            $curKey = $Matches[1]
            if (-not $sections.ContainsKey($curKey)) { $sections[$curKey] = New-Object System.Collections.Generic.List[string] }
            continue
        }
        if ($curKey -and $l -notmatch '^#') { $sections[$curKey].Add($l) }
        elseif ($curKey -and $l -match '^\s+#') { $sections[$curKey].Add($l) }
    }

    $flatProxies = New-Object System.Collections.Generic.List[string]
    $usedNames = @{}
    $rawNames = @{}
    $nameCounts = @{}
    $resolvedGroups = @{}
    $chainedList = New-Object System.Collections.ArrayList

    # 1. 提取顶层非 direct 节点（保留 dialer-proxy，剔除桌面网卡 interface-name）
    if ($sections.ContainsKey('proxies')) {
        foreach ($p in (Split-YamlProxyItems $sections['proxies'].ToArray())) {
            if ($p.Fields['type'] -eq 'direct' -or -not $p.Fields['name']) { continue }
            $nm = $p.Fields['name']
            $usedNames[$nm] = $true
            $rawNames[$nm] = $nm
            $nameCounts[$nm]++
            $flatProxies.Add((Format-ProxyItemForTopLevel $p '' '' -StripInterface))
            if ($p.Fields['dialer-proxy']) {
                [void]$chainedList.Add([pscustomobject]@{ Name = $nm; Dialer = $p.Fields['dialer-proxy']; Fields = $p.Fields })
            }
        }
    }

    # 2. 扁平化展开所有 proxy-providers (type: inline) 到顶层 proxies，兼容一切 Mihomo 移动端客户端
    $provNodes = @{}
    if ($sections.ContainsKey('proxy-providers')) {
        $pLines = $sections['proxy-providers']
        $i = 0
        while ($i -lt $pLines.Count) {
            $l = $pLines[$i]
            if ($l -match '^  (''[^'']+''|"[^"]+"|[^:#\s][^:]*):\s*(#.*)?$') {
                $pKey = Unquote-Yaml $Matches[1]
                $exFilter = ''; $exType = ''; $prefix = ''
                $payloadLines = New-Object System.Collections.Generic.List[string]
                $inPay = $false
                $i++
                while ($i -lt $pLines.Count -and $pLines[$i] -notmatch '^  (''[^'']+''|"[^"]+"|[^:#\s][^:]*):\s*(#.*)?$') {
                    $pl = $pLines[$i]
                    if (-not $inPay) {
                        if ($pl -match '^\s{4}exclude-filter:\s*(.+)$') { $exFilter = Unquote-Yaml $Matches[1] }
                        elseif ($pl -match '^\s{4}exclude-type:\s*(.+)$') { $exType = (Unquote-Yaml $Matches[1]).ToLower() }
                        elseif ($pl -match '^\s{6}additional-prefix:\s*(.+)$') { $prefix = Unquote-Yaml $Matches[1] }
                        elseif ($pl -match '^\s{4}payload:\s*(#.*)?$') { $inPay = $true }
                    } else {
                        $payloadLines.Add($pl)
                    }
                    $i++
                }
                $pList = New-Object System.Collections.Generic.List[string]
                $exTypes = if ($exType) { @($exType -split '\|' | ForEach-Object { $_.Trim().ToLower() }) } else { @() }
                foreach ($item in (Split-YamlProxyItems $payloadLines.ToArray())) {
                    $rawName = $item.Fields['name']
                    $pType = if ($item.Fields['type']) { $item.Fields['type'].ToLower() } else { '' }
                    if (-not $rawName) { continue }
                    $nameCounts[$rawName]++
                    if ($pType -eq 'direct' -or ($exTypes -contains $pType)) { continue }
                    if ($exFilter -and ($rawName -cmatch $exFilter)) { continue }
                    $fullName = $prefix + $rawName
                    $baseN = $fullName; $dupIdx = 2
                    while ($usedNames.ContainsKey($fullName)) { $fullName = "$baseN $dupIdx"; $dupIdx++ }
                    $usedNames[$fullName] = $true
                    $rawNames[$fullName] = $rawName
                    $pList.Add($fullName)
                    $flatProxies.Add((Format-ProxyItemForTopLevel $item $fullName '' -StripInterface))
                }
                $provNodes[$pKey] = @($pList)
                continue
            }
            $i++
        }
    }
    if ($flatProxies.Count -eq 0) { throw '「组合配置」中没有提取到任何可用代理节点，无法导出。' }

    # 3. 解析并展开 proxy-groups（移除桌面专属组 直连 / Minecraft兜底 / 游戏防串流，将 use + filter 静态展开为显式节点列表）
    $dropGroups = @('直连', 'Minecraft兜底', '游戏防串流')
    $groups = New-Object System.Collections.ArrayList
    if ($sections.ContainsKey('proxy-groups')) {
        $gLines = $sections['proxy-groups']
        $curG = $null; $listMode = ''
        foreach ($gl in $gLines) {
            if ([string]::IsNullOrWhiteSpace($gl) -or $gl -match '^\s*#') { continue }
            if ($gl -match '^  -\s+([a-zA-Z0-9_-]+):\s*(.*)$') {
                if ($curG) { [void]$groups.Add([pscustomobject]$curG) }
                $curG = @{ Name = ''; Type = 'select'; ExplicitType = $false; Proxies = (New-Object System.Collections.Generic.List[string]); Use = (New-Object System.Collections.Generic.List[string]); Filter = ''; ExcludeFilter = ''; Url = ''; Interval = '' }
                $listMode = ''
                $k = $Matches[1]; $v = $Matches[2].Trim()
                if ($k -eq 'name') { $curG.Name = Unquote-Yaml $v }
            } elseif ($curG -and $gl -match '^    ([a-zA-Z0-9_-]+):\s*(.*)$') {
                $k = $Matches[1]; $v = $Matches[2].Trim()
                $listMode = ''
                switch ($k) {
                    'name'           { $curG.Name = Unquote-Yaml $v }
                    'type'           { $curG.Type = Unquote-Yaml $v; $curG.ExplicitType = $true }
                    'filter'         { $curG.Filter = Unquote-Yaml $v }
                    'exclude-filter' { $curG.ExcludeFilter = Unquote-Yaml $v }
                    'url'            { $curG.Url = Unquote-Yaml $v }
                    'interval'       { $curG.Interval = Unquote-Yaml $v }
                    'proxies'        { if ($v.StartsWith('[')) { foreach ($x in (Split-YamlFlowList $v)) { $curG.Proxies.Add($x) } } elseif (-not $v) { $listMode = 'proxies' } }
                    'use'            { if ($v.StartsWith('[')) { foreach ($x in (Split-YamlFlowList $v)) { $curG.Use.Add($x) } } elseif (-not $v) { $listMode = 'use' } }
                }
            } elseif ($curG -and $listMode -and $gl -match '^      -\s+(.+)$') {
                $val = Unquote-Yaml $Matches[1]
                if ($listMode -eq 'proxies') { $curG.Proxies.Add($val) } elseif ($listMode -eq 'use') { $curG.Use.Add($val) }
            }
        }
        if ($curG) { [void]$groups.Add([pscustomobject]$curG) }
    }

    # 旧模板的普通境外解析使用独立 DNS 组。仅迁移该组的标准结构与两个默认引用。
    # 若其他自定义规则、组或链式节点仍依赖它，保留原组，不改写这些引用。
    $legacyDns = @($groups | Where-Object {
        $_.Name -ceq 'DNS' -and $_.ExplicitType -and $_.Type -eq 'select' -and $_.Proxies.Count -eq 1 -and
        $_.Proxies[0] -ceq '其他' -and $_.Use.Count -gt 0 -and -not $_.Filter -and -not $_.ExcludeFilter
    })
    $migrateDns = $legacyDns.Count -eq 1 -and $groups.Name -ccontains '其他' -and -not $usedNames.ContainsKey('DNS')
    $legacyDnsKey = '^  (?:nameserver:|  [''"]?rule-set:ai-exclude[''"]?:)[ \t]*\['
    $legacyDnsRef = '(?<=/dns-query)#DNS(?=[''"\s,\]&]|$)'
    if ($migrateDns) {
        $dnsLines = $sections['dns']
        for ($i = 0; $i -lt $dnsLines.Count; $i++) {
            if ($dnsLines[$i] -cmatch $legacyDnsKey) {
                $dnsLines[$i] = $dnsLines[$i] -creplace $legacyDnsRef, '#其他'
            }
        }
        $otherRefs = @($groups | Where-Object { $_.Proxies -ccontains 'DNS' })
        $otherRefs += @($chainedList | Where-Object { $_.Dialer -ceq 'DNS' })
        $otherRefs += @($flatProxies | Where-Object { $_ -cmatch '(?:^|[\s,{])dialer-proxy:\s*[''"]?DNS[''"]?(?=[\s,}]|$)' })
        $otherRefs += @($dnsLines | Where-Object { $_ -cmatch '#DNS(?=[''"\s,\]&]|$)' })
        $otherRefs += @($sections['rules'] | Where-Object { $_ -cmatch ',\s*DNS(?:,no-resolve)?[''"]?\s*(?:#.*)?$' })
        $otherRefs += @($sections['rule-providers'] | Where-Object { $_ -cmatch '(?:^|[\s,{])proxy:\s*[''"]?DNS[''"]?(?=[\s,}]|$)' })
        if (-not $otherRefs.Count) { $dropGroups += 'DNS' }
    }
    $mobileGroupLines = New-Object System.Collections.Generic.List[string]
    $hasClaudeGroup = $false
    $adBlockDefaultReject = $false
    foreach ($g in $groups) {
        if ($dropGroups -contains $g.Name) { continue }
        if ($g.Name -eq 'Claude') { $hasClaudeGroup = $true }
        if ($g.Name -eq '广告拦截' -and $g.Proxies.Count -gt 0 -and $g.Proxies[0] -eq 'REJECT') { $adBlockDefaultReject = $true }
        $resolved = New-Object System.Collections.Generic.List[string]
        foreach ($px in $g.Proxies) {
            $mapped = if ($px -eq '直连') { 'DIRECT' } else { $px }
            if ($dropGroups -contains $mapped) { continue }
            if (-not $resolved.Contains($mapped)) { $resolved.Add($mapped) }
        }
        foreach ($u in $g.Use) {
            if (-not $provNodes.ContainsKey($u)) { continue }
            foreach ($pn in $provNodes[$u]) {
                if ($g.Filter -and ($pn -cnotmatch $g.Filter)) { continue }
                if ($g.ExcludeFilter -and ($pn -cmatch $g.ExcludeFilter)) { continue }
                if (-not $resolved.Contains($pn)) { $resolved.Add($pn) }
            }
        }
        if ($g.Name -in 'Claude','AI','链式前置') {
            [void]$resolved.Remove('REJECT')
            $resolved.Insert(0, 'REJECT')
        }
        if ($resolved.Count -eq 0) { $resolved.Add('REJECT') }
        $resolvedGroups[$g.Name] = $resolved.ToArray()
        $mobileGroupLines.Add("  - name: $(YQ $g.Name)")
        $mobileGroupLines.Add("    type: $($g.Type)")
        $mobileGroupLines.Add("    proxies:")
        foreach ($rp in $resolved) { $mobileGroupLines.Add("      - $(YQ $rp)") }
        if ($g.Url) { $mobileGroupLines.Add("    url: $(YQ $g.Url)") }
        if ($g.Interval) { $mobileGroupLines.Add("    interval: $($g.Interval)") }
    }

    # 4. 清理 rule-providers、rules、dns、sniffer 生成 ClashMi-Mobile.yaml
    $rpLines = New-Object System.Collections.Generic.List[string]
    if ($sections.ContainsKey('rule-providers')) {
        foreach ($l in $sections['rule-providers']) {
            if ($l -match '^(\s*proxy:\s*)直连\s*$') { $rpLines.Add($Matches[1] + 'DIRECT') }
            else { $rpLines.Add($l) }
        }
    }

    $cleanRules = New-Object System.Collections.Generic.List[string]
    $ruleSetTargetMap = @{}
    if ($sections.ContainsKey('rules')) {
        $skipBlock = ''
        foreach ($l in $sections['rules']) {
            if ($l -match '^\s*#\s*setup-clash-ai:\s*(intranet|mesh|ipv6-guard)-begin\b') { $skipBlock = $Matches[1]; continue }
            if ($skipBlock) { if ($l -match "^\s*#\s*setup-clash-ai:\s*$skipBlock-end\b") { $skipBlock = '' }; continue }
            if ($l -match '^\s*-\s*PROCESS-NAME,') { continue }
            if ($l -match ',(Minecraft兜底|游戏防串流)(\s|,|$)') { continue }
            if ($l -match '^\s*-\s*IP-ASN,') { continue }
            $cl = $l -replace ',\(IP-ASN,\d+(?:,no-resolve)?\)', '' -replace '\(IP-ASN,\d+(?:,no-resolve)?\),', ''
            $cl = $cl -replace ',直连(?=\s*(?:,no-resolve)?\s*$)', ',DIRECT'
            if ($cl -match '^\s*-\s*RULE-SET,([^,\s]+),([^,\s]+)') { $ruleSetTargetMap[$Matches[1]] = $Matches[2] }
            $cleanRules.Add($cl)
        }
    }

    $cleanDns = New-Object System.Collections.Generic.List[string]
    if ($sections.ContainsKey('dns')) {
        $skipBlock = ''
        foreach ($l in $sections['dns']) {
            if ($l -match '^\s*#\s*setup-clash-ai:\s*(intranet|mesh|ipv6-guard)-begin\b') { $skipBlock = $Matches[1]; continue }
            if ($skipBlock) { if ($l -match "^\s*#\s*setup-clash-ai:\s*$skipBlock-end\b") { $skipBlock = '' }; continue }
            if ($l -match '^\s*listen:\s*') { continue }
            if ($l -match '^\s*fake-ip-range6:\s*') { continue }
            $dl = $l.Replace('#直连-备用', '').Replace('#直连-默认', '').Replace('#直连', '')
            if ($dl -match '^\s*ipv6:\s*(?:true|false)\s*(?:#.*)?$') { $dl = '  ipv6: false' }
            if ($migrateDns -and $dl -match '^\s*# DNS 规则表第 4 条：') { continue }
            if ($dl -match '^(\s*[''"]?(?:rule-set:loyal-private|geosite:private)[''"]?:)\s*(.*)$') {
                $key = $Matches[1]
                if ($Matches[2] -notmatch '^\[.*\]\s*(?:#.*)?$') { throw '无法安全转换私网 DNS，请重新生成组合配置。' }
                $dl = $key + " ['system']"
            }
            $cleanDns.Add($dl)
        }
    }

    $cleanSniffer = New-Object System.Collections.Generic.List[string]
    if ($sections.ContainsKey('sniffer')) {
        $skipBlock = ''
        foreach ($l in $sections['sniffer']) {
            if ($l -match '^\s*#\s*setup-clash-ai:\s*(intranet|mesh|ipv6-guard)-begin\b') { $skipBlock = $Matches[1]; continue }
            if ($skipBlock) { if ($l -match "^\s*#\s*setup-clash-ai:\s*$skipBlock-end\b") { $skipBlock = '' }; continue }
            $cleanSniffer.Add($l)
        }
    }
    $snifferBlock = if ($cleanSniffer.Count -gt 0) { "sniffer:`n" + ($cleanSniffer -join "`n") } else { $SharedRulesAndDns.Sniffer.TrimEnd() }

    $clashMiText = @(
        '# Clash Mi / FlClash / Mihomo 移动端专用配置（由 Setup-ClashAI.ps1 从桌面端「组合配置」自动导出）'
        '# 已将所有内联订阅节点扁平化，并剥离桌面双网卡绑定（interface-name）、进程规则与校园网内网 DNS，手机 Wi-Fi / 5G 蜂窝网络通用。'
        'mixed-port: 7890'
        'allow-lan: false'
        'mode: rule'
        'ipv6: false'
        'unified-delay: true'
        'tcp-concurrent: true'
        'profile:'
        '  store-selected: true'
        '  store-fake-ip: true'
        ''
        'proxies:'
        ($flatProxies -join "`n")
        ''
        'proxy-groups:'
        ($mobileGroupLines -join "`n")
        ''
        'rule-providers:'
        ($rpLines -join "`n")
        ''
        'rules:'
        ($cleanRules -join "`n")
        ''
        'dns:'
        ($cleanDns -join "`n")
        ''
        $snifferBlock
    ) -join "`n"
    $clashMiText += "`n"

    # 5. 生成 iOS Shadowrocket 原生分流配置 Shadowrocket-AI.conf（以及链式落地节点一键导入清单）
    $inlineRp = @{}
    if ($sections.ContainsKey('rule-providers')) {
        $rpl = $sections['rule-providers']
        $curRpName = ''; $curRpType = ''; $curRpBeh = 'classical'; $inRpPay = $false
        foreach ($l in $rpl) {
            if ($l -match '^  ([a-zA-Z0-9_-]+):\s*(#.*)?$') {
                $curRpName = $Matches[1]; $curRpType = ''; $curRpBeh = 'classical'; $inRpPay = $false
                continue
            }
            if (-not $curRpName) { continue }
            if (-not $inRpPay) {
                if ($l -match '^\s{4}type:\s*(\S+)') {
                    $curRpType = Unquote-Yaml $Matches[1]
                    if ($curRpType -eq 'inline') { $inlineRp[$curRpName] = @{ Behavior = $curRpBeh; Items = (New-Object System.Collections.Generic.List[string]) } }
                } elseif ($l -match '^\s{4}behavior:\s*(\S+)') {
                    $curRpBeh = Unquote-Yaml $Matches[1]
                    if ($inlineRp.ContainsKey($curRpName)) { $inlineRp[$curRpName].Behavior = $curRpBeh }
                } elseif ($l -match '^\s{4}payload:\s*(#.*)?$') {
                    $inRpPay = $true
                }
            } elseif ($curRpType -eq 'inline' -and $l -match '^\s{6,}-\s+(.+)$') {
                $inlineRp[$curRpName].Items.Add((Unquote-Yaml $Matches[1]))
            }
        }
    }

    $claudeTarget = if ($hasClaudeGroup) { 'Claude' } else { 'AI' }
    $frontGroupName = if ($chainedList.Count -gt 0 -and $chainedList[0].Dialer) { $chainedList[0].Dialer } else { '链式前置' }
    $srGroups = New-Object System.Collections.Generic.List[string]
    # 只允许 Clash Mi 已展开的候选。Shadowrocket 使用不带订阅前缀的原名，重名无法区分。
    function Add-SrGroup([string]$group) {
        $alts = New-Object System.Collections.Generic.List[string]
        foreach ($full in $resolvedGroups[$group]) {
            if (-not $rawNames.ContainsKey($full)) { continue }
            $name = $rawNames[$full]
            if ($nameCounts[$name] -ne 1 -or $name -in 'DIRECT','REJECT','PASS','GLOBAL','AI','Claude','链式前置','其他') { continue }
            $alts.Add((EscRe $name).Replace(',', '\x2C').Replace('#', '\x23').Replace(';', '\x3B').Replace('=', '\x3D'))
        }
        $choices = 'REJECT'
        if ($group -eq 'AI' -and $hasClaudeGroup -and $resolvedGroups['AI'] -contains 'Claude') { $choices += ', Claude' }
        if ($alts.Count) { $choices += ', policy-regex-filter=^(' + ($alts -join '|') + ')$' }
        $srGroups.Add("$group = select, $choices")
    }
    if ($hasClaudeGroup) { Add-SrGroup 'Claude' }
    if ($chainedList.Count) { Add-SrGroup $frontGroupName }
    Add-SrGroup 'AI'
    Add-SrGroup '其他'
    if ($adBlockDefaultReject) {
        $srGroups.Add('广告拦截 = select, REJECT, DIRECT')
    }

    $srRules = New-Object System.Collections.Generic.List[string]
    $seenSrRules = @{}
    function Add-SrRule([string]$r) {
        if (-not $seenSrRules.ContainsKey($r)) { $seenSrRules[$r] = $true; $srRules.Add($r) }
    }
    function Expand-InlineRpToSr([string]$rpName, [string]$target) {
        if (-not $inlineRp.ContainsKey($rpName)) { return }
        $beh = $inlineRp[$rpName].Behavior
        foreach ($it in $inlineRp[$rpName].Items) {
            if (-not $it -or $it.StartsWith('#')) { continue }
            if ($beh -eq 'domain') {
                if ($it.StartsWith('+.')) { Add-SrRule "DOMAIN-SUFFIX,$($it.Substring(2)),$target" }
                elseif ($it.StartsWith('.')) { Add-SrRule "DOMAIN-SUFFIX,$($it.Substring(1)),$target" }
                else { Add-SrRule "DOMAIN,$it,$target" }
            } else {
                $parts = @($it -split ',')
                if ($parts.Count -ge 2) {
                    $rt = $parts[0].Trim(); $rv = $parts[1].Trim()
                    if ($rt -in 'DOMAIN', 'DOMAIN-SUFFIX', 'DOMAIN-KEYWORD') { Add-SrRule "$rt,$rv,$target" }
                    elseif ($rt -in 'IP-CIDR', 'IP-CIDR6') { Add-SrRule "$rt,$rv,$target,no-resolve" }
                }
            }
        }
    }

    $srRules.Add("# 1. Claude 全链路与 Persona KYC（锁死走 $claudeTarget，首项 REJECT 防漏）")
    foreach ($cn in 'claude-core', 'claude-only') {
        $t = if ($ruleSetTargetMap.ContainsKey($cn)) { $ruleSetTargetMap[$cn] } else { $claudeTarget }
        Expand-InlineRpToSr $cn $t
    }
    Add-SrRule "RULE-SET,https://raw.githubusercontent.com/blackmatrix7/ios_rule_script/master/rule/Shadowrocket/Anthropic/Anthropic.list,$claudeTarget"
    Add-SrRule "IP-CIDR,160.79.104.0/21,$claudeTarget,no-resolve"
    Add-SrRule "IP-CIDR6,2607:6bc0::/32,$claudeTarget,no-resolve"

    $srRules.Add('# 2. Google 全系（Gemini / AI Studio / YouTube / 登录统一走 AI 组，防账号送中与关联）')
    Add-SrRule 'RULE-SET,https://raw.githubusercontent.com/blackmatrix7/ios_rule_script/master/rule/Shadowrocket/Google/Google.list,AI'
    Add-SrRule 'RULE-SET,https://raw.githubusercontent.com/blackmatrix7/ios_rule_script/master/rule/Shadowrocket/YouTube/YouTube.list,AI'
    Add-SrRule 'RULE-SET,https://raw.githubusercontent.com/blackmatrix7/ios_rule_script/master/rule/Shadowrocket/Gemini/Gemini.list,AI'

    $srRules.Add('# 3. AI 核心清单、海外 KYC 核验与验证码/支付环境')
    foreach ($an in 'ai-core', 'ai-other') {
        $t = if ($ruleSetTargetMap.ContainsKey($an)) { $ruleSetTargetMap[$an] } else { 'AI' }
        Expand-InlineRpToSr $an $t
    }
    if ($inlineRp.ContainsKey('ai-auth')) {
        $t = if ($ruleSetTargetMap.ContainsKey('ai-auth')) { $ruleSetTargetMap['ai-auth'] } else { $claudeTarget }
        Expand-InlineRpToSr 'ai-auth' $t
    }

    $srRules.Add('# 4. 模型仓库与宽泛客服插件分流去「其他」组（防耗尽高倍率 AI 节点流量），其余主流海外 AI 进 AI 组')
    Expand-InlineRpToSr 'ai-exclude' $(if ($ruleSetTargetMap.ContainsKey('ai-exclude')) { $ruleSetTargetMap['ai-exclude'] } else { '其他' })
    Add-SrRule 'RULE-SET,https://raw.githubusercontent.com/blackmatrix7/ios_rule_script/master/rule/Shadowrocket/OpenAI/OpenAI.list,AI'
    foreach ($aiDom in 'openai.com', 'chatgpt.com', 'oaistatic.com', 'oaiusercontent.com', 'perplexity.ai', 'pplx.ai', 'x.ai', 'grok.com', 'mistral.ai', 'poe.com', 'cohere.com', 'groq.com', 'cursor.sh', 'cursor.com', 'midjourney.com', 'elevenlabs.io', 'openrouter.ai', 'together.ai', 'replicate.com') {
        Add-SrRule "DOMAIN-SUFFIX,$aiDom,AI"
    }

    $srRules.Add('# 5. 局域网、广告拦截与国内外通用分流（Loyalsoldier Surge/Shadowrocket 规则集）')
    Add-SrRule 'RULE-SET,https://raw.githubusercontent.com/Loyalsoldier/surge-rules/release/ruleset/private.txt,DIRECT'
    if ($adBlockDefaultReject) {
        Add-SrRule 'RULE-SET,https://raw.githubusercontent.com/Loyalsoldier/surge-rules/release/ruleset/reject.txt,广告拦截'
    }
    Add-SrRule 'DOMAIN-SUFFIX,bing.com,其他'
    Add-SrRule 'RULE-SET,https://raw.githubusercontent.com/Loyalsoldier/surge-rules/release/ruleset/proxy.txt,其他'
    Add-SrRule 'RULE-SET,https://raw.githubusercontent.com/Loyalsoldier/surge-rules/release/ruleset/direct.txt,DIRECT'
    Add-SrRule 'LAN,DIRECT,no-resolve'
    Add-SrRule 'RULE-SET,https://raw.githubusercontent.com/Loyalsoldier/surge-rules/release/ruleset/telegramcidr.txt,其他,no-resolve'
    Add-SrRule 'RULE-SET,https://raw.githubusercontent.com/Loyalsoldier/surge-rules/release/ruleset/cncidr.txt,DIRECT,no-resolve'
    Add-SrRule 'GEOIP,CN,DIRECT'
    Add-SrRule 'FINAL,其他,dns-failed'

    $srHeader = @(
        '# Shadowrocket 分流配置（由 Setup-ClashAI.ps1 自动导出）'
        '# DNS 未按 AI 或 Claude 绑定出口，不能保证与桌面端同出口。'
        '# 按订阅原名精确匹配，已排除重名。名称不能验证节点身份，订阅更新后请重新导出。'
        '# 1. 导入订阅并启用本配置，全局路由选「配置」。先确认各组停在 REJECT，包括历史选择。'
    )
    if ($chainedList.Count -gt 0) {
        $srHeader += '# 2. 导入 Shadowrocket-ChainNodes.txt 的链接。链接不含 Proxy Via 绑定。'
        $srHeader += "# 3. 逐个打开落地节点 (i)，将「代理通过 (Proxy Via)」设为「$frontGroupName」并保存。"
        $srHeader += '# 4. 核实全部绑定后选择前置、落地和其他节点，检查实际出口再使用。'
    } else {
        $srHeader += '# 2. 逐组核实节点身份和证书设置后选择节点，检查实际出口再使用。'
    }

    $srText = @(
        ($srHeader -join "`n")
        ''
        '[General]'
        'bypass-system = true'
        'skip-proxy = 192.168.0.0/16, 10.0.0.0/8, 172.16.0.0/12, localhost, *.local, captive.apple.com'
        'tun-excluded-routes = 10.0.0.0/8, 100.64.0.0/10, 127.0.0.0/8, 169.254.0.0/16, 172.16.0.0/12, 192.0.0.0/24, 192.0.2.0/24, 192.88.99.0/24, 192.168.0.0/16, 198.51.100.0/24, 203.0.113.0/24, 224.0.0.0/4, 255.255.255.255/32'
        'dns-server = https://223.5.5.5/dns-query, https://1.12.12.12/dns-query'
        'fallback-dns-server = https://1.1.1.1/dns-query#proxy, https://8.8.8.8/dns-query#proxy'
        'ipv6 = false'
        'prefer-ipv6 = false'
        'dns-direct-system = true'
        'icmp-auto-reply = true'
        'always-reject-url-rewrite = false'
        'private-ip-answer = true'
        'dns-direct-fallback-proxy = false'
        'block-quic = all-proxy'
        'always-real-ip = *.lan, *.local, *.localdomain, *.home.arpa, *.localhost, time.apple.com, *.ntp.org.cn, *.pool.ntp.org, captive.apple.com, detectportal.firefox.com, *.msftconnecttest.com, *.msftncsi.com, stun.*.*, localhost.ptlogin2.qq.com'
        'udp-policy-not-supported-behaviour = REJECT'
        ''
        '[Proxy Group]'
        ($srGroups -join "`n")
        ''
        '[Rule]'
        ($srRules -join "`n")
    ) -join "`n"
    $srText += "`n"

    $files = [ordered]@{
        'ClashMi-Mobile.yaml' = $clashMiText
        'Shadowrocket-AI.conf' = $srText
    }
    if ($chainedList.Count -gt 0) {
        $uriLines = New-Object System.Collections.Generic.List[string]
        $uriLines.Add('# 私有链式节点凭证，勿公开。')
        foreach ($line in $srHeader[3..($srHeader.Count - 1)]) { $uriLines.Add($line) }
        $uriLines.Add('')
        foreach ($cn in $chainedList) {
            $u = Convert-ProxyFieldsToUri $cn.Fields
            if ($u) { $uriLines.Add($u) }
            else { $uriLines.Add("# 节点 $($cn.Name)（类型 $($cn.Fields['type'])）不支持自动转链接，请在 Shadowrocket 手动添加并设「代理通过 → $frontGroupName」") }
        }
        $files['Shadowrocket-ChainNodes.txt'] = ($uriLines -join "`n") + "`n"
    }

    $resolvedOut = Publish-MobileFiles $outDir $files
    Say "已校验 Clash Mi 并导出到 $resolvedOut。目录含私有凭证，请勿公开。" 'Green'
    Say 'Shadowrocket 按节点原名匹配，DNS 未绑定 AI 或 Claude 出口。请按配置顶部指引逐项核实。' 'Yellow'
}
function Get-DualExitState {
    $merge = Join-Path $VergeDir 'profiles\Merge.yaml'
    if (-not (Test-Path $merge)) { return $null }
    $t = Read-Text $merge
    if ($t -match '(?m)^# setup-clash-ai dual-exit: mode=(all|split); clash=([^;\r\n]+); default=([^;\r\n]*)\r?$') {
        return [pscustomobject]@{ Mode = $Matches[1]; Clash = $Matches[2].Trim(); Default = $Matches[3].Trim() }
    }
    if ($t -match '(?m)^interface-name:\s*(.+?)\s*$') { return [pscustomobject]@{ Mode = 'all'; Clash = $Matches[1]; Default = '' } }
    return $null
}

# ───────────── 验证模式 ─────────────
function Invoke-Verify {
    $script:ok = 0; $script:bad = 0
    function Mark([string]$state, [string]$what, [string]$detail) {
        $color = @{ '通过' = 'Green'; '失败' = 'Red'; '跳过' = 'Yellow'; '提醒' = 'Yellow'; '信息' = 'Cyan' }[$state]
        Write-Host ("[{0}] {1}  {2}" -f $state, $what, $detail) -ForegroundColor $color
        if ($state -eq '通过') { $script:ok++ } elseif ($state -eq '失败') { $script:bad++ }
    }
    function Check-ChromiumBrowser([string]$name, [string]$statePath, [string]$scheme) {
        if (-not (Test-Path -LiteralPath $statePath)) { return }
        try {
            $j = Get-Content -LiteralPath $statePath -Raw -Encoding UTF8 | ConvertFrom-Json
            $labs = if ($j.browser -and $j.browser.enabled_labs_experiments) { @($j.browser.enabled_labs_experiments) } else { @() }
            if ($labs -contains 'enable-quic@2') { Mark '通过' "$name 已关 HTTP/3（QUIC）" 'enable-quic = Disabled' }
            else { Mark '提醒' "$name 未检测到禁用 HTTP/3 的设置（QUIC）" "若 UDP 443 受限且网页加载慢，可对比关闭 QUIC 前后的表现。打开 ${scheme}://flags/#enable-quic 设为 Disabled 并重启浏览器" }
            $doh = if ($j.dns_over_https -and $j.dns_over_https.mode) { [string]$j.dns_over_https.mode } else { 'automatic' }
            if ($doh -eq 'off') { Mark '通过' "$name 已关安全 DNS（DoH）" 'dns_over_https = off' }
            else { Mark '提醒' "$name 未检测到禁用安全 DNS 的设置（DoH）" "当前模式为 $doh。核实浏览器解析路径，独立 DoH 可能绕过 Fake-IP" }
        } catch {}
    }
    function Check-GeckoBrowser([string]$name, [string[]]$roots) {
        $prefsFile = @(foreach ($r in $roots) { if (Test-Path -LiteralPath $r) { Get-ChildItem -LiteralPath $r -Directory -ErrorAction SilentlyContinue | ForEach-Object { Join-Path $_.FullName 'prefs.js' } | Where-Object { Test-Path -LiteralPath $_ } | ForEach-Object { Get-Item -LiteralPath $_ } } }) | Sort-Object LastWriteTime -Descending | Select-Object -First 1
        if (-not $prefsFile) { return }
        $p = Read-Text $prefsFile.FullName
        $extPath = Join-Path $prefsFile.DirectoryName 'extension-settings.json'
        $ext = if (Test-Path -LiteralPath $extPath) { Read-Text $extPath } else { '' }
        if ($p -match '(?m)^user_pref\("network\.http\.http3\.enable",\s*false\);') { Mark '通过' "$name 已关 HTTP/3（QUIC）" 'network.http.http3.enable = false' }
        else { Mark '提醒' "$name 未检测到禁用 HTTP/3 的设置（QUIC）" '若 UDP 443 受限且网页加载慢，可在 about:config 将 network.http.http3.enable 设为 false' }
        if ($p -match '(?m)^user_pref\("network\.trr\.mode",\s*5\);') { Mark '通过' "$name 已关安全 DNS（DoH）" 'network.trr.mode = 5' }
        else { Mark '提醒' "$name 未显式关闭安全 DNS（DoH）" '请核实浏览器解析路径。若需要统一交给 Clash 解析，可检查 network.trr.mode' }
        $rtcOff = ($p -match '(?m)^user_pref\("media\.peerconnection\.enabled",\s*false\);') -or ($ext -match '"network\.peerConnectionEnabled"[\s\S]*?"value":\s*false')
        if ($ext -match 'jid0-oFxt2GoakYukFl7Yp42Kq@jetpack' -and -not $rtcOff) {
            Mark '提醒' "$name 检测到 WebRTC Control 记录" '无法从扩展记录确认实际保护效果。请核实 STUN 的出口和通话需求'
        } elseif ($rtcOff) {
            Mark '通过' "$name 已关闭 WebRTC" 'media.peerconnection.enabled = false'
        } elseif ($p -match '(?m)^user_pref\("media\.peerconnection\.ice\.default_address_only",\s*true\);' -and $p -match '(?m)^user_pref\("media\.peerconnection\.ice\.no_host",\s*true\);') {
            Mark '通过' "$name 已限制 WebRTC 网卡暴露" 'default_address_only + no_host（注意国内 STUN 仍可能走直连，高风控场景建议关 media.peerconnection.enabled）'
        } else {
            Mark '提醒' "$name 未关闭 WebRTC" '请核实 STUN 出口。若无需网页通话，可将 media.peerconnection.enabled 设为 false'
        }
    }
    # 仅识别脚本生成的块式 YAML 与 Verge 写出的顶格列表。格式不明时不能确认规则。
    function Get-RuleList([string]$yaml) {
        $blocks = [regex]::Matches(($yaml + "`n"), '(?m)^rules:[ \t]*(?:#[^\r\n]*)?\r?\n((?:(?:[ \t#-][^\r\n]*)?\r?\n)*)')
        if ($blocks.Count -ne 1) { return }
        foreach ($line in ($blocks[0].Groups[1].Value -split "`n")) {
            if ($line -match '^\s*-\s+(.+)$') { Unquote-Yaml $Matches[1] }
        }
    }
    function Check-Listener([string]$what, [int]$port, [string]$protocol) {
        $listeners = if ($protocol -eq 'TCP') {
            @(Get-NetTCPConnection -LocalPort $port -State Listen -ErrorAction SilentlyContinue)
        } else {
            @(Get-NetUDPEndpoint -LocalPort $port -ErrorAction SilentlyContinue)
        }
        $label = "$what $protocol $port"
        if (-not $listeners) { Mark '失败' $label '未发现监听或无权读取，无法确认绑定范围' }
        elseif ($listeners | Where-Object { $_.LocalAddress -notin '127.0.0.1', '::1', '::ffff:127.0.0.1' }) {
            Mark '失败' $label '发现通配地址或非回环绑定，请检查端口占用与局域网共享设置'
        } else { Mark '通过' $label '仅见回环地址监听' }
    }
    Say ''
    Say '本地检查，不向网站或 DNS 服务器发出测试请求。配置文件不代表内核已加载。' 'Cyan'
    $cfgFile = Join-Path $VergeDir 'config.yaml'
    $mergedFile = Join-Path $VergeDir 'clash-verge.yaml'
    $cfgText = if (Test-Path -LiteralPath $cfgFile) { Read-Text $cfgFile } else { '' }
    $mergedText = if (Test-Path -LiteralPath $mergedFile) { Read-Text $mergedFile } else { '' }
    $mergeFile = Join-Path $VergeDir 'profiles\Merge.yaml'
    $mergeText = if (Test-Path -LiteralPath $mergeFile) { Read-Text $mergeFile } else { '' }
    $gameAccelCfg = $mergeText -match '(?m)^# setup-clash-ai game-accel:[ \t]*true\b'
    $ipv6GuardMerge = $mergeText -match '(?m)^# setup-clash-ai ipv6-mode:[ \t]*guard\b'
    $strictRouteOk = $true
    $tunSection = ''
    foreach ($file in 'config.yaml', 'clash-verge.yaml') {
        $yaml = if ($file -eq 'config.yaml') { $cfgText } else { $mergedText }
        if (-not $yaml) { $tunSection = ''; $strictRouteOk = $false; Mark '失败' $file '文件缺失或为空，无法核对配置'; continue }
        foreach ($key in 'mode', 'allow-lan') {
            $want = if ($key -eq 'mode') { 'rule' } else { 'false' }
            $values = [regex]::Matches($yaml, "(?m)^$($key):[ \t]*([^\r\n]*)")
            if ($values.Count -eq 1 -and (Unquote-Yaml $values[0].Groups[1].Value) -eq $want) {
                Mark '通过' "$file $key" $want
            } else { Mark '失败' "$file $key" "缺失、重复或不是 $want，请检查规则模式及局域网共享" }
        }
        $tunSection = [regex]::Match(($yaml + "`n"), '(?m)^tun:[ \t]*\r?\n((?:(?:[ \t#][^\r\n]*)?\r?\n)*)').Groups[1].Value
        $strict = [regex]::Matches($tunSection, '(?m)^  strict-route:[ \t]*(true|false)[ \t]*(?:#[^\r\n]*)?\r?$')
        if ($strict.Count -eq 1 -and $strict[0].Groups[1].Value -eq 'true') {
            Mark '通过' "$file strict-route" 'true'
        } elseif ($gameAccelCfg -and $strict.Count -eq 1) {
            $strictRouteOk = $false
            Mark '提醒' "$file strict-route" '游戏兼容模式已关闭严格路由，多网卡 DNS 防漏能力降低'
        } else {
            $strictRouteOk = $false
            Mark '失败' "$file strict-route" '日常配置未能确认严格路由为 true，多网卡 DNS 可能绕过 TUN'
        }
    }
    if ($mergedText -match '(?m)^mixed-port:[ \t]*(\d{1,5})[ \t]*(?:#[^\r\n]*)?\r?$' -and [int]$Matches[1] -ge 1 -and [int]$Matches[1] -le 65535) {
        $port = [int]$Matches[1]
        foreach ($protocol in 'TCP','UDP') { Check-Listener '混合代理' $port $protocol }
    } else { Mark '失败' '混合代理' '无法从 clash-verge.yaml 确定 mixed-port' }
    Check-Listener 'DNS' 1053 'UDP'
    $tunName = if ($cfgText -match '(?m)^  device:[ \t]*(\S[^\r\n]*)') { Unquote-Yaml $Matches[1] } else { 'Mihomo' }
    $tun = Get-NetAdapter -Name $tunName -ErrorAction SilentlyContinue | Where-Object { $_.Name -eq $tunName -and $_.Status -eq 'Up' }
    if ($tun -and $tunSection -match '(?m)^  enable:[ \t]*true[ \t]*(?:#[^\r\n]*)?\r?$') {
        Mark '通过' 'TUN 网卡与合并配置' '网卡已启用，合并文件中 tun.enable 为 true'
    } else { Mark '失败' 'TUN 网卡与合并配置' '网卡未就绪或合并文件未明确开启 TUN' }
    $de = Get-DualExitState
    $defIf = $null
    if ($de) { $defIf = if ($de.Default) { $de.Default } else { (Get-NetAdapter -Physical -ErrorAction SilentlyContinue | Where-Object { $_.Status -eq 'Up' -and $_.Name -ne $de.Clash } | Select-Object -First 1).Name } }
    $dualText = if (-not $de) { '否' } elseif ($de.Mode -eq 'all') { "all（开 TUN 时一切走 $($de.Clash)，关 TUN 走 $defIf）" } else { "split（代理走 $($de.Clash)，直连走 $defIf）" }
    $curMatch = Select-String -LiteralPath (Join-Path $VergeDir 'profiles.yaml') -Pattern '^current:\s*(\S+)' | Select-Object -First 1
    $curUid = if ($curMatch) { $curMatch.Matches[0].Groups[1].Value } else { '' }
    $curSub = if ($curUid) { Get-Subscriptions | Where-Object { $_.Uid -eq $curUid } | Select-Object -First 1 } else { $null }
    $curPath = if ($curSub -and $curSub.File) { Get-ProfileFilePath $curSub.File } else { '' }
    $curText = if ($curPath -and (Test-Path -LiteralPath $curPath -PathType Leaf)) { Read-Text $curPath } else { '' }
    $isCombined = $curText.StartsWith($ProfileMarker)
    $isSafeDirect = $curText.StartsWith($SafeDirectMarker)
    $ipv6GuardProfile = $curText -match '(?m)^[ \t]*#\s*setup-clash-ai:\s*ipv6-guard-begin\b'
    $ipv6GuardMode = $ipv6GuardMerge -or $ipv6GuardProfile
    $actual = @(); $mergedRules = @()
    Say ("订阅页配置：{0}；双出口设置：{1}{2}" -f $(if ($curSub -and $curSub.Name) { $curSub.Name } else { '未知' }), $dualText, $(if ($ipv6GuardMode) { '；IPv6 策略：guard' } else { '' })) 'Cyan'
    if (-not $isCombined -and -not $isSafeDirect) {
        Mark '失败' '当前配置' '未找到脚本的组合配置或安全直连标记'
    } else {
        # 对照内嵌模板检查从第一条到敏感规则末尾的顺序和目标，避免前插 MATCH 或同名校园定制版误判。
        $claudeTarget = if ($curText -match '(?m)^  - name: Claude[ \t]*\r?$') { 'Claude' } else { 'AI' }
        $isClaudeOnlySafe = $isSafeDirect -and ($curText -match '(?m)^[ \t]*#\s*setup-clash-ai safe-direct-scope:\s*claude-only\b')
        $ruleTemplate = if ($isSafeDirect) {
            $safeTarget = if ($curText -match '(?m)^  - name: 直连[ \t]*\r?$') { '直连' } else { 'DIRECT' }
            $scopeBlocks = Get-SafeDirectScopeBlocks $(if ($isClaudeOnlySafe) { 'claude-only' } else { 'all' })
            $SafeTemplate.Replace('{{SAFE_BLOCK_RULES}}', $scopeBlocks.Rules).Replace('{{SAFE_TARGET}}', $safeTarget)
        } else { $Template.Replace('{{CLAUDE_TARGET}}', $claudeTarget) }
        $expected = @(Get-RuleList $ruleTemplate)
        $last = if ($isSafeDirect) { 'IP-ASN,399358,REJECT,no-resolve' } else { 'GEOIP,google,AI,no-resolve' }
        $end = [array]::IndexOf($expected, $last)
        $actual = @(Get-RuleList $curText)
        $mergedRules = @(Get-RuleList $mergedText)
        if ($end -lt 0 -or $actual.Count -le $end -or ($actual[0..$end] -join "`n") -cne ($expected[0..$end] -join "`n")) {
            Mark '失败' '敏感规则顺序与目标' '与当前模板不符，定制版和旧版需分别核对'
        } else {
            $scopeNote = if ($isClaudeOnlySafe) { 'claude-only 模式（仅拦截 Claude / Anthropic / Persona，其余直连）' } else { '与当前模板一致' }
            Mark '通过' '订阅文件的敏感规则顺序与目标' $scopeNote
        }
        if (-not $actual.Count -or ($actual -join "`n") -cne ($mergedRules -join "`n")) {
            Mark '失败' '合并文件规则列表' '无法确认与当前订阅一致，请检查覆写或重新激活配置'
        } else { Mark '通过' '合并文件规则列表' '与当前订阅一致' }
        if ($isSafeDirect -and $curText -notmatch '(?m)^  - name: GLOBAL\r?\n    type: select\r?\n    proxies: \[REJECT\][ \t]*\r?$') {
            Mark '失败' '安全直连 GLOBAL' '未确认组内仅有 REJECT，请更新配置'
        }
        foreach ($cn in (Get-ExistingChainNodes $curPath)) {
            if (Test-UnsafeProxyCertificate ($cn.Yaml -split "`n")) {
                Mark '失败' '链式落地节点 TLS 校验' "独享落地节点 $($cn.Name) 跳过了证书校验，请更换为有效证书节点"
            }
        }
    }
    if ($isCombined) {
        foreach ($file in '订阅文件', '合并文件') {
            $yaml = if ($file -eq '订阅文件') { $curText } else { $mergedText }
            $dnsBlock = [regex]::Match($yaml, '(?ms)^dns:[ \t]*\r?\n(.*?)(?=^[^ \t#\r\n-]|\z)').Groups[1].Value
            if ($dnsBlock -cmatch '(?m)^[ \t]*[^#\s][^\r\n]*/dns-query#DNS(?=[''"\s,\]&]|$)') {
                if ($yaml -cmatch '(?m)^[ \t]*(?:-[ \t]+)?name:[ \t]*[''"]?DNS[''"]?[ \t]*(?:#.*)?\r?$') {
                    Mark '提醒' "$file DNS" '仍引用旧版独立 DNS 组。完整重新生成并激活组合配置后，普通境外解析跟随「其他」。'
                } else { Mark '失败' "$file DNS" '存在旧版 DNS 引用，未找到对应组或节点，请检查配置。' }
            }
        }
        foreach ($group in 'AI', 'Claude', '链式前置', 'Claude 前置入口', '其他') {
            if ($group -notin 'AI', '其他' -and $curText -notmatch "(?m)^  - name: $group[ \t]*\r?$") { continue }
            $now = Get-MihomoGroupNow $group
            if (-not $now) { Mark '跳过' "内核「$group」当前选择" '本地管道未返回选择，无法确认' }
            elseif ($now -in 'DIRECT','PASS','REJECT','REJECT-DROP') { Mark '失败' "内核「$group」当前选择" "$now，未选可用代理" }
            else { Mark '信息' "内核「$group」当前选择" $now }
        }
    }
    if (-not $tun -and $de) {
        $r = Find-NetRoute -RemoteIPAddress 1.1.1.1 -ErrorAction SilentlyContinue | Where-Object DestinationPrefix | Select-Object -First 1
        if ($r) { Mark '信息' 'TUN 关闭时系统路由选择' $r.InterfaceAlias }
    }
    Mark '跳过' '实际拦截、DNS 路径和出口 IP' '未验证，未采集本机拒绝记录或授权出口证据，无法判定'
    # 检查 IPv6：off 模式下物理网卡不应有公网 IPv6；guard 模式下确认 config/profile/TUN 接管 ::/0 与防泄露守卫规则
    $phys = @(Get-NetAdapter -Physical -ErrorAction SilentlyContinue | ForEach-Object Name)
    $v6 = @(Get-NetIPAddress -AddressFamily IPv6 -ErrorAction SilentlyContinue | Where-Object { $_.IPAddress -match '^[23]' -and $phys -contains $_.InterfaceAlias })
    if ($ipv6GuardMode) {
        $dcVal = (Get-ItemProperty -Path 'HKLM:\SYSTEM\CurrentControlSet\Services\Tcpip6\Parameters' -Name 'DisabledComponents' -ErrorAction SilentlyContinue).DisabledComponents
        if ($null -ne $dcVal -and (($dcVal -band 0x10) -ne 0 -or $dcVal -eq 0xFF)) {
            Mark '提醒' 'Windows 注册表 IPv6 开关' ("Tcpip6\Parameters\DisabledComponents = 0x{0:X}，内核级禁用了物理网卡 IPv6（即使开启网卡绑定也无法获取 IPv6）。如需启用宿主机 IPv6，请管理员运行：Remove-ItemProperty -Path 'HKLM:\SYSTEM\CurrentControlSet\Services\Tcpip6\Parameters' -Name DisabledComponents 并重启电脑" -f $dcVal)
        }
        foreach ($pair in @(@('config.yaml', $cfgText), @('clash-verge.yaml', $mergedText), @('当前订阅配置', $curText))) {
            $lbl = $pair[0]; $yml = $pair[1]
            if ($yml -and $yml -match '(?m)^ipv6:[ \t]*true[ \t]*(?:#[^\r\n]*)?\r?$') {
                Mark '通过' "$lbl ipv6（guard 模式）" 'true'
            } else {
                Mark '失败' "$lbl ipv6（guard 模式）" 'guard 模式下顶层 ipv6 必须为 true，否则 TUN 无法接管 ::/0'
            }
        }
        $profDnsBlock = [regex]::Match($curText, '(?ms)^dns:[ \t]*\r?\n(.*?)(?=^[^ \t#\r\n-]|\z)').Groups[1].Value
        $mergedDnsBlock = [regex]::Match($mergedText, '(?ms)^dns:[ \t]*\r?\n(.*?)(?=^[^ \t#\r\n-]|\z)').Groups[1].Value
        if ($profDnsBlock -match '(?m)^  ipv6:[ \t]*true[ \t]*(?:#[^\r\n]*)?\r?$' -and $mergedDnsBlock -match '(?m)^  ipv6:[ \t]*true[ \t]*(?:#[^\r\n]*)?\r?$' -and
            $profDnsBlock -match '(?m)^  fake-ip-range6:[ \t]*[''"]?2001:2::(?:0)?/64[''"]?[ \t]*(?:#[^\r\n]*)?\r?$' -and $mergedDnsBlock -match '(?m)^  fake-ip-range6:[ \t]*[''"]?2001:2::(?:0)?/64[''"]?[ \t]*(?:#[^\r\n]*)?\r?$') {
            Mark '通过' 'IPv6 守卫 DNS 设置' 'dns.ipv6 = true，fake-ip-range6 = 2001:2::/64（RFC 5180 公网测试段，避免浏览器 LNA/PNA 拦图与 Windows DNS 超时）'
        } else {
            Mark '失败' 'IPv6 守卫 DNS 设置' '未确认 dns.ipv6: true 与 fake-ip-range6: 2001:2::/64，请检查覆写或加 -Ipv6Mode guard 完整重跑'
        }
        $hasNat64Guard = ($actual -contains 'IP-CIDR6,64:ff9b::/96,REJECT,no-resolve') -and ($mergedRules -contains 'IP-CIDR6,64:ff9b::/96,REJECT,no-resolve')
        $idxV6Reject = [array]::IndexOf($actual, 'IP-CIDR6,::/0,REJECT,no-resolve')
        $cnGuardAnchor = if ($isSafeDirect) {
            if ($curText -match '(?m)^  - name: 直连[ \t]*\r?$') { 'GEOIP,CN,直连,no-resolve' } else { 'GEOIP,CN,DIRECT,no-resolve' }
        } else {
            if ($curText -match '(?m)^  - name: 直连[ \t]*\r?$') { 'RULE-SET,loyal-cncidr,直连,no-resolve' } else { 'RULE-SET,loyal-cncidr,DIRECT,no-resolve' }
        }
        $idxCnAnchor = [array]::IndexOf($actual, $cnGuardAnchor)
        if ($ipv6GuardProfile -and $hasNat64Guard -and $idxV6Reject -ge 0 -and ($mergedRules -contains 'IP-CIDR6,::/0,REJECT,no-resolve') -and $idxCnAnchor -ge 0 -and $idxCnAnchor -lt $idxV6Reject) {
            Mark '通过' 'IPv6 守卫规则' '已启用 NAT64 阻断、国内 IPv6 放行与 IP-CIDR6,::/0,REJECT,no-resolve 兜底拦截'
        } else {
            Mark '失败' 'IPv6 守卫规则' '当前配置或合并文件缺少最新 IPv6 守卫规则（NAT64 阻断 + 国内 IPv6 后置 ::/0 REJECT），请加 -Ipv6Mode guard 完整重跑并激活'
        }
        $ppText = (& netsh interface ipv6 show prefixpolicies 2>$null) -join "`n"
        if ($ppText -match '(?m)^\s*(\d+)\s+\d+\s+2001:2::/64\s*$' -and [int]$Matches[1] -lt 35) {
            Mark '通过' 'Windows IPv6 前缀策略' ("2001:2::/64 优先级 = {0}（低于 IPv4 35，保持默认 IPv4 优先且避免浏览器 LNA 拦图）" -f $Matches[1])
        } else {
            Mark '提醒' 'Windows IPv6 前缀策略' '未设置 2001:2::/64 低优先级前缀策略，Windows 可能将全系统翻转为 IPv6 优先。建议管理员运行：netsh interface ipv6 add prefixpolicy 2001:2::/64 10 14'
        }
        if ($de -and $de.Mode -eq 'split' -and $de.Clash) {
            $clashV6 = @($v6 | Where-Object { $_.InterfaceAlias -eq $de.Clash })
            if ($clashV6.Count) {
                Mark '提醒' '双出口代理网卡 IPv6' ("split 模式下纯代理副网卡「$($de.Clash)」存在公网 IPv6（可能污染全系统 IPv6 状态与 DNS），建议关闭：Disable-NetAdapterBinding -Name '$($de.Clash)' -ComponentID ms_tcpip6")
            }
        }
        if (-not $strictRouteOk) {
            Mark '提醒' 'IPv6 守卫与严格路由' 'guard 模式下未确认 strict-route 为 true，多网卡 IPv6 DNS 与路由隔离能力会减弱'
        }
        if ($v6.Count) {
            $physV6Names = (@($v6 | ForEach-Object InterfaceAlias | Select-Object -Unique)) -join '、'
            $v6Route = Find-NetRoute -RemoteIPAddress '2001:4860:4860::8888' -ErrorAction SilentlyContinue | Where-Object DestinationPrefix | Select-Object -First 1
            if ($tun -and $v6Route -and $v6Route.InterfaceAlias -eq $tunName) {
                Mark '通过' 'IPv6 守卫与 TUN 接管' ("物理网卡（{0}）保留公网 IPv6，系统 IPv6 默认路由已指向 TUN（{1}）" -f $physV6Names, $tunName)
            } else {
                $curOut = if ($v6Route) { $v6Route.InterfaceAlias } else { '无' }
                Mark '失败' 'IPv6 守卫与 TUN 接管' ("物理网卡（{0}）有公网 IPv6，但系统 IPv6 路由未进入 TUN（当前出口：{1}）！请重载配置或重启 Clash Verge" -f $physV6Names, $curOut)
            }
        } else {
            Mark '通过' 'IPv6 守卫状态' '当前物理网卡无公网 IPv6；已启用 IPv6 Guard 配置（若后续接入带公网 IPv6 的网络，请重载一次 Clash 配置让 TUN 接管 IPv6 路由）'
        }
        $physV6Dns = @(Get-DnsClientServerAddress -AddressFamily IPv6 -ErrorAction SilentlyContinue |
            Where-Object { $phys -contains $_.InterfaceAlias } |
            ForEach-Object {
                $nic = $_.InterfaceAlias
                foreach ($addr in $_.ServerAddresses) {
                    if ($addr -and $addr -ne '::1' -and $addr -notmatch '^fec0:0:0:ffff::' -and $addr -notmatch '^fdfe:dcba:9876:') {
                        "${nic}=$addr"
                    }
                }
            } | Select-Object -Unique)
        if ($physV6Dns.Count) {
            $dnsState = if ($strictRouteOk) { '提醒' } else { '失败' }
            $dnsMsg = if ($strictRouteOk) {
                "检测到物理网卡存在外部 IPv6 DNS（$($physV6Dns -join '、')）；已由 strict-route + dns-hijack 拦截，若实测 DNS 泄露请关闭路由器 RDNSS/DHCPv6 DNS 或改用 -Ipv6Mode off"
            } else {
                "检测到物理网卡存在外部 IPv6 DNS（$($physV6Dns -join '、')）且未开启 strict-route，IPv6 DNS 查询可能绕过 TUN 泄露！"
            }
            Mark $dnsState '物理网卡 IPv6 DNS' $dnsMsg
        } else {
            Mark '通过' '物理网卡 IPv6 DNS' '物理网卡未检出外部 IPv6 DNS 服务器'
        }
    } else {
        if ($v6.Count) { Mark '失败' '物理网卡公网 IPv6 地址' ("{0} 有公网 IPv6，IPv6 流量可能绕过 Clash。关掉它：Disable-NetAdapterBinding -Name '{0}' -ComponentID ms_tcpip6，或改用 -Ipv6Mode guard" -f $v6[0].InterfaceAlias) }
        else { Mark '通过' '物理网卡公网 IPv6 地址' '未检出公网 IPv6 地址' }
        if ($cfgText -match '(?m)^ipv6:[ \t]*true[ \t]*(?:#[^\r\n]*)?\r?$' -or $mergedText -match '(?m)^ipv6:[ \t]*true[ \t]*(?:#[^\r\n]*)?\r?$') {
            Mark '提醒' 'IPv6 开关' '未启用 ipv6-guard 规则但配置开启了 ipv6: true，建议改回 ipv6: false 或用 -Ipv6Mode guard 重新生成'
        }
    }
    if ($cfgText) {
        if ($cfgText -match '(?m)^  stack:\s*(\S+)') {
            $stVal = $Matches[1].Trim("'").Trim('"')
            if ($stVal -notin 'system', 'gvisor', 'mixed') {
                Mark '失败' 'TUN 协议栈合法' "当前是 $stVal（非法值，会导致 TUN 启动失败），请重新运行脚本改为 mixed"
            } elseif ($stVal -eq 'gvisor') {
                Mark '提醒' 'Windows TUN 协议栈' '当前是 gvisor；Windows 上建议改用 mixed 以提升吞吐并正常匹配进程名规则，重新运行脚本可自动切换'
            } else {
                Mark '通过' 'Windows TUN 协议栈' $stVal
            }
        }
        if ($cfgText -match 'tcp://any:53') {
            Mark '通过' 'TUN DNS 劫持含 TCP 53' 'any:53 + tcp://any:53'
        } else {
            Mark '提醒' 'TUN DNS 劫持缺 TCP 53' 'config.yaml 缺少 tcp://any:53，重新运行脚本可补上'
        }
        if ($de -and $de.Mode -eq 'all') {
            if ($cfgText -match '(?m)^  auto-detect-interface:\s*false\b') {
                Mark '通过' '双出口 all 已关闭自动探测出口' 'auto-detect-interface = false'
            } else {
                Mark '失败' '双出口 all 已关闭自动探测出口' 'all 模式下 auto-detect-interface 需要为 false，请到 TUN 设置关闭「自动选择流量出口接口」'
            }
        }
    }
    if (Test-Path (Join-Path $VergeDir 'verge.yaml')) {
        $vText = Read-Text (Join-Path $VergeDir 'verge.yaml')
        if ($vText -match '(?m)^enable_dns_settings:\s*true\b') {
            Mark '失败' 'Clash Verge DNS 覆写已关闭' 'enable_dns_settings 为 true，会覆盖整套防泄露 DNS 分流！请关掉「DNS 覆写」或重新运行脚本'
        }
        if ($vText -match '(?m)^enable_system_proxy:\s*true\b') {
            Mark '提醒' 'Clash Verge 系统代理开关' '当前开着系统代理，纯 TUN 模式下建议关闭系统代理'
        }
    }
    if ($de -and $defIf) {
        $mDef = (Get-NetIPInterface -InterfaceAlias $defIf -AddressFamily IPv4 -ErrorAction SilentlyContinue).InterfaceMetric
        $mClash = (Get-NetIPInterface -InterfaceAlias $de.Clash -AddressFamily IPv4 -ErrorAction SilentlyContinue).InterfaceMetric
        if ($null -ne $mDef -and $null -ne $mClash -and $mDef -ge $mClash) {
            Mark '提醒' '双出口网卡跃点数顺序' "$defIf（$mDef）不小于 $($de.Clash)（$mClash），关 TUN 时可能走错出口，重新运行脚本可修复"
        }
        if ($de.Mode -eq 'split' -and $de.Clash) {
            $defGw = (Get-NetRoute -DestinationPrefix '0.0.0.0/0' -InterfaceAlias $defIf -ErrorAction SilentlyContinue | Where-Object { $_.NextHop -and $_.NextHop -ne '0.0.0.0' } | Select-Object -First 1).NextHop
            $clashGw = (Get-NetRoute -DestinationPrefix '0.0.0.0/0' -InterfaceAlias $de.Clash -ErrorAction SilentlyContinue | Where-Object { $_.NextHop -and $_.NextHop -ne '0.0.0.0' } | Select-Object -First 1).NextHop
            if ($defGw -and $clashGw) {
                if ($defGw -eq $clashGw) {
                    Mark '失败' '双出口独立网络' "$defIf 与 $($de.Clash) 当前位于同一网关（$defGw）！split 模式下代理副网卡可能自动连回了同一受限网络，请将其切回独立代理出口（如手机热点）并取消受限 Wi-Fi 自动连接"
                } else {
                    Mark '通过' '双出口独立网络' "$defIf（网关 $defGw）与 $($de.Clash)（网关 $clashGw）处于不同网络"
                }
            }
        }
    }
    $ieProxy = Get-ItemProperty -Path 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings' -ErrorAction SilentlyContinue
    if ($ieProxy -and $ieProxy.ProxyEnable -eq 1) {
        Mark '提醒' 'Windows 系统代理残留' "系统代理仍开着，纯 TUN 模式下建议到系统代理设置里关掉，防残留旧端口断网"
    }
    $envProxies = @(foreach ($ev in 'HTTP_PROXY', 'HTTPS_PROXY', 'ALL_PROXY') { $v = [Environment]::GetEnvironmentVariable($ev); if ($v) { $ev } })
    if ($envProxies.Count) {
        Mark '提醒' '环境变量代理残留' ("检测到 {0}，纯 TUN 模式下可能导致命令行或客户端连不上旧端口" -f ($envProxies -join '；'))
    }
    $allSubs = @(Get-Subscriptions)
    $ovHits = @()
    $gsPath = Join-Path $VergeDir 'profiles\Script.js'
    if (Test-Path -LiteralPath $gsPath) {
        $jsFlat = ((Read-Text $gsPath) -split "`n" | Where-Object { $_ -notmatch '^\s*//' } | Out-String) -replace '\s+', ''
        if ($jsFlat -and $jsFlat -notin 'functionmain(config,profileName){returnconfig;}', 'functionmain(config){returnconfig;}') {
            $ovHits += 'Script.js（全局脚本）'
        }
    }
    if ($curSub -and $curSub.Opts) {
        foreach ($ovUid in $curSub.Opts) {
            $ovItem = $allSubs | Where-Object { $_.Uid -eq $ovUid -and $_.File } | Select-Object -First 1
            if (-not $ovItem) { continue }
            $ovPath = Join-Path $VergeDir "profiles\$($ovItem.File)"
            if (-not (Test-Path -LiteralPath $ovPath)) { continue }
            if ($ovItem.File -like '*.js') {
                $jsFlat = ((Read-Text $ovPath) -split "`n" | Where-Object { $_ -notmatch '^\s*//' } | Out-String) -replace '\s+', ''
                if ($jsFlat -and $jsFlat -notin 'functionmain(config,profileName){returnconfig;}', 'functionmain(config){returnconfig;}') {
                    $ovHits += $ovItem.File
                }
            } elseif ($ovItem.File -like '*.yaml') {
                $yRem = @((Read-Text $ovPath) -split "`n" | Where-Object { $_ -notmatch '^\s*(#|$)' -and $_ -notmatch '^(prepend|append|delete):\s*\[\]\s*$' })
                if ($yRem.Count) { $ovHits += $ovItem.File }
            }
        }
    }
    if ($ovHits.Count) {
        Mark '提醒' '扩展脚本或局部覆写' ("检测到 {0} 含有自定义内容；若代理页残留死节点或规则异常，请右键配置检查扩展脚本/扩展配置" -f ($ovHits -join '、'))
    }
    if ($isCombined -and $curSub -and $curSub.File) {
        # 按生成器的缩进读取每个 provider，不使用文件时间判断节点是否同步。
        $normalized = $curText.Replace("`r`n", "`n") + "`n"
        $sources = [regex]::Matches($normalized, '(?m)^    # setup-clash-ai source-file:[ \t]*(\S+)[ \t]*$')
        $payloads = [regex]::Matches($normalized, '(?m)^    # setup-clash-ai source-file:[ \t]*(\S+)[ \t]*\n(?:    (?!payload:)[^\n]*\n)*    payload:\n((?:      [^\n]*\n)+)')
        if (-not $sources.Count -or $payloads.Count -ne $sources.Count) {
            Mark '失败' '内联订阅格式' '无法识别全部订阅来源和节点块，请重新生成组合配置'
        }
        $nowEpoch = [DateTimeOffset]::UtcNow.ToUnixTimeSeconds()
        foreach ($m in $payloads) {
            $srcFile = $m.Groups[1].Value
            $sItem = $allSubs | Where-Object { $_.File -eq $srcFile } | Select-Object -First 1
            if (-not $sItem -or $srcFile -match '[\\/:*?<>|"]' -or $srcFile -in '.', '..') {
                Mark '失败' '订阅源文件' '未在订阅列表找到有效的源文件，请重新生成组合配置'
                continue
            }
            $sName = if ($sItem.Name) { $sItem.Name } else { $srcFile }
            try { $wanted = Get-ProxiesPayload $srcFile } catch { $wanted = '' }
            if (-not $wanted) {
                Mark '失败' '订阅节点内容' "订阅「$sName」缺失、不可读或没有可用节点"
            } elseif (-not [string]::Equals($m.Groups[2].Value.TrimEnd("`n"), $wanted.Replace("`r`n", "`n").TrimEnd("`n"), [StringComparison]::Ordinal)) {
                Mark '失败' '订阅节点内容' "订阅「$sName」的节点内容或格式不同，运行 -UpdateNodes 后重新激活"
            } else { Mark '通过' '订阅节点内容' "订阅「$sName」与生成器筛选结果一致" }
            [int64]$sUpd = 0
            if ($sItem -and [int64]::TryParse([string]$sItem.Updated, [ref]$sUpd) -and $sUpd -gt 0 -and ($nowEpoch - $sUpd) -ge 1209600) {
                $days = [int][Math]::Floor(($nowEpoch - $sUpd) / 86400)
                Mark '提醒' '机场订阅长期未更新' "订阅「$sName」已 $days 天未更新成功，请到订阅页点更新检查订阅链接是否失效（更新后运行 .\Setup-ClashAI.ps1 -UpdateNodes 同步）"
            }
        }
    }
    Check-ChromiumBrowser 'Chrome' "$env:LOCALAPPDATA\Google\Chrome\User Data\Local State" 'chrome'
    Check-ChromiumBrowser 'Edge' "$env:LOCALAPPDATA\Microsoft\Edge\User Data\Local State" 'edge'
    Check-ChromiumBrowser 'Brave' "$env:LOCALAPPDATA\BraveSoftware\Brave-Browser\User Data\Local State" 'brave'
    Check-GeckoBrowser 'Firefox' @("$env:APPDATA\Mozilla\Firefox\Profiles")
    Check-GeckoBrowser 'Zen Browser' @("$env:APPDATA\zen\Profiles")
    Say ''
    Say "本地检查通过 $script:ok 项，失败 $script:bad 项。实际拦截与出口仍未验证。" $(if ($script:bad) { 'Red' } else { 'Yellow' })
    return ($script:bad -eq 0)
}

# ───────────── 共享配置片段与模板（由 build.sh 从 src/yaml/ 单一信源注入） ─────────────
$SharedRulesAndDns = @{
    ClaudeCore = @'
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
'@
    AiCore = @'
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
'@
    AiExclude = @'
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
'@
    FakeIpFilter = @'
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
'@
    Sniffer = @'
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
'@
}

$Template = @'
# 组合配置（由 Setup-ClashAI.ps1 生成）。订阅只提供节点，代理侧的 DNS 查询跟随对应策略组。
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
'@

$SafeTemplate = @'
# 安全直连（由 Setup-ClashAI.ps1 生成）：不使用代理节点（例如离开校园网、热点关闭或不想耗代理流量时用），必须保持「规则」模式并开着 TUN。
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
'@

$RuleSets = @(
    @{ File = 'meta-ai-noncn.yaml'; Raw = 'https://raw.githubusercontent.com/MetaCubeX/meta-rules-dat/meta/geo/geosite/category-ai-!cn.yaml'; Cdn = 'https://cdn.jsdelivr.net/gh/MetaCubeX/meta-rules-dat@meta/geo/geosite/category-ai-!cn.yaml' }
)
foreach ($n in 'private', 'reject', 'proxy', 'direct', 'lancidr', 'cncidr', 'telegramcidr') {
    $RuleSets += @{ File = "loyal-$n.yaml"; Raw = "https://raw.githubusercontent.com/Loyalsoldier/clash-rules/release/$n.txt"; Cdn = "https://cdn.jsdelivr.net/gh/Loyalsoldier/clash-rules@release/$n.txt" }
}

function Test-IPv4([string]$ip) {
    if ($ip -notmatch '^(\d{1,3})\.(\d{1,3})\.(\d{1,3})\.(\d{1,3})$') { return $false }
    for ($i = 1; $i -le 4; $i++) {
        $part = $Matches[$i]
        if ($part.Length -gt 1 -and $part.StartsWith('0')) { return $false }
        if ([int]$part -gt 255) { return $false }
    }
    return $true
}
function Test-IPv4Cidr([string]$cidr) {
    if ($cidr -notmatch '^([^/]+)/(\d{1,2})$') { return $false }
    $ip = $Matches[1]; $prefix = $Matches[2]
    if ($prefix.Length -gt 1 -and $prefix.StartsWith('0')) { return $false }
    if (-not (Test-IPv4 $ip)) { return $false }
    $p = [int]$prefix
    return ($p -ge 8 -and $p -le 32)
}
function Resolve-DomainList([string]$spec, [string]$label) {
    $list = New-Object System.Collections.Generic.List[string]
    if ([string]::IsNullOrWhiteSpace($spec)) { return $list.ToArray() }
    $seen = @{}
    foreach ($rawTok in ($spec -split '[,;\s]+')) {
        $tok = $rawTok.Trim()
        if (-not $tok) { continue }
        $dom = $tok.ToLowerInvariant() -replace '^(?:\+\.|\*\.|\.)', ''
        if ($dom.Length -gt 253 -or $dom -notmatch '^[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?(?:\.[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?)+$') {
            throw "${label}「$tok」格式无效：请填写标准多级域名（如 example.edu.cn）。"
        }
        if (-not $seen.ContainsKey($dom)) {
            $seen[$dom] = $true
            $list.Add($dom)
        }
    }
    return $list.ToArray()
}
function Resolve-MeshVpnList([string]$spec) {
    $list = New-Object System.Collections.Generic.List[string]
    if ([string]::IsNullOrWhiteSpace($spec)) { return $list.ToArray() }
    $seen = @{}
    foreach ($rawTok in ($spec -split '[,;\s]+')) {
        $tok = $rawTok.Trim().ToLowerInvariant()
        if (-not $tok) { continue }
        $items = if ($tok -eq 'all') { @('easytier', 'tailscale', 'zerotier') }
                 elseif ($tok -in 'easytier', 'tailscale', 'zerotier') { @($tok) }
                 else { throw "不支持的 -MeshVpn 项「$tok」：仅支持 easytier、tailscale、zerotier 或 all。" }
        foreach ($it in $items) {
            if (-not $seen.ContainsKey($it)) { $seen[$it] = $true; $list.Add($it) }
        }
    }
    return $list.ToArray()
}
function Resolve-MeshCidrList([string]$spec) {
    $list = New-Object System.Collections.Generic.List[string]
    if ([string]::IsNullOrWhiteSpace($spec)) { return $list.ToArray() }
    $seen = @{}
    foreach ($rawTok in ($spec -split '[,;\s]+')) {
        $tok = $rawTok.Trim()
        if (-not $tok) { continue }
        if (-not (Test-IPv4Cidr $tok)) { throw "组网网段「$tok」格式无效：请填写合法 IPv4 CIDR（掩码 /8 到 /32，如 10.126.126.0/24）。" }
        if (-not $seen.ContainsKey($tok)) { $seen[$tok] = $true; $list.Add($tok) }
    }
    return $list.ToArray()
}
function Build-MeshBlocks([string[]]$vpns, [string[]]$cidrs, [string[]]$domains, [string]$directTarget, [string]$directDns) {
    $res = @{ Rules = ''; FakeIp = ''; DnsPolicy = ''; SnifferSkip = '' }
    if (-not $vpns.Count -and -not $cidrs.Count -and -not $domains.Count) { return $res }
    $mCidrs = New-Object System.Collections.Generic.List[string]
    $mProcs = New-Object System.Collections.Generic.List[string]
    $mDoms = New-Object System.Collections.Generic.List[string]
    $mSysDoms = New-Object System.Collections.Generic.List[string]
    function Add-Uniq([System.Collections.Generic.List[string]]$target, [string]$val) {
        if (-not $target.Contains($val)) { $target.Add($val) }
    }
    foreach ($m in $vpns) {
        switch ($m) {
            'easytier' {
                Add-Uniq $mCidrs '10.126.126.0/24'
                foreach ($p in 'easytier-core.exe', 'easytier-cli.exe', 'easytier-core', 'easytier-cli') { Add-Uniq $mProcs $p }
                foreach ($d in 'easytier.cn', 'easytier.top') { Add-Uniq $mDoms $d }
            }
            'tailscale' {
                Add-Uniq $mCidrs '100.64.0.0/10'
                Add-Uniq $mSysDoms 'ts.net'
            }
            'zerotier' {
                foreach ($p in 'zerotier-one_x64.exe', 'zerotier-one') { Add-Uniq $mProcs $p }
            }
        }
    }
    foreach ($c in $cidrs) { Add-Uniq $mCidrs $c }
    foreach ($d in $domains) { Add-Uniq $mDoms $d }

    if ($mCidrs.Count -or $mProcs.Count -or $mDoms.Count -or $mSysDoms.Count) {
        $r = "  # setup-clash-ai: mesh-begin`n  # 异地组网（Mesh VPN）：虚拟网段走系统路由表 DIRECT（避免命中绑定物理网卡的直连组），控制进程与公共打洞/中继域名直连`n"
        foreach ($c in $mCidrs) { $r += "  - IP-CIDR,$c,DIRECT,no-resolve`n" }
        foreach ($p in $mProcs) { $r += "  - PROCESS-NAME,$p,$directTarget`n" }
        foreach ($d in $mDoms) { $r += "  - DOMAIN-SUFFIX,$d,$directTarget`n" }
        foreach ($d in $mSysDoms) { $r += "  - DOMAIN-SUFFIX,$d,DIRECT`n" }
        $res.Rules = $r + "  # setup-clash-ai: mesh-end`n"
    }
    if ($mDoms.Count -or $mSysDoms.Count) {
        $fi = "`n    # setup-clash-ai: mesh-begin"
        $dp = "    # setup-clash-ai: mesh-begin`n"
        $sn = "`n    # setup-clash-ai: mesh-begin"
        foreach ($d in $mDoms) {
            $fi += "`n    - '+.$d'"
            $dp += "    '+.$d': $directDns`n"
            $sn += "`n    - '+.$d'"
        }
        foreach ($d in $mSysDoms) {
            $fi += "`n    - '+.$d'"
            $dp += "    '+.$d': ['system']`n"
            $sn += "`n    - '+.$d'"
        }
        $res.FakeIp = $fi + "`n    # setup-clash-ai: mesh-end"
        $res.DnsPolicy = $dp + "    # setup-clash-ai: mesh-end`n"
        $res.SnifferSkip = $sn + "`n    # setup-clash-ai: mesh-end"
    }
    return $res
}

function Get-SafeDirectScopeBlocks([string]$scope) {
    if ($scope -eq 'claude-only') {
        return @{
            Providers = ''
            Rules = @(
                '  # setup-clash-ai safe-direct-scope: claude-only'
                '  # 仅拒绝 Claude / Anthropic 本体、Persona KYC 与 Anthropic IP/ASN（含 TCP 与经 QUIC 嗅探识别的 UDP 443）；Google、其他 AI 与学术直连均放行。'
                '  - RULE-SET,claude-core,REJECT'
                '  - GEOSITE,anthropic,REJECT'
                '  - IP-CIDR,160.79.104.0/21,REJECT,no-resolve'
                '  - IP-CIDR6,2607:6bc0::/32,REJECT,no-resolve'
                '  - IP-ASN,399358,REJECT,no-resolve'
            ) -join "`n" | ForEach-Object { $_ + "`n" }
            Dns = @(
                "    # 仅在 DNS 层拒绝 Claude / Anthropic 域名，其余域名走直连解析"
                "    'rule-set:claude-core': 'rcode://refused'"
                "    'geosite:anthropic': 'rcode://refused'"
            ) -join "`n" | ForEach-Object { $_ + "`n" }
        }
    }
    return @{
        Providers = @(
            '{{SHARED_AI_CORE}}'
            '{{SHARED_AI_EXCLUDE}}'
            '  ai-list:'
            '    type: http'
            '    behavior: domain'
            '    format: yaml'
            "    url: 'https://cdn.jsdelivr.net/gh/MetaCubeX/meta-rules-dat@meta/geo/geosite/category-ai-!cn.yaml'"
            '    path: ./ruleset/meta-ai-noncn.yaml'
            '    interval: 86400{{SAFE_RULE_PROXY}}'
        ) -join "`n" | ForEach-Object { $_ + "`n" }
        Rules = @(
            '  # 高风控项一律 REJECT（含 TCP 与经 QUIC 嗅探识别的 UDP 443）：防止不挂代理时浏览器后台请求带着 Cookie 用真实 IP 连上 Google / AI / KYC；国内直连应用的 QUIC 正常放行。'
            '  - GEOSITE,google,REJECT'
            '  - GEOSITE,youtube,REJECT'
            '  - GEOSITE,google-cn,REJECT'
            '  - GEOSITE,googlefcm,REJECT'
            '  - GEOSITE,google-gemini,REJECT'
            '  - GEOSITE,google-deepmind,REJECT'
            '  - RULE-SET,claude-core,REJECT'
            '  - RULE-SET,ai-core,REJECT'
            '  - GEOSITE,anthropic,REJECT'
            '  - RULE-SET,ai-exclude,{{SAFE_TARGET}}'
            '  - RULE-SET,ai-list,REJECT'
            '  - GEOSITE,category-ai-!cn,REJECT'
            '  - GEOIP,google,REJECT,no-resolve'
            '  - IP-CIDR,160.79.104.0/21,REJECT,no-resolve'
            '  - IP-CIDR6,2607:6bc0::/32,REJECT,no-resolve'
            '  - IP-ASN,399358,REJECT,no-resolve'
        ) -join "`n" | ForEach-Object { $_ + "`n" }
        Dns = @(
            "    'rule-set:ai-exclude': {{SAFE_DNS}}"
            "    # 高风控域名在 DNS 层也直接拒绝解析，杜绝任何上游 DNS 泄露"
            "    'geosite:google': 'rcode://refused'"
            "    'geosite:youtube': 'rcode://refused'"
            "    'geosite:google-cn': 'rcode://refused'"
            "    'geosite:googlefcm': 'rcode://refused'"
            "    'geosite:google-gemini': 'rcode://refused'"
            "    'geosite:google-deepmind': 'rcode://refused'"
            "    'rule-set:claude-core': 'rcode://refused'"
            "    'rule-set:ai-core': 'rcode://refused'"
            "    'geosite:anthropic': 'rcode://refused'"
            "    'rule-set:ai-list': 'rcode://refused'"
            "    'geosite:category-ai-!cn': 'rcode://refused'"
        ) -join "`n" | ForEach-Object { $_ + "`n" }
    }
}

# ───────────── 主流程 ─────────────
try {
    if (-not (Test-Path (Join-Path $VergeDir 'profiles.yaml'))) {
        throw "找不到 Clash Verge 的配置目录 $VergeDir。请先安装 Clash Verge Rev 并至少打开一次；用别的管理员账户运行也会这样。"
    }
    if ($DryRun -and $UpdateNodes) { throw '-DryRun 与 -UpdateNodes 不能同时使用。' }
    if ($ClashDir) { $SkipSystem = $true }
    if ($Verify) { $vOk = Invoke-Verify; Pause-End; if (-not $vOk) { exit 1 }; return }
    if ($UpdateNodes) {
        Invoke-UpdateNodes
        if ($ExportMobile) { Invoke-ExportMobile $ExportMobile }
        Pause-End; return
    }
    $setupBound = @('DryRun', 'Subscriptions', 'AiKeywords', 'TimeZone', 'AdBlock', 'DualExit', 'DefaultAdapter', 'ClashAdapter', 'LanDns', 'IntranetDomains', 'MeshVpn', 'MeshCidrs', 'MeshDomains', 'Ipv6Mode', 'SafeDirectScope', 'ChainNodes', 'GameAccel', 'RestartClash', 'SkipSystem') | Where-Object { $PSBoundParameters.ContainsKey($_) }
    if ($ExportMobile -and $setupBound.Count -eq 0) {
        Invoke-ExportMobile $ExportMobile
        Pause-End; return
    }
    if ($LanDns -and -not (Test-IPv4 $LanDns)) { throw "局域网 DNS「$LanDns」不是合法的 IPv4 地址。" }
    $intranetList = @(Resolve-DomainList $IntranetDomains '内网域名')
    $meshVpnList = @(Resolve-MeshVpnList $MeshVpn)
    $meshCidrList = @(Resolve-MeshCidrList $MeshCidrs)
    $meshDomainList = @(Resolve-DomainList $MeshDomains '组网中继域名')
    if (-not $DryRun -and -not $SkipSystem -and -not (Test-Admin)) { throw '请用管理员 PowerShell 运行（改时区、对时、网卡设置需要管理员）；只想预览就加 -DryRun。' }

    Say '=== Clash Verge 分流配置：安全连接 AI、合理分流、安全连接代理 ===' 'Cyan'
    if ($DryRun) { Say '（演练模式：只生成并检查配置，不改任何东西）' 'Yellow' }

    # 1. 选订阅
    $subs = @(Get-Subscriptions | Where-Object { $_.Type -eq 'remote' })
    if ($subs.Count -eq 0) { throw '订阅页里还没有订阅：先在 Clash Verge 的「订阅」页导入至少一个订阅链接。' }
    Say ''
    Say '已导入的订阅：'
    for ($i = 0; $i -lt $subs.Count; $i++) { Say ("  {0}. {1}（{2} 个节点）" -f ($i + 1), $subs[$i].Name, @(Get-NodeNames $subs[$i].File).Count) }
    while ($true) {
        if (-not $Subscriptions) { $Subscriptions = Ask '要用哪些订阅？输入序号，用逗号分开；同一订阅的多个副本只选一个' 'all' }
        $chosen = @(); $unknown = @()
        if ($Subscriptions -eq 'all') { $chosen = $subs }
        else {
            foreach ($tok in ($Subscriptions -split '[,，]')) {
                $t = $tok.Trim(); $n = 0; if (-not $t) { continue }
                if ([int]::TryParse($t, [ref]$n)) { if ($n -ge 1 -and $n -le $subs.Count) { $chosen += $subs[$n - 1] } else { $unknown += $t } }
                else { $m = @($subs | Where-Object { $_.Name -eq $t }); if ($m.Count) { $chosen += $m } else { $unknown += $t } }
            }
        }
        $uniq = @(); foreach ($c in $chosen) { if (-not @($uniq | Where-Object { $_.Uid -eq $c.Uid }).Count) { $uniq += $c } }
        $chosen = $uniq
        if ($unknown.Count -eq 0 -and $chosen.Count -gt 0) { break }
        $msg = if ($unknown.Count) { "没有这些订阅：$($unknown -join '、')" } else { '没有选中任何订阅。' }
        if ($PSBoundParameters.ContainsKey('Subscriptions')) { throw $msg }
        Say "  $msg" 'Yellow'; $Subscriptions = ''
    }
    # 节点来源的名字（也是节点名前缀）不能重名：重名的加序号
    $keys = @{}
    foreach ($s in $chosen) {
        $k = if ($s.Name -and $s.Name -ne 'null') { $s.Name } else { $s.Uid }
        $base = $k; $j = 2
        while ($keys.ContainsKey($k)) { $k = "$base $j"; $j++ }
        $keys[$k] = $true
        $s | Add-Member -NotePropertyName Key -NotePropertyValue $k -Force
    }

    # 2. 每个订阅里怎么认出能用 AI 的节点
    $aiParts = @(); $preview = @(); $aiChainOnly = $false
    if ($PSBoundParameters.ContainsKey('AiKeywords') -and ([string]$AiKeywords).Trim().ToLowerInvariant() -eq 'chain-only') {
        $aiChainOnly = $true
        Say ''
        Say '  AI 层：纯自建落地模式（chain-only），不纳入任何机场订阅节点，彻底跳过正则筛选。'
    } else {
        Say ''
        Say 'AI 层只放能用 AI 的节点。机场注明了哪些节点能用 AI（比如名字带 GPT，或只有某几个地区）时，输入关键词，多个用 | 隔开；直接回车 = 按支持 AI 的地区筛（也可填 chain-only 仅用独享链式落地）。'
        $kwList = @()
        if ($PSBoundParameters.ContainsKey('AiKeywords')) { $kwList = @([string]$AiKeywords -split ';') }
        :subLoop for ($i = 0; $i -lt $chosen.Count; $i++) {
            $s = $chosen[$i]
            while ($true) {
                $kw = if ($PSBoundParameters.ContainsKey('AiKeywords')) { if ($i -lt $kwList.Count) { $kwList[$i].Trim() } else { '' } } else { Ask "订阅「$($s.Name)」的 AI 节点关键词（区分大小写）" '' }
                if ($kw.ToLowerInvariant() -eq 'chain-only') {
                    $aiChainOnly = $true; $aiParts = @()
                    Say '  AI 层：纯自建落地模式（chain-only），不纳入任何机场订阅节点，彻底跳过正则筛选。'
                    break subLoop
                }
                if (Test-Regex $kw) { break }
                if ($PSBoundParameters.ContainsKey('AiKeywords')) { throw "AI 节点关键词「$kw」不是有效的正则表达式。" }
                Say "  「$kw」不是有效的正则表达式，请重新输入" 'Yellow'
            }
            $pattern = if ($kw) { $kw } else { $RegionAI }
            $aiParts += '^' + (EscRe "[$($s.Key)] ") + '.*(' + $pattern + ')'
            $nodes = @(Get-NodeNames $s.File | Where-Object { $_ -cmatch $pattern -and $_ -cnotmatch $BlockAI })
            $preview += [pscustomobject]@{ Sub = $s.Name; Count = $nodes.Count; Nodes = $nodes }
        }
        if (-not $aiChainOnly) {
            foreach ($p in $preview) {
                if ($p.Count -eq 0) { Say ("  ！订阅「{0}」没有节点能进 AI 层，检查关键词" -f $p.Sub) 'Yellow' }
                else { Say ("  「{0}」能进 AI 层的 {1} 个节点：{2}" -f $p.Sub, $p.Count, ($p.Nodes -join '、')) }
            }
            if (@($preview | Where-Object { $_.Count -gt 0 }).Count -eq 0) { throw 'AI 层一个节点都没有，请换关键词重新运行。' }
        }
    }

    # 3. 时区
    if (-not $TimeZone) {
        Say ''
        Say '时区要和 AI 节点所在地一致（网站会看到系统时区）：'
        for ($i = 0; $i -lt $TimeZones.Count; $i++) { Say ("  {0}. {1}" -f ($i + 1), $TimeZones[$i].Label) }
        $TimeZone = $TimeZones[(Ask-Index '选哪个？' $TimeZones.Count '1')].Id
    }
    if ($TimeZone -ne 'skip' -and -not @(Get-TimeZone -ListAvailable | Where-Object { $_.Id -eq $TimeZone }).Count) { throw "没有这个时区：$TimeZone（用 Get-TimeZone -ListAvailable 查 Id，或填 skip）" }

    # 4. 广告拦截默认开不开
    if (-not $AdBlock) { $AdBlock = Ask-Choice '广告拦截默认开吗？on / off' @('on', 'off') 'off' }

    # 5. 双出口
    if ($DualExit -eq 'yes') { $DualExit = 'all' }
    if (-not $DualExit) {
        Say ''
        Say '双出口：电脑同时连着两个网络（比如网线和手机热点）时，可以让流量分开走。只有一个网络就选 no。'
        Say '  split  直连流量走「默认出口」，代理流量（所有节点）走「Clash 出口」，默认出口断网自动切备用（校园网+手机热点省流量首选）'
        Say '  all    开 TUN 时一切经 Clash 从「Clash 出口」出去，关 TUN 时一切走「默认出口」（严格隔离内网首选）'
        $DualExit = Ask-Choice '用哪种？no / all / split' @('no', 'all', 'split', 'yes') 'no'
        if ($DualExit -eq 'yes') { $DualExit = 'all' }
    }
    if ($DualExit -ne 'no') {
        $nics = @(Get-NetAdapter -Physical | Sort-Object Name)
        if (-not $DefaultAdapter -or -not $ClashAdapter) {
            if ($nics.Count -lt 2) { throw "双出口需要两块物理网卡，这台电脑只找到 $($nics.Count) 块。" }
            Say '物理网卡：'
            for ($i = 0; $i -lt $nics.Count; $i++) { Say ("  {0}. {1}（{2}，{3}）" -f ($i + 1), $nics[$i].Name, $nics[$i].InterfaceDescription, $nics[$i].Status) }
            $media = @($nics | ForEach-Object { [string]$_.PhysicalMediaType })
            $defWired = [Array]::IndexOf($media, '802.3') + 1; if ($defWired -lt 1) { $defWired = 1 }
            $defWifi = [Array]::IndexOf($media, 'Native 802.11') + 1; if ($defWifi -lt 1) { $defWifi = 2 }
            if ($defWifi -eq $defWired) { $defWifi = if ($defWired -eq 1) { 2 } else { 1 } }
            $defRole = if ($DualExit -eq 'all') { '关 TUN 时一切走它' } else { '直连流量和关 TUN 时都走它' }
            $clashRole = if ($DualExit -eq 'all') { '开 TUN 时一切走它' } else { '代理流量（所有节点）走它' }
            if (-not $DefaultAdapter) { $DefaultAdapter = $nics[(Ask-Index "哪块网卡做「默认出口」（$defRole）？" $nics.Count "$defWired")].Name }
            if (-not $ClashAdapter) { $ClashAdapter = $nics[(Ask-Index "哪块网卡做「Clash 出口」（$clashRole）？" $nics.Count "$defWifi")].Name }
        }
        if (-not (Get-NetAdapter -Name $DefaultAdapter -ErrorAction SilentlyContinue) -or -not (Get-NetAdapter -Name $ClashAdapter -ErrorAction SilentlyContinue)) { throw "找不到网卡「$DefaultAdapter」或「$ClashAdapter」。" }
        if ($DefaultAdapter -eq $ClashAdapter) { throw '默认出口和 Clash 出口不能是同一块网卡。' }
        $lanIf = if ($DualExit -eq 'all') { $ClashAdapter } else { $DefaultAdapter }
        if (-not $LanDns) {
            $found = @(Get-DnsClientServerAddress -InterfaceAlias $lanIf -AddressFamily IPv4 -ErrorAction SilentlyContinue | ForEach-Object ServerAddresses) | Select-Object -First 1
            if (-not $found) { $found = (Get-NetIPConfiguration -InterfaceAlias $lanIf -ErrorAction SilentlyContinue).IPv4DefaultGateway.NextHop | Select-Object -First 1 }
            $LanDns = if ($found) { Ask "局域网域名用的 DNS（从「$lanIf」读到的，回车确认）" $found } else { Ask "没读到「$lanIf」的 DNS。运行 ipconfig /all，把「$lanIf」那一项的「DNS 服务器」填在这里" '' }
        }
        if (-not (Test-IPv4 $LanDns)) { throw "局域网 DNS「$LanDns」不是合法的 IPv4 地址。" }
    }

    # 6. 链式代理（dialer-proxy）独享落地节点与 Claude 专属隔离组
    $existingCombPath = Find-CombinedProfilePath
    $existingChains = @(Get-ExistingChainNodes $existingCombPath '链式前置')
    if (-not $PSBoundParameters.ContainsKey('ChainNodes')) {
        if ($Yes -and $existingChains.Count -gt 0) {
            $ChainNodes = 'keep'
        } elseif (-not $Yes) {
            Say ''
            Say '链式代理（可选进阶）：有自建 VPS 或独享静态住宅节点时，可借机场节点做高速前置中转（dialer-proxy），目标网站看到的始终是独享落地 IP。'
            if ($existingChains.Count -gt 0) {
                $exNames = ($existingChains | ForEach-Object Name) -join '、'
                $ChainNodes = Ask "检测到已有链式落地节点（$exNames）：回车保留（keep），输入 none 清除，或粘贴新节点链接/文件路径" 'keep'
            } else {
                $ChainNodes = Ask '链式落地节点（粘贴 vmess/vless/trojan/ss/hy2/socks5 链接或文件路径，多个用逗号隔开；没有就直接回车跳过）' ''
            }
        }
    }
    $resolvedChains = @(Resolve-ChainNodes $ChainNodes $existingCombPath)
    if ($Yes -and -not $PSBoundParameters.ContainsKey('ChainNodes') -and $existingCombPath -and
        -not $resolvedChains.Count -and (Read-Text $existingCombPath) -match 'dialer-proxy\s*:') { throw '未安全识别旧链，请检查后显式指定 -ChainNodes。' }
    $enableClaudeGroup = $false
    if ($resolvedChains.Count -gt 0) {
        if ($ClaudeGroup -eq 'on') { $enableClaudeGroup = $true }
        elseif ($ClaudeGroup -eq 'off') { $enableClaudeGroup = $false }
        elseif ($Yes) { $enableClaudeGroup = $true }
        else {
            $enableClaudeGroup = ((Ask-Choice '是否为链式落地节点单独建立「Claude」锁死组（Claude 全链路仅允许走该落地 IP，Google 与其他 AI 走 AI 组）？on / off' @('on', 'off') 'on') -eq 'on')
        }
    }

    # 汇总
    Say ''
    Say '=== 将要做的事 ===' 'Cyan'
    Say ("  订阅：{0}" -f (($chosen | ForEach-Object Name) -join '、'))
    $dualText = switch ($DualExit) {
        'all' { "all（开 TUN 时一切走 $ClashAdapter，关 TUN 走 $DefaultAdapter；局域网 DNS $LanDns）" }
        'split' { "split（直连走 $DefaultAdapter，代理走 $ClashAdapter；局域网 DNS $LanDns）" }
        default { '否' }
    }
    Say ("  时区：{0}；广告拦截默认：{1}；双出口：{2}" -f $TimeZone, $AdBlock, $dualText)
    if ($resolvedChains.Count -gt 0) {
        Say ("  链式代理：{0}（经「链式前置」中转；独立 Claude 锁死组：{1}）" -f (($resolvedChains | ForEach-Object Name) -join '、'), $(if ($enableClaudeGroup) { '开启' } else { '关闭，并入 AI 组' }))
    }
    if ($intranetList.Count -gt 0) {
        Say ("  内网分离域名：{0}（DNS：{1}）" -f ($intranetList -join '、'), $(if ($LanDns) { $LanDns } else { 'system' }))
    }
    if ($meshVpnList.Count -or $meshCidrList.Count -or $meshDomainList.Count) {
        $meshParts = @()
        if ($meshVpnList.Count) { $meshParts += "预设 $($meshVpnList -join '、')" }
        if ($meshCidrList.Count) { $meshParts += "网段 $($meshCidrList -join '、')" }
        if ($meshDomainList.Count) { $meshParts += "中继域 $($meshDomainList -join '、')" }
        Say ("  异地组网兼容：{0}" -f ($meshParts -join '；'))
    }
    if ($Ipv6Mode -eq 'guard') {
        Say '  IPv6 策略：guard（保留物理网卡 IPv6 供白名单进程直连，TUN 接管 ::/0，RFC 5180 Fake-IPv6 2001:2::/64 + 兜底 ::/0 REJECT）'
    }
    if ($SafeDirectScope -eq 'claude-only') {
        Say '  安全直连范围：claude-only（仅拒绝 Claude / Anthropic / Persona，放行 Google 与其他直连）'
    }
    if ($SkipSystem) { Say '  系统设置：按 -SkipSystem 不动' }
    elseif ($Ipv6Mode -eq 'guard') { Say '  系统设置：设时区与对时，保留物理网卡 IPv6（guard 模式由 TUN 兜底拦截未白名单的公网 IPv6）' }
    else { Say '  系统设置：设时区与对时，并关闭物理网卡的 IPv6（防绕过 Clash 泄露与超时卡顿）' }
    if (-not $DryRun -and -not $Yes) {
        Say '  执行时需要先退出 Clash Verge；退出期间 TUN 会断开，所有流量（包括 AI）都会直连。' 'Yellow'
        if ((Ask-Choice '确认开始？y / n' @('yes', 'no') 'y') -ne 'yes') { Say '已取消，什么都没改。'; Pause-End; return }
    }

    # 生成组合配置（使用 type: inline 内联订阅节点，兼容 CVR 2.5.10+ 服务沙盒且 0ms 离线加载）
    $prov = ''
    $bind = if ($DualExit -eq 'split') { "      interface-name: $(YQ $ClashAdapter)`n" } else { '' }
    foreach ($s in $chosen) {
        $payload = Get-ProxiesPayload $s.File
        if (-not $payload) { throw "订阅「$($s.Name)」（$($s.File)）里没有读到任何节点：请先在 Clash Verge 订阅页更新一次该订阅。" }
        $prov += "  $(YQ $s.Key):`n    type: inline`n    # setup-clash-ai source-file: $($s.File)`n    exclude-filter: $(YQ $InfoFilter)`n    exclude-type: 'direct'`n    override:`n      additional-prefix: $(YQ "[$($s.Key)] ")`n${bind}    payload:`n$payload`n"
    }
    $use = '[' + (($chosen | ForEach-Object { YQ $_.Key }) -join ', ') + ']'
    $adProxies = if ($AdBlock -eq 'on') { '[REJECT, PASS]' } else { '[PASS, REJECT]' }
    if ($DualExit -eq 'split') {
        $splitProxyItems = "  - name: 直连-默认`n    type: direct`n    interface-name: $(YQ $DefaultAdapter)`n  - name: 直连-备用`n    type: direct`n    interface-name: $(YQ $ClashAdapter)`n"
        $splitGroup = "  # 直连层：优先走默认出口，按需低频复查，Windows 可配合网卡事件触发提前检查。`n  - name: 直连`n    type: fallback`n    lazy: true`n    proxies: [直连-默认, 直连-备用]`n    url: 'https://223.5.5.5/resolve?name=qq.com&type=A'`n    expected-status: 200`n    interval: 120`n"
        $directTarget = '直连'
        $proxyDns = "['https://223.5.5.5/dns-query#直连-备用', 'https://1.12.12.12/dns-query#直连-备用']"
        $directDns = "['https://223.5.5.5/dns-query#直连', 'https://1.12.12.12/dns-query#直连']"
        $privateDns = "$(YQ "$LanDns#直连-默认")"
    } elseif ($DualExit -eq 'all') {
        $splitProxyItems = ''
        $splitGroup = ''
        $directTarget = 'DIRECT'
        $proxyDns = "['https://223.5.5.5/dns-query', 'https://1.12.12.12/dns-query']"
        $directDns = "['https://223.5.5.5/dns-query', 'https://1.12.12.12/dns-query']"
        $privateDns = "$(YQ $LanDns)"
    } else {
        $splitProxyItems = ''
        $splitGroup = ''
        $directTarget = 'DIRECT'
        $proxyDns = "['https://223.5.5.5/dns-query', 'https://1.12.12.12/dns-query']"
        $directDns = "['https://223.5.5.5/dns-query', 'https://1.12.12.12/dns-query']"
        $privateDns = if ($LanDns) { "$(YQ $LanDns)" } else { "'system'" }
    }
    $chainProxyItems = if ($resolvedChains.Count -gt 0) { (($resolvedChains | ForEach-Object Yaml) -join "`n") + "`n" } else { '' }
    if ($splitProxyItems -or $chainProxyItems) {
        $topProxies = "proxies:`n${splitProxyItems}${chainProxyItems}`n"
    } else {
        $topProxies = ''
    }
    if ($resolvedChains.Count -gt 0) {
        $qChainNames = ($resolvedChains | ForEach-Object { YQ $_.Name }) -join ', '
        $frontGrp = "  # 链式前置入口：选一个高速机场节点给独享落地节点做中转（目标网站看到的仍是独享落地 IP；首项 REJECT 防漏）。`n  - name: 链式前置`n    type: select`n    proxies: [REJECT]`n    use: $use`n"
        if ($enableClaudeGroup) {
            $claudeGrp = "  # Claude 独占锁死组：仅允许走指定的链式独享落地节点或 REJECT，绝不回退到共享机场节点。`n  - name: Claude`n    type: select`n    proxies: [REJECT, $qChainNames]`n"
            $chainGroups = $claudeGrp + $frontGrp
            $aiProxies = "[REJECT, Claude, $qChainNames]"
            $claudeTarget = 'Claude'
        } else {
            $chainGroups = $frontGrp
            $aiProxies = "[REJECT, $qChainNames]"
            $claudeTarget = 'AI'
        }
    } else {
        $chainGroups = ''
        $aiProxies = '[REJECT]'
        $claudeTarget = 'AI'
    }
    if ($GameAccel) {
        $gameGroup = "  # 游戏防串流兜底：加速器正常钩住游戏时流量在驱动层直通加速器，不进此处；一旦忘开加速器或漏钩，默认 REJECT 拒连提醒（想裸连可切直连），绝不掉进共享机场节点触发联机封号。`n  - name: 游戏防串流`n    type: select`n    proxies: [REJECT, $directTarget]`n"
        $gameRules = "  # 海外游戏防串流：加速器漏钩或忘开时拦下非国内/局域网的海外 MC / Hypixel 连接（保留 80/443 正常浏览官网论坛），防误走共享机场 IP 封号。`n  - AND,((DOMAIN-SUFFIX,hypixel.net),(NOT,((OR,((DST-PORT,80),(DST-PORT,443)))))),游戏防串流`n  - DST-PORT,25565,游戏防串流`n"
    } else {
        $gameGroup = ''
        $gameRules = ''
    }
    $intranetRules = ''; $intranetFakeIp = ''; $intranetDnsPolicy = ''; $intranetSnifferSkip = ''
    if ($intranetList.Count -gt 0) {
        $intranetDns = if ($LanDns) { "$(YQ "$LanDns#DIRECT")" } else { "'system'" }
        $intranetRules = "  # setup-clash-ai: intranet-begin`n  # 企业 / 校园网内外网分离域名：走系统路由表 DIRECT（避免命中绑定单网卡的直连组）`n"
        $intranetFakeIp = "`n    # setup-clash-ai: intranet-begin"
        $intranetDnsPolicy = "    # setup-clash-ai: intranet-begin`n"
        $intranetSnifferSkip = "`n    # setup-clash-ai: intranet-begin"
        foreach ($d in $intranetList) {
            $intranetRules += "  - DOMAIN-SUFFIX,$d,DIRECT`n"
            $intranetFakeIp += "`n    - '+.$d'"
            $intranetDnsPolicy += "    '+.$d': [$intranetDns]`n"
            $intranetSnifferSkip += "`n    - '+.$d'"
        }
        $intranetRules += "  # setup-clash-ai: intranet-end`n"
        $intranetFakeIp += "`n    # setup-clash-ai: intranet-end"
        $intranetDnsPolicy += "    # setup-clash-ai: intranet-end`n"
        $intranetSnifferSkip += "`n    # setup-clash-ai: intranet-end"
    }
    $combMesh = Build-MeshBlocks $meshVpnList $meshCidrList $meshDomainList $directTarget $directDns
    $ipv6Enabled = if ($Ipv6Mode -eq 'guard') { 'true' } else { 'false' }
    $dnsIpv6 = if ($Ipv6Mode -eq 'guard') { 'true' } else { 'false' }
    $dnsFakeIpRange6 = if ($Ipv6Mode -eq 'guard') { "`n  fake-ip-range6: 2001:2::/64" } else { '' }
    $ipv6GuardPreRules = if ($Ipv6Mode -eq 'guard') {
        @(
            '  # setup-clash-ai: ipv6-guard-begin'
            '  # IPv6 防泄露守卫前置（ipv6-mode=guard）：放行回环/链路本地/ULA/组播直连，并抢在 lancidr 之前阻断 NAT64（64:ff9b::/96）'
            '  - IP-CIDR6,::1/128,DIRECT,no-resolve'
            '  - IP-CIDR6,fe80::/10,DIRECT,no-resolve'
            '  - IP-CIDR6,fc00::/7,DIRECT,no-resolve'
            '  - IP-CIDR6,ff00::/8,DIRECT,no-resolve'
            '  - IP-CIDR6,64:ff9b::/96,REJECT,no-resolve'
            '  - IP-CIDR6,64:ff9b:1::/48,REJECT,no-resolve'
            '  # setup-clash-ai: ipv6-guard-end'
        ) -join "`n" | ForEach-Object { $_ + "`n" }
    } else { '' }
    $ipv6GuardPostRules = if ($Ipv6Mode -eq 'guard') {
        @(
            '  # setup-clash-ai: ipv6-guard-begin'
            '  # IPv6 防泄露守卫兜底：国内 IPv6（loyal-cncidr）已放行直连，其余未命中代理/国内规则的裸公网 IPv6 一律 REJECT'
            '  - IP-CIDR6,::/0,REJECT,no-resolve'
            '  # setup-clash-ai: ipv6-guard-end'
        ) -join "`n" | ForEach-Object { $_ + "`n" }
    } else { '' }
    function Expand-Shared([string]$t) {
        return $t.Replace('{{SHARED_CLAUDE_CORE}}', $SharedRulesAndDns.ClaudeCore.TrimEnd()).Replace('{{SHARED_AI_CORE}}', $SharedRulesAndDns.AiCore.TrimEnd()).Replace('{{SHARED_AI_EXCLUDE}}', $SharedRulesAndDns.AiExclude.TrimEnd()).Replace('{{SHARED_FAKE_IP_FILTER}}', $SharedRulesAndDns.FakeIpFilter.TrimEnd()).Replace('{{SHARED_SNIFFER}}', $SharedRulesAndDns.Sniffer.TrimEnd())
    }
    if ($aiChainOnly) {
        if ($resolvedChains.Count -eq 0) { throw '-AiKeywords chain-only 需要配合链式独享落地节点（-ChainNodes）使用，否则 AI 组没有可用节点。' }
        $aiProvidersBlock = ''
    } else {
        $aiProvidersBlock = "    use: $use`n    filter: $(YQ ($aiParts -join '|'))`n    exclude-filter: $(YQ $BlockAI)`n"
    }
    $profileText = (Expand-Shared $Template).Replace('{{IPV6_ENABLED}}', $ipv6Enabled).Replace('{{DNS_IPV6}}', $dnsIpv6).Replace('{{DNS_FAKE_IP_RANGE6}}', $dnsFakeIpRange6).Replace('{{TOP_PROXIES}}', $topProxies).Replace('{{PROVIDERS}}', $prov).Replace('{{CHAIN_GROUPS}}', $chainGroups).Replace('{{AI_PROXIES}}', $aiProxies).Replace('{{AI_PROVIDERS_BLOCK}}', $aiProvidersBlock).Replace('{{USE}}', $use).Replace('{{AD_PROXIES}}', $adProxies).Replace('{{GAME_GROUP}}', $gameGroup).Replace('{{SPLIT_GROUP}}', $splitGroup).Replace('{{CLAUDE_TARGET}}', $claudeTarget).Replace('{{DIRECT_TARGET}}', $directTarget).Replace('{{MESH_RULES}}', $combMesh.Rules).Replace('{{IPV6_GUARD_PRE_RULES}}', $ipv6GuardPreRules).Replace('{{IPV6_GUARD_POST_RULES}}', $ipv6GuardPostRules).Replace('{{GAME_RULES}}', $gameRules).Replace('{{INTRANET_RULES}}', $intranetRules).Replace('{{INTRANET_FAKE_IP}}', $intranetFakeIp).Replace('{{MESH_FAKE_IP}}', $combMesh.FakeIp).Replace('{{PROXY_DNS}}', $proxyDns).Replace('{{DIRECT_DNS}}', $directDns).Replace('{{INTRANET_DNS_POLICY}}', $intranetDnsPolicy).Replace('{{MESH_DNS_POLICY}}', $combMesh.DnsPolicy).Replace('{{PRIVATE_DNS}}', $privateDns).Replace('{{INTRANET_SNIFFER_SKIP}}', $intranetSnifferSkip).Replace('{{MESH_SNIFFER_SKIP}}', $combMesh.SnifferSkip) + "`n"

    # 生成「安全直连」配置（封死 AI / KYC / Google / Copilot，放行普通必应搜索与验证码/Apple ID，其余全部直连）
    if ($DualExit -ne 'no') {
        $safeProxies = "# 双出口下显式绑定两块网卡的直连出口：无论插着默认出口还是只连着 Clash 出口（例如离开校园网只用普通 Wi-Fi），「直连」组都会自动选能通的那块。`nproxies:`n  - name: 直连-默认`n    type: direct`n    interface-name: $(YQ $DefaultAdapter)`n  - name: 直连-备用`n    type: direct`n    interface-name: $(YQ $ClashAdapter)`n`n"
        $safeGroup = "  - name: 直连`n    type: fallback`n    lazy: true`n    proxies: [直连-默认, 直连-备用]`n    url: 'https://223.5.5.5/resolve?name=qq.com&type=A'`n    expected-status: 200`n    interval: 120`n"
        $safeTarget = '直连'
        $safeRuleProxy = "`n    proxy: 直连"
        $safeDns = "['https://223.5.5.5/dns-query#直连', 'https://1.12.12.12/dns-query#直连']"
        $safePrivateDns = "$(YQ "$LanDns#直连-默认")"
    } else {
        $safeProxies = ''
        $safeGroup = ''
        $safeTarget = 'DIRECT'
        $safeRuleProxy = ''
        $safeDns = "['https://223.5.5.5/dns-query', 'https://1.12.12.12/dns-query']"
        $safePrivateDns = if ($LanDns) { "$(YQ $LanDns)" } else { "'system'" }
    }
    $ipv6GuardSafePostRules = if ($Ipv6Mode -eq 'guard') {
        @(
            '  # setup-clash-ai: ipv6-guard-begin'
            '  # IPv6 防泄露守卫兜底：放行国内 IPv6（GEOIP,CN，避免微信等国内 CDN IPv6 字面量卡死），其余未白名单境外裸公网 IPv6 一律 REJECT'
            "  - GEOIP,CN,$safeTarget,no-resolve"
            '  - IP-CIDR6,::/0,REJECT,no-resolve'
            '  # setup-clash-ai: ipv6-guard-end'
        ) -join "`n" | ForEach-Object { $_ + "`n" }
    } else { '' }
    $safeScope = Get-SafeDirectScopeBlocks $SafeDirectScope
    $safeMesh = Build-MeshBlocks $meshVpnList $meshCidrList $meshDomainList $safeTarget $safeDns
    $safeBase = $SafeTemplate.Replace('{{IPV6_ENABLED}}', $ipv6Enabled).Replace('{{DNS_IPV6}}', $dnsIpv6).Replace('{{DNS_FAKE_IP_RANGE6}}', $dnsFakeIpRange6).Replace('{{SAFE_SCOPE_PROVIDERS}}', $safeScope.Providers).Replace('{{SAFE_BLOCK_RULES}}', $safeScope.Rules).Replace('{{SAFE_BLOCK_DNS}}', $safeScope.Dns)
    $safeProfileText = (Expand-Shared $safeBase).Replace('{{SAFE_PROXIES}}', $safeProxies).Replace('{{SAFE_GROUP}}', $safeGroup).Replace('{{AD_PROXIES}}', $adProxies).Replace('{{SAFE_TARGET}}', $safeTarget).Replace('{{SAFE_RULE_PROXY}}', $safeRuleProxy).Replace('{{MESH_RULES}}', $safeMesh.Rules).Replace('{{IPV6_GUARD_PRE_RULES}}', $ipv6GuardPreRules).Replace('{{IPV6_GUARD_SAFE_POST_RULES}}', $ipv6GuardSafePostRules).Replace('{{INTRANET_RULES}}', $intranetRules).Replace('{{INTRANET_FAKE_IP}}', $intranetFakeIp).Replace('{{MESH_FAKE_IP}}', $safeMesh.FakeIp).Replace('{{SAFE_DNS}}', $safeDns).Replace('{{INTRANET_DNS_POLICY}}', $intranetDnsPolicy).Replace('{{MESH_DNS_POLICY}}', $safeMesh.DnsPolicy).Replace('{{SAFE_PRIVATE_DNS}}', $safePrivateDns).Replace('{{INTRANET_SNIFFER_SKIP}}', $intranetSnifferSkip).Replace('{{MESH_SNIFFER_SKIP}}', $safeMesh.SnifferSkip) + "`n"

    if ($AdBlock -ne 'on') {
        function Remove-AdBlockRules([string]$t) {
            $t = [regex]::Replace($t, '(?m)^  (?:- name: 广告拦截|loyal-reject:)\n(?:    [^\n]*\n)+', '')
            return [regex]::Replace($t, '(?m)^  (?:# 广告开关|- RULE-SET,loyal-reject,)[^\n]*\n', '')
        }
        $profileText = Remove-AdBlockRules $profileText
        $safeProfileText = Remove-AdBlockRules $safeProfileText
    }
    if (Test-UnsafeYamlSyntax ($profileText -split "`n")) { throw '检测到无法确定安全的 YAML 合并或转义键。' }

    # 用内核检查生成的两份配置
    $mihomo = @("$env:ProgramFiles\Clash Verge\verge-mihomo.exe", "$env:LOCALAPPDATA\Programs\Clash Verge\verge-mihomo.exe") | Where-Object { Test-Path $_ } | Select-Object -First 1
    if (-not $mihomo) { throw '未找到内核，无法安全校验配置。' }
    $checkDir = Join-Path $env:TEMP ('clash-verify-' + [guid]::NewGuid().ToString('N'))
    New-PrivateDirectory $checkDir
    $checkFile = Join-Path $checkDir 'combined.yaml'
    $safeCheckFile = Join-Path $checkDir 'safe.yaml'
    try {
        Write-Text $checkFile $profileText
        Write-Text $safeCheckFile $safeProfileText
        foreach ($cf in $checkFile, $safeCheckFile) {
            $out = & $mihomo -t -d $VergeDir -f $cf 2>&1 | Out-String
            if ($LASTEXITCODE -ne 0 -or $out -notmatch 'test is successful') { throw '内核校验未通过，未部署。请检查模板和本地规则缓存。' }
        }
        if ($DryRun) {
            if ($ExportMobile) { Invoke-ExportMobile $ExportMobile $checkFile }
            Say '演练校验通过，未更改桌面配置。' 'Green'
            Pause-End; return
        }
    } finally {
        [IO.File]::Delete($checkFile)
        [IO.File]::Delete($safeCheckFile)
        [IO.Directory]::Delete($checkDir)
    }

    # 退出 Clash Verge 前先确认 config.yaml 的格式脚本认得，免得白关一次 Clash Verge
    if ((Read-Text "$VergeDir\config.yaml") -match '(?m)^tun:[ \t]*\{[ \t]*[^}\s]') { throw 'config.yaml 里的 tun 是单行写法，脚本没法安全修改：先在 Clash Verge 的 TUN 设置里改一项再改回来（让它重新保存），然后重新运行。什么都没改。' }

    # 预放规则缓存（趁 Clash Verge 还开着、现有代理可用时先下载；缺哪个下哪个，下不到就等 Clash 启动后自己经代理下）
    New-Item -ItemType Directory -Force -Path "$VergeDir\ruleset" | Out-Null
    foreach ($r in $RuleSets) {
        if ($AdBlock -ne 'on' -and $r.File -eq 'loyal-reject.yaml') { continue }
        $dest = "$VergeDir\ruleset\$($r.File)"
        if ((Test-Path $dest) -and (Get-Item $dest).Length -gt 0) { continue }
        Say "  下载规则集 $($r.File)…"
        foreach ($u in $r.Raw, $r.Cdn) {
            $stageRule = $dest + '.' + [IO.Path]::GetRandomFileName()
            $code = curl.exe -q -fsSL --proto '=https' --connect-timeout 5 -m 25 -o $stageRule -w '%{http_code}' $u
            try {
                if ($LASTEXITCODE -eq 0 -and $code -eq '200' -and (Test-Path -LiteralPath $stageRule) -and (Select-String -LiteralPath $stageRule -Pattern '^payload:\s*$' -Quiet)) {
                    Move-Item -LiteralPath $stageRule -Destination $dest -Force
                    break
                }
            } finally { [IO.File]::Delete($stageRule) }
        }
        if ((Test-Path $dest) -and (Get-Item $dest).Length -gt 0) { Say '    已下载' } else { Say '    没下到，Clash 启动后会自己经代理下载' 'Yellow' }
    }

    # 退出（或等待退出）Clash Verge（指定了别的配置目录时，改的不是正在运行的那份，不用等）
    # Clash Verge 退出时会把内存里的 profiles 写回磁盘；它若没读进 profiles.yaml 就会写成 items: null。先留快照，退出后条目变少就恢复。
    $prequitProfiles = $null
    if (-not $ClashDir -and (Get-Process -Name 'clash-verge' -ErrorAction SilentlyContinue) -and (Test-Path -LiteralPath "$VergeDir\profiles.yaml")) {
        $prequitProfiles = [System.IO.File]::ReadAllBytes("$VergeDir\profiles.yaml")
    }
    if (-not $ClashDir -and (Get-Process -Name 'clash-verge' -ErrorAction SilentlyContinue)) {
        if ($RestartClash) {
            Say '正在退出 Clash Verge…'
            if (-not (Stop-ClashVerge)) { throw '退不出 Clash Verge：请从托盘图标手动退出后重新运行。什么都没改。' }
            $script:ReopenClash = $true
        } else {
            while (Get-Process -Name 'clash-verge' -ErrorAction SilentlyContinue) {
                if ($Yes) { throw 'Clash Verge 还在运行：请先从托盘图标退出它，或者加 -RestartClash 让脚本来退出。什么都没改。' }
                $ans = Ask '请从托盘图标退出 Clash Verge 然后按回车（输入 q 回车 = 让脚本来退出，改完再帮你打开）' ''
                if ($ans.ToLower() -eq 'q') {
                    if (-not (Stop-ClashVerge)) { throw '退不出 Clash Verge：请从托盘图标手动退出后重新运行。什么都没改。' }
                    $script:ReopenClash = $true
                }
            }
        }
    }
    if ($null -ne $prequitProfiles) {
        $pfNow = "$VergeDir\profiles.yaml"
        $countItems = { param([string]$t) ([regex]::Matches($t, '(?m)^- uid:')).Count }
        $before = & $countItems ([System.Text.Encoding]::UTF8.GetString($prequitProfiles))
        $after = if (Test-Path -LiteralPath $pfNow) { & $countItems ([System.IO.File]::ReadAllText($pfNow, [System.Text.Encoding]::UTF8)) } else { -1 }
        if ($after -lt $before) {
            [System.IO.File]::WriteAllBytes($pfNow, $prequitProfiles)
            Say "Clash Verge 退出时把 profiles.yaml 写成了不完整的内容（条目 $before → $after），已恢复退出前的版本。" 'Yellow'
        }
    }

    # 备份：放在 Clash Verge 配置目录里（profiles.yaml 含订阅链接，留在原来的位置，不散到别处）
    $backup = Join-Path $VergeDir ('setup-backup-' + (Get-Date -Format 'yyyyMMdd-HHmmss') + '-' + [guid]::NewGuid().ToString('N').Substring(0,8))
    New-PrivateDirectory $backup
    [void][IO.Directory]::CreateDirectory((Join-Path $backup 'profiles'))
    foreach ($f in 'config.yaml', 'verge.yaml', 'profiles.yaml') { if (Test-Path "$VergeDir\$f") { Copy-Item "$VergeDir\$f" $backup } }
    if (Test-Path "$VergeDir\profiles\Merge.yaml") { Copy-Item "$VergeDir\profiles\Merge.yaml" "$backup\profiles" }
    if (-not $SkipSystem) {
        Get-NetIPInterface | Select-Object InterfaceAlias, AddressFamily, AutomaticMetric, InterfaceMetric | ConvertTo-Json | Set-Content "$backup\network-metrics.json" -Encoding UTF8
        Get-NetAdapterBinding -ComponentID ms_tcpip6 | Select-Object Name, Enabled | ConvertTo-Json | Set-Content "$backup\ipv6-bindings.json" -Encoding UTF8
    }
    Say "已备份到 $backup" 'Green'

    # 系统：时区与对时
    if ($SkipSystem) { Say '按 -SkipSystem 跳过时区、对时和网卡设置' 'Yellow' }
    if (-not $SkipSystem -and $TimeZone -ne 'skip') { Set-TimeZone -Id $TimeZone; Say "时区已设为 $TimeZone" }
    if (-not $SkipSystem) { try {
        Set-Service w32time -StartupType Automatic; Start-Service w32time -ErrorAction SilentlyContinue
        w32tm /config /manualpeerlist:"ntp.aliyun.com,0x8 time.windows.com,0x8" /syncfromflags:manual /update | Out-Null
        w32tm /resync | Out-Null
        Say '已开启自动对时（阿里云、微软 NTP）'
    } catch { Say "自动对时没设好：$($_.Exception.Message)" 'Yellow' } }

    # 系统：物理网卡 IPv6（off 模式关闭物理网卡 IPv6；guard 模式保留物理网卡 IPv6 并交由 TUN ::/0 守卫拦截）
    if (-not $SkipSystem) {
        if ($Ipv6Mode -eq 'guard') {
            $dcVal = (Get-ItemProperty -Path 'HKLM:\SYSTEM\CurrentControlSet\Services\Tcpip6\Parameters' -Name 'DisabledComponents' -ErrorAction SilentlyContinue).DisabledComponents
            if ($null -ne $dcVal -and (($dcVal -band 0x10) -ne 0 -or $dcVal -eq 0xFF)) {
                Say ("注意：检测到 Windows 注册表 Tcpip6\Parameters\DisabledComponents = 0x{0:X}（内核级禁用物理网卡 IPv6）。如需启用宿主机 IPv6，请管理员运行：Remove-ItemProperty -Path 'HKLM:\SYSTEM\CurrentControlSet\Services\Tcpip6\Parameters' -Name DisabledComponents 并重启电脑。" -f $dcVal) 'Yellow'
            }
            try {
                $ppNow = (& netsh interface ipv6 show prefixpolicies 2>$null) -join "`n"
                if ($ppNow -match '(?m)^\s*\d+\s+\d+\s+2001:2::/64\s*$') {
                    & netsh interface ipv6 set prefixpolicy 2001:2::/64 10 14 | Out-Null
                } else {
                    & netsh interface ipv6 add prefixpolicy 2001:2::/64 10 14 | Out-Null
                }
                if ($LASTEXITCODE -eq 0) {
                    Say '已设置 IPv6 前缀策略（2001:2::/64 优先级 10 < IPv4 35，保持默认 IPv4 优先且避免浏览器 LNA 拦图）'
                } else {
                    Say "设置 2001:2::/64 前缀策略失败（退出码 $LASTEXITCODE），可稍后管理员运行：netsh interface ipv6 add prefixpolicy 2001:2::/64 10 14" 'Yellow'
                }
            } catch {
                Say "设置 2001:2::/64 前缀策略失败：$($_.Exception.Message)" 'Yellow'
            }
            if ($DualExit -eq 'split' -and $ClashAdapter) {
                $cb = Get-NetAdapterBinding -Name $ClashAdapter -ComponentID ms_tcpip6 -ErrorAction SilentlyContinue
                if ($cb -and $cb.Enabled) {
                    try {
                        Disable-NetAdapterBinding -Name $ClashAdapter -ComponentID ms_tcpip6 -Confirm:$false
                        Say "双出口 split（guard 模式）：已关闭纯代理副网卡「$ClashAdapter」的 IPv6（防止热点 IPv6 与 RDNSS DNS 污染直连路径）"
                    } catch { Say "没关掉 $ClashAdapter 的 IPv6：$($_.Exception.Message)" 'Yellow' }
                }
            }
            $v6CheckTargets = @(Get-NetAdapter -Physical -ErrorAction SilentlyContinue | Where-Object { $_.Status -eq 'Up' -and ($DualExit -ne 'split' -or $_.Name -ne $ClashAdapter) })
            $v6OffUp = @($v6CheckTargets | ForEach-Object {
                $b = Get-NetAdapterBinding -Name $_.Name -ComponentID ms_tcpip6 -ErrorAction SilentlyContinue
                if ($b -and -not $b.Enabled) { $_.Name }
            })
            if ($v6OffUp.Count) {
                Say ("物理网卡 IPv6（guard 模式）：保留不关闭。检测到活动网卡「{0}」当前已关闭 IPv6，如需启用供异地组网 P2P 直连，请运行：Enable-NetAdapterBinding -Name '{1}' -ComponentID ms_tcpip6" -f ($v6OffUp -join '、'), $v6OffUp[0]) 'Yellow'
            } else {
                Say '物理网卡 IPv6（guard 模式）：主网卡保留启用状态（国内 IPv6 直连，境外/NAT64 IPv6 由 TUN 拦截）'
            }
        } else {
            try {
                $ppNow = (& netsh interface ipv6 show prefixpolicies 2>$null) -join "`n"
                if ($ppNow -match '(?m)^\s*\d+\s+\d+\s+2001:2::/64\s*$') {
                    & netsh interface ipv6 delete prefixpolicy 2001:2::/64 | Out-Null
                }
            } catch {}
            $v6Targets = @(Get-NetAdapter -Physical -ErrorAction SilentlyContinue | ForEach-Object Name)
            if ($DualExit -ne 'no' -and $ClashAdapter -and ($v6Targets -notcontains $ClashAdapter)) { $v6Targets += $ClashAdapter }
            $v6Closed = @()
            foreach ($nic in $v6Targets) {
                $b = Get-NetAdapterBinding -Name $nic -ComponentID ms_tcpip6 -ErrorAction SilentlyContinue
                if ($b -and $b.Enabled) {
                    try {
                        Disable-NetAdapterBinding -Name $nic -ComponentID ms_tcpip6 -Confirm:$false
                        $v6Closed += $nic
                    } catch { Say "没关掉 $nic 的 IPv6：$($_.Exception.Message)" 'Yellow' }
                }
            }
            if ($v6Closed.Count) { Say ("已关闭物理网卡 IPv6：{0}" -f ($v6Closed -join '、')) }
            else { Say '物理网卡的 IPv6 已经关闭' }
        }
    }

    # 系统：双出口
    if ($DualExit -ne 'no' -and -not $SkipSystem) {
        foreach ($fam in 'IPv4', 'IPv6') {
            Set-NetIPInterface -InterfaceAlias $DefaultAdapter -AddressFamily $fam -AutomaticMetric Disabled -InterfaceMetric 1 -ErrorAction SilentlyContinue
            Set-NetIPInterface -InterfaceAlias $ClashAdapter -AddressFamily $fam -AutomaticMetric Disabled -InterfaceMetric 500 -ErrorAction SilentlyContinue
        }
        Say "双出口：跃点数 $DefaultAdapter=1、$ClashAdapter=500"
    }

    # Clash Verge 基础设置：config.yaml
    $cfgPath = "$VergeDir\config.yaml"
    $cfg = [System.Collections.Generic.List[string]]([System.IO.File]::ReadAllLines($cfgPath, [System.Text.Encoding]::UTF8))
    function Set-TopKey([System.Collections.Generic.List[string]]$l, [string]$k, [string]$v) {
        for ($i = 0; $i -lt $l.Count; $i++) { if ($l[$i] -match "^${k}:") { $l[$i] = "${k}: $v"; return } }
        $l.Add("${k}: $v")
    }
    function Set-TunKey([System.Collections.Generic.List[string]]$l, [string]$k, [string]$v) {
        $t = $l.IndexOf('tun:')
        if ($t -lt 0) { $t = $l.IndexOf('tun: {}'); if ($t -ge 0) { $l[$t] = 'tun:' } }
        if ($t -lt 0) { $l.Add('tun:'); $t = $l.Count - 1 }
        for ($i = $t + 1; $i -lt $l.Count -and $l[$i] -match '^\s'; $i++) { if ($l[$i] -match "^  ${k}:") { $l[$i] = "  ${k}: $v"; return } }
        $l.Insert($t + 1, "  ${k}: $v")
    }
    function Set-TunList([System.Collections.Generic.List[string]]$l, [string]$k, [string[]]$vals) {
        $t = $l.IndexOf('tun:')
        if ($t -lt 0) { $t = $l.IndexOf('tun: {}'); if ($t -ge 0) { $l[$t] = 'tun:' } }
        if ($t -lt 0) { $l.Add('tun:'); $t = $l.Count - 1 }
        $items = @("  ${k}:") + @($vals | ForEach-Object { "  - $_" })
        for ($i = $t + 1; $i -lt $l.Count -and $l[$i] -match '^\s'; $i++) {
            if ($l[$i] -match "^  ${k}:") {
                $end = $i + 1
                while ($end -lt $l.Count -and $l[$end] -match '^\s+-\s') { $end++ }
                $l.RemoveRange($i, $end - $i)
                $l.InsertRange($i, [string[]]$items)
                return
            }
        }
        $l.InsertRange($t + 1, [string[]]$items)
    }
    Set-TopKey $cfg 'mode' 'rule'
    Set-TopKey $cfg 'allow-lan' 'false'
    Set-TopKey $cfg 'ipv6' $(if ($Ipv6Mode -eq 'guard') { 'true' } else { 'false' })
    Set-TunKey $cfg 'stack' 'mixed'
    Set-TunKey $cfg 'auto-route' 'true'
    Set-TunKey $cfg 'strict-route' $(if ($GameAccel) { 'false' } else { 'true' })
    Set-TunList $cfg 'dns-hijack' @('any:53', 'tcp://any:53')
    Set-TunKey $cfg 'auto-detect-interface' $(if ($DualExit -eq 'all') { 'false' } else { 'true' })
    Write-Text $cfgPath (($cfg -join "`n") + "`n")

    # verge.yaml：关 DNS 覆写、关系统代理
    $vPath = "$VergeDir\verge.yaml"
    $v = [System.Collections.Generic.List[string]]([System.IO.File]::ReadAllLines($vPath, [System.Text.Encoding]::UTF8))
    Set-TopKey $v 'enable_dns_settings' 'false'
    Set-TopKey $v 'enable_system_proxy' 'false'
    Write-Text $vPath (($v -join "`n") + "`n")

    # 全局扩展覆写配置：整个文件会被替换，原来有别的内容时提醒一下
    $mergePath = "$VergeDir\profiles\Merge.yaml"
    if ((Test-Path $mergePath) -and @((Read-Text $mergePath) -split "`n" | Where-Object { $_ -match '\S' -and $_ -notmatch '^\s*#' -and $_ -notmatch '^(profile:|  store-selected:|  store-fake-ip:|interface-name:)' }).Count) {
        Say "注意：原来的全局扩展覆写配置里有别的内容，已备份到 $backup\profiles，需要的话手动合并回去。" 'Yellow'
    }
    $merge = "# 由 Setup-ClashAI.ps1 生成（原文件已备份）`nprofile:`n  store-selected: true`n  store-fake-ip: true`n"
    if ($GameAccel) { $merge += "# setup-clash-ai game-accel: true`n" }
    if ($Ipv6Mode -eq 'guard') { $merge += "# setup-clash-ai ipv6-mode: guard`n" }
    if ($DualExit -ne 'no') { $merge += "# 双出口的设置（-Verify 读这一行，别改）`n# setup-clash-ai dual-exit: mode=$DualExit; clash=$ClashAdapter; default=$DefaultAdapter`n" }
    if ($DualExit -eq 'all') { $merge += "# 双出口 all：Clash 的所有出站都从这块网卡出去`ninterface-name: $ClashAdapter`n" }
    Write-Text "$VergeDir\profiles\Merge.yaml" $merge
    $gs = "$VergeDir\profiles\Script.js"
    if ((Test-Path $gs) -and ((Read-Text $gs) -notmatch '^\s*//[^\n]*\n\s*function main\(config, profileName\) \{\s*return config;\s*\}\s*$')) {
        Say '注意：全局扩展脚本（profiles\Script.js）不是默认内容，它可能改写规则或 DNS，请检查。' 'Yellow'
    }

    # 组合配置与安全直连：已有就原地更新，没有就新建，并将「组合配置」设为当前配置
    $pPath = "$VergeDir\profiles.yaml"
    $plines = [System.Collections.Generic.List[string]]([System.IO.File]::ReadAllLines($pPath, [System.Text.Encoding]::UTF8))
    for ($i = 0; $i -lt $plines.Count; $i++) { if ($plines[$i] -match '^items:\s*(\[\]|null|Null|NULL|~)?\s*$') { $plines[$i] = 'items:' } }
    $chars = 'abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789'.ToCharArray()
    $allSubs = @(Get-Subscriptions)
    $existing = $allSubs | Where-Object { Test-LocalProfileMarker $_ $ProfileMarker } | Select-Object -First 1
    if ($existing) {
        $uid = $existing.Uid; $file = $existing.File
        Copy-Item -LiteralPath (Get-ProfileFilePath $file) -Destination "$backup\profiles" -Force
        Say "更新已有的组合配置（$file）"
    } else {
        $uid = 'L' + (-join (1..11 | ForEach-Object { $chars | Get-Random }))
        $file = "$uid.yaml"
        $item = @("- uid: $uid", '  type: local', "  name: $ProfileName", "  file: $file", '  desc: 由 Setup-ClashAI.ps1 生成', "  updated: $([DateTimeOffset]::UtcNow.ToUnixTimeSeconds())")
        $itemsAt = $plines.IndexOf('items:')
        if ($itemsAt -lt 0) { $plines.Add('items:'); $itemsAt = $plines.Count - 1 }
        $insertAt = $plines.Count
        for ($i = $itemsAt + 1; $i -lt $plines.Count; $i++) { if ($plines[$i] -match '^[A-Za-z_]+:') { $insertAt = $i; break } }
        $plines.InsertRange($insertAt, [string[]]$item)
        Say "新建组合配置（$file）"
    }
    Write-Text (Get-ProfileFilePath $file) $profileText

    $existingSafe = $allSubs | Where-Object { Test-LocalProfileMarker $_ '# 安全直连（由 Setup-ClashAI.ps1 生成）' } | Select-Object -First 1
    if ($existingSafe) {
        $safeUid = $existingSafe.Uid; $safeFile = $existingSafe.File
        Copy-Item -LiteralPath (Get-ProfileFilePath $safeFile) -Destination "$backup\profiles" -Force
        Say "更新已有的安全直连配置（$safeFile）"
    } else {
        do { $safeUid = 'L' + (-join (1..11 | ForEach-Object { $chars | Get-Random })) } while ($safeUid -eq $uid)
        $safeFile = "$safeUid.yaml"
        $safeDesc = if ($SafeDirectScope -eq 'claude-only') { '仅拒绝 Claude / Anthropic / Persona 请求，其余流量直连（保持规则模式与 TUN 开启）' } else { '拒绝规则覆盖的 AI / KYC / Google 请求，其他流量直连（保持规则模式与 TUN 开启）' }
    $safeItem = @("- uid: $safeUid", '  type: local', "  name: $SafeDirectName", "  file: $safeFile", "  desc: $safeDesc", "  updated: $([DateTimeOffset]::UtcNow.ToUnixTimeSeconds())")
        $itemsAt = $plines.IndexOf('items:')
        if ($itemsAt -lt 0) { $plines.Add('items:'); $itemsAt = $plines.Count - 1 }
        $insertAt = $plines.Count
        for ($i = $itemsAt + 1; $i -lt $plines.Count; $i++) { if ($plines[$i] -match '^[A-Za-z_]+:') { $insertAt = $i; break } }
        $plines.InsertRange($insertAt, [string[]]$safeItem)
        Say "新建安全直连配置（$safeFile）"
    }
    Write-Text (Get-ProfileFilePath $safeFile) $safeProfileText

    $cur = -1; for ($i = 0; $i -lt $plines.Count; $i++) { if ($plines[$i] -match '^current:') { $cur = $i; break } }
    if ($cur -ge 0) { $plines[$cur] = "current: $uid" } else { $plines.Insert(0, "current: $uid") }
    Write-Text $pPath (($plines -join "`n") + "`n")

    if ($ExportMobile) { Invoke-ExportMobile $ExportMobile "$VergeDir\profiles\$file" }

    if ($script:ReopenClash) {
        Invoke-ReopenClash
        if (Get-Process -Name 'clash-verge' -ErrorAction SilentlyContinue) {
            Say '  等 Clash Verge 加载组合配置…'
            $loaded = $false
            for ($w = 0; $w -lt 30; $w++) {
                if (Get-MihomoGroupNow 'AI') { $loaded = $true; break }
                Start-Sleep -Seconds 1
            }
            if ($loaded -and $Ipv6Mode -eq 'guard' -and -not $ClashDir) {
                $pipe = Get-MihomoPipeName
                if ($pipe -and (Invoke-MihomoPipePost $pipe '/cache/fakeip/flush')) {
                    try { & ipconfig /flushdns | Out-Null } catch {}
                    Say '  已清空 Mihomo Fake-IP 缓存与系统 DNS 缓存（避免旧网段残留）。'
                }
            }
        }
    }

    $tunDev = Select-String -LiteralPath $cfgPath -Pattern '^  device:\s*(\S+)' | Select-Object -First 1
    $tunAdapterName = if ($tunDev) { $tunDev.Matches[0].Groups[1].Value } else { 'Mihomo' }
    $tunNow = Get-NetAdapter -Name $tunAdapterName -ErrorAction SilentlyContinue

    Say ''
    Say '=== 配置完成，接下来请手动做三件事 ===' 'Green'
    if (-not $ClashDir -and (Get-MihomoGroupNow 'AI')) { Say '  1. Clash Verge 已经在用「组合配置」。' }
    elseif (-not $ClashDir -and (Get-Process -Name 'clash-verge' -ErrorAction SilentlyContinue)) { Say '  1. Clash Verge 在运行：到「订阅」页确认「组合配置」是当前配置（没有的话点一下它）。' }
    else { Say '  1. 打开 Clash Verge（会自动启用「组合配置」）。' }
    Say '  2. 马上到「代理」页，在 AI 组里选一个节点（AI 组默认是「拒绝」，不选的话 AI 与 Google 全系都连不上）。'
    if ($resolvedChains.Count -gt 0) {
        Say "     已配置链式代理：记得同时在「链式前置」组选一个高速机场中转节点$(if ($enableClaudeGroup) { '，并在「Claude」组确认选好独享落地节点' } else { '' })。" 'Cyan'
    }
    Say '     「其他」组选日常代理节点即可（Google / Gemini 与 Cloudflare 验证码按 AI 或独立 Claude 组分流，「其他」组选低倍率或香港节点也不影响 AI）。'
    if (-not $ClashDir -and $tunNow -and $tunNow.Status -eq 'Up') { Say '  3. 确认首页的「虚拟网卡模式」（TUN）开着（现在是开的）。' }
    else { Say '  3. 回首页打开「虚拟网卡模式」（TUN；第一次会要求安装服务）。' }
    Say '     不使用代理时，在托盘或「订阅」页点一下「安全直连」（保持「规则」模式与 TUN 开启，勿切首页的「直连」模式），它只拦截匹配拒绝规则的请求。'
    Say '     日后在 Clash Verge 更新了机场订阅时，运行  powershell -ExecutionPolicy Bypass -File .\Setup-ClashAI.ps1 -UpdateNodes  即可同步新节点。'
    Say "  然后运行  powershell -ExecutionPolicy Bypass -File .\Setup-ClashAI.ps1 -Verify  检查。"
    Say "  请按需核实浏览器 DNS 和 WebRTC 的出口。遇到 UDP 443 受限导致的延迟时，可测试关闭 HTTP/3。" 'Yellow'
    if ($GameAccel -and ([Environment]::GetEnvironmentVariable('JAVA_TOOL_OPTIONS', 'User') -notmatch 'preferIPv4Stack=true')) {
        Say "  游戏加速提示：如有必要仅在游戏启动器设置 JVM 参数 -Djava.net.preferIPv4Stack=true，避免影响其他程序。" 'Yellow'
    }
    Say ("  恢复原样：退出 Clash Verge，把 $backup 里的文件拷回 $VergeDir（网卡原来的跃点数和 IPv6 设置记在同目录的两个 json 里；恢复 IPv6 用 Enable-NetAdapterBinding -Name '网卡名' -ComponentID ms_tcpip6{0}）。" -f $(if ($Ipv6Mode -eq 'guard') { '；移除 2001:2::/64 前缀策略用 netsh interface ipv6 delete prefixpolicy 2001:2::/64' } else { '' }))
    Pause-End
} catch {
    Invoke-ReopenClash
    Say ''
    Say "出错：$($_.Exception.Message)" 'Red'
    Say ("位置：第 {0} 行" -f $_.InvocationInfo.ScriptLineNumber) 'DarkGray'
    Pause-End
    exit 1
} finally {
    Invoke-ReopenClash
    try { [Console]::OutputEncoding = $OldOutputEncoding } catch {}
}
