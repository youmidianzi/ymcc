# Only the 2.x service hosts controls. Keep the old URL reserved until all writers stop.
$script:YmccVersion = '2.0.0-alpha.1'
$script:YmccPort = 18752
$script:PreviousPort = 18751
$script:InstanceFile = Join-Path $PSScriptRoot 'studio.instance'
$script:InstanceId = [guid]::NewGuid().ToString('N')
# A directory copied while running may contain the other service's live instance file.
$hash = [Security.Cryptography.SHA256]::Create()
try {
    $folder = [IO.Path]::GetFullPath($PSScriptRoot).ToUpperInvariant()
    $script:YmccCopy = [Convert]::ToBase64String($hash.ComputeHash([Text.Encoding]::UTF8.GetBytes($folder)))
} finally { $hash.Dispose() }

function Open-YmccListener([int]$ListenPort) {
    if ($ListenPort -eq $script:PreviousPort) { throw '控制端口不能使用旧版端口。' }
    $server = New-Object Net.HttpListener
    try {
        # Acquire both URL prefixes before device discovery or configuration IO.
        # A failed registration must release *both* prefixes, including a partial start.
        $server.Prefixes.Add("http://127.0.0.1:$($script:PreviousPort)/")
        $server.Prefixes.Add("http://127.0.0.1:$ListenPort/")
        $server.Start()
        return $server
    } catch {
        $server.Close()
        throw
    }
}

function Send-PreviousPage($ctx) {
    # 1.x recognises app=YMCC and opens its own URL. Never redirect that URL to live controls.
    $req = $ctx.Request
    $path = $req.Url.AbsolutePath
    if ($req.HttpMethod -eq 'GET' -and $path -eq '/api/status' -and !$req.Headers['Sec-Fetch-Site'] -and !$req.Headers['Referer']) {
        Send-Json $ctx @{ok=$true; app='YMCC'; version=$script:YmccVersion; role='switch-only'; mode='idle'}
    } elseif ($req.HttpMethod -eq 'GET' -and $path -eq '/') {
        $notice = @"
<!doctype html><html lang="zh-CN"><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>YMCC · 切换版本</title><style>body{margin:15vh auto;padding:24px;max-width:550px;background:#09142a;color:#ddeefe;font:16px/1.8 'Segoe UI','Microsoft YaHei',sans-serif}b{color:#69eee0;letter-spacing:2px}h1{font-size:24px}p{color:#adc5dc}a{color:#69eee0}</style>
<b>YMCC　2.0 测试版</b><h1>当前由 2.0 测试版控制灯光</h1><p>1.x 尚未启动。若要切回 1.x，请先在 2.0 托盘菜单或控制页选择「一键退出」，再双击原版快捷方式。只关闭网页会保留后台联动。</p>
<a href="http://127.0.0.1:$Port/" rel="noreferrer">打开 2.0 控制页</a></html>
"@
        Send-Response $ctx 200 $notice 'text/html; charset=utf-8'
    } else {
        Send-Json $ctx @{ok=$false;error='当前正在运行 YMCC 2.0，请关闭旧页面。'} 409
    }
}

function Test-YmccRequest($ctx) {
    $req = $ctx.Request
    if ($req.LocalEndPoint.Port -eq $script:PreviousPort) { Send-PreviousPage $ctx; return $false }
    if ($req.LocalEndPoint.Port -ne $Port) { Send-Json $ctx @{ok=$false;error='端口不匹配'} 403; return $false }
    $denied = Test-VoiceLocalRequest $req
    if ($denied) { Send-Json $ctx @{ok=$false;error=$denied} 403; return $false }
    if ($req.Url.AbsolutePath -eq '/api/instance' -and $req.HttpMethod -eq 'GET') {
        Send-Json $ctx @{ok=$true;app='YMCC';version=$script:YmccVersion;instance=$script:InstanceId;role='control';pid=$PID;copy=$script:YmccCopy}
        return $false
    }
    # The session id prevents stale tabs (including pagehide callbacks) from sending commands
    # after restart. Existing local scripts without browser headers still work.
    $tag = $req.Headers['X-YMCC-Instance']
    $browser = $req.Headers['Sec-Fetch-Site'] -or $req.Headers['Referer'] -or $req.Headers['Origin']
    if ($req.Url.AbsolutePath.StartsWith('/api/',[StringComparison]::OrdinalIgnoreCase) -and
        ($null -ne $tag -or ($browser -and $req.HttpMethod -ne 'GET')) -and $tag -cne $script:InstanceId) {
        $ctx.Response.Headers['X-YMCC-Stale']='1'
        Send-Json $ctx @{ok=$false;error='当前页面已过期，请刷新后重试。';stale=$true} 409
        return $false
    }
    return $true
}

function Import-YmccPresets($target,[string]$sourceFile) {
    # A fresh config keeps its own defaults, rules, bindings and permissions.
    $added = 0
    if (!$sourceFile) { return 0 }
    if ($sourceFile -notmatch '^[A-Za-z]:[\\/]' -or [IO.Path]::GetFileName($sourceFile) -ne 'custom_config.json') {
        throw '来源必须是本机 1.x 的 custom_config.json'
    }
    if ((Get-Item -LiteralPath $sourceFile).Length -gt 2MB) { throw '旧版预设文件过大' }
    $old = [IO.File]::ReadAllText($sourceFile,[Text.Encoding]::UTF8) | ConvertFrom-Json
    if ($old.version -ne 1) { throw '旧版配置格式不匹配' }
    foreach ($category in 'presets','keyboard_presets') {
        if (!$old.$category) { continue }
        if (!$target.$category) { $target | Add-Member -NotePropertyName $category -NotePropertyValue ([pscustomobject]@{}) -Force }
        foreach ($item in $old.$category.PSObject.Properties) {
            if ($item.Value.builtin -or $item.Name -notmatch '^[^<>\x00-\x1f]{1,100}$' -or
                $item.Name -in '__proto__','constructor','prototype' -or $target.$category.PSObject.Properties[$item.Name]) { continue }
            $entry = [ordered]@{}
            $issues = New-Object Collections.ArrayList
            try {
                if ($category -eq 'presets') { $fields=@('zones') }
                else {
                    $fields=@('keys')
                    if ($item.Value.chassis) { $fields+='chassis' }
                }
                foreach ($field in $fields) {
                    $map = $item.Value.$field
                    if ($map -isnot [pscustomobject] -or !@($map.PSObject.Properties).Count) { throw '无有效配色' }
                    $colors = [ordered]@{}
                    foreach ($pair in $map.PSObject.Properties) {
                        if ($pair.Value -isnot [string] -or $pair.Value -notmatch '^#[0-9A-Fa-f]{6}$') { throw '颜色不兼容' }
                        $colors[$pair.Name] = $pair.Value
                    }
                    $entry[$field] = [pscustomobject]$colors
                    if ($field -eq 'keys') { Test-KeyMap $entry[$field] '旧版单键' $issues }
                    else { Test-ZoneMap $entry[$field] '旧版分区' $issues }
                }
                if ($issues.Count) { continue }
                $target.$category | Add-Member -NotePropertyName $item.Name -NotePropertyValue ([pscustomobject]$entry)
                $added++
            } catch { continue }
        }
    }
    return $added
}
