# Offline only. The control suite supplies a fake firmware and validates the board gate.
. (Join-Path $PSScriptRoot 'a15-control.ps1')
$points=35,45,60,78,100,35,44,62,80,100
function New-TwinTest {
    $b=New-A15Fixture;$b.guard=@{side=2}
    $mock=$b.device.mockState
    $mock.tach=@(1600,1700);$mock.after=@(2200,2300)
    $null=Assert-Board ((Invoke-A15Fixture $b 9) -eq 'ok') 'mock fans validated'
    return $b
}
$b=New-A15Fixture;$b.guard=@{side=2}
Assert-Board ((Invoke-A15Fixture $b 12 10 $points) -eq 'invalid' -and !$b.lease) 'curve needs own fan grant'
$b=New-TwinTest
$f=$b.device.mockState;$writes=$f.writes.Count
foreach($bad in '35,50,41,70,95,40,50,60,70,100','34,50,61,70,95,40,50,60,70,100','35,50,61,70,89,40,50,60,70,100','50,60'){
    Assert-Board ((Invoke-A15Fixture $b 12 10 ([int[]]$bad.Split(','))) -eq 'invalid') 'reject unsafe draft'
}
$b.guard.side=1
Assert-Board ((Invoke-A15Fixture $b 12 10 $points) -eq 'invalid' -and $f.writes.Count -eq $writes) 'no phone start'
$b.guard.side=2
Assert-Board (((Get-YmccA15Levels $points 50 53) -join ',') -eq '53,53') 'shared assembly responds to hotter GPU demand'
Assert-Board (((Get-YmccA15Levels $points 65 38) -join ',') -eq '60,60') 'both fans respond to CPU'
Assert-Board ((Invoke-A15Fixture $b 12 10 $points) -eq 'ok' -and $b.lease.twin) 'confirmed start'
$view=[pscustomobject]@{id=3};$view|Add-Member ScriptMethod ReadInt32 {param($pos) $this.id}
function Next-Twin($b,$at){
    $b.lease.twin.curve.clock=@{ElapsedMilliseconds=$at}
    return Step-YmccA15Curve $b (Get-YmccBoardState $b) @{} $view 3
}
$count=$f.writes.Count
Assert-Board ((Invoke-A15Fixture $b 6 2 @(40,45)) -eq 'invalid') 'no concurrent manual change'
Assert-Board (!(Next-Twin $b 900) -and !(Next-Twin $b 1800) -and (Get-YmccBoardState $b).trial.confirmed) 'two RPM observations'
$f.cpu=68
Assert-Board (!(Next-Twin $b 2600) -and $f.writes.Count -eq $count) 'no early repeat'
Assert-Board (!(Next-Twin $b 4000) -and $f.writes.Count -eq ($count+2) -and $f.boost[50] -eq 54 -and $f.boost[51] -eq 54) 'shared ramp'
Assert-Board ((Next-Twin $b 12100) -eq 'noResponse') 'missed rise stops'
Restore-YmccAuto $b
Assert-Board ($f.mode -eq 160 -and !$b.lease) 'balance after stop'
foreach($why in 'power','hot','gpu','lost','stalled'){
    $b=New-TwinTest;$f=$b.device.mockState
    Assert-Board ((Invoke-A15Fixture $b 12 10 $points) -eq 'ok') 'test start'
    switch($why){
        power {$script:power='Offline'}
        hot {$f.cpu=90}
        gpu {$f.gpu=80}
        lost {$f.gpu=$null}
        stalled {$f.after=@(0,0)}
    }
    Assert-Board (!!(Next-Twin $b 8050)) "stop on $why"
    Restore-YmccAuto $b
    Assert-Board ($f.mode -eq 160 -and !$b.lease) "recovered on $why"
    $script:power='Online'
}
'PASS A15 curves, no hardware'
