# Desktop view of the existing bridge. Drafts never submit commands.
$profileNames=@{150='安静';151='平衡';152='平衡性能';153='高性能';160='平衡';161='平衡性能';162='凉爽';163='安静';164='性能';165='低功耗';171='G 模式'}
$monitor=@{next=0;request=$null;last=0;pendingUntil=0}
function Test-DesktopPoint($c){
    return ($c.canOffset -and !$c.trial -and !$c.readOnly -and $null -ne $c.offset -and
        $c.max -ge 85 -and $c.cpuLimit -in 100,105 -and $c.max -le $c.cpuLimit -and $c.range -in (1..30) -and
        ($c.max-$c.range) -ge 60 -and $c.offset -ge 0 -and $c.offset -le $c.range)
}
function Show-DesktopComparison {
    $c=$consoleState.current
    if((!$consoleState.wide -and !$deck.SharedPair) -or $consoleState.filling){return}
    $id=[int]$c.mode
    $plan=$factory.SelectedIndex -gt 0
    if($plan){$id=$consoleState.factoryIds[$factory.SelectedIndex-1]}
    $ok=($c.balanced -in 151,160 -and $c.balanced -in $c.modes -and ($id -eq 171 -or $id -in $c.modes))
    $delta=$null
    if(!$plan -and ($c.manual -or ($consoleState.draft -join ',') -ne ($c.boost -join ',')) -and !$c.monitor){
        $ok=($c.baseline.Count -gt 0 -and $c.baseline.Count -eq $consoleState.draft.Count -and $c.balanced -in 151,160 -and $c.balanced -in $c.modes)
        if($ok){
            $delta=[int[]]@(for($i=0;$i -lt $c.baseline.Count;$i++){
                if($null -eq $c.baseline[$i] -or $null -eq $c.boost[$i]){$ok=$false}
                $consoleState.draft[$i]-$c.baseline[$i]
            })
        }
    }
    if($deck.SharedPair -and !$consoleState.wide){
        $trends.Compare($id,[bool]$ok,$delta,[string[]]@('shared','shared'))
        $deck.Invalidate([Drawing.Rectangle]::new([int](333*$zoom),[int](310*$zoom),[int](339*$zoom),[int](242*$zoom)))
    }else{$trends.Compare($id,[bool]$ok,$delta,[string[]]@($c.roles))}
}
function Reset-DesktopPerformance($c){
    $consoleState.filling=$true
    $consoleState.wide=($c.state -eq 'ready' -and !$c.trial -and ($c.canProfile -or $c.canGame -or $c.canOffset -or $c.monitor -or $c.rpm.Count -eq 4))
    $feedback.Visible=$false
    $trends.MonitorOnly=[bool]$c.monitor
    $trends.Visible=$consoleState.wide
    $period.Visible=$consoleState.wide
    $consoleState.grid=($c.monitor -and $c.rpm.Count -eq 4)
    $channels.Visible=$consoleState.grid
    $legend.Visible=$consoleState.grid
    $trends.Invalidate()
    $enable=$consoleState.wide -and !$c.readOnly
    $consoleState.factoryIds=@($c.modes|Where-Object {$_ -in 150,151,152,153,160,161,162,163,164,165 -and $_ -ne $c.mode})
    $factory.Items.Clear()
    [void]$factory.Items.Add('选择档位')
    foreach($id in $consoleState.factoryIds){[void]$factory.Items.Add($profileNames[[int]$id])}
    $factory.SelectedIndex=0
    $factoryLabel.Visible=$factory.Visible=$setFactory.Visible=($enable -and $c.canProfile -and $consoleState.factoryIds.Count -gt 0)
    $point.Items.Clear()
    $pointLabel.Visible=$point.Visible=$setPoint.Visible=($enable -and (Test-DesktopPoint $c))
    if($enable -and (Test-DesktopPoint $c)){
        foreach($i in 0..$c.range){[void]$point.Items.Add(([string]($c.max-$i)+' °C'))}
        $point.SelectedIndex=[int]$c.offset
    }
    $consoleState.filling=$false
    Show-DesktopComparison
}
function Enable-DesktopActions {
    if($consoleState.filling){return}
    $c=$consoleState.current
    $ok=($c.state -eq 'ready' -and !$c.readOnly -and !$c.trial -and !$consoleState.pending -and !$gate.thermal.pending -and
         $watch.ElapsedMilliseconds-$gate.lastWrite -ge 1200 -and (!$gate.thermal.lastSend -or $watch.ElapsedMilliseconds-$gate.thermal.lastSend -ge 1200))
    $factory.Enabled=($ok -and $c.canProfile)
    $point.Enabled=($ok -and (Test-DesktopPoint $c))
    $setFactory.Enabled=($factory.Enabled -and $factory.SelectedIndex -gt 0)
    $setPoint.Enabled=($point.Enabled -and $point.SelectedIndex -ge 0 -and $point.SelectedIndex -ne $c.offset)
}
function Get-PerformancePlan($c,[string]$kind,[int]$value){
    if($c.state -ne 'ready' -or $c.readOnly -or $c.trial){return}
    switch($kind){
        'game' {
            if(!$c.canGame -or $value -ne [int](!$c.game)){return}
            $message=if($c.game){'关闭 G 模式，回到普通档位？'}else{'开启 G 模式？功耗和风噪可能升高。'}
        }
        'profile' {
            if(!$c.canProfile -or $value -notin $c.modes -or $value -eq $c.mode -or $value -eq 171 -or !$profileNames[$value]){return}
            $message="切换到原厂「$($profileNames[$value])」？"
        }
        'offset' {
            if(!(Test-DesktopPoint $c) -or $value -lt 0 -or $value -gt $c.range -or $value -eq $c.offset){return}
            $msg=if($value -gt $c.offset){'会更早降速，持续性能可能下降。'}else{'会更晚降速，温度可能升高。'}
            $message="将 CPU 温控点从 $($c.max-$c.offset)°C 调至 $($c.max-$value)°C？"+[Environment]::NewLine+$msg+'设置可能在重启后保留。'
        }
        default {return}
    }
    if($kind -ne 'offset'){$message+=[Environment]::NewLine+'切档将结束手动增强。关闭窗口后档位仍可能保留。'}
    return @{kind=$kind;value=$value;message=$message}
}
function Update-DesktopMonitor($s){
    if(!$s -or $s.instance -cne $thermalHub.identity -or $s.pid -ne $thermalHub.ownerId){throw '会话已变化'}
    if($thermalHub.isA51){Set-DesktopGpuWatts $s}
    $t=$s.thermal
    if($t.state -eq 'ok' -and $t.fans.Count -le 8){
        $n=$t.fans.Count
        $roles=@(for($i=0;$i -lt $n;$i++){if($t.roles -and $t.roles[$i]){$t.roles[$i]}else{'unknown'}})
        $gpu=if($t.gpu){$t.gpu}elseif(!$s.gpu.error -and $s.gpu.temp -is [ValueType]){$s.gpu.temp}
        $monitor.pendingUntil=0
        $monitor.note=$false
        Update-FanPanel @{state='ready';readOnly=$true;monitor=$true;layout="monitor-$n";rev=0;rpm=@($t.fans);roles=$roles
            cpu=$t.cpu;gpu=$gpu;mode=$t.mode;maxRpm=@();boost=@();stamp=[long]$t.at}
        if($n -eq 4){
            $vs=[int[]]@(foreach($rpm in $t.fans){if($null -eq $rpm){-1}else{[int]$rpm}})
            $channels.Observe([long]$t.at,$vs)
        }
        $monitor.last=$watch.ElapsedMilliseconds
        return
    }
    if($consoleState.current.monitor){Update-FanPanel @{state='off'}}
    if($t.state -eq 'denied'){
        $wait=$monitor.pendingUntil -gt $watch.ElapsedMilliseconds
        $readBtn.Visible=$true
        $readBtn.Enabled=!$wait
        if($wait){$status.Text='等待读取结果…'}
        elseif(!$monitor.note){$status.Text='只看温度和转速，点「授权读取」。要切换档位或调节风扇，点「授权调节」。'}
    }else{
        $readBtn.Visible=$false
        if($t.state -in 'unavailable','stale'){$status.Text='暂无新的传感器读数，请检查电脑状态。'}
    }
}
function Poll-DesktopMonitor {
    if(!$thermalHub.studio){return}
    $now=$watch.ElapsedMilliseconds
    if($consoleState.current.monitor -and $now-$monitor.last -gt 8000){
        Update-FanPanel @{state='off'}
        $status.Text='读数已过期，正在等待本机更新。'
    }
    if($monitor.request){
        if(!$monitor.request.IsCompleted){return}
        $request=$monitor.request;$monitor.request=$null
        if($now-$monitor.started -gt 8000){return}
        try{Update-DesktopMonitor ($request.GetAwaiter().GetResult()|ConvertFrom-Json)}
        catch{$status.Text='暂时无法同步首页读数。请确认 YMCC 正在运行。'}
    }
    if($now -ge $monitor.next){
        $monitor.next=$now+2500;$monitor.started=$now
        $monitor.request=$thermalHub.studio.GetStringAsync('status')
    }
}


# Keep the last manual submission in this window. The optional diagnostic view is
# session-local, read-only to the observer, and contains no controller identifiers.
function Update-FanReceipt($c,[string]$result=''){
    $r=$consoleState.feedback
    if(!$r){return}
    if($result){$r.result=$result}
    $age=$watch.ElapsedMilliseconds-$r.started
    $ready=$c.state -eq 'ready'
    if($ready -and ($result -or ($age -lt 24000 -and $r.last -ne $c.stamp))){
        $r.last=$c.stamp
        $r.rpmAvailable=[bool]$c.rpmCheck
        $r.rpmGuard=[string]$c.rpmCheck.guard
        $r.reads+=,@{ms=$age;mode=$c.mode;manual=[bool]$c.manual;levels=@($c.boost);rpm=@($c.rpm);guard=$c.fanGuard}
        if($r.reads.Count -gt 13){$r.reads=@($r.reads|Select-Object -Last 13)}
    }elseif(!$result){return}
    $active=($ready -and $c.manual -and ($c.boost -join ',') -ceq $r.request)
    if($r.viaRpm){$active=($ready -and $c.rpmCheck.active -and ($c.rpmCheck.targets -join ',') -ceq $r.request)}
    $msg=switch($r.result){
        'confirm' {'等待确认'}
        'cancel' {'已取消，未发送'}
        'sent' {if($r.viaRpm){'正在测量转速…'}else{'正在核对增强量…'}}
        'rpmNoRise' {'未确认每路持续提速'}
        'rpmUnstable' {'基准转速波动，未调节'}
        'rpmStopped' {'已停止实测增强'}
        'ok' {if($active -and $r.viaRpm){'已验证提速  ·  目标 '+$r.request+' (%)'}elseif($active){'增强量已读回'}elseif($c.manual){'增强量已变化'}else{'已退出手动增强'}}
        'changed' {'档位已变，请重新选择'}
        'fanMode' {'未能进入手动档'}
        'fanReadback' {
            $actual=if($r.checks.Count){$r.checks[-1].levels}
            if($actual){"目标 $($r.request)  ·  回读 $actual  (%)"}else{'增强量回读不完整'}
        }
        'fanGuard' {'温度保护已接管'}
        'restore' {'请立即检查 AWCC'}
        'invalid' {'当前状态不支持'}
        'local' {'未提交，请重新选择'}
        'timeout' {'回读超时，请检查档位'}
        default {'固件未确认'}
    }
    if($r.result -eq 'ok' -and !$active -and $ready -and !$c.manual -and !$r.viaRpm){
        $status.Text='增强未保持，当前已退出手动调节。请检查原厂档位、温度和其他控制软件。'
    }
    if($ready -and $consoleState.wide -and !$c.monitor){
        $feedback.Visible=$true
        $feedback.ForeColor=if($active){$mint}elseif($r.result -in 'confirm','sent','cancel'){$muted}else{[Drawing.Color]::FromArgb(255,193,132)}
        $before=$r.before -join ' / '
        if($r.viaRpm -and $r.checks.Count -and $r.checks[0].base){$before=$r.checks[0].base -join ' / '}
        $during=($r.result -in 'fanReadback','rpmNoRise' -and $r.checks.Count -and $r.checks[-1].rpm.Count -eq $r.before.Count)
        $now=if($during){$r.checks[-1].rpm -join ' / '}else{$c.rpm -join ' / '}
        $when=if($during){'回退前'}else{'实测值'}
        $feedback.Text=$msg+[Environment]::NewLine+"调节前   $before"+[Environment]::NewLine+"$when   $now   RPM"
    }else{$feedback.Visible=$false}
    if($thermalHub.receiptView){
        try{
            $view=$thermalHub.receiptView
            $bytes=[Text.Encoding]::UTF8.GetBytes(($r|ConvertTo-Json -Depth 6 -Compress))
            if($bytes.Length -le 8180){
                $view.Write(0,[long]0)
                $view.WriteArray(12,$bytes,0,$bytes.Length)
                $view.Write(8,[int]$bytes.Length)
                $view.Write(0,[long][datetime]::UtcNow.Ticks)
            }
        }catch{}
    }
}
function Update-FanDiagnosticState($c){
    if(!$thermalHub.receiptView -or $consoleState.feedback){return}
    $consoleState.feedback=@{started=$watch.ElapsedMilliseconds;reads=@();result='ready';before=@($c.rpm);request=''}
    Update-FanReceipt $c 'ready'
    $consoleState.feedback=$null;$feedback.Visible=$false
}
$feedback=New-FanWidget Label 704 633 367 70 '' 13 $mint $baseColor
$feedback.Visible=$false
$readBtn=New-FanWidget Button 402 18 133 41 '授权读取' 14 $mint $baseColor $true
$readBtn.Visible=$false
$readBtn.Add_Click({
    if($CheckOnly -or $gate.thermal -or !$thermalHub.studio -or !$readBtn.Enabled){return}
    $readBtn.Enabled=$false
    try{
        $dir=Split-Path $PSScriptRoot
        if(!('YmccTray' -as [type])){Add-Type -Path (Join-Path $dir 'YMCC-Tray.cs') -ReferencedAssemblies System.Windows.Forms,System.Drawing}
        $proc=[YmccTray]::StartSensorReader((Join-Path $dir 'YMCC.ico'),$thermalHub.identity,$thermalHub.ownerId)
        if($proc){$proc.Dispose()}
        $monitor.note=$false;$monitor.pendingUntil=$watch.ElapsedMilliseconds+10000
        $monitor.next=0;$status.Text='等待读取结果…'
    }catch{
        $monitor.note=$true;$readBtn.Enabled=$true
        $status.Text='未完成只读授权。可以重试，灯效和转速不受影响。'
    }
})
$trends=[Ymcc.Cooling.Trends]::new()
$trends.SetBounds(702,18,368,480);$deck.Controls.Add($trends)
$period=New-FanWidget Button 248 9 100 32 '近 1 分钟' 12 $azure $baseColor
$trends.Controls.Add($period)
$period.AccessibleName='切换最近 1 分钟或 5 分钟'
$channels=[Ymcc.Cooling.ChannelGrid]::new()
$channels.SetBounds(26,356,655,189);$deck.Controls.Add($channels)
$legend=New-FanWidget Label 440 311 238 35 '实时转速   /   近 1 分钟' 12 $muted $baseColor
$legend.TextAlign='MiddleRight'
$period.Add_Click({$trends.ToggleSpan();$period.Text="近 $($trends.Minutes) 分钟"})
$factoryLabel=New-FanWidget Label 704 522 100 37 '原厂性能档' 14 $ice $baseColor $true
$factory=New-FanWidget ComboBox 807 522 146 37 '' 14 $ice $surface
$factory.AccessibleName='预览原厂性能档'
$setFactory=New-FanWidget Button 964 520 106 39 '切换档位' 13 $mint $baseColor
$pointLabel=New-FanWidget Label 704 582 104 37 'CPU 温控点' 14 $ice $baseColor $true
$point=New-FanWidget ComboBox 807 582 146 37 '' 14 $ice $surface
$point.AccessibleName='CPU 温控点'
$setPoint=New-FanWidget Button 964 580 106 39 '应用温控' 13 $mint $baseColor
$factory.Add_SelectedIndexChanged({Enable-DesktopActions;Show-DesktopComparison})
$point.Add_SelectedIndexChanged({Enable-DesktopActions})
$setPoint.Add_Click({Submit-FanPanel $false -Performance offset -Target $point.SelectedIndex})
$setFactory.Add_Click({
    if($factory.SelectedIndex -gt 0){Submit-FanPanel $false -Performance profile -Target $consoleState.factoryIds[$factory.SelectedIndex-1]}
})
