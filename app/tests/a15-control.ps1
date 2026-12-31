# Offline DA15260 controller tests. Mock every system/hardware call.
$ErrorActionPreference='Stop'
. (Join-Path $PSScriptRoot '..\mobile\test-board.ps1') -Definitions
function Start-Sleep($Milliseconds){}
function Get-CimInstance($ClassName,$Property,$OperationTimeoutSec,$ErrorAction){
    switch($ClassName){
        'Win32_BaseBoard'{@{Product=$script:product}}
        'Win32_BIOS'{@{SMBIOSBIOSVersion=$script:version}}
        default{throw 'real CIM forbidden'}
    }
}
function Get-YmccSupply {return @{ac=$script:power}}
$script:product='0N99DK';$script:version='1.5.0';$script:power='Online'
$pc=@{Model='Alienware 15 DA15260';Manufacturer='Alienware';PCSystemType=2}
function New-A15Fixture {
    $b=New-Fixture A15
    Initialize-YmccA15 $b $pc
    return $b
}
function Test-YmccWriteWindow($b){return !$b.guard.revoked}
function Invoke-A15Fixture($b,$kind,$value=0,$levels=@()){
    $s=Get-YmccBoardState $b
    return Invoke-YmccAdjustment $b $kind $value 0 $s.rev $levels
}
$script:version='1.5.1'
$b=New-A15Fixture
Assert-Board (!$b.trial -and (Invoke-A15Fixture $b 8) -eq 'invalid') 'different BIOS blocked'
$script:product='unknown';$script:version='1.5.0'
Assert-Board (!(New-A15Fixture).trial) 'unknown mainboard blocked'
$script:product='0N99DK'
$device=(New-Fixture A15).device
$b=New-YmccBoard $pc $device -Inventory
Initialize-YmccA15 $b $pc
Assert-Board ($b.readOnly -and !$b.trial -and !$device.mockState.writes.Count) 'inventory never opens a trial'
$device.mockState.ids[4]=[uint32]::MaxValue
$b=New-YmccBoard $pc $device
Initialize-YmccA15 $b $pc
Assert-Board (!$b.trial -and !$device.mockState.writes.Count) 'balanced fallback cannot repair a partial descriptor for validation'
$b=New-Fixture A15;$b.roles=@('gpu','cpu')
Initialize-YmccA15 $b $pc
Assert-Board (!$b.trial) 'channel mismatch blocked'
$b=New-A15Fixture;$f=$script:fixture
$s=Get-YmccBoardState $b
Assert-Board ($s.trial.ready -and $s.readOnly -and !$s.canBoost -and !$s.canGame -and !$s.canOffset) 'trial starts read only'
foreach($k in 1..9){Assert-Board ((Invoke-A15Fixture $b $k) -eq 'invalid') "no grant, operation $k denied"}
$b.guard=@{side=1}
Assert-Board ((Invoke-A15Fixture $b 8) -eq 'invalid' -and (Invoke-A15Fixture $b 9) -eq 'invalid') 'phone cannot initiate validation'
$b.guard.side=2
$script:power='Offline'
Assert-Board ((Invoke-A15Fixture $b 8) -eq 'invalid') 'battery blocks validation'
$script:power='Online';$f.cpu=78
Assert-Board ((Invoke-A15Fixture $b 9) -eq 'invalid') 'warm system blocks validation'
$f.cpu=45;$f.mode=171
Assert-Board ((Invoke-A15Fixture $b 8) -eq 'invalid' -and !$f.writes.Count) 'externally enabled G is not permission'
$f.mode=160
Assert-Board ((Invoke-A15Fixture $b 8) -eq 'ok' -and ($f.writes -join ',') -eq '43777,40961') 'confirmed PC G roundtrip once'
$s=Get-YmccBoardState $b
Assert-Board ($s.canGame -and !$s.canBoost -and !$s.canProfile -and !$s.canOffset) 'G alone, no other grants'
Assert-Board ((Invoke-A15Fixture $b 8) -eq 'invalid' -and (Invoke-A15Fixture $b 5 3) -eq 'invalid') 'no duplicate test or CPU offset'
$b.guard.side=1
Assert-Board ((Invoke-A15Fixture $b 2 1) -eq 'ok' -and $f.mode -eq 171) 'paired user can enable validated G'
Assert-Board ((Invoke-YmccAdjustment $b 2 0 0 $s.rev) -eq 'changed') 'old revision rejected'
$script:power='Offline'
Assert-Board ((Invoke-A15Fixture $b 2 0) -eq 'ok' -and $f.mode -eq 160) 'can leave G on battery'
$script:power='Online'
$b.guard.side=2
Assert-Board ((Invoke-A15Fixture $b 9) -eq 'ok' -and $f.mode -eq 160 -and ($f.writes[-4..-1] -join ',') -eq '1,1651202,1979138,40961') 'custom, fixed CPU/GPU probe, balance'
$b.guard.side=1
Assert-Board ((Invoke-A15Fixture $b 6 2 @(0,0)) -eq 'invalid' -and !$b.lease) 'no custom mode for unchanged settings'
Assert-Board ((Invoke-A15Fixture $b 6 2 @(40,55)) -eq 'ok' -and $f.mode -eq 0 -and $f.boost[51] -eq 55) 'independent validated vector'
Assert-Board ((Invoke-A15Fixture $b 2 1) -eq 'invalid') 'G blocked while manual'
Assert-Board ((Invoke-A15Fixture $b 6 2 @(42,61)) -eq 'ok' -and $f.boost[50] -eq 42) 'repeat adjustment with fresh revision'
$script:power='Offline'
Assert-Board (!(Get-YmccBoardState $b).canBoost -and (Invoke-A15Fixture $b 4) -eq 'ok' -and $f.mode -eq 160) 'AC loss releases boost'
$script:power='Online'
$b=New-A15Fixture;$b.guard=@{side=2};$f=$script:fixture;$f.reject=51
Assert-Board ((Invoke-A15Fixture $b 9) -eq 'unconfirmed' -and !$b.trial.fans -and $f.mode -eq 160 -and $f.writes.Count -eq 4) 'partial failure rolls back once without a grant'
$f.stuck=$true
Assert-Board ((Invoke-A15Fixture $b 8) -eq 'unconfirmed' -and !$b.trial.game -and $f.mode -eq 160) 'unacknowledged G stays locked'
$f.stuck=$false;$f.failRestore=$true
Assert-Board ((Invoke-A15Fixture $b 8) -eq 'restore' -and $b.trial.fault -and !(Get-YmccBoardState $b).canGame) 'failed restore locks controller'
$b=New-A15Fixture;$b.guard=@{side=2}
Assert-Board ((Invoke-A15Fixture $b 9) -eq 'ok' -and !$b.trial.game -and (Get-YmccBoardState $b).canBoost) 'fan validation independent of G'
Assert-Board ((Invoke-A15Fixture $b 6 2 @(40,101)) -eq 'invalid' -and (Invoke-A15Fixture $b 3 55) -eq 'invalid') 'invalid or partial vectors blocked'
Assert-Board (!(New-A15Fixture).trial.fans) 'new session starts locked'
