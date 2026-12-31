# Local firmware adapter. Loaded only by the user-approved worker or by mock tests.
# The phone never supplies a WMI method, opcode, hardware ID or arbitrary payload.
# Protocol references and model limits are documented in THERMAL.md.
. (Join-Path $PSScriptRoot '..\YMCC-Models.ps1')
. (Join-Path $PSScriptRoot 'A15-Control.ps1')
. (Join-Path $PSScriptRoot 'A51-Rpm.ps1')
. (Join-Path $PSScriptRoot 'A51-Curve.ps1')
# Exact Intel SKU matches only. Intel references and test scope are in THERMAL.md.
# This value is a cross-check, never a default target or a substitute for the firmware ceiling.
function Get-YmccCpuName {
    try{[string][Microsoft.Win32.Registry]::GetValue('HKEY_LOCAL_MACHINE\HARDWARE\DESCRIPTION\System\CentralProcessor\0','ProcessorNameString','')}catch{''}
}
function Resolve-YmccCpuLimit([string]$name) {
    $key=(($name.ToUpperInvariant() -replace '\((?:R|TM)\)|[®™]','') -replace '\s+',' ').Trim()
    $key=$key -replace '^(?:13TH|14TH) GEN ',''
    switch -Regex ($key) {
        '^INTEL CORE ULTRA 9 (?:290HX PLUS|285HX|275HX)$' {return 105}
        '^INTEL CORE ULTRA 7 (?:270HX PLUS|265HX|255HX)$' {return 105}
        '^INTEL CORE (?:7 240H|ULTRA 7 258V)$' {return 100}
        '^INTEL CORE I9-1(?:4900|3980|3950|3900)HX$' {return 100}
        '^INTEL CORE I7-1(?:4700|4650|3700)HX$' {return 100}
        default {return $null}
    }
}
function Test-YmccPointRange($b) {
    return ($b.cpuLimit -in 100,105 -and $b.max -ge 85 -and $b.max -le $b.cpuLimit -and
        $b.range -ge 1 -and $b.range -le 30 -and $b.max-$b.range -ge 60)
}

function Get-YmccThermometer($b,[int]$sensor) {
    if($sensor -notin $b.sensors){return $null}
    $v=Read-YmccFirmware $b temp $sensor
    if($v -ge 1 -and $v -le 125){return $v}
    return $null
}

function New-YmccBoard($pc,$device,[switch]$Inventory) {
    $platform=Resolve-YmccPlatform $pc
    $spec=([string]$pc.Model).ToUpperInvariant() -replace '[^A-Z0-9]',''
    $isG=$platform.series -eq 'g' -and $platform.match -eq 'legacy'
    $isAlien=$platform.series -eq 'alienware' -and $platform.match -in 'legacy','exact'
    $mobile=($pc.PCSystemType -eq 2)
    if($pc.Manufacturer -notmatch '^(Dell( Inc\.?)?|Alienware( Corporation)?)$' -or
       !$spec -or ($null -ne $pc.PCSystemType -and $pc.PCSystemType -notin 0,2) -or
       !($isG -or $isAlien -or $mobile)){throw 'unsupported'}
    $b=@{
        # Independent of UI visibility and firmware claims. An unknown notebook
        # may have the same table as a known controller but stays read-only.
        readOnly=($Inventory -or $platform.thermalPolicy -ne 'legacy');inventory=[bool]$Inventory;baseline=$null
        device=$device;methods=@($device.CimClass.CimClassMethods.Name)
        ids=@();sensors=@();roles=@();maxRpm=@();model=$spec;modes=@();balanced=$null;gs=$false;profileG=$false
        cpuLimit=Resolve-YmccCpuLimit (Get-YmccCpuName)
        max=$null;range=$null;beforeG=$null;lease=$null;sig='';rev=(Get-Random -Minimum 10000 -Maximum 1000000000)
    }
    $desc=Read-YmccFirmware $b table
    if(!$desc){throw 'unsupported'}
    $nf=$desc -band 255;$nt=($desc -shr 8) -band 255;$nx=($desc -shr 16) -band 255;$np=($desc -shr 24) -band 255
    if(($nf -eq 0 -and (!$Inventory -or $nt -eq 0)) -or $nf -gt 8 -or $nt -gt 16 -or $nx -gt 16 -or $np -gt 16){throw 'unsupported'}
    $start=$nf+$nt+$nx
    $found=@()
    for($i=0;$i -lt $start+$np;$i++){
        if($i -ge $nf+$nt -and $i -lt $start){continue}
        $id=Read-YmccFirmware $b entry $i
        if($i -lt $nf){
            if($null -eq $id -or $id -lt 1 -or $id -gt 255 -or $id -in $b.ids){throw 'unsupported'}
            $b.ids+=[int]$id
        }elseif($i -lt $nf+$nt){
            if($null -eq $id -or $id -le 256 -or $id -gt 511 -or ($id -band 255) -in $b.sensors){throw 'unsupported'}
            $b.sensors+=[int]($id -band 255)
        }elseif($null -ne $id -and $id -ge 1 -and $id -lt 255 -and $id -notin $found){$found+=[int]$id}
    }
    # Keep raw preset evidence separate from the filtered, controllable family.
    $b.declaredPresets=$np
    $b.observedPresets=$found
    if($found.Count -ne $np){$b.readOnly=$true}
    foreach($id in $b.ids){
        $b.roles+=,(Get-YmccFanRole $b $id)
        $cap=Read-YmccFirmware $b maxRpm $id
        if($cap -lt 800 -or $cap -gt 20000){$cap=$null}
        $b.maxRpm+=,$cap
    }
    # A preset is valid only for this model and this ordered firmware map.
    $b.layout=$spec+'/'+($b.ids -join '.')+'/'+($b.roles -join '.')
    $legacy=@(150,151,152,153)
    $ustt=@(160,161,162,163,164,165)
    $bal=Read-YmccFirmware $b balanced
    $b.m16=Test-YmccM16R1 $pc
    if($spec -match 'M16R1' -and (!$b.m16 -or $nf -ne 4 -or $bal -notin 151,160 -or $bal -notin $found -or
       1 -notin $b.sensors -or 6 -notin $b.sensors -or 'Thermal_Control' -notin $b.methods)){
        $b.readOnly=$true
    }
    if($bal -notin 151,160){
        if(151 -in $found -and 160 -notin $found){$bal=151}
        elseif(160 -in $found -and 151 -notin $found){$bal=160}
    }
    if($bal -in 151,160 -and 'Thermal_Control' -in $b.methods){
        $family=if($bal -eq 160){$ustt}else{$legacy}
        $b.balanced=[int]$bal
        $b.modes=@($family|Where-Object {$_ -in $found -or $_ -eq $bal})
        $b.gs=((Read-YmccFirmware $b shift) -in 0,1)
        $b.profileG=(171 -in $found -or ($isG -and $b.gs))
    }
    $ceiling=Read-YmccFirmware $b ceiling
    $range=Read-YmccFirmware $b range
    if($ceiling -ge 85 -and $ceiling -le 115 -and $range -ge 1 -and $range -le 30 -and $ceiling-$range -ge 60){
        $b.max=[int]$ceiling;$b.range=[int]$range
    }
    return $b
}

function Get-YmccBoardState($b) {
    $mode=Read-YmccFirmware $b mode
    $shift=$null
    if($b.gs){$shift=Read-YmccFirmware $b shift;if($shift -notin 0,1){$shift=$null}}
    $known=($null -ne $mode -and ($mode -in $b.modes -or $mode -in 0,171))
    $canProfile=(!$b.readOnly -and $known -and $b.modes.Count -gt 0)
    $canG=($canProfile -and ($b.profileG -or $mode -eq 171) -and ($mode -ne 0 -or !!$b.lease))
    $rpm=@();$boost=@();$sane=$true
    foreach($id in $b.ids){
        $v=Read-YmccFirmware $b rpm $id
        if($null -eq $v -or $v -gt 20000){$v=$null;$sane=$false}
        $rpm+=,$v
        $v=Read-YmccFirmware $b boost $id
        if($null -eq $v -or $v -gt 100){$v=$null;$sane=$false}
        $boost+=,$v
    }
    $cpu=Get-YmccThermometer $b 1
    $gpu=Get-YmccThermometer $b 6
    $offset=$null
    if($b.range){
        $offset=Read-YmccFirmware $b offset
        if($null -eq $offset -or $offset -lt 0 -or $offset -gt $b.range){$offset=$null}
    }
    # A change made by AWCC or the physical key ends our ownership.
    if($b.lease -and $null -ne $mode -and ($mode -ne 0 -or ($sane -and !$b.lease.rpmCheck -and !$b.lease.recovering -and ($boost -join ',') -ne $b.lease.applied))){
        if($b.lease.twin){$b.trial.stop='external'}
        $b.lease=$null
    }
    if($mode -in $b.modes){$b.beforeG=$null}
    $canBalance=$canProfile -and $b.balanced -in $b.modes -and ($mode -ne 0 -or !!$b.lease) -and
        (!$b.gs -or ($null -ne $shift -and ($shift -ne 1 -or $mode -eq 171)))
    if($sane -and $mode -in $b.modes -and $mode -eq $b.balanced -and $shift -ne 1){$b.baseline=@($boost)}
    if($mode -eq 171){$canProfile=$false}
    $sensorsOK=($null -ne $cpu -and (6 -notin $b.sensors -or $null -ne $gpu) -and (!$b.range -or $null -ne $offset))
    $atLimit=($null -ne $cpu -and (($null -ne $offset -and $cpu -ge ($b.max-$offset)) -or ($b.cpuLimit -and $cpu -ge $b.cpuLimit)))
    $pointOK=(!$b.readOnly -and $null -ne $offset -and $null -ne $cpu -and (Test-YmccPointRange $b))
    # Local policy for the tested AA16250. Do not assume this GPU limit on other models.
    $gpuGuard=($b.model -match 'AA16250$' -and $null -ne $gpu -and $gpu -ge 87)
    $fanGuard=if(!$sensorsOK){'sensors'}elseif($atLimit){'limit'}elseif($gpuGuard){'gpuLimit'}elseif(!$sane){'feedback'}else{''}
    $canBoost=(!$fanGuard -and !$b.lease.recovering -and (!$b.gs -or $null -ne $shift) -and $canProfile -and ($mode -in $b.modes -or ($mode -eq 0 -and !!$b.lease)) -and $shift -ne 1)
    if($b.m16){
        # Keep the original protocol, but require this laptop's own reported
        # table and balanced baseline. Never inherit AA16250 limits or curves.
        if(!$fanGuard -and (Get-YmccSupply).ac -ne 'Online'){$fanGuard='battery'}
        if(!$fanGuard -and ($null -eq $gpu -or $null -eq $offset -or $null -eq $b.max -or
            @($b.maxRpm | Where-Object {$null -eq $_}).Count)){$fanGuard='sensors'}
        if(!$fanGuard -and $b.gs -and $shift -ne 0){$fanGuard='feedback'}
        $normal=($mode -eq $b.balanced -and !$b.lease -and !$fanGuard -and $canProfile)
        $canG=($canG -and $b.profileG -and ($normal -or $mode -eq 171))
        $canBoost=($canBoost -and !$fanGuard -and ($normal -or ($mode -eq 0 -and !!$b.lease)))
        $canBalance=($canBalance -and ($canG -and $mode -eq 171 -or ($mode -eq 0 -and !!$b.lease)))
        $canProfile=$false;$pointOK=$false
    }
    $trial=$null
    if($b.trial){
        $t=$b.trial
        $fanGuard=Get-YmccA15Guard $b $cpu $gpu $offset $sane
        $normal=($mode -eq 160 -and !$b.lease -and (!$b.gs -or $shift -eq 0))
        $trial=@{game=$t.game;fans=$t.fans;fault=$t.fault;ready=(!$t.fault -and !$fanGuard -and $normal -and
                 $cpu -lt 70 -and $gpu -lt 65 -and ($boost -join ',') -eq '0,0')}
        $trial.curve=[bool]$b.lease.twin
        $trial.confirmed=($trial.curve -and !$b.lease.twin.curve.proof.Count)
        $trial.stopped=$t.stop
        $canG=($t.game -and !$t.fault -and ($mode -eq 171 -or ($normal -and !$fanGuard)))
        $canBoost=($t.fans -and !$t.fault -and !$fanGuard -and !$b.lease.recovering -and
                   ($normal -or ($mode -eq 0 -and !!$b.lease -and (!$b.gs -or $shift -eq 0))))
        $canBalance=(($mode -eq 171 -and $canG) -or ($mode -eq 0 -and !!$b.lease))
    }
    $rpmLease=$b.lease.rpmCheck
    if($rpmLease){$canBoost=$false;$canG=$false;$canProfile=$false;$pointOK=$false}
    $sig="$mode/$shift/$offset/$($boost -join ',')/$canProfile/$canG/$canBoost/$pointOK/$([bool]$b.lease)"
    if($trial){$sig+="/$($trial.ready)/$($trial.game)/$($trial.fans)/$($trial.fault)/$fanGuard"}
    if($sig -cne $b.sig){$b.sig=$sig;$b.rev++}
    $state=@{
        state='ready';rev=$b.rev;mode=$mode;modes=$b.modes;balanced=$b.balanced;game=($mode -eq 171)
        trial=$trial;readOnly=($b.readOnly -and !$trial.game -and !$trial.fans);canBalance=$canBalance;baseline=$b.baseline;cpuLimit=$b.cpuLimit;canOffset=$pointOK
        shift=$shift;canGame=$canG;canProfile=$canProfile;canBoost=$canBoost;manual=[bool]$b.lease
        layout=$b.layout;fanIds=$b.ids;roles=$b.roles;maxRpm=$b.maxRpm;fanGuard=$fanGuard
        rpm=$rpm;cpu=$cpu;gpu=$gpu;boost=$boost;max=$b.max;range=$b.range;offset=$offset
    }
    if($b.rpmSupport){
        $why=Get-YmccRpmGuard $b $state
        $state.rpmCheck=@{ready=(!$why -and !$b.lease);active=[bool]$rpmLease;guard=$why}
        if($rpmLease){
            $state.rpmCheck.targets=@($rpmLease.targets)
            if($rpmLease.curve){
                $state.rpmCheck.curve=$true
                $state.rpmCheck.changes=$rpmLease.curve.changes
            }
        }
    }
    return $state
}

# After the reply (64..3999) and draft (4000..4019), each surface has its own
# heartbeat and join time. A reconnected client cannot inherit a prior lease.
function Test-YmccSurface($view,[int]$side,[long]$joined,[int]$seconds=20) {
    if($side -eq 0){return $true}
    if($side -notin 1,2 -or $joined -le 0){return $false}
    $pos=4056+8*$side
    $pulse=$view.ReadInt64($pos)
    $age=[datetime]::UtcNow.Ticks-$pulse
    return ($pulse -ge $joined -and $age -ge 0 -and $age -lt $seconds*[timespan]::TicksPerSecond -and $view.ReadInt64(($pos+16)) -eq $joined)
}
function Test-YmccWriteWindow($b) {
    if(!$b.guard){return $true}
    $g=$b.guard
    if($g.owner.HasExited -or $g.view.ReadInt64(0) -le 0 -or $g.view.ReadInt32(8) -ne $g.seq){return $false}
    $timeout=if($b.lease.rpmCheck -or $b.lease.twin){5}else{20}
    if($b.lease.twin -and $g.side -eq 0){
        $age=[datetime]::UtcNow.Ticks-$g.view.ReadInt64(0)
        if($age -lt 0 -or $age -ge 5*[timespan]::TicksPerSecond){return $false}
    }
    if(!(Test-YmccSurface $g.view $g.side $g.joined $timeout)){return $false}
    $elapsed=[datetime]::UtcNow.Ticks-$g.started
    return ($elapsed -ge 0 -and $elapsed -lt 8*[timespan]::TicksPerSecond)
}

function Set-YmccFirmware($b,[string]$kind,[int]$value,[int]$slot=-1) {
    if($b.readOnly -and !(Test-YmccA15Write $b $kind $value $slot)){throw 'read only'}
    if($b.m16 -and !($kind -eq 'profile' -and $value -eq $b.balanced)){
        if((Get-YmccSupply).ac -ne 'Online' -or $kind -eq 'offset'){throw 'thermal guard'}
    }
    $method='Thermal_Control'
    switch($kind){
        'profile' {
            if($value -notin $b.modes -and $value -ne 0 -and !($value -eq 171 -and ($b.profileG -or $b.trial))){throw 'profile'}
            $word=1 -bor ($value -shl 8)
        }
        'boost' {
            if($slot -lt 0 -or $slot -ge $b.ids.Count -or $value -lt 0 -or $value -gt 100){throw 'boost'}
            $word=2 -bor ($b.ids[$slot] -shl 8) -bor ($value -shl 16)
        }
        'offset' {
            if(!(Test-YmccPointRange $b) -or $value -lt 0 -or $value -gt $b.range -or
               (Resolve-YmccCpuLimit (Get-YmccCpuName)) -ne $b.cpuLimit -or
               (Read-YmccFirmware $b ceiling) -ne $b.max -or (Read-YmccFirmware $b range) -ne $b.range){
                throw 'unverified temperature range'
            }
            $method='TccControl';$word=4 -bor ($value -shl 8)
        }
        default {throw 'bad command'}
    }
    if($method -notin $b.methods){throw 'method'}
    if(!(Test-YmccWriteWindow $b)){throw 'revoked'}
    if($b.trial.testing -and $kind -eq 'profile' -and $value -ne 160){$b.trial.sent=$true}
    $reply=Invoke-CimMethod -InputObject $b.device -MethodName $method -Arguments @{arg2=[uint32]$word} -OperationTimeoutSec 2 -ErrorAction Stop
    if($null -eq $reply.argr -or [long]$reply.argr -ne 0){throw 'firmware refused'}
}

function Set-CheckedProfile($b,[int]$target) {
    Set-YmccFirmware $b profile $target
    foreach($wait in 100,220,420){
        Start-Sleep -Milliseconds $wait
        if((Read-YmccFirmware $b mode) -eq $target){return}
    }
    throw 'profile not confirmed'
}

function Restore-YmccAuto($b) {
    if(!$b.lease){return}
    # A partial vector can differ from the last confirmed values until recovery.
    # Do not mistake that difference for an external takeover on the next poll.
    $b.lease.recovering=$true
    $p=Read-YmccFirmware $b mode
    if($null -eq $p -and $b.lease.rpmCheck){
        foreach($wait in 100,250){
            Start-Sleep -Milliseconds $wait
            $p=Read-YmccFirmware $b mode
            if($null -ne $p){break}
        }
    }
    if($null -eq $p){throw 'mode unavailable'}
    # Recovery is limited to the saved original firmware mode, including after revocation.
    if($p -eq 0){
        $pending=$b.guard
        try{$b.guard=$null;Set-CheckedProfile $b $b.lease.profile}finally{$b.guard=$pending}
    }
    $b.lease=$null
}

function Invoke-YmccAdjustment($b,[int]$kind,[int]$value,[int]$slot,[int]$rev,[int[]]$levels=@()) {
    if($b.m16 -and $kind -notin 2,4,6,7){return 'invalid'}
    if($b.readOnly -and (!$b.trial -or $kind -notin 2,4,6,7,8,9,12)){return 'invalid'}
    $s=Get-YmccBoardState $b
    if($rev -ne $s.rev){return 'changed'}
    if($slot -ne 0 -and $kind -ne 3){return 'invalid'}
    if($b.lease.rpmCheck -and $kind -notin 4,7){return 'invalid'}
    if($b.lease.twin -and $kind -notin 4,7 -and !($kind -eq 6 -and $b.guard.twinStep)){return 'invalid'}
    if($kind -eq 12){
        if($value -ne 10 -or !$b.trial){return 'invalid'}
        return Start-YmccA15Curve $b $s $levels
    }
    if($kind -eq 11){
        if($value -ne 20){return 'invalid'}
        return Start-YmccCurve $b $s $levels
    }
    if($kind -eq 10){
        if($value -ne 4 -or $slot -ne 0){return 'invalid'}
        return Invoke-YmccRpmCheck $b $s $levels
    }
    if($kind -eq 13){
        if($value -ne 4 -or $slot -ne 0 -or !$b.rpmSupport -or $b.guard.side -ne 1 -or !$s.rpmCheck.ready){return 'invalid'}
        return Invoke-YmccRpmCheck $b $s $levels -Phone
    }
    if($kind -in 8,9){
        if($value -ne 0 -or $levels.Count){return 'invalid'}
        return Invoke-YmccA15Check $b $kind $s
    }
    try{
        switch($kind){
            1 {
                if(!$s.canProfile -or $value -notin $b.modes){return 'invalid'}
                if($s.mode -ne $value){Set-CheckedProfile $b $value}
                $b.lease=$null;$b.beforeG=$null
            }
            2 {
                if(!$s.canGame -or $value -notin 0,1){return 'invalid'}
                if([bool]$value -eq $s.game){return 'ok'}
                if($value){
                    $b.beforeG=if($b.lease){$b.lease.profile}else{$s.mode}
                    Set-CheckedProfile $b 171
                }else{
                    $target=if($b.beforeG -in $b.modes){$b.beforeG}else{$b.balanced}
                    Set-CheckedProfile $b $target
                    $b.beforeG=$null
                }
                $b.lease=$null
            }
            {$_ -in 3,6} {
                if(!$s.canBoost -or $slot -lt 0 -or $slot -gt $b.ids.Count -or $value -lt 0 -or $value -gt 100){return 'invalid'}
                if($kind -eq 6){
                    if($slot -ne 0 -or $value -ne $b.ids.Count -or $levels.Count -ne $b.ids.Count){return 'invalid'}
                    foreach($level in $levels){if($level -lt 0 -or $level -gt 100){return 'invalid'}}
                }
                $targets=@($s.boost)
                for($i=0;$i -lt $b.ids.Count;$i++){
                    if($kind -eq 6){$targets[$i]=$levels[$i]}
                    elseif(!$slot -or $slot -eq ($i+1)){$targets[$i]=$value}
                }
                if(($b.trial -or $b.m16) -and !$b.lease -and ($targets -join ',') -eq ($s.boost -join ',')){return 'invalid'}
                if($b.lease -and ($targets -join ',') -ceq $b.lease.applied){return 'ok'}
                if(!$b.lease){
                    $b.lease=@{profile=$s.mode;applied=($s.boost -join ',')}
                    Set-CheckedProfile $b 0
                }
                for($i=0;$i -lt $b.ids.Count;$i++){
                    if($slot -ne 0 -and $slot -ne ($i+1)){continue}
                    if($b.guard.twinStep -and $targets[$i] -eq $s.boost[$i]){continue}
                    if((Read-YmccFirmware $b mode) -ne 0){throw 'changed'}
                    Set-YmccFirmware $b boost $targets[$i] $i
                }
                # Some controllers publish the previous level briefly. Poll only,
                # never re-send the vector. A missing sensor or revoked lease stops the check.
                $expected=$targets -join ','
                $verifyClock=[Diagnostics.Stopwatch]::StartNew()
                $b.fanChecks=@()
                $a51=($b.model -eq 'ALIENWARE16AREA51AA16250' -and $b.ids.Count -eq 4)
                $delays=if($a51){140,220,360,460,560,640}else{140,220,360}
                foreach($pause in $delays){
                    Start-Sleep -Milliseconds $pause
                    if(!(Test-YmccWriteWindow $b) -or (Read-YmccFirmware $b mode) -ne 0){throw 'changed'}
                    $actual=@()
                    foreach($id in $b.ids){
                        $v=Read-YmccFirmware $b boost $id
                        if($null -eq $v -or $v -gt 100){
                            $b.fanChecks+=,@{ms=$verifyClock.ElapsedMilliseconds;missing=$actual.Count;raw=$v}
                            throw 'boost not confirmed'
                        }
                        $actual+=,$v
                    }
                    $b.fanChecks+=,@{ms=$verifyClock.ElapsedMilliseconds;levels=($actual -join ',')}
                    $cpu=Get-YmccThermometer $b 1
                    $gpu=Get-YmccThermometer $b 6
                    if($null -eq $cpu -or (6 -in $b.sensors -and $null -eq $gpu) -or
                        ($null -ne $s.offset -and $cpu -ge ($b.max-$s.offset)) -or ($b.cpuLimit -and $cpu -ge $b.cpuLimit) -or
                        ($b.model -match 'AA16250$' -and $gpu -ge 87)){throw 'thermal guard'}
                    if(($actual -join ',') -ceq $expected){break}
                    # Collect tachometer evidence before recovery, independently of boost.
                    if($a51 -and $b.fanChecks.Count -ge 3){
                        $observed=@()
                        foreach($id in $b.ids){
                            $speed=Read-YmccFirmware $b rpm $id
                            if($null -eq $speed -or $speed -gt 20000){throw 'thermal guard'}
                            $observed+=,$speed
                        }
                        $b.fanChecks[-1].rpm=$observed
                    }
                }
                if(($actual -join ',') -cne $expected){throw 'boost not confirmed'}
                if(!(Test-YmccWriteWindow $b) -or (Read-YmccFirmware $b mode) -ne 0){throw 'changed'}
                $b.lease.applied=$expected
                if($b.trial -or $b.m16){
                    $after=Get-YmccBoardState $b
                    if(!$after.canBoost -or !$b.lease -or ($after.boost -join ',') -cne $expected){throw 'thermal guard'}
                }
                $b.lease.side=[int]$b.guard.side
                $b.lease.joined=[long]$b.guard.joined
            }
            4 {
                if(!$b.lease -or $value -ne 0){return 'invalid'}
                Restore-YmccAuto $b
            }
            5 {
                if(!$s.canOffset -or $null -eq $s.offset -or $value -lt 0 -or $value -gt $s.range){return 'invalid'}
                if($s.offset -ne $value){
                    Set-YmccFirmware $b offset $value
                    Start-Sleep -Milliseconds 180
                    if((Read-YmccFirmware $b offset) -ne $value){throw 'offset not confirmed'}
                }
            }
            7 {
                if(!$s.canBalance -or $value -ne 0){return 'invalid'}
                if($s.mode -ne $b.balanced){Set-CheckedProfile $b $b.balanced}
                $b.lease=$null;$b.beforeG=$null
            }
            default {return 'invalid'}
        }
        return 'ok'
    }catch{
        $cause=$_.Exception.Message
        if($b.lease){
            try{Restore-YmccAuto $b}catch{return 'restore'}
        }
        if($kind -in 3,6){
            if($cause -eq 'profile not confirmed'){return 'fanMode'}
            if($cause -eq 'boost not confirmed'){return 'fanReadback'}
            if($cause -eq 'changed'){return 'changed'}
            if($cause -eq 'thermal guard'){return 'fanGuard'}
        }
        return 'unconfirmed'
    }
}
