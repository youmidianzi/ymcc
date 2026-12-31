# Explicit, origin-bound verification for the tested AA16250 firmware.
# Never equate an RPM increase with confirmation of a requested percentage.
function Initialize-YmccRpmCheck($b,$pc){
    $b.rpmSupport=$false
    if($b.readOnly -or $b.trial -or $pc.PCSystemType -ne 2 -or $b.model -cne 'ALIENWARE16AREA51AA16250' -or
       $b.balanced -ne 160 -or 160 -notin $b.modes -or $b.ids.Count -ne 4 -or
       ($b.roles -join ',') -cne 'cpu,cpu,gpu,gpu' -or 1 -notin $b.sensors -or 6 -notin $b.sensors -or
       $b.cpuLimit -ne 105 -or !(Test-YmccPointRange $b) -or
       (Get-YmccCpuName) -notmatch 'Ultra\s+9\s+290HX\s+Plus\s*$'){return}
    try{
        $mb=@(Get-CimInstance Win32_BaseBoard -Property Product -OperationTimeoutSec 3 -ErrorAction Stop)
        $bios=@(Get-CimInstance Win32_BIOS -Property SMBIOSBIOSVersion -OperationTimeoutSec 3 -ErrorAction Stop)
        $b.rpmSupport=($mb.Count -eq 1 -and $mb[0].Product -eq '0XMYXD' -and $bios.Count -eq 1 -and
            $bios[0].SMBIOSBIOSVersion -ceq '2.9.0' -and (Read-YmccFirmware $b balanced) -eq 160)
    }catch{$b.rpmSupport=$false}
}

function Get-YmccRpmGuard($b,$s){
    if(!$b.rpmSupport -or $b.readOnly -or $b.trial -or $b.lease.recovering){return 'blocked'}
    $check=$b.lease.rpmCheck
    if(($b.gs -and $s.shift -ne 0) -or ($check -and $s.mode -ne 0) -or
       (!$check -and ($b.lease -or $s.mode -ne 160 -or !$s.canBoost))){return 'profile'}
    if($null -eq $s.cpu -or $null -eq $s.gpu -or $null -eq $s.offset -or
        $s.rpm.Count -ne 4 -or $s.boost.Count -ne 4){return 'sensors'}
    # Conservative limits for the optional test, never written to hardware.
    if($s.cpu -ge [Math]::Min(95,[int]($b.max-$s.offset-5))){return 'limit'}
    if($s.gpu -ge 80){return 'gpuLimit'}
    if((Get-YmccSupply).ac -ne 'Online'){return 'battery'}
    $reported=$s.boost -join ','
    if($reported -ne '0,0,0,0' -and (!$check -or $reported -cne ($check.targets -join ','))){return 'feedback'}
    if($check -and ($check.offset -ne $s.offset -or ($check.exact -and $reported -eq '0,0,0,0'))){return 'feedback'}
    foreach($i in 0..3){
        $v=$s.rpm[$i]
        if($null -eq $v -or $v -lt 300 -or $v -gt 15000 -or
            ($b.maxRpm[$i] -and $v -gt $b.maxRpm[$i]*1.1)){return 'sensors'}
        if($check){
            $base=$check.start[$i]
            if($v -lt $base*0.7){return 'drop'}
            if($check.armed -and $check.targets[$i] -gt 0 -and $v-$base -lt [Math]::Max(100.0,0.04*$base)){return 'drop'}
        }
    }
    return ''
}

function Test-YmccRpmRise($check,$rpm){
    # Avoid counting a rise across unrelated channels as a selective response.
    $common=0.0
    foreach($i in 0..3){
        if(!$check.targets[$i]){$common=[Math]::Max($common,[double]($rpm[$i]-$check.start[$i]))}
    }
    foreach($i in 0..3){
        if(!$check.targets[$i]){continue}
        $need=[Math]::Max($common+100.0,[Math]::Max(200.0,0.08*$check.start[$i]))
        if($rpm[$i]-$check.start[$i] -lt $need){return $false}
    }
    return $true
}

function Invoke-YmccRpmCheck($b,$s,[int[]]$targets,[switch]$Phone){
    $side=if($Phone){1}else{2}
    if(!$s.rpmCheck.ready -or !$b.rpmSupport -or $b.lease -or !$b.guard -or $b.guard.side -ne $side -or
       $targets.Count -ne 4 -or ($targets -join ',') -eq '0,0,0,0'){return 'invalid'}
    foreach($level in $targets){if($level -lt 0 -or $level -gt 100){return 'invalid'}}
    $b.fanChecks=@()
    if(!(Test-YmccWriteWindow $b)){return 'changed'}
    Start-Sleep -Milliseconds 300
    $recent=Get-YmccBoardState $b
    if(!$recent.rpmCheck.ready -or $recent.rev -ne $s.rev -or !(Test-YmccWriteWindow $b)){return 'changed'}
    $start=@()
    foreach($i in 0..3){
        $v=[int]$recent.rpm[$i]
        if([Math]::Abs($v-$s.rpm[$i]) -gt [Math]::Max(220.0,0.12*$v)){return 'rpmUnstable'}
        $start+=,[Math]::Max($v,[int]$s.rpm[$i])
    }
    $check=@{start=$start;targets=@($targets);offset=$s.offset;armed=$false;exact=$false}
    $b.lease=@{profile=160;side=$side;joined=$b.guard.joined;rpmCheck=$check;applied='0,0,0,0'}
    $reason='fanMode'
    try{
        Set-CheckedProfile $b 0
        $reason='fanGuard'
        $initial=Get-YmccBoardState $b
        if(!$b.lease -or $initial.rpmCheck.guard -or ($initial.boost -join ',') -ne '0,0,0,0'){throw 'unsafe'}
        foreach($i in 0..3){
            if(!$targets[$i]){continue}
            if((Read-YmccFirmware $b mode) -ne 0 -or (Get-YmccSupply).ac -ne 'Online'){throw 'changed'}
            $reason='unconfirmed'
            Set-YmccFirmware $b boost $targets[$i] $i
            $reason='fanGuard'
        }
        $clock=[Diagnostics.Stopwatch]::StartNew()
        $good=0
        foreach($pause in 350,500,650,750,850,900,900){
            Start-Sleep -Milliseconds $pause
            if(!(Test-YmccWriteWindow $b)){throw 'revoked'}
            $v=Get-YmccBoardState $b
            $b.fanChecks+=,@{ms=$clock.ElapsedMilliseconds;levels=($v.boost -join ',');rpm=@($v.rpm);base=$start;guard=$v.rpmCheck.guard}
            if(!$b.lease -or $v.rpmCheck.guard -or !(Test-YmccWriteWindow $b)){throw 'unsafe'}
            if(($v.boost -join ',') -ceq ($targets -join ',')){$check.exact=$true}
            if(Test-YmccRpmRise $check $v.rpm){$good++}else{$good=0}
            if($good -ge 2){
                if((Read-YmccFirmware $b mode) -ne 0 -or !(Test-YmccWriteWindow $b)){throw 'changed'}
                $check.armed=$true
                return 'ok'
            }
        }
        $reason='rpmNoRise'
    }catch{
        if($_.Exception.Message -in 'changed','revoked'){$reason='changed'}
    }
    try{Restore-YmccAuto $b}catch{return 'restore'}
    return $reason
}
