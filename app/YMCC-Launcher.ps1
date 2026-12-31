# Normal desktop and CMD entries always go through the same instance checks.
param(
    [switch]$Adapter, [switch]$NoBrowser, [switch]$DesktopLaunch,
    [switch]$CheckOnly, [double]$MaxMinutes=0, [switch]$TrayOnly
)
$ErrorActionPreference='Stop'
$here=$PSScriptRoot
. (Join-Path $here 'YMCC-Runtime.ps1')
$studio=Join-Path $here 'AlienFX-Studio.ps1'
$url="http://127.0.0.1:$($script:YmccPort)/"
if ($Adapter) { $url += '#adapter' }

function Show-YmccMessage([string]$text) {
    if ($DesktopLaunch -and !$NoBrowser -and !$CheckOnly) {
        Add-Type -AssemblyName System.Windows.Forms
        [void][Windows.Forms.MessageBox]::Show($text,'YMCC 2.0 测试版','OK','Information')
    } else {
        Write-Host $text -ForegroundColor Yellow
        if (!$NoBrowser -and !$CheckOnly) { [void](Read-Host '按回车键关闭窗口') }
    }
}

function Get-LocalReply([int]$number,[string]$path) {
    # Closed loopback ports may take longer than HttpWebRequest.Timeout to refuse on Windows.
    # Only the listener's atomic registration grants control, even when a probe times out.
    $socket=New-Object Net.Sockets.TcpClient
    try {
        $attempt=$socket.BeginConnect([Net.IPAddress]::Loopback,$number,$null,$null)
        if (!$attempt.AsyncWaitHandle.WaitOne(250)) { return '' }
        $socket.EndConnect($attempt)
    } catch { return '' } finally { $socket.Close() }
    $r=[Net.HttpWebRequest]::Create("http://127.0.0.1:$number/$path")
    $r.Proxy=$null
    $r.AllowAutoRedirect=$false
    $r.Timeout=1200
    $r.ReadWriteTimeout=1200
    $resp=$null
    try {
        $resp=$r.GetResponse()
        if ([int]$resp.StatusCode -ne 200) { return 'busy' }
        $sr=New-Object IO.StreamReader($resp.GetResponseStream(),[Text.Encoding]::UTF8)
        try {
            $buf=New-Object char[] 4096
            $n=$sr.ReadBlock($buf,0,$buf.Length)
            return [string]::new($buf,0,$n)
        } finally { $sr.Dispose() }
    } catch {
        if ($_.Exception.GetBaseException() -is [Net.Sockets.SocketException] -and
            $_.Exception.GetBaseException().SocketErrorCode -eq 'ConnectionRefused') { return '' }
        return 'busy'
    } finally { if ($resp) { $resp.Close() } }
}

function Get-YmccOwner {
    # Check the original page title, not /api/status (which samples hardware in 1.x).
    $old=Get-LocalReply $script:PreviousPort ''
    if ($old -match '<title>YMCC 有米控制中心') { return 'legacy' }
    if ($old -match '<title>YMCC · 切换版本') {
        try {
            $j=(Get-LocalReply $script:YmccPort 'api/instance') | ConvertFrom-Json
            if ($j.app -ceq 'YMCC' -and $j.role -ceq 'control' -and $j.version -ceq $script:YmccVersion -and
                $j.copy -ceq $script:YmccCopy -and $j.instance -cmatch '^[a-f0-9]{32}$' -and [IO.File]::Exists($script:InstanceFile) -and
                [IO.File]::ReadAllText($script:InstanceFile) -ceq $j.instance) { return 'self' }
        } catch {}
        return 'other-copy'
    }
    if ($old -or (Get-LocalReply $script:YmccPort 'api/instance')) { return 'busy' }
    return 'free'
}

function Show-YmccOwner([string]$owner) {
    if ($owner -eq 'self') {
        if (!$NoBrowser -and !$CheckOnly -and !$TrayOnly) { Start-Process $url }
        return
    }
    if ($owner -eq 'legacy') {
        if ($DesktopLaunch -and !$NoBrowser -and !$CheckOnly) {
            Add-Type -AssemblyName System.Windows.Forms
            $message="1.x 正在运行。先看看 2.0 的温度栏和风扇面板吗？`n`n预览使用示例读数，不会接管灯光。要正式切换，请在 1.x 点「一键退出」，再打开 2.0。"
            if ([Windows.Forms.MessageBox]::Show($message,'YMCC 2.0 测试版','YesNo','Information') -eq 'Yes') {
                $preview=[uri]::new((Join-Path $here 'studio_ui.html')).AbsoluteUri
                Start-Process ($preview+'#thermals')
            }
        } else {
            Show-YmccMessage 'YMCC 1.x 正在运行，灯光保持不变。要试用 2.0，请先在原版页面点击「一键退出」，再双击「YMCC 2.0 测试版」。'
        }
    } elseif ($owner -eq 'other-copy') {
        Show-YmccMessage '另一个 YMCC 测试副本正在运行。请先从原副本的托盘菜单一键退出。'
    } else {
        Show-YmccMessage '本机服务正在启动或端口被占用。没有接管设备，请稍后再试。'
    }
}

# The winning process binds the HTTP prefixes before loading devices and writing
# its instance file. Wait for its identity, never start another writer while busy.
function Wait-YmccOwner([string]$current) {
    $watch=[Diagnostics.Stopwatch]::StartNew()
    while($current -in 'busy','other-copy' -and $watch.ElapsedMilliseconds -lt 5200){
        Start-Sleep -Milliseconds 200
        $next=Get-YmccOwner
        if($next -eq 'free'){return 'busy'}
        $current=$next
    }
    return $current
}
$owner=Get-YmccOwner
if ($CheckOnly) { Write-Output $owner; exit 0 }
$owner=Wait-YmccOwner $owner
if ($owner -ne 'free') {
    Show-YmccOwner $owner
    if ($owner -eq 'self') { exit 0 }
    exit 3
}
if (!(Test-Path -LiteralPath $studio -PathType Leaf)) {
    Show-YmccMessage '缺少程序文件。请完整解压 YMCC 2.0 测试版。'
    exit 1
}
# Run in a child script scope, without a second resident PowerShell process.
$launch=@{Port=$script:YmccPort; NoBrowser=$NoBrowser; Tray=(!$NoBrowser); Adapter=$Adapter; MaxMinutes=$MaxMinutes; TrayOnly=$TrayOnly}
$code=1
try {
    & $studio @launch
    $code=$LASTEXITCODE
} catch { Show-YmccMessage "启动失败。$($_.Exception.Message)"; exit 1 }
if ($code -eq 0) { exit 0 }
if ($code -eq 3) {
    $owner=Wait-YmccOwner (Get-YmccOwner)
    Show-YmccOwner $owner
    if ($owner -eq 'self') { exit 0 }
} else { Show-YmccMessage 'YMCC 2.0 未能启动。请检查 app 目录的 studio.log 和程序文件是否齐全。' }
exit $code
