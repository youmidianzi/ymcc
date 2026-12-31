# Offline hardware fixture. The only WMI entry point is replaced before use.
param([switch]$Definitions)
$ErrorActionPreference='Stop'
. (Join-Path $PSScriptRoot 'Board.ps1')
if(!$Definitions){function Start-Sleep($Milliseconds){}}
function Get-YmccCpuName {return 'Intel(R) Core(TM) Ultra 9 290HX Plus'}
function Assert-Board($condition,$label){
    if(!$condition){throw "FAIL $label"}
    'PASS '+$label
}
function Invoke-CimMethod($InputObject,$MethodName,$Arguments,$OperationTimeoutSec,$ErrorAction){
    if($InputObject.fake -ne $true){throw 'real device forbidden'}
    $x=$Arguments.arg2;$op=$x -band 255;$idx=[int](($x -shr 8) -band 255)
    $f=$InputObject.mockState
    $reply=switch($MethodName){
        'Thermal_Information' {
            switch($op){
                2 {$f.desc}
                3 {$f.ids[$idx]}
                4 {if($idx -eq 6){$f.gpu}else{$f.cpu}}
                9 {if($f.a15){6726}elseif($idx -eq 50){5050}else{[uint32]::MaxValue}}
                5 {
                    if($f.tach){
                        $i=[array]::IndexOf($f.ids,$idx)
                        if($f.mode -eq 0 -and $null -ne $f.after){$f.after[$i]}else{$f.tach[$i]}
                    }elseif($idx -eq 50){0}else{2400}
                }
                10 {$f.bal}
                11 {$f.mode}
                12 {
                    if($f.missing){[uint32]::MaxValue}
                    elseif($f.zeroReport){0}
                    elseif($f.mode -eq 0 -and $idx -eq 50 -and $f.lag -gt 0){
                        $f.lag--
                        if($f.hotOnRead){$f.cpu=103}
                        0
                    }else{$f.boost[$idx]}
                }
            }
        }
        'GetFanSensors' {
            $sensors=$f.mapped[$idx]
            if($op -eq 1){$sensors.Count}
            elseif($op -eq 2){$sensors[[int]($x -shr 16)]}
        }
        'Thermal_Control' {
            $f.writes+=,$x
            if($op -eq 1){
                if(!$f.stuck -and !($f.failRestore -and $idx -eq 160)){
                    $f.mode=$idx
                    if($f.a15 -and $idx -eq 160){$f.boost=@{50=0;51=0}}
                }
                0
            }elseif($op -eq 2){
                if($idx -eq $f.reject){1}
                else{$f.boost[$idx]=($x -shr 16) -band 255;0}
            }else{throw 'unexpected operation'}
        }
        'TccControl' {
            switch($op){
                1 {$f.max}
                2 {15}
                3 {$f.offset}
                4 {$f.writes+=,$x;$f.offset=$idx;0}
            }
        }
        'GameShiftStatus' {if($op -ne 2){throw 'blind toggle'};0}
        default {throw 'unknown method'}
    }
    return @{argr=$reply}
}
function New-Fixture([string]$family='A51'){
    $f=$script:fixture=@{
        mapped=@{50=@(6);51=@(1);52=@(262);53=@(257)};cpu=76;gpu=64
        desc=0x06010204;ids=@(50,51,52,53,262,257,900,160,161,162,163,164,171)
        bal=160;mode=163;boost=@{50=0;51=10;52=0;53=0};max=105;offset=3;writes=@()
    }
    $model='Alienware 16 Area-51 AA16250'
    $names=@('Thermal_Information','Thermal_Control','TccControl','GetFanSensors')
    if($family -in 'G15','G16'){
        $f.desc=0x03000202;$f.ids=@(50,51,257,262,150,151,153)
        $f.bal=151;$f.mode=151;$model="Dell $family 7630"
        $names=@('Thermal_Information','Thermal_Control')
        if($family -eq 'G15'){$names+='GameShiftStatus';$model='Dell G15 5530'}
    }
    if($family -eq 'A15'){
        $model='Alienware 15 DA15260'
        $f.a15=$true;$f.desc=0x03000202;$f.ids=@(50,51,257,262,160,161,163)
        $f.mapped=@{50=@(1);51=@(6)};$f.mode=160;$f.max=100;$f.offset=0
        $f.cpu=44;$f.gpu=39;$f.boost=@{50=0;51=0}
    }
    if($family -eq 'shared'){$f.mapped=@{50=@(1,6);51=@(99);52=@(1,1);53=@()}}
    if($family -eq 'bad'){$f.ids[1]=50}
    if($family -eq 'unknown'){$model='Dell Business'}
    if($family -eq 'readonly'){$names=@('Thermal_Information')}
    if($family -eq 'invalidTCC'){$f.max=255}
    $device=@{fake=$true;mockState=$f;CimClass=@{CimClassMethods=@{Name=$names}}}
    $pc=@{Manufacturer='Dell Inc.';Model=$model}
    if($family -eq 'A15'){$pc.PCSystemType=2}
    New-YmccBoard $pc $device
}
if($Definitions){return}
$b=New-Fixture
$f=$script:fixture
$s=Get-YmccBoardState $b
Assert-Board ($s.canGame -and $s.canBoost -and $s.modes.Count -eq 5 -and $s.max -eq 105 -and $s.rpm.Count -eq 4 -and $s.rpm[0] -eq 0 -and !$f.writes.Count) 'discovery reads only, 4 slots and 0 RPM'
Assert-Board ((Invoke-YmccAdjustment $b 2 1 0 $s.rev) -eq 'ok' -and $f.mode -eq 171) 'G profile on'
Assert-Board ((Invoke-YmccAdjustment $b 2 1 0 $s.rev) -eq 'changed' -and $f.writes.Count -eq 1) 'old frame rejected'
$s=Get-YmccBoardState $b
Assert-Board ((Invoke-YmccAdjustment $b 2 1 0 $s.rev) -eq 'ok' -and $f.writes.Count -eq 1) 'G on is idempotent'
Assert-Board ((Invoke-YmccAdjustment $b 2 0 0 $s.rev) -eq 'ok' -and $f.mode -eq 163) 'G off restores previous quiet'
$s=Get-YmccBoardState $b
Assert-Board ((Invoke-YmccAdjustment $b 1 151 0 $s.rev) -eq 'invalid') 'legacy IDs rejected on USTT'
Assert-Board ((Invoke-YmccAdjustment $b 1 161 0 $s.rev) -eq 'ok' -and $f.mode -eq 161) 'firmware performance profile'
$s=Get-YmccBoardState $b
Assert-Board ((Invoke-YmccAdjustment $b 5 16 0 $s.rev) -eq 'invalid') 'TCC out of range'
Assert-Board ((Invoke-YmccAdjustment $b 5 8 0 $s.rev) -eq 'ok' -and $f.offset -eq 8 -and $f.writes[-1] -eq 0x804) 'TCC offset and readback'
$s=Get-YmccBoardState $b
Assert-Board ((Invoke-YmccAdjustment $b 3 101 0 $s.rev) -eq 'invalid' -and (Invoke-YmccAdjustment $b 3 50 5 $s.rev) -eq 'invalid') 'boost bounds'
Assert-Board ((Invoke-YmccAdjustment $b 3 42 2 $s.rev) -eq 'ok' -and $f.boost[51] -eq 42 -and $f.boost[50] -eq 0) 'individual channel map'
$s=Get-YmccBoardState $b
Assert-Board ($s.manual -and (Invoke-YmccAdjustment $b 3 63 0 $s.rev) -eq 'ok' -and $f.boost[53] -eq 63) 'all fans'
$s=Get-YmccBoardState $b
Assert-Board ((Invoke-YmccAdjustment $b 4 0 0 $s.rev) -eq 'ok' -and !$b.lease -and $f.mode -eq 161) 'return to firmware'
$s=Get-YmccBoardState $b
$f.reject=52
Assert-Board ((Invoke-YmccAdjustment $b 3 45 0 $s.rev) -eq 'unconfirmed' -and !$b.lease -and $f.mode -eq 161) 'partial write returns to automatic'
$f.reject=$null
$s=Get-YmccBoardState $b
$null=Invoke-YmccAdjustment $b 3 67 0 $s.rev
$f.mode=163
$null=Get-YmccBoardState $b
Restore-YmccAuto $b
Assert-Board ($f.mode -eq 163 -and !$b.lease) 'AWCC takes over without a fight'
$f.stuck=$true
$s=Get-YmccBoardState $b
Assert-Board ((Invoke-YmccAdjustment $b 1 160 0 $s.rev) -eq 'unconfirmed') 'wrong readback is not success'
$f.missing=$true
Assert-Board (!(Get-YmccBoardState $b).canBoost) 'no boost when feedback missing'
$b=New-Fixture G15;$s=Get-YmccBoardState $b
Assert-Board ($s.canGame -and $s.rpm.Count -eq 2 -and $null -eq $s.offset -and (Invoke-YmccAdjustment $b 2 1 0 $s.rev) -eq 'ok') 'G15 legacy + Game Shift + no TCC'
$b=New-Fixture G16;$s=Get-YmccBoardState $b
Assert-Board (!$s.canGame -and $s.canProfile -and (Invoke-YmccAdjustment $b 2 1 0 $s.rev) -eq 'invalid' -and !$script:fixture.writes.Count) 'G16 no inferred G'
foreach($family in 'bad','unknown'){
    $denied=$false
    try{$null=New-Fixture $family}catch{$denied=$true}
    Assert-Board ($denied -and !$script:fixture.writes.Count) "refuse $family"
}
$b=New-Fixture readonly;$s=Get-YmccBoardState $b
Assert-Board (!$s.canProfile -and !$s.canGame -and !$s.canBoost -and $null -eq $s.offset) 'read-only firmware'
$b=New-Fixture invalidTCC;$s=Get-YmccBoardState $b
Assert-Board ($null -eq $s.offset -and (Invoke-YmccAdjustment $b 5 4 0 $s.rev) -eq 'invalid') 'bad TCC limits'
. (Join-Path $PSScriptRoot 'Check-Cooling.ps1') -Library
$b=New-Fixture
$s=Get-YmccBoardState $b
$report=Format-CoolingReport 'AA16250' $s
Assert-Board ($report.Contains('4 路') -and $report.Contains('105°C') -and !$script:fixture.writes.Count) 'read-only compatibility report'
$b.guard=@{owner=@{HasExited=$true}}
Assert-Board ((Invoke-YmccAdjustment $b 1 160 0 $s.rev) -eq 'unconfirmed' -and !$script:fixture.writes.Count) 'revocation before firmware write'
$b.guard=$null
$script:fixture.mode=171
$s=Get-YmccBoardState $b
Assert-Board ($s.game -and !$s.canProfile -and !$s.canBoost -and (Invoke-YmccAdjustment $b 2 0 0 $s.rev) -eq 'ok' -and $script:fixture.mode -eq 160) 'G started outside YMCC returns to balanced'
$script:fixture.mode=0
$s=Get-YmccBoardState $b
Assert-Board (!$s.canBoost -and !$s.manual) 'do not claim an external custom profile'
$script:fixture.mode=151
$s=Get-YmccBoardState $b
Assert-Board (!$s.canProfile -and !$s.canGame -and !$s.canBoost) 'unknown current mode fails closed'
$b=New-Fixture
$s=Get-YmccBoardState $b
Assert-Board (($s.roles -join ',') -eq 'gpu,cpu,gpu,cpu' -and $s.gpu -eq 64) 'non-sequential sensor associations'
Assert-Board ($s.maxRpm[0] -eq 5050 -and $null -eq $s.maxRpm[1]) 'channel maximum or missing'
Assert-Board ((Invoke-YmccAdjustment $b 6 4 0 $s.rev @(51,55,102,70)) -eq 'invalid' -and !$script:fixture.writes.Count) 'invalid channel value rejected before first write'
Assert-Board ((Invoke-YmccAdjustment $b 6 3 0 $s.rev @(50,54,58)) -eq 'invalid' -and !$script:fixture.writes.Count) 'wrong fan count refused'
Assert-Board ((Invoke-YmccAdjustment $b 6 4 0 $s.rev @(45,61,58,53)) -eq 'ok' -and ((Get-YmccBoardState $b).boost -join ',') -eq '45,61,58,53') 'independent four-channel preset'
$s=Get-YmccBoardState $b
$script:fixture.reject=52
Assert-Board ((Invoke-YmccAdjustment $b 6 4 0 $s.rev @(54,59,65,44)) -eq 'unconfirmed' -and $script:fixture.mode -eq 163 -and !$b.lease) 'recover partial custom preset'
$b=New-Fixture
$s=Get-YmccBoardState $b
$null=Invoke-YmccAdjustment $b 6 4 0 $s.rev @(58,58,58,58)
$s=Get-YmccBoardState $b
$script:fixture.stuck=$true;$script:fixture.reject=52
Assert-Board ((Invoke-YmccAdjustment $b 6 4 0 $s.rev @(51,56,67,70)) -eq 'restore') 'partial change and failed auto recovery'
$s=Get-YmccBoardState $b
Assert-Board ($s.manual -and !$s.canBoost -and $b.lease.recovering) 'retain restoration after partial failure'
$script:fixture.stuck=$false
Restore-YmccAuto $b
Assert-Board ($script:fixture.mode -eq 163 -and !$b.lease) 'restore original mode on recovery'
$script:fixture.offset=$null
Assert-Board (!(Get-YmccBoardState $b).canBoost) 'missing known temperature offset disables manual control'
$b=New-Fixture shared
Assert-Board (($b.roles -join ',') -eq 'shared,unknown,unknown,unknown') 'shared and ambiguous channels are never guessed'
$b=New-Fixture G16
Assert-Board (($b.roles -join ',') -eq 'unknown,unknown') 'two fans do not imply sensor mapping'
foreach($name in 'Dell G3 3590','Dell G5 15 SE 5505','Dell G7 17 7700','Alienware 17 R4','Alienware 13 R3','Alienware M17x R4'){
    $legacy=New-YmccBoard @{Manufacturer='Dell Inc.';Model=$name} $b.device
    Assert-Board ($legacy.ids.Count -eq 2 -and !$script:fixture.writes.Count) "legacy probe $name"
}
$other=New-YmccBoard @{Manufacturer='Dell Inc.';Model='Unknown Dell notebook';PCSystemType=2} $b.device
Assert-Board ($other.ids.Count -eq 2 -and !$script:fixture.writes.Count) 'mobile chassis with matching firmware only'
$refused=$false
try{$null=New-YmccBoard @{Manufacturer='Dell Inc.';Model='Dell G5 5090';PCSystemType=1} $b.device}catch{$refused=$true}
Assert-Board $refused 'desktop with similar name refused'
$b=New-Fixture
$script:fixture.cpu=102
$s=Get-YmccBoardState $b
Assert-Board (!$s.canBoost -and $s.fanGuard -eq 'limit') 'thermal threshold returns control to firmware'
$script:fixture.cpu=70;$script:fixture.gpu=$null
$s=Get-YmccBoardState $b
Assert-Board (!$s.canBoost -and $s.fanGuard -eq 'sensors') 'missing advertised GPU temperature disables manual control'
$b=New-Fixture
$f=$script:fixture
$f.gpu=87
$s=Get-YmccBoardState $b
Assert-Board (!$s.canBoost -and $s.fanGuard -eq 'gpuLimit' -and (Invoke-YmccAdjustment $b 6 4 0 $s.rev @(35,40,35,40)) -eq 'invalid' -and !$f.writes.Count) 'AA16250 GPU guard blocks manual control'
$b=New-Fixture G16
$script:fixture.gpu=87
Assert-Board ((Get-YmccBoardState $b).fanGuard -ne 'gpuLimit') 'no inherited A51 GPU limit'
$b=New-Fixture
$f=$script:fixture
$s=Get-YmccBoardState $b
$f.lag=2
Assert-Board ((Invoke-YmccAdjustment $b 6 4 0 $s.rev @(35,40,35,40)) -eq 'ok' -and $f.writes.Count -eq 5 -and $f.lag -eq 0) 'delayed feedback: one mode change and one vector only'
$s=Get-YmccBoardState $b
Assert-Board ((Invoke-YmccAdjustment $b 6 4 0 $s.rev @(35,40,35,40)) -eq 'ok' -and $f.writes.Count -eq 5) 'identical manual vector not rewritten'
$b=New-Fixture
$f=$script:fixture
$s=Get-YmccBoardState $b
$f.lag=4
Assert-Board ((Invoke-YmccAdjustment $b 6 4 0 $s.rev @(35,40,35,40)) -eq 'ok' -and $f.writes.Count -eq 5 -and $b.fanChecks.Count -eq 5 -and $b.fanChecks[-1].levels -eq '35,40,35,40') 'AA16250 late feedback after fourth poll, single write'
$b=New-Fixture
$f=$script:fixture
$s=Get-YmccBoardState $b
$f.lag=20
Assert-Board ((Invoke-YmccAdjustment $b 6 4 0 $s.rev @(35,40,35,40)) -eq 'fanReadback' -and $f.writes.Count -eq 6 -and $f.mode -eq 163 -and !$b.lease) 'persistent mismatch: restore original profile without resending'
Assert-Board ($b.fanChecks.Count -eq 6 -and $b.fanChecks[-1].levels -eq '0,40,35,40' -and ($b.fanChecks[-1].rpm -join ',') -eq '0,2400,2400,2400') 'retain pre-recovery evidence independently of post-recovery state'
# Two observed A51 scenarios. Replay the RPM changes before rollback in
# the mock. In the real reports those readings were sampled after rollback.
foreach($case in @(
    @{initial=@(2123,2016,2179,2016);after=@(2267,2093,2820,2067);want=@(0,0,48,0)}
    @{initial=@(2234,2365,2563,2065);after=@(2576,2734,2935,2022);want=@(48,45,48,0)}
)){
    $b=New-Fixture;$f=$script:fixture;$f.mode=160;$f.tach=$case.initial;$f.after=$case.after;$f.zeroReport=$true
    $s=Get-YmccBoardState $b
    $rc=Invoke-YmccAdjustment $b 6 4 0 $s.rev $case.want
    Assert-Board ($rc -eq 'fanReadback' -and $f.mode -eq 160 -and !$b.lease -and $f.writes.Count -eq 6 -and
        $b.fanChecks[-1].levels -eq '0,0,0,0' -and ($b.fanChecks[-1].rpm -join ',') -eq ($case.after -join ',')) "strict A51: increased RPM alone cannot confirm $($case.want -join ',')"
}
$b=New-Fixture
$f=$script:fixture
$s=Get-YmccBoardState $b
$f.stuck=$true
Assert-Board ((Invoke-YmccAdjustment $b 6 4 0 $s.rev @(35,40,35,40)) -eq 'fanMode' -and $f.writes.Count -eq 1 -and !$b.lease) 'mode not confirmed: do not write levels'
$b=New-Fixture
$f=$script:fixture
$s=Get-YmccBoardState $b
$f.lag=1;$f.hotOnRead=$true
Assert-Board ((Invoke-YmccAdjustment $b 6 4 0 $s.rev @(35,40,35,40)) -eq 'fanGuard' -and $f.mode -eq 163 -and !$b.lease) 'guard during readback: recover without further adjustment'
