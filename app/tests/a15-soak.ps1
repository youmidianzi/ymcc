# Virtual time and simulated rotors. No hardware access or background control.
$ErrorActionPreference='Stop'
. (Join-Path $PSScriptRoot '..\mobile\A15-Control.ps1')
. (Join-Path $PSScriptRoot '..\mobile\A51-Curve.ps1')
$cfg=@{points=@(35,46,62,81,100,35,47,64,83,100);last=0L;cool=@(-1L,-1L);proof=@{};rises=@{};changes=0;clock=@{ElapsedMilliseconds=0L}}
$board=@{trial=@{fans=$true};lease=@{side=2;twin=@{curve=$cfg;targets=@(35,35)}}}
$s=@{mode=0;canBoost=$true;boost=@(35,35);maxRpm=@(6726,6726);rpm=@(1800,1850);rev=4}
$v=[pscustomobject]@{}
$v|Add-Member ScriptMethod ReadInt32 {param($pos) 1}
$random=[Random]::new(15260)
function Test-YmccWriteWindow {return $true}
function Invoke-YmccAdjustment($b,$kind,$count,$slot,$rev,$levels){
    $change=$levels[0]-$s.boost[0]
    if(!$b.guard.twinStep -or $kind -ne 6 -or $count -ne 2 -or $slot -ne 0 -or $rev -ne $s.rev -or
       $levels[0] -ne $levels[1] -or $levels[0] -lt 35 -or $levels[0] -gt 100 -or
       $cfg.clock.ElapsedMilliseconds-$cfg.last -lt 3500){throw "unexpected command at $j"}
    if($change -lt 0){
        if($change -ne -4 -or $s.cpu -ge 75 -or $s.gpu -ge 68 -or $cfg.cool[0] -lt 0 -or
           $cfg.clock.ElapsedMilliseconds-$cfg.cool[0] -lt 15000){throw "unexpected decline at $j"}
    }elseif($change -lt 4 -or $change -gt 18){throw "unexpected rise at $j"}
    $s.boost=$levels.Clone();$s.rev++
    return 'ok'
}
for($j=1;$j -le 32400;$j++){
    $cfg.clock.ElapsedMilliseconds=[long]$j*1000
    $phase=[int][math]::Floor(($j%600)/100)
    $s.cpu=@(45,80,55,76,61,52)[$phase]+$random.Next(-2,3)
    $s.gpu=@(38,43,74,66,55,41)[$phase]+$random.Next(-2,3)
    foreach($i in 0,1){$s.rpm[$i]=1500+29*$s.boost[$i]+$random.Next(-10,11)}
    $why=Step-YmccA15Curve $board $s $null $v 1
    if($why -or $board.guard){throw "unexpected stop at $j $why"}
}
if($cfg.changes -lt 100){throw 'no response to simulated load'}
"PASS A15 9 simulated hours, 32400 samples, $($cfg.changes) synchronized changes"
