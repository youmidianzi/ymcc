# Simulation with a virtual clock, synthetic RPM and no hardware modules.
param([ValidateRange(1,24)][int]$Hours=9)
$ErrorActionPreference='Stop'
. (Join-Path $PSScriptRoot '..\mobile\A51-Curve.ps1')
$pts=@(35,40,50,67,86,36,42,51,69,89,38,47,56,72,90,35,45,55,70,94)
$cfg=@{points=$pts;last=0L;cool=@(-1L,-1L,-1L,-1L);proof=@{};rises=@{};changes=0;clock=@{ElapsedMilliseconds=0L}}
$check=@{targets=@(Get-YmccCurveLevels $pts 50 38);curve=$cfg;armed=$true}
$board=@{rpmSupport=$true;lease=@{side=2;rpmCheck=$check}}
$state=@{mode=0;rpmCheck=@{active=$true};boost=@(0,0,0,0);rpm=@(3000,3000,3000,3000)}
function Test-YmccWriteWindow {return $true}
function Read-YmccFirmware {return 0}
function Get-YmccSupply {return @{ac='Online'}}
$log=@{up=0;down=0;times=@(-1L,-1L,-1L,-1L)}
function Set-YmccFirmware($b,$kind,$level,$slot){
    $diff=$level-$check.targets[$slot]
    $time=$cfg.clock.ElapsedMilliseconds
    if($kind -ne 'boost' -or $slot -notin 0,1,2,3 -or $level -lt 35 -or $level -gt 100 -or
       $time-$cfg.last -lt 3500 -or $log.times[$slot] -eq $time){throw 'range, rate or duplicate'}
    $log.times[$slot]=$time
    if($diff -ge 4 -and $diff -le 18){$log.up++}
    elseif($diff -eq -4 -and $cfg.cool[$slot] -ge 0 -and $time-$cfg.cool[$slot] -ge 15000){
        if(($slot -lt 2 -and $state.cpu -ge 82) -or ($slot -ge 2 -and $state.gpu -ge 68)){throw 'decline when hot'}
        $log.down++
    }else{throw 'unexpected step'}
}
$view=New-Object PSObject
$view|Add-Member ScriptMethod ReadInt32 {param($pos) 1}
$random=[Random]::new(2579)
$seconds=3600*$Hours
for($j=1;$j -le $seconds;$j++){
    $cfg.clock.ElapsedMilliseconds=[long]$j*1000
    $phase=[int][Math]::Floor(($j%600)/100)
    $state.cpu=@(50,80,90,70,64,53)[$phase]+$random.Next(-2,3)
    $state.gpu=@(38,48,74,75,51,44)[$phase]+$random.Next(-2,3)
    for($i=0;$i -lt 4;$i++){$state.rpm[$i]=1600+25*$check.targets[$i]+$random.Next(-9,10)}
    $outcome=Step-YmccCurve $board $state $null $view 1
    if($outcome -or $board.guard){throw "failed at second $j $outcome"}
    if($j%300 -eq 0){Start-Sleep -Milliseconds 50}
}
if(!$log.up -or !$log.down -or !$cfg.changes){throw 'missing transitions'}
"PASS $Hours simulated hours, $seconds samples, $($cfg.changes) change cycles, $($log.up) increases and $($log.down) decreases across four simulated channels"
