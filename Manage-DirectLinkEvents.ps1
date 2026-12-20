# Windows optional user-level hook. Run in a normal PowerShell window.
[CmdletBinding()]
param([ValidateSet('Install','Check','Probe','Uninstall')][string]$Action = 'Check')
$ErrorActionPreference = 'Stop'
$root = Join-Path ([Environment]::GetFolderPath('LocalApplicationData')) 'ClashAIGuard'
$exe = Join-Path $root 'DirectLinkEvents.exe'
$key = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run'
$name = 'ClashAIGuard.DirectLinkEvents'
$command = '"' + $exe + '"'
$session = [Diagnostics.Process]::GetCurrentProcess().SessionId
$readyName = 'Local\' + $name + '.' + [Security.Principal.WindowsIdentity]::GetCurrent().User.Value + '.Ready'
if ((Test-Path -LiteralPath $root) -and ((Get-Item -LiteralPath $root).Attributes -band [IO.FileAttributes]::ReparsePoint)) {
    throw 'Choose a regular user-local installation directory.'
}
function Invoke-DirectEventTool([string]$tool, [string]$arg) {
    if (-not (Test-Path -LiteralPath $tool -PathType Leaf)) { throw 'Event helper is not installed.' }
    $p = Start-Process -FilePath $tool -ArgumentList $arg -WindowStyle Hidden -PassThru -Wait
    if ($p.ExitCode -ne 0) { throw "Helper returned $($p.ExitCode). Check that the split profile is active and not manually pinned." }
}
function Get-DirectListener {
    Get-Process -Name 'DirectLinkEvents' -ErrorAction SilentlyContinue |
        Where-Object { $_.SessionId -eq $session -and $_.Path -eq $exe }
}
if ($Action -eq 'Probe') { Invoke-DirectEventTool $exe '--once'; return }
$previous = (Get-ItemProperty -LiteralPath $key -ErrorAction SilentlyContinue).$name
if ($Action -eq 'Check') {
    if ($previous -ne $command) { throw 'Current user startup entry is missing or incorrect.' }
    if (-not (Get-DirectListener)) { throw 'Listener is not running in this session.' }
    try { $ready = [Threading.EventWaitHandle]::OpenExisting($readyName) }
    catch { throw 'Listener is not ready.' }
    try { if (-not $ready.WaitOne(0)) { throw 'Listener is not ready.' } }
    finally { $ready.Dispose() }
    Invoke-DirectEventTool $exe '--check'
    Write-Host 'Startup entry, listener and direct group verified.'
    return
}
if ($previous -and $previous -ne $command) { throw 'A different startup entry already uses this name.' }
function Stop-DirectEvents {
    if (Test-Path -LiteralPath $exe -PathType Leaf) {
        Invoke-DirectEventTool $exe '--stop'
        $running = Get-DirectListener
        foreach ($p in $running) { if (-not $p.WaitForExit(12000)) { throw 'Helper is still running.' } }
    }
}
if ($Action -eq 'Uninstall') {
    Stop-DirectEvents
    if ($previous -eq $command) { Remove-ItemProperty -LiteralPath $key -Name $name }
    if (Test-Path -LiteralPath $exe -PathType Leaf) { Remove-Item -LiteralPath $exe }
    return
}
[void][IO.Directory]::CreateDirectory($root)
$src = Join-Path $PSScriptRoot 'src\windows\DirectLinkEvents.cs'
$compiler = Join-Path $env:SystemRoot 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'
if (-not (Test-Path -LiteralPath $compiler)) { $compiler = Join-Path $env:SystemRoot 'Microsoft.NET\Framework\v4.0.30319\csc.exe' }
$tmp = Join-Path $root ([Guid]::NewGuid().ToString('N') + '.exe')
try {
    & $compiler /nologo /target:winexe /codepage:65001 /optimize+ /r:System.Web.Extensions.dll /r:System.Management.dll "/out:$tmp" $src
    if ($LASTEXITCODE -ne 0) { throw 'Compilation failed.' }
    Invoke-DirectEventTool $tmp '--check'
    if (-not (Test-Path -LiteralPath $key)) { [void](New-Item -Path $key) }
    Stop-DirectEvents
    Move-Item -LiteralPath $tmp -Destination $exe -Force
    $ready = [Threading.EventWaitHandle]::new($false, [Threading.EventResetMode]::ManualReset, $readyName)
    $listener = $null
    try {
        $listener = Start-Process -FilePath $exe -WindowStyle Hidden -PassThru
        if (-not $ready.WaitOne(16000) -or $listener.HasExited) { throw 'Listener startup failed.' }
        [void](New-ItemProperty -Path $key -Name $name -Value $command -PropertyType String -Force)
    } catch {
        if ($listener -and -not $listener.HasExited) { Stop-DirectEvents }
        throw
    } finally {
        $ready.Dispose()
    }
    Write-Host 'DirectLinkEvents installed for this Windows user.'
} finally {
    if (Test-Path -LiteralPath $tmp) { Remove-Item -LiteralPath $tmp }
}
