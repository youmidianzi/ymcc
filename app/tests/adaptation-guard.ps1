# Offline only. test-board replaces Invoke-CimMethod with an in-memory controller.
$ErrorActionPreference='Stop'
. (Join-Path $PSScriptRoot '..\mobile\test-board.ps1') -Definitions
function Get-YmccCpuName { 'Intel(R) Core(TM) Ultra 9 290HX Plus' }
function Get-YmccSupply { @{ac='Online'} }
function Get-CimInstance { throw 'Unexpected system query in adaptation fixture' }
function Get-YmccLocalComputer { throw 'Use the supplied fixture identity' }
function Start-Sleep($Milliseconds) {}

# All commands use plausible values so the test cannot pass just by rejecting malformed input.
function Test-AdaptationWriteGuards($board,$state,$label) {
    $gameTarget=if($state.game){0}else{1}
    $values=@(161,$gameTarget,45,0,5,4,0,0,0,4,20)
    foreach($kind in 1..11){
        $levels=@()
        if($kind -in 6,10){$levels=@(45,50,55,60)}
        if($kind -eq 11){$levels=@(40,50,60,70,80)*4}
        $result=Invoke-YmccAdjustment $board $kind $values[$kind-1] 0 $state.rev $levels
        if($result -ne 'invalid' -or $board.device.mockState.writes.Count){
            throw "FAIL $label command $kind returned $result or attempted a write"
        }
    }
    foreach($request in @(
        @{kind='profile';value=161}, @{kind='profile';value=171},
        @{kind='profile';value=0},   @{kind='profile';value=160},
        @{kind='boost';value=45},    @{kind='offset';value=5}
    )){
        $blocked=$false
        try{Set-YmccFirmware $board $request.kind $request.value 0}
        catch{
            if($_.Exception.Message -ne 'read only'){throw}
            $blocked=$true
        }
        if(!$blocked -or $board.device.mockState.writes.Count){
            throw "FAIL $label direct $($request.kind) $($request.value)"
        }
    }
}

# The same valid firmware advertises ordinary profiles, G, four fans and TCC.
$fixtureBoard=New-Fixture A51
$device=$fixtureBoard.device
$fake=$device.mockState
$reference=Get-YmccBoardState $fixtureBoard
Assert-Board ($device.fake -and $reference.canProfile -and $reference.canGame -and
    $reference.canBoost -and $reference.canBalance -and $reference.canOffset -and
    !$fake.writes.Count) 'positive control with complete mock firmware'

foreach($model in 'Unknown Dell notebook','Alienware Unknown','Alienware 16X Aurora AC16250',
    'Dell M16 R1','Dell G16 9999','Alienware m18 R9','Dell Latitude 7450',
    'Alienware 16 Area-51 AA16250 DA15260','Alienware Unknown AA16250',
    'Alienware 16 Area-51 AA162500','Dell XPS 13 DX13260',
    'Alienware 16 Aurora AC16250','Alienware 16X Aurora AC16251'){
    $vendor=if($model -like 'Alienware*'){'Alienware'}else{'Dell Inc.'}
    $pc=@{Manufacturer=$vendor;Model=$model;PCSystemType=2}
    $platform=Resolve-YmccPlatform $pc
    if(!$platform.limited){throw "FAIL $model must start in monitor mode"}
    foreach($mode in 160,171){
        $fake.mode=$mode
        $board=New-YmccBoard $pc $device
        Initialize-YmccA15 $board $pc
        Initialize-YmccRpmCheck $board $pc
        $state=Get-YmccBoardState $board
        if(!$board.readOnly -or !$state.readOnly -or $board.trial -or $board.rpmSupport -or
            $state.canProfile -or $state.canGame -or $state.canBoost -or $state.canBalance -or
            $state.canOffset -or $state.manual -or $fake.writes.Count){
            throw "FAIL $model mode $mode unexpectedly received control"
        }
        if($state.mode -ne $mode -or $state.game -ne ($mode -eq 171) -or
            $state.rpm.Count -ne 4 -or $state.rpm[0] -ne 0 -or $state.rpm[1] -ne 2400){
            throw "FAIL $model mode $mode lost read-only measurements"
        }
        Test-AdaptationWriteGuards $board $state "$model mode $mode"
    }
    Assert-Board (!$fake.writes.Count) "$model monitored in balance and G with zero writes"
}

foreach($model in 'Alienware 16 Area-51 AA16250','Alienware 18 Area-51 AA18250',
    'Dell G16 7630','Dell G15 5530','Alienware m16 R1','Alienware M17x R4'){
    $pc=@{Manufacturer='Dell Inc.';Model=$model;PCSystemType=2}
    $platform=Resolve-YmccPlatform $pc
    Assert-Board ($platform.family -eq 'classic' -and !$platform.limited) "preserve $model"
}
$other=@{Manufacturer='Other vendor';Model='Alienware 16 Area-51 AA16250';PCSystemType=2}
$rejected=$false
try{$null=New-YmccBoard $other $device}
catch{
    if($_.Exception.Message -ne 'unsupported'){throw}
    $rejected=$true
}
Assert-Board ($rejected -and !$fake.writes.Count) 'reject foreign vendor even with a matching model and firmware'
foreach($model in 'Dell M16 R1','Dell X14','Dell G16 9999','AA16250'){
    $pc=@{Manufacturer='Dell Inc.';Model=$model;PCSystemType=0}
    $platform=Resolve-YmccPlatform $pc
    $b=$null
    try{$b=New-YmccBoard $pc $device}catch{if($_.Exception.Message -ne 'unsupported'){throw}}
    Assert-Board ($platform.thermalPolicy -ne 'legacy' -and (!$b -or $b.readOnly)) "no authority from short alias $model"
}
foreach($pc in @(
    @{Manufacturer='Other vendor';Model='Other notebook';PCSystemType=2},
    @{Manufacturer='Dell Inc.';Model='Alienware Aurora R16';PCSystemType=1}
)){
    $platform=Resolve-YmccPlatform $pc
    Assert-Board (!$platform.limited -and !$platform.probe -and $platform.thermalPolicy -eq 'none') "peripheral UI without firmware $($pc.Model)"
}
$pc=@{Manufacturer='Alienware';Model='Alienware 16 Area-51 AA16250';PCSystemType=2}
$inventory=New-YmccBoard $pc $device -Inventory
Test-AdaptationWriteGuards $inventory (Get-YmccBoardState $inventory) 'A51 inventory'
Assert-Board ($inventory.readOnly -and !$fake.writes.Count) 'inventory cannot control a supported model'
$fake.ids[-1]=[uint32]::MaxValue
$b=New-YmccBoard $pc $device
Assert-Board ($b.readOnly -and !$fake.writes.Count) 'partial firmware enumeration blocks legacy writes'
