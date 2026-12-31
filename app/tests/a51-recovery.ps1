# Windows PowerShell, offline. Use the real worker loop with the existing fake
# board, a private mutex, and a disposable UI owner. No UAC or real sensors.
param([ValidateRange(1,3600)][int]$Seconds=5,[switch]$Curve,[switch]$Phone,
      [ValidateSet('owner','hot','gpuHot','unplug','sensor','stale','takeover','drop','stuck','cooldown','stop')][string]$Scenario='owner')
$ErrorActionPreference='Stop'
$mobile=Join-Path $PSScriptRoot '..\mobile'
. (Join-Path $mobile 'ThermalBridge.ps1')
$watch=[Diagnostics.Stopwatch]::StartNew()
$gate=@{localPanel=$true;lastWrite=-5000}
$key=[guid]::NewGuid().ToString('N')
$map=[IO.MemoryMappedFiles.MemoryMappedFile]::CreateNew("Local\YMCC-Cooling-$key",4096)
$view=$map.CreateViewAccessor(0,4096)
$t=$gate.thermal=@{map=$map;view=$view;sequence=0;shared=$true;panel=$true}
if($Phone){
    if($Curve){throw 'phone cannot start a curve'}
    $gate.localPanel=$false;$gate.token='mock';$t.phone=$true;$t.panel=$false
}
$record=[hashtable]::Synchronized(@{curve=[bool]$Curve})
$run=[PowerShell]::Create()
function Wait-RpmReply([int]$ack){
    $limit=$watch.ElapsedMilliseconds+9000
    do{
        if($job.IsCompleted){throw "worker stopped: $($run.Streams.Error)"}
        Update-ThermalPulse $t
        $r=Read-BridgeReply $t
        if($r -and $r.ack -eq $ack){return $r}
        Start-Sleep -Milliseconds 80
    }while($watch.ElapsedMilliseconds -lt $limit)
    throw "no response for $ack"
}
try{
    $info=New-Object Diagnostics.ProcessStartInfo
    $info.FileName=Join-Path $PSHOME 'powershell.exe'
    $info.Arguments='-NoProfile -NonInteractive -Command "[void][Console]::ReadLine()"'
    $info.UseShellExecute=$false;$info.CreateNoWindow=$true;$info.RedirectStandardInput=$true
    $child=[Diagnostics.Process]::Start($info)
    Update-ThermalPulse $t
    $null=$run.AddScript({
        param($dir,$key,$ownerPid,$record)
        $ErrorActionPreference='Stop'
        . (Join-Path $dir 'test-board.ps1') -Definitions
        function Get-YmccSupply {if($record.unplug){return @{ac='Offline'}};return @{ac='Online'}}
        function Get-CimInstance($ClassName,$Namespace,$Property,$OperationTimeoutSec,$ErrorAction){
            switch($ClassName){
                'Win32_ComputerSystem' {return @{Manufacturer='Alienware';Model='Alienware 16 Area-51 AA16250';PCSystemType=2}}
                'AWCCWmiMethodFunction' {return $dummy.device}
                'Win32_BaseBoard' {return @{Product='0XMYXD'}}
                'Win32_BIOS' {return @{SMBIOSBIOSVersion='2.9.0'}}
                default {throw 'unexpected CIM request'}
            }
        }
        $dummy=New-Fixture
        if(!$dummy.device.fake){throw 'missing mock'}
        $fixture.mode=160;$fixture.zeroReport=$true
        $fixture.mapped=@{50=@(1);51=@(1);52=@(6);53=@(6)}
        $fixture.tach=@(2332,2182,2226,2069)
        # In the fixed two-channel test the GPU fans are the negative control.
        $fixture.after=if($record.curve){@(3520,3420,3400,3320)}else{@(4720,4420,2226,2069)}
        $record.board=$fixture
        # test-board already loaded Board.ps1 and installed the mocks.
        $source=[IO.File]::ReadAllText((Join-Path $dir 'ThermalWorker.ps1'))
        $include='. (Join-Path $PSScriptRoot ''Board.ps1'')'
        $mutex='Local\YMCC-Thermal-Controller-v1'
        if(!$source.Contains($include) -or !$source.Contains($mutex)){throw 'review fixture isolation'}
        $source=$source.Replace($include,'').Replace($mutex,"Local\YMCC-Test-$key")
        & ([scriptblock]::Create($source)) -Channel $key -Owner $ownerPid
    }).AddArgument($mobile).AddArgument($key).AddArgument($child.Id).AddArgument($record)
    $job=$run.BeginInvoke()
    $initial=Wait-RpmReply 0
    if(!$initial.info.rpmCheck.ready -or $record.board.writes.Count){throw 'bad initial state'}
    $action=[pscustomobject]@{kind='rpmFans';value='66,65,0,0';slot=0;rev=$initial.info.rev}
    if($Phone){
        foreach($bad in 'rpmFans','curve','fans','boost','unpaired','revoked','empty','stale'){
            $probe=$action.PSObject.Copy();$probe.kind='verifyFans'
            switch($bad){
                'unpaired' {$gate.token=''}
                'revoked' {$t.phone=$false}
                'empty' {$probe.value='0,0,0,0'}
                'stale' {$probe.rev++}
                default {$probe.kind=$bad}
            }
            $refused=$false
            try{Start-ThermalRequest @{action=$probe}}catch{$refused=$true}
            if(!$refused -or $t.sequence -or $record.board.writes.Count){throw "phone guard failed $bad"}
            $gate.token='mock';$t.phone=$true
        }
        $action.kind='verifyFans'
    }
    $expected=3
    if($Curve){
        $action.kind='curve'
        $action.value='35,42,50,64,85,35,42,50,64,85,35,42,50,64,85,35,42,50,64,85'
        $expected=5
        $gate.localPanel=$false
        $refused=$false
        try{Start-ThermalRequest @{action=$action}}catch{$refused=$true}
        if(!$refused -or $t.sequence){throw 'phone curve not blocked'}
        $gate.localPanel=$true
    }
    Start-ThermalRequest @{action=$action}
    $reply=Wait-RpmReply 1
    if($Phone){
        if($reply.info.manualSide -ne 1 -or ($reply.info.boost -join ',') -ne '0,0,0,0' -or
           ($reply.info.rpmCheck.targets -join ',') -ne $action.value -or $reply.checks.Count -lt 2){throw "phone proof missing $($reply.result)"}
        $snap=@{};Add-ThermalSnapshot $snap
        if(($snap.rpm -join ',') -ne ($reply.info.rpm -join ',') -or $snap.cooling.manualSide -ne 1){throw 'inconsistent sample'}
        function Send-MobileReply($client,$status,$body){$client.httpStatus=$status}
        $request=@{action=$action;sequence=1;receipt=$reply}
        Complete-ThermalRequest $request
        if($request.httpStatus -ne 200){throw 'matching phone proof not accepted'}
        $request.action=$action.PSObject.Copy()
        $request.action.value='66,64,0,0'
        Complete-ThermalRequest $request
        if($request.httpStatus -ne 409){throw 'mismatched phone proof accepted'}
        'PASS phone RPM verification without replacing raw boost values'
    }
    $until=$watch.ElapsedMilliseconds+1000*$Seconds
    $frames=0;$stamp=0
    do{
        if($reply.result -ne 'ok' -or !$reply.info.rpmCheck.active -or $reply.info.mode -ne 0 -or
           $record.board.writes.Count -ne $expected -or $t.sequence -ne 1){throw "expected $expected writes, got $($record.board.writes.Count), mode $($reply.info.mode), result $($reply.result)"}
        if($reply.sampledAt -ne $stamp){$frames++;$stamp=$reply.sampledAt}
        Start-Sleep -Milliseconds 350
        $reply=Wait-RpmReply 1
    }while($watch.ElapsedMilliseconds -lt $until)
    if(!$reply.info.rpmCheck.active -or $record.board.writes.Count -ne $expected -or
       $frames -lt [math]::Max(1,[math]::Floor($Seconds/2))){throw 'stale telemetry or extra writes'}
    "PASS $Seconds seconds, $frames distinct samples, $expected initial writes"
    if($Curve){
        if(!$reply.info.rpmCheck.curve){throw 'missing curve'}
        $record.board.cpu=84
        $limit=$watch.ElapsedMilliseconds+6500
        do{
            Start-Sleep -Milliseconds 200
            $reply=Wait-RpmReply 1
        }while(!$reply.info.rpmCheck.changes -and $watch.ElapsedMilliseconds -lt $limit)
        if($Scenario -ne 'stuck'){$record.board.after=@(3900,3850,3400,3320)}
        $expected+=2
        if(!$reply.info.manual -or $record.board.writes.Count -ne $expected -or
           ($reply.info.rpmCheck.targets -join ',') -ne '68,68,58,58'){throw "wrong dynamic levels $($reply.info.rpmCheck.targets) $($reply.result)"}
        "PASS isolated CPU ramp, no GPU rewrite"
    }
    if($Scenario -in 'stuck','cooldown' -and !$Curve){throw 'scenario requires -Curve'}
    if($Scenario -eq 'cooldown'){
        $record.board.cpu=52
        $limit=$watch.ElapsedMilliseconds+21000
        $began=$watch.ElapsedMilliseconds
        do{
            Start-Sleep -Milliseconds 250
            $reply=Wait-RpmReply 1
        }while($reply.info.rpmCheck.changes -eq 1 -and $watch.ElapsedMilliseconds -lt $limit)
        if($watch.ElapsedMilliseconds-$began -lt 14500 -or ($reply.info.rpmCheck.targets -join ',') -ne '64,64,58,58'){
            throw 'early or incorrect cooldown'
        }
        $expected+=2
        "PASS cooldown limited after $($watch.ElapsedMilliseconds-$began) ms"
        $Scenario='stop'
    }
    if($Scenario -ne 'owner'){
        # Fail after acceptance. An unrelated phone heartbeat must not extend
        # desktop control, and a new external mode must not be overwritten.
        switch($Scenario){
            'hot' {$record.board.cpu=95}
            'gpuHot' {$record.board.gpu=80}
            'unplug' {$record.unplug=$true}
            'sensor' {$record.board.gpu=$null}
            'stale' {$gate.localPanel=!$gate.localPanel}
            'takeover' {$record.board.mode=161}
            'drop' {$record.board.after[0]=2320}
            'stop' {
                Start-ThermalRequest @{action=[pscustomobject]@{kind='balance';value=0;slot=0;rev=$reply.info.rev}}
            }
        }
        $limit=$watch.ElapsedMilliseconds+11000
        do{
            Start-Sleep -Milliseconds 180
            $reply=Wait-RpmReply $t.sequence
        }while($reply.info.manual -and $watch.ElapsedMilliseconds -lt $limit)
        if($Scenario -eq 'stuck' -and $reply.info.rpmCheck.stopped -ne 'noResponse'){throw 'missing proof timeout'}
        $mode=if($Scenario -eq 'takeover'){161}else{160}
        $writes=if($Scenario -eq 'takeover'){$expected}else{$expected+1}
        if($reply.info.manual -or $reply.info.mode -ne $mode -or $reply.info.rpmCheck.active -or
           $record.board.writes.Count -ne $writes){throw "incorrect recovery on $Scenario"}
        "PASS $Scenario released manual control, confirmed mode $mode"
    }else{$mode=160;$writes=$expected+1}
    # No Stop-ThermalBridge. A fresh heartbeat must not mask owner loss.
    $child.StandardInput.Close()
    if(!$job.AsyncWaitHandle.WaitOne(4500)){throw 'worker stayed alive'}
    $null=$run.EndInvoke($job)
    if($run.HadErrors){throw $run.Streams.Error[0]}
    if($record.board.mode -ne $mode -or $record.board.offset -ne 3 -or $record.board.writes.Count -ne $writes){
        throw 'unexpected final mode, temperature setting or write count'
    }
    "PASS owner lost after $Scenario, final mode $mode and $writes writes, CPU temperature setting retained"
}finally{
    if($child){$child.StandardInput.Close();$child.Dispose()}
    $view.Write(0,[long]-1)
    $run.Dispose();$view.Dispose();$map.Dispose()
}
