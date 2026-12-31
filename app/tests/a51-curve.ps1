# Offline only. No firmware provider, monitor, network or elevation.
$ErrorActionPreference='Stop'
. (Join-Path $PSScriptRoot '..\mobile\A51-Curve.ps1')
function Check($ok,$description){if(!$ok){throw $description};"PASS $description"}
$pts=[int[]]@(35,45,55,75,100, 36,46,56,76,99, 37,47,57,77,98, 38,48,58,78,97)
Check (Test-YmccCurve $pts) 'four independent channels'
Check (!(Test-YmccCurve $pts[1..19])) 'missing anchor'
foreach($v in 34,101,44){
    $bad=$pts.Clone();$bad[2]=$v
    Check (!(Test-YmccCurve $bad)) "invalid or descending $v"
}
Check (((Get-YmccCurveLevels $pts 56 63) -join ',') -eq '40,41,67,68') 'two independent temperature axes'
Check (((Get-YmccCurveLevels $pts 1 99) -join ',') -eq '35,36,98,97') 'end stops'
$state=@{cpu=72;gpu=58;rpm=@(3000,3000,3000,3000);rpmCheck=@{ready=$true;active=$true};mode=0}
$board=@{rpmSupport=$true;guard=@{side=1}}
function Invoke-YmccRpmCheck {throw 'must not reach hardware'}
Check ((Start-YmccCurve $board $state $pts) -eq 'invalid') 'phone cannot own desk curve'
$board.guard.side=2;$board.rpmSupport=$false
Check ((Start-YmccCurve $board $state $pts) -eq 'invalid') 'unsupported device denied'
$board.rpmSupport=$true
Check ((Start-YmccCurve $board $state $bad) -eq 'invalid') 'reject bad draft before first write'
$cfg=@{points=$pts;last=0L;cool=@(-1L,-1L,-1L,-1L);proof=@{};rises=@{};changes=0}
$check=@{targets=@(55,56,57,58);curve=$cfg;armed=$true}
function Plan([long]$time){(Get-YmccCurvePlan $check $state $time).levels -join ','}
$state.cpu=92
Check ((Plan 3499) -eq '55,56,57,58') 'minimum spacing'
Check ((Plan 3500) -eq '73,74,57,58') 'rise cap and unchanged GPU'
$state.cpu=73
Check ((Plan 3501) -eq '55,56,57,58') 'ignore small fluctuations'
$state.cpu=50
Check ((Plan 4000) -eq '55,56,57,58' -and (Plan 18999) -eq '55,56,57,58') 'no early drop'
$state.cpu=72;$null=Plan 19000
$state.cpu=55
Check ((Plan 20000) -eq '55,56,57,58') 'rebound resets cooling timer'
Check ((Plan 35000) -eq '51,52,57,58') 'slow decline after 15s'
$state.cpu=82
$check.targets=@(95,95,57,58)
Check ((Plan 51000) -eq '95,95,57,58') 'no decline when hot'
$cfg.proof[0]=@{at=51000;min=3080;hits=0}
$state.rpm[0]=3085;$null=Plan 52000
$state.rpm[0]=3010;$null=Plan 53000
Check ($cfg.proof[0].hits -eq 0) 'one spike is insufficient'
$state.rpm[0]=3100;$null=Plan 54000;$null=Plan 55000
Check (!$cfg.proof.Count) 'two successive tach samples'
$cfg.proof[0]=@{at=55000;min=3080;hits=1}
Check ((Get-YmccCurvePlan $check $state 63001).reason -eq 'noResponse') 'late proof rejected'
$cfg.proof.Clear()
$board.lease=@{side=2;rpmCheck=$check}
$board.guard=$null
$state.rpmCheck.guard='gpuLimit'
Check ((Step-YmccCurve $board $state $null $null 1) -eq 'blocked') 'guard forbids further adjustments'
$state.rpmCheck.guard=''
$board.lease.side=1
Check ((Step-YmccCurve $board $state $null $null 1) -eq 'blocked') 'owner mismatch'
$board.lease.side=2
$cfg.clock=@{ElapsedMilliseconds=65000L}
$state.cpu=77
$check.targets=@(55,56,57,58)
$state.boost=$check.targets.Clone()
$view=New-Object PSObject
$view|Add-Member ScriptMethod ReadInt32 {param($pos) 3}
Check (!(Step-YmccCurve $board $state $null $view 2) -and $check.exact -and !$cfg.changes) 'new pending request preempts ramp'
$seen=[Collections.ArrayList]::new()
function Test-YmccWriteWindow {return $true}
function Read-YmccFirmware {return 0}
function Get-YmccSupply {return @{ac='Online'}}
function Set-YmccFirmware($b,$kind,$level,$slot){[void]$seen.Add("$kind/$level/$slot")}
$state.cpu=74
$null=Step-YmccCurve $board $state $null $view 3
Check (($seen -join ',') -eq 'boost/59/0,boost/60/1' -and !$cfg.proof.Count) 'write changed channels only'
$state.cpu=77;$cfg.clock.ElapsedMilliseconds+=4000
$null=Step-YmccCurve $board $state $null $view 3
Check ($cfg.proof.Count -eq 2 -and $cfg.proof[0].min -eq 3180 -and !$board.guard) 'small upward steps accumulate and require proof'
$cfg.clock.ElapsedMilliseconds+=8000
Check ((Step-YmccCurve $board $state $null $view 3) -eq 'noResponse' -and $seen.Count -eq 4) 'no blind retries'
