# Pure guide tests. Do not call a driver, open a window or request elevation.
$ErrorActionPreference='Stop'
. (Join-Path $PSScriptRoot '..\YMCC-Models.ps1')
. (Join-Path $PSScriptRoot '..\mobile\A15-Guide.ps1')
function Check-Guide($pass,$message){if(!$pass){throw $message};"PASS $message"}
$pc=@{Model='Alienware 15 DA15260';Manufacturer='Alienware';PCSystemType=2}
$g=New-A15Guide $pc
Check-Guide ($g.eligible -and !$g.next) 'A15 identified with no permission on launch'
foreach($sample in 'Alienware 16 Area-51 AA16250','Alienware 15 DA15260X','DA15260','Alienware 16 AC16250','XPS 13 DX13260'){
    $other=$pc.Clone();$other.Model=$sample
    Check-Guide (!(New-A15Guide $other).eligible) "no quick write entry for $sample"
}
$other=$pc.Clone();$other.PCSystemType=1
Check-Guide (!(New-A15Guide $other).eligible) 'reject non-mobile chassis'
$other=$pc.Clone();$other.Manufacturer='other'
Check-Guide (!(New-A15Guide $other).eligible) 'reject mismatched manufacturer'
$c=@{state='ready';rev=2;layout='ALIENWARE15DA15260/50.51/cpu.gpu';mode=160;cpu=42;gpu=40;stamp=10L
    boost=@(0,0);rpm=@(1980,2200);trial=@{ready=$true;game=$false;fans=$false;fault=$false}}
$g.next='checkG';$g.expires=20000
Check-Guide (!(Pop-A15GuidePrompt $g @{state='loading'} 5 $true $false) -and $g.next) 'loading waits'
Check-Guide (!(Pop-A15GuidePrompt $g $c 10 $false $false) -and $g.next) 'no prompt in background'
Check-Guide ((Pop-A15GuidePrompt $g $c 20 $true $false) -eq 'checkG' -and !$g.next) 'one confirmation offered'
Check-Guide (!(Pop-A15GuidePrompt $g $c 25 $true $false)) 'cancel has no automatic retry'
$g.next='checkG'
Check-Guide (!(Pop-A15GuidePrompt $g $c 20000 $true $false) -and !$g.next) 'expired intent'
$cmd=@{action=@{kind='checkG'};sequence=1;receipt=@{ack=1;result='ok'}}
Set-A15GuideReceipt $g $cmd $c 100
Check-Guide (!$g.next) 'receipt alone does not grant G'
$c.trial.game=$true
foreach($result in 'restore','unconfirmed','invalid','changed'){
    $cmd.receipt.result=$result
    Set-A15GuideReceipt $g $cmd $c 100
    Check-Guide (!$g.next) "stop on $result"
}
$cmd.receipt.result='ok';$cmd.receipt.ack=2
Set-A15GuideReceipt $g $cmd $c 100
Check-Guide (!$g.next) 'stale sequence blocked'
$cmd.receipt.ack=1
foreach($key in 'mode','boost','rev','layout','trial','game','manual'){
    Set-A15GuideReceipt $g $cmd $c 100
    $diff=$c.Clone();$diff.stamp++
    $diff[$key]=@{mode=171;boost=@(25,0);rev=9;layout='other';trial=@{ready=$false;fault=$true};game=$true;manual=$true}[$key]
    Check-Guide (!(Pop-A15GuidePrompt $g $diff 200 $true $false) -and !$g.next) "abort on changed $key"
}
Set-A15GuideReceipt $g $cmd $c 100
Check-Guide (!(Pop-A15GuidePrompt $g $c 200 $true $false) -and $g.next) 'wait for a distinct post-restore sample'
$c.stamp++
Check-Guide ((Pop-A15GuidePrompt $g $c 2300 $true $false) -eq 'checkFans' -and !$g.next) 'fresh balanced sample allows one fan confirmation'
$cmd.action.kind='checkFans';$c.trial.fans=$true
Set-A15GuideReceipt $g $cmd $c 3000
Check-Guide (!$g.next) 'no repeated prompt after completion'
$c.fanGuard='battery'
Check-Guide ((Get-A15GuideHint $c) -match '接通电源') 'AC guidance'
$c.fanGuard='';$c.cpu=70
Check-Guide ((Get-A15GuideHint $c) -match '70°C') 'idle guidance'
$c.trial.fault=$true
Check-Guide ((Get-A15GuideHint $c) -match '立即') 'restore warning takes priority'
$g.report=Join-Path ([IO.Path]::GetTempPath()) ('ymcc-quick-'+[guid]::NewGuid().ToString('N')+'.txt')
$target=$g.report
try{
    $c.token='SENSITIVE';$c.serial='SENSITIVE';$c.layout='SENSITIVE'
    Write-A15GuideRecord $g $c 'checkFans restore'
    $data=[IO.File]::ReadAllText($target)
    Check-Guide ($data -match 'checkFans restore' -and $data -match '1980/2200' -and $data -notmatch 'SENSITIVE') 'whitelisted report'
}finally{if([IO.File]::Exists($target)){Remove-Item -LiteralPath $target}}
