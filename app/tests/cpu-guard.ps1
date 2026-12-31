# Offline fixtures only. No real WMI calls.
$ErrorActionPreference='Stop'
. (Join-Path (Split-Path $PSScriptRoot) 'mobile\test-board.ps1') -Definitions
function Start-Sleep($Milliseconds){}
foreach($item in @(
    @{name='Intel(R) Core(TM) Ultra 9 290HX Plus';cap=105},
    @{name='Intel(R) Core(TM) Ultra 9 275HX';cap=105},
    @{name='Intel(R) Core(TM) 7 240H';cap=100},
    @{name='Intel(R) Core(TM) Ultra 7 258V';cap=100},
    @{name='13th Gen Intel(R) Core(TM) i9-13980HX';cap=100},
    @{name='Intel(R) Core(TM) i9-14900HX';cap=100},
    @{name='Intel(R) Core(TM) Ultra 9 290HX';cap=$null},
    @{name='Test Intel Core Ultra 9 290HX Plus';cap=$null},
    @{name='Intel(R) Core(TM) Ultra 7 275HX';cap=$null},
    @{name='';cap=$null}
)){
    Assert-Board ((Resolve-YmccCpuLimit $item.name) -eq $item.cap) "exact match $($item.name) = $($item.cap)"
}
function Get-YmccCpuName {return $script:cpuName}
foreach($name in 'Intel Core i9-14900HX','Intel Core 7 240H','Intel Core Ultra 7 258V','unknown'){
    $script:cpuName=$name
    $b=New-Fixture
    $s=Get-YmccBoardState $b
    $answer=Invoke-YmccAdjustment $b 5 0 0 $s.rev
    $blocked=$false
    try{Set-YmccFirmware $b offset 0}catch{$blocked=$true}
    Assert-Board ($blocked -and !$s.canOffset -and $answer -eq 'invalid' -and !$fixture.writes.Count -and $s.rpm.Count -eq 4) "105 rejected for $name, monitoring preserved"
}
$fixture.max=100
$b=New-YmccBoard @{Manufacturer='Dell Inc.';Model='Alienware 16 Area-51 AA16250'} $b.device
Assert-Board (!(Get-YmccBoardState $b).canOffset) 'unknown CPU blocked even at 100'
$script:cpuName='Intel Core i9-14900HX'
$b=New-YmccBoard @{Manufacturer='Dell Inc.';Model='Alienware 16 Area-51 AA16250'} $b.device
$s=Get-YmccBoardState $b
Assert-Board ($s.canOffset -and $s.max -eq 100 -and (Invoke-YmccAdjustment $b 5 5 0 $s.rev) -eq 'ok' -and $fixture.offset -eq 5) 'verified 100 ceiling, target 95'
$script:cpuName='Intel Core Ultra 9 290HX Plus'
$b=New-YmccBoard @{Manufacturer='Dell Inc.';Model='Alienware 16 Area-51 AA16250'} $b.device
$s=Get-YmccBoardState $b
Assert-Board ($s.max -eq 100 -and $s.canOffset -and $s.cpuLimit -eq 105) 'lower OEM ceiling wins'
$fixture.max=105
$before=$fixture.writes.Count
$answer=Invoke-YmccAdjustment $b 5 3 0 $s.rev
Assert-Board ($answer -ne 'ok' -and $before -eq $fixture.writes.Count) 'firmware ceiling changed since preview, no write'
$fixture.max=100
$fixture.cpu=$null
Assert-Board (!(Get-YmccBoardState $b).canOffset) 'missing temperature blocks adjustment'
