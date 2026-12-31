# DA15260 field validation. The board, firmware table and identity are checked
# in the local worker. A web client cannot opt in or supply probe parameters.
function Initialize-YmccA15($b,$pc){
    if($b.inventory -or !$b.readOnly -or $b.model -ne 'ALIENWARE15DA15260' -or (Resolve-YmccPlatform $pc).code -ne 'DA15260' -or
       $b.observedPresets.Count -ne $b.declaredPresets){return}
    try{
        $board=@(Get-CimInstance Win32_BaseBoard -Property Product -OperationTimeoutSec 3 -ErrorAction Stop)
        $bios=@(Get-CimInstance Win32_BIOS -Property SMBIOSBIOSVersion -OperationTimeoutSec 3 -ErrorAction Stop)
        if($board.Count -ne 1 -or $bios.Count -ne 1 -or $board[0].Product -ne '0N99DK' -or
           $bios[0].SMBIOSBIOSVersion -ne '1.5.0' -or $pc.PCSystemType -ne 2 -or
           ($b.ids -join ',') -ne '50,51' -or ($b.roles -join ',') -ne 'cpu,gpu' -or
           (($b.sensors | Sort-Object) -join ',') -ne '1,6' -or ($b.maxRpm -join ',') -ne '6726,6726' -or
           ($b.modes -join ',') -ne '160,161,163' -or $b.balanced -ne 160 -or
           (Read-YmccFirmware $b balanced) -ne 160 -or $b.max -ne 100 -or $b.range -ne 15 -or
           'Thermal_Control' -notin $b.methods){return}
        $b.trial=@{game=$false;fans=$false;testing=0;fault=$false}
    }catch{return}
}

function Get-YmccA15Guard($b,$cpu,$gpu,$offset,$sane){
    if(!$sane){return 'feedback'}
    if($null -eq $cpu -or $null -eq $gpu -or $null -eq $offset){return 'sensors'}
    if((Get-YmccSupply).ac -ne 'Online'){return 'battery'}
    # Conservative trial cutoffs, not assertions about this model's limits.
    if($cpu -ge [math]::Min(90,[int]($b.max-$offset))){return 'limit'}
    if($gpu -ge 80){return 'gpuLimit'}
    return ''
}

function Test-YmccA15Write($b,$kind,$value,$slot){
    $t=$b.trial
    if(!$t -or $t.fault){return $false}
    $mode=Read-YmccFirmware $b mode
    if($kind -eq 'profile' -and $value -eq 160){
        return (($mode -eq 171 -and ($t.testing -eq 8 -or $t.game)) -or
                ($mode -eq 0 -and ($t.testing -eq 9 -or ($t.fans -and $b.lease))))
    }
    if(!$b.guard -or (Get-YmccSupply).ac -ne 'Online'){return $false}
    if($kind -eq 'profile' -and $mode -eq 160){
        return (($value -eq 171 -and ($t.testing -eq 8 -or $t.game)) -or
                ($value -eq 0 -and ($t.testing -eq 9 -or ($t.fans -and $b.lease))))
    }
    if($kind -ne 'boost' -or $mode -ne 0 -or $slot -notin 0,1){return $false}
    if($t.testing -eq 9){return ($value -eq @(25,30)[$slot])}
    return ($t.fans -and $b.lease -and !$b.lease.recovering)
}

# Called only by a confirmed, numeric PC-panel action. Give each operation
# an independent, in-memory grant only after its own round trip to balance.
function Invoke-YmccA15Check($b,$kind,$s){
    $t=$b.trial
    if(!$t -or !$s.trial.ready -or $kind -notin 8,9 -or !$b.guard -or $b.guard.side -notin 0,2 -or
       ($kind -eq 8 -and $t.game) -or ($kind -eq 9 -and $t.fans)){return 'invalid'}
    $target=if($kind -eq 8){171}else{0}
    $t.testing=$kind
    $t.sent=$false
    $tested=$false;$restored=$false
    try{
        Set-CheckedProfile $b $target
        if($kind -eq 9){
            Set-YmccFirmware $b boost 25 0
            Set-YmccFirmware $b boost 30 1
        }
        foreach($pause in 200,350,500){
            Start-Sleep -Milliseconds $pause
            $v=Get-YmccBoardState $b
            if($v.mode -ne $target -or $v.fanGuard -or !(Test-YmccWriteWindow $b)){break}
            if($kind -eq 8 -or ($v.boost -join ',') -ceq '25,30'){$tested=$true;break}
        }
    }catch{$tested=$false}
    finally{
        # Recover even after cancellation, but never overwrite a different
        # profile or try alternating commands after a failed confirmation.
        $pending=$b.guard
        try{
            $b.guard=$null
            $current=Read-YmccFirmware $b mode
            if($t.sent -and $current -eq $target){Set-CheckedProfile $b 160}
            Start-Sleep -Milliseconds 240
            $v=Get-YmccBoardState $b
            $restored=($v.mode -eq 160 -and ($v.boost -join ',') -eq '0,0')
            if($v.fanGuard){$tested=$false}
        }catch{$restored=$false}
        finally{$b.guard=$pending;$t.testing=0}
    }
    if(!$restored){$t.fault=$true;$t.game=$false;$t.fans=$false;return 'restore'}
    if(!$tested -or !(Test-YmccWriteWindow $b)){return 'unconfirmed'}
    if($kind -eq 8){$t.game=$true}else{$t.fans=$true}
    return 'ok'
}

# Firmware associates the two channels with different sensors, but this
# assembly is shared. Both fans follow the higher of the two demands.
# The existing trial cutoffs always take precedence over interpolation.
function Get-YmccA15Levels([int[]]$points,[int]$cpu,[int]$gpu){
    $demand=0
    foreach($i in 0,1){
        $delta=if($i){$gpu-38}else{$cpu-45}
        $x=[math]::Max(0,[math]::Min(40,[int]$delta))
        $j=[int][math]::Min(3.0,[math]::Floor($x/10))
        $k=5*$i+$j
        $request=[int][math]::Round($points[$k]+($points[$k+1]-$points[$k])*($x-10*$j)/10)
        $demand=[math]::Max($demand,$request)
    }
    return @($demand,$demand)
}
function Start-YmccA15Curve($b,$s,[int[]]$points){
    if(!$b.trial.fans -or !$s.trial.ready -or !$s.canBoost -or $b.lease -or !$b.guard -or
       $b.guard.side -notin 0,2 -or $s.layout -cne 'ALIENWARE15DA15260/50.51/cpu.gpu' -or
       $points.Count -ne 10 -or !(Test-YmccWriteWindow $b)){return 'invalid'}
    for($j=0;$j -lt 10;$j++){
        if($points[$j] -lt 35 -or $points[$j] -gt 100 -or
          ($j%5 -and $points[$j] -lt $points[$j-1]) -or
          ($j%5 -eq 4 -and $points[$j] -lt 90)){return 'invalid'}
    }
    $levels=@(Get-YmccA15Levels $points $s.cpu $s.gpu)
    $proof=@{}
    foreach($i in 0,1){
        if($null -eq $s.rpm[$i] -or $s.rpm[$i] -lt 0 -or $s.rpm[$i] -gt $s.maxRpm[$i]){return 'invalid'}
        $proof[$i]=@{at=0L;min=$s.rpm[$i]+80;hits=0}
    }
    $result=Invoke-YmccAdjustment $b 6 2 0 $s.rev $levels
    if($result -eq 'ok'){
        $b.trial.stop=''
        $b.lease.twin=@{targets=$levels;curve=@{points=$points.Clone();clock=[Diagnostics.Stopwatch]::StartNew()
            last=0L;cool=@(-1L,-1L);proof=$proof;rises=@{};changes=0}}
    }
    return $result
}
function Step-YmccA15Curve($b,$s,$parent,$view,[int]$seq){
    $check=$b.lease.twin;$f=$check.curve
    if(!$f -or !$s.canBoost -or !$b.trial.fans -or $s.mode -ne 0 -or $b.lease.side -notin 0,2 -or
       ($s.boost -join ',') -ne ($check.targets -join ',')){return 'blocked'}
    $ms=$f.clock.ElapsedMilliseconds
    foreach($i in 0,1){
        if($null -eq $s.rpm[$i] -or $s.rpm[$i] -gt $s.maxRpm[$i] -or
           ($s.rpm[$i] -le 0 -and ($ms -ge 8000 -or !$f.proof[$i]))){return 'rpm'}
    }
    $plan=Get-YmccCurvePlan $check $s $ms -Dual
    if($plan.reason){return $plan.reason}
    if($f.proof.Count -or ($plan.levels -join ',') -eq ($check.targets -join ',') -or $view.ReadInt32(8) -ne $seq){return ''}
    $b.guard=@{owner=$parent;view=$view;seq=$seq;side=$b.lease.side;joined=$b.lease.joined
        started=[datetime]::UtcNow.Ticks;twinStep=$true}
    try{
        if(!(Test-YmccWriteWindow $b)){return 'changed'}
        $result=Invoke-YmccAdjustment $b 6 2 0 $s.rev $plan.levels
        if($result -ne 'ok'){return $result}
        foreach($i in 0,1){
            $v=$plan.levels[$i];$old=$check.targets[$i]
            if($v -lt $old){$f.rises.Remove($i)}
            if($v -le $old){continue}
            if(!$f.rises[$i]){$f.rises[$i]=@{from=$old;rpm=$s.rpm[$i]}}
            if($v-$f.rises[$i].from -ge 9){
                $f.proof[$i]=@{at=$f.clock.ElapsedMilliseconds;min=$f.rises[$i].rpm+80;hits=0}
                $f.rises.Remove($i)
            }
        }
        $check.targets=$plan.levels;$f.last=$f.clock.ElapsedMilliseconds;$f.changes++
        return ''
    }finally{$b.guard=$null}
}
