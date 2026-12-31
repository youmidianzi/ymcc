# AA16250 only. Points are boost requests, not duty cycle or RPM.
# The time base for ramp and confirmation is a monotonic worker stopwatch.
function Test-YmccCurve([int[]]$points){
    if($points.Count -ne 20){return $false}
    for($j=0;$j -lt 20;$j++){
        if($points[$j] -lt 35 -or $points[$j] -gt 100 -or
           (($j%5) -ne 0 -and $points[$j] -lt $points[$j-1])){return $false}
    }
    return $true
}
function Get-YmccCurveLevels([int[]]$points,[int]$cpu,[int]$gpu){
    foreach($i in 0..3){
        if($i -lt 2){$temp=$cpu;$steps=50,62,72,82,92}
        else{$temp=$gpu;$steps=38,48,58,68,78}
        $temp=[math]::Min($steps[4],[math]::Max($steps[0],$temp))
        $j=0
        while($j -lt 3 -and $temp -gt $steps[$j+1]){$j++}
        $k=$i*5+$j
        $fraction=($temp-$steps[$j])/($steps[$j+1]-$steps[$j])
        [int][math]::Round($points[$k]+($points[$k+1]-$points[$k])*$fraction)
    }
}
function Start-YmccCurve($b,$s,[int[]]$points){
    if(!$b.rpmSupport -or !$s.rpmCheck.ready -or $b.guard.side -ne 2 -or !(Test-YmccCurve $points)){return 'invalid'}
    $targets=@(Get-YmccCurveLevels $points $s.cpu $s.gpu)
    $result=Invoke-YmccRpmCheck $b $s $targets
    if($result -eq 'ok'){
        $b.lease.rpmCheck.curve=@{points=$points.Clone();clock=[Diagnostics.Stopwatch]::StartNew()
            last=0L;cool=@(-1L,-1L,-1L,-1L);proof=@{};rises=@{};changes=0}
    }
    return $result
}

# Per-channel hysteresis. Do not repeat a request just because the firmware
# reports 0. Downward moves need 15 seconds of uninterrupted lower demand.
function Get-YmccCurvePlan($check,$s,[long]$ms,[switch]$Dual){
    $f=$check.curve
    $need=if($Dual){@(Get-YmccA15Levels $f.points $s.cpu $s.gpu)}else{@(Get-YmccCurveLevels $f.points $s.cpu $s.gpu)}
    $next=[int[]]$check.targets.Clone()
    for($i=0;$i -lt $next.Count;$i++){
        $diff=$need[$i]-$next[$i]
        $hot=if($Dual){$s.cpu -ge 75 -or $s.gpu -ge 68}elseif($i -lt 2){$s.cpu -ge 82}else{$s.gpu -ge 68}
        if($diff -gt -5 -or $hot){$f.cool[$i]=-1L}
        elseif($f.cool[$i] -lt 0){$f.cool[$i]=$ms}
        $proof=$f.proof[$i]
        if($proof){
            if($ms-$proof.at -gt 8000){return @{reason='noResponse'}}
            if($s.rpm[$i] -ge $proof.min){$proof.hits++}else{$proof.hits=0}
            if($proof.hits -ge 2){$f.proof.Remove($i)}
            elseif($ms-$proof.at -ge 8000){return @{reason='noResponse'}}
            else{continue}
        }
        if($ms-$f.last -lt 3500){continue}
        if($diff -ge 4){$next[$i]+=[math]::Min(18,[int]$diff)}
        elseif($f.cool[$i] -ge 0 -and $ms-$f.cool[$i] -ge 15000){
            $next[$i]-=4
        }
    }
    return @{levels=$next}
}

function Step-YmccCurve($b,$s,$parent,$view,[int]$seq){
    $check=$b.lease.rpmCheck
    $f=$check.curve
    if(!$f -or !$check.armed -or !$s.rpmCheck.active -or $s.rpmCheck.guard -or !$b.rpmSupport -or
       $b.lease.side -ne 2 -or $b.readOnly -or $s.mode -ne 0){return 'blocked'}
    # Once non-zero firmware feedback is available it may no longer disappear.
    if(($s.boost -join ',') -ceq ($check.targets -join ',')){$check.exact=$true}
    $ms=$f.clock.ElapsedMilliseconds
    $plan=Get-YmccCurvePlan $check $s $ms
    if($plan.reason){return $plan.reason}
    if(($plan.levels -join ',') -eq ($check.targets -join ',')){return ''}
    if($view.ReadInt32(8) -ne $seq){return ''}
    $b.guard=@{owner=$parent;view=$view;seq=$seq;started=[datetime]::UtcNow.Ticks;side=2;joined=$b.lease.joined}
    try{
        $old=$check.targets.Clone()
        foreach($i in 0..3){
            $value=$plan.levels[$i]
            if($old[$i] -eq $value){continue}
            if($value -lt 35 -or $value -gt 100 -or !(Test-YmccWriteWindow $b) -or
               (Read-YmccFirmware $b mode) -ne 0 -or (Get-YmccSupply).ac -ne 'Online'){return 'changed'}
            Set-YmccFirmware $b boost $value $i
            # Accumulate small upward steps too, so a stuck fan cannot pass by
            # staying just above the original factory baseline.
            if($value -gt $old[$i]){
                if(!$f.rises[$i]){$f.rises[$i]=@{from=$old[$i];rpm=$s.rpm[$i]}}
                if($value-$f.rises[$i].from -ge 9){
                    $f.proof[$i]=@{at=$ms;min=$f.rises[$i].rpm+80;hits=0}
                    $f.rises.Remove($i)
                }
            }else{$f.rises.Remove($i)}
        }
        $check.targets=$plan.levels
        $f.last=$f.clock.ElapsedMilliseconds
        $f.changes++
        return ''
    }catch{return 'changed'}
    finally{$b.guard=$null}
}
