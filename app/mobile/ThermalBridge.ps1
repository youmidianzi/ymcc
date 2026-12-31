# Desktop side of a strictly numeric, one-command mailbox. The independent
# worker cannot receive paths, scripts, WMI method names or hardware IDs.
# Both native windows use the same UI thread. The gate remains private to
# each window; only an explicit phone grant can attach a paired phone.
function Update-ThermalPulse($t) {
    $now=[datetime]::UtcNow.Ticks
    if($t.shared){
        $index=if($gate.localPanel){4072}else{4064}
        $prev=$t.view.ReadInt64($index)
        if($prev -le 0 -or $now -lt $prev -or $now-$prev -ge 20*[timespan]::TicksPerSecond){
            $t.view.Write(($index+16),[long]$now)
        }
        $t.view.Write($index,[long]$now)
    }
    $t.view.Write(0,[long]$now)
}
function Join-ThermalBridge($t,[switch]$LocalPanel){
    if(!$t -or $gate.thermal -or $gate.closing -or (!$LocalPanel -and !$gate.token)){throw 'Not connected'}
    if($t.shared){
        $side=if($LocalPanel){'panel'}else{'phone'}
        if($t[$side]){throw 'Already attached'}
        $t[$side]=$true
    }
    $gate.localPanel=[bool]$LocalPanel
    $gate.thermal=$t
    Update-ThermalPulse $t
}
function Start-ThermalBridge([switch]$LocalPanel) {
    if(!$gate -or (!$LocalPanel -and !$gate.token) -or $gate.closing -or $gate.thermal){throw 'Not connected'}
    if($thermalHub.thermal){
        Join-ThermalBridge $thermalHub.thermal -LocalPanel:$LocalPanel
        return
    }
    $key=[guid]::NewGuid().ToString('N')
    $memory=[IO.MemoryMappedFiles.MemoryMappedFile]::CreateNew("Local\YMCC-Cooling-$key",4096)
    $slot=$memory.CreateViewAccessor(0,4096)
    try{
        $path=Join-Path $PSScriptRoot 'ThermalWorker.ps1'
        $slot.Write(0,[long][datetime]::UtcNow.Ticks)
        $p=Start-Process -FilePath "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe" -Verb RunAs -WindowStyle Hidden -PassThru -ArgumentList @('-NoProfile','-NonInteractive','-File',('"'+$path+'"'),'-Channel',$key,'-Owner',$PID)
        $slot.Write(0,[long][datetime]::UtcNow.Ticks)
        $t=@{view=$slot;map=$memory;proc=$p;sequence=0;shared=($null -ne $thermalHub)}
        Join-ThermalBridge $t -LocalPanel:$LocalPanel
        if($t.shared){$thermalHub.thermal=$t}
    }catch{$slot.Dispose();$memory.Dispose();throw}
}
function Test-YmccA15Session($t){
    if(!$t -or !$t.shared -or $t.proc.HasExited){return $false}
    try{$c=(Read-BridgeReply $t).info}catch{return $false}
    return ($c.state -eq 'ready' -and $c.layout -ceq 'ALIENWARE15DA15260/50.51/cpu.gpu' -and
        !$c.readOnly -and !$c.trial.fault -and ($c.trial.game -or $c.trial.fans))
}
function Stop-ThermalBridge {
    $t=$gate.thermal
    if(!$t){return}
    $gate.a15Access=$false
    if($t.shared){
        if($gate.localPanel){$t.panel=$false;$t.view.Write(4072,[long]-1)}
        else{$t.phone=$false;$t.view.Write(4064,[long]-1)}
        $gate.thermal=$null
        if($t.panel -or $t.phone){return}
        $thermalHub.thermal=$null
        if($thermalHub.telemetry){$thermalHub.telemetry.Write(8,[long]0)}
    }
    $t.view.Write(0,[long]-1)
    $t.view.Dispose();$t.map.Dispose()
    if($t.proc){$t.proc.Dispose()}
    $gate.thermal=$null
}
function Read-BridgeReply($t) {
    if(!$t){return $null}
    $view=$t.view
    $stamp=$view.ReadInt64(48)
    $age=[datetime]::UtcNow.Ticks-$stamp
    if($stamp -le 0 -or $age -lt 0 -or $age -gt 9*[timespan]::TicksPerSecond){return $null}
    $len=$view.ReadInt32(56)
    if($len -le 0 -or $len -gt 3936){return $null}
    $bytes=New-Object byte[] $len
    if($view.ReadArray(64,$bytes,0,$len) -ne $len -or $stamp -ne $view.ReadInt64(48)){return $null}
    $reply=[Text.Encoding]::UTF8.GetString($bytes)|ConvertFrom-Json -ErrorAction Stop
    $reply | Add-Member NoteProperty sampledAt $stamp
    # A different view may submit next before the first view polls its receipt.
    if($t.pending -and $reply.ack -eq $t.pending.sequence){
        $t.pending.receipt=$reply
        $t.pending=$null
    }
    return $reply
}
function Add-ThermalSnapshot($snap) {
    $t=$gate.thermal
    if(!$t){$snap.cooling=@{state='locked'};return}
    if($t.proc -and $t.proc.HasExited){$snap.cooling=@{state='ended'};return}
    Update-ThermalPulse $t
    $data=Read-BridgeReply $t
    if(!$data){$snap.cooling=@{state='loading'};return}
    $ctrl=$data.info
    $snap.cooling=$ctrl
    if($ctrl.state -eq 'ready'){
        $snap.rpm=@($ctrl.rpm)
        if($null -ne $ctrl.cpu){$snap.cpu=$ctrl.cpu}
        if($null -ne $ctrl.gpu){$snap.gpu=$ctrl.gpu}
        if($null -ne $snap.cpu -or @($snap.rpm|Where-Object {$null -ne $_}).Count){$snap.sensor='ok'}
    }
}
function Start-ThermalRequest($c) {
    $t=$gate.thermal
    if(!$t -or ($t.proc -and $t.proc.HasExited)){throw 'locked'}
    $req=$c.action
    $kinds=@{profile=1;game=2;boost=3;auto=4;offset=5;fans=6;balance=7}
    if($gate.localPanel){$kinds.checkG=8;$kinds.checkFans=9;$kinds.rpmFans=10;$kinds.curve=11;$kinds.twin=12}
    elseif($t.shared -and $t.phone -and $gate.token -and !$gate.closing){$kinds.verifyFans=13}
    $props=@($req.PSObject.Properties.Name)
    if($props.Count -ne 4 -or @($props|Where-Object {$_ -cnotin 'kind','value','slot','rev'}).Count -or
        $req.kind -isnot [string] -or $req.kind -cnotin $kinds.Keys){throw 'invalid'}
    $fields=@('slot','rev')
    if($req.kind -notin 'fans','rpmFans','verifyFans','curve','twin'){$fields+='value'}
    foreach($k in $fields){
        if(($req.$k -isnot [int] -and $req.$k -isnot [long]) -or $req.$k -lt 0 -or $req.$k -gt 2147483647){throw 'integer'}
    }
    $latest=Read-BridgeReply $t
    $ctrl=$latest.info
    if(!$latest -or $latest.ack -ne $t.sequence -or $ctrl.state -ne 'ready' -or $ctrl.rev -ne $req.rev){throw 'changed'}
    # Never retry a strict percentage write as a tachometer test.
    if(!$gate.localPanel -and $ctrl.rpmCheck -and $req.kind -in 'fans','boost'){throw 'refreshFanUI'}
    if($req.kind -in 'checkG','checkFans' -and (!$gate.localPanel -or !$ctrl.trial.ready -or $req.value -ne 0)){throw 'check'}
    if($req.kind -ne 'boost' -and $req.slot -ne 0){throw 'slot'}
    $value=$req.value
    switch($req.kind){
        'twin' {
            if(!$gate.localPanel -or !$ctrl.trial.fans -or !$ctrl.trial.ready -or !$ctrl.canBoost -or
               $ctrl.layout -cne 'ALIENWARE15DA15260/50.51/cpu.gpu' -or $value -isnot [string] -or
               $value -cnotmatch '\A(?:100|[4-9][0-9]|3[5-9])(?:,(?:100|[4-9][0-9]|3[5-9])){9}\z'){throw 'twin'}
            $levels=[byte[]]($value.Split(','));$value=10
        }
        'curve' {
            if(!$gate.localPanel -or !$t.shared -or !$ctrl.rpmCheck.ready -or !$ctrl.canBoost -or
               $value -isnot [string] -or $value -cnotmatch '\A(?:100|[4-9][0-9]|3[5-9])(?:,(?:100|[4-9][0-9]|3[5-9])){19}\z'){throw 'curve'}
            $levels=[byte[]]($value.Split(','))
            $value=20
        }
        {$_ -in 'fans','rpmFans','verifyFans'} {
            if($req.kind -eq 'verifyFans' -and ($gate.localPanel -or !$ctrl.rpmCheck.ready -or $ctrl.rpmCheck.active -or
               $ctrl.manual -or $ctrl.readOnly -or $ctrl.game -or $ctrl.mode -ne 160 -or $ctrl.balanced -ne 160 -or
               $ctrl.rpm.Count -ne 4 -or ($ctrl.roles -join ',') -cne 'cpu,cpu,gpu,gpu' -or
               $ctrl.layout -cnotlike 'ALIENWARE16AREA51AA16250/*' -or $value -eq '0,0,0,0')){throw 'unavailable'}
            if($req.kind -eq 'rpmFans' -and (!$gate.localPanel -or !$t.shared -or !$ctrl.rpmCheck.ready)){throw 'unavailable'}
            if(!$ctrl.canBoost -or $value -isnot [string] -or $value -cnotmatch '\A(?:100|[1-9]?[0-9])(?:,(?:100|[1-9]?[0-9])){0,7}\z'){throw 'levels'}
            $levels=[byte[]]($value.Split(','))
            if($levels.Count -ne $ctrl.rpm.Count){throw 'layout'}
            $value=$levels.Count
        }
        'balance' {if(!$ctrl.canBalance -or $req.value -ne 0){throw 'balance'}}
        'game' {if(!$ctrl.canGame -or $req.value -notin 0,1){throw 'game'}}
        'profile' {if(!$ctrl.canProfile -or $req.value -notin $ctrl.modes){throw 'mode'}}
        'boost' {if(!$ctrl.canBoost -or $req.slot -gt $ctrl.rpm.Count -or $req.value -gt 100){throw 'fan'}}
        'auto' {if(!$ctrl.manual -or $req.value -ne 0){throw 'auto'}}
        'offset' {if(!$ctrl.canOffset -or $ctrl.cpuLimit -notin 100,105 -or $ctrl.max -gt $ctrl.cpuLimit -or $null -eq $ctrl.offset -or $req.value -gt $ctrl.range){throw 'tcc'}}
    }
    if($t.shared -and $t.lastSend -and ($watch.ElapsedMilliseconds-$t.lastSend -lt 1150)){throw 'cooldown'}
    $t.sequence++
    $v=$t.view
    Update-ThermalPulse $t
    $now=[datetime]::UtcNow.Ticks
    $side=if(!$t.shared){0}elseif($gate.localPanel){2}else{1}
    $v.Write(28,[int]$side)
    $v.Write(12,[int]$kinds[$req.kind]);$v.Write(16,[int]$value)
    $v.Write(20,[int]$req.slot);$v.Write(24,[int]$req.rev)
    if($req.kind -in 'fans','rpmFans','verifyFans'){$v.WriteArray(40,$levels,0,$levels.Count)}
    # A fixed 20-byte draft is outside the worker's bounded reply.
    if($req.kind -eq 'curve'){$v.WriteArray(4000,$levels,0,20)}
    if($req.kind -eq 'twin'){$v.WriteArray(4000,$levels,0,10)}
    $v.Write(32,[long]$now)
    $c.sequence=$t.sequence;$c.phase='thermal'
    $t.pending=$c
    $t.lastSend=$watch.ElapsedMilliseconds
    $v.Write(8,[int]$t.sequence)
    $gate.lastWrite=$watch.ElapsedMilliseconds
    $c.until=$gate.lastWrite+13500
}
function Complete-ThermalRequest($c) {
    $t=$gate.thermal
    if(!$t -or ($t.proc -and $t.proc.HasExited)){Send-MobileReply $c 409 '电脑已关闭性能控制';return}
    $data=if($c.receipt){$c.receipt}else{Read-BridgeReply $t}
    if(!$data -or $data.ack -ne $c.sequence){return}
    if($data.result -eq 'ok'){
        if($c.action.kind -eq 'verifyFans' -and (!$data.info.rpmCheck.active -or !$data.info.manual -or
           $data.info.manualSide -ne 1 -or ($data.info.rpmCheck.targets -join ',') -cne $c.action.value)){
            Send-MobileReply $c 409 '未确认本次提速，请核对当前档位和实际转速。不会重发。';return
        }
        Send-MobileReply $c 200 @{ok=$true};return
    }
    $why=switch($data.result){
        'fanMode' {'未确认进入手动散热，未下发增强量。请检查原厂档位。'}
        'fanReadback' {'风扇增强量回读不一致，已停止调节。请核对当前档位。'}
        'rpmNoRise' {'未确认所选风扇持续提速，已停止调节。请核对原厂平衡档。'}
        'rpmUnstable' {'原转速波动较大，本次未调节。等转速稳定后再试。'}
        'rpmStopped' {'已停止实测增强，请核对电脑档位和风扇转速。'}
        'fanGuard' {'温度异常或读数丢失，已停止调节。请核对当前档位。'}
        'restore' {'无法确认恢复自动散热，请立即在电脑上检查风扇和性能档位'}
        'changed' {'电脑状态已变化，请刷新后重新选择'}
        'invalid' {'当前机型或档位不支持此项'}
        default {'固件未确认，请核对电脑设置。指令不会重发'}
    }
    Send-MobileReply $c 409 $why
}
