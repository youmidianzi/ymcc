# Pure fixture. No system sensor access, device command or elevation.
$ErrorActionPreference='Stop'
$app=Split-Path $PSScriptRoot
. (Join-Path $app 'YMCC-Sensors.ps1') -Library
$script:mock='ready'
$script:probeCount=0
$script:testPc=$null
$script:ops=[Collections.Generic.List[int]]::new()
function Get-CimInstance([string]$ClassName,$Namespace,$Property,$OperationTimeoutSec,$ErrorAction) {
    switch($ClassName){
        'Win32_ComputerSystem' {
            if($script:testPc){return $script:testPc}
            return @{Manufacturer='Alienware';Model=$(if($script:mock -eq 'other'){'another notebook'}else{'Alienware 16 Area-51 AA16250'})}
        }
        'AWCCWmiMethodFunction' {
            $script:probeCount++
            if($script:mock -eq 'denied'){throw [UnauthorizedAccessException]::new()}
            if($script:mock -eq 'absent'){return}
            if($script:mock -eq 'ambiguous'){return @(@{unit='simulated'},@{unit='simulated'})}
            return @{unit='simulated'}
        }
        default {throw "Unexpected class $ClassName"}
    }
}
function Invoke-CimMethod($InputObject,$MethodName,$Arguments,$OperationTimeoutSec,$ErrorAction){
    if($MethodName -ne 'Thermal_Information' -or $InputObject.unit -ne 'simulated'){throw 'Unexpected method'}
    $x=$Arguments.arg2
    $script:ops.Add($x)
    $key=$x -shr 8
    if($script:mock -eq 'timeout' -and $x -eq 13061){throw [TimeoutException]::new()}
    if($script:mock -eq 'duplicate' -and $x -eq 771){return @{argr=0x106}}
    $v=switch($x -band 255){
        2 {if($script:mock -eq 'invalid'){0xFEFE}elseif($script:mock -eq 'four'){0x5000204}else{0x5000202}}
        3 { if($script:mock -eq 'four'){@(0x32,0x33,0x34,0x35,0x106,0x101)[$key]}else{@(0x32,0x33,0x106,0x101)[$key]} }
        4 {if($script:mock -eq 'range'){4500}else{65}}
        5 {if($script:mock -eq 'four'){@(2180,2460,1840,1960)[$key-0x32]}elseif($key -eq 0x32){0}elseif($script:mock -eq 'range'){[uint32]::MaxValue}else{2350}}
        default {throw 'Unexpected op'}
    }
    return @{argr=$v}
}
function Assert-True($condition,$where){if(!$condition){throw $where}}
$cache=@{}
$sample=Get-YmccSensorSample $cache
Assert-True ($sample.state -eq 'ok' -and $sample.cpu -eq 65 -and ($sample.fans -join ',') -eq '0,2350') ("sample "+($sample|ConvertTo-Json -Compress))
Assert-True (($ops -join ',') -eq '2,3,259,515,771,260,12805,13061') "wrong reads $ops"
$ops.Clear()
$script:mock='range'
$bad=Get-YmccSensorSample $cache
Assert-True ($null -eq $bad.cpu -and $bad.fans[0] -eq 0 -and $null -eq $bad.fans[1] -and $bad.fans.Count -eq 2) 'bad sentinel handling'
Assert-True ($ops.Count -eq 3) 'device table not cached'
$script:mock='denied'
$limited=@{}
Assert-True ((Get-YmccSensorSample $limited).state -eq 'denied') 'denied'
$script:mock='ready'
Assert-True ((Get-YmccSensorSample $limited).state -eq 'denied') 'permission loop'
$script:mock='other'
Assert-True ((Get-YmccSensorSample @{}).state -eq 'unsupported') 'wrong model'
$script:mock='invalid'
Assert-True ((Get-YmccSensorSample @{}).state -eq 'unavailable') 'bad descriptor'
'PASS read-only sensor IDs, cached table, zero RPM vs missing, permission backoff, wrong model and invalid data'
$script:testPc=@{Manufacturer='Dell Inc.';Model='Dell Latitude 7450';PCSystemType=2}
foreach($reason in 'absent','ambiguous'){
    $script:mock=$reason;$localCache=@{};$before=$script:probeCount;$ops.Clear()
    $state=Get-YmccSensorSample $localCache
    $script:mock='ready'
    Assert-True ($state.state -eq $reason -and (Get-YmccSensorSample $localCache).state -eq $reason -and
        !$ops.Count -and $script:probeCount -eq ($before+1)) "unsafe $reason retry"
}
$script:mock='duplicate'
Assert-True ((Get-YmccSensorSample @{}).state -eq 'unavailable') 'duplicate temperature IDs'
$script:mock='ready';$localCache=@{}
$fresh=Get-YmccSensorSample $localCache
Assert-True (($fresh.fans -join ',') -eq '0,2350' -and !$fresh.roles -and $null -eq $fresh.mode) 'Dell read-only channel discovery'
$script:mock='timeout'
$late=Get-YmccSensorSample $localCache
Assert-True ($late.state -eq 'timeout' -and !$late.fans.Count -and $null -eq $late.cpu -and !$localCache.device) 'no partial frame'
$script:mock='four';$localCache.pause=[datetime]::MinValue
Assert-True ((Get-YmccSensorSample $localCache).fans.Count -eq 4) 'rediscovery after timeout'
'PASS missing and multiple interfaces, duplicate IDs, failed frame and rediscovery'
$before=$script:probeCount
foreach($script:testPc in @(
    @{Model='Alienware 16 Area-51 AA16250';PCSystemType=2},
    @{Model='Alienware 16 Area-51 AA16250 AC16251';Manufacturer='Alienware';PCSystemType=2},
    @{Model='Dell G5 5090';Manufacturer='Dell Inc.';PCSystemType=1},
    @{Model='XPS 13 DX13260';Manufacturer='Dell Inc.';PCSystemType=2}
)){
    Assert-True ((Get-YmccSensorSample @{}).state -eq 'unsupported' -and $before -eq $script:probeCount) 'unexpected firmware query'
}
$script:testPc=$null
'PASS no automatic access on absent vendor, identity conflict, desktop or DX13260'
foreach($m in 'Alienware 16 Area-51 AA16250','Alienware 18 Area-51 AA18250','Alienware x15 R2','Alienware x16 R1','m16R1','Alienware m18 R1 AMD','m18r2'){
    Assert-True ((Get-YmccFanSlots $m) -eq 4) "model $m"
}
foreach($m in 'Alienware m16 R2','Alienware 16X Area-51','Dell G16 7630','unknown'){
    Assert-True ((Get-YmccFanSlots $m) -eq 0) "unexpected model $m"
}
$script:mock='four'
$four=Get-YmccSensorSample @{}
Assert-True (($four.fans -join ',') -eq '2180,2460,1840,1960') 'four independent readings'
$sessionKey=[guid]::NewGuid().ToString('N')
$map=[IO.MemoryMappedFiles.MemoryMappedFile]::CreateNew("Local\YMCC-Test-$sessionKey",64)
$view=$map.CreateViewAccessor(0,64)
try{
    foreach($reason in 'denied','absent','ambiguous','timeout','unsupported'){
        Publish-YmccSensorSample $view @{state=$reason;at=[datetime]::UtcNow.Ticks;fans=@()}
        Assert-True ((Receive-YmccSensorSample $view).state -eq $reason) "shared status $reason"
    }
    Publish-YmccSensorSample $view $four
    Assert-True (((Receive-YmccSensorSample $view).fans -join ',') -eq '2180,2460,1840,1960') 'four sensor transport'
    'PASS four fan profiles and four independent RPM channels'
    Publish-YmccSensorSample $view $sample
    $result=Receive-YmccSensorSample $view
    Assert-True ($result.cpu -eq 65 -and ($result.fans -join ',') -eq '0,2350') 'shared sensor block'
    Publish-YmccSensorSample $view $bad
    $result=Receive-YmccSensorSample $view
    Assert-True ($null -eq $result.cpu -and $result.fans.Count -eq 2 -and $null -eq $result.fans[1]) 'shared nulls'
    $view.Write(8,[datetime]::UtcNow.AddSeconds(-12).Ticks)
    Assert-True ($null -eq (Receive-YmccSensorSample $view)) 'stale readings'
    $view.Write(8,[datetime]::UtcNow.Ticks)
    $view.Write(16,[int]75)
    Assert-True ($null -eq (Receive-YmccSensorSample $view)) 'out-of-bounds fan data'
}finally{$view.Dispose();$map.Dispose()}
'PASS session transport, stale and malformed samples'
$tree=[Management.Automation.Language.Parser]::ParseFile((Join-Path $app 'AlienFX-Studio.ps1'),[ref]$null,[ref]$null)
$tree.FindAll({param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -in @('Update-MediaMetrics','Get-HomeThermal')},$true) | ForEach-Object{. ([scriptblock]::Create($_.Extent.Text))}
function Update-Gpu {$script:Gpu.name='demo';$script:Gpu.sampledAt=Get-Date}
function Update-Sys {$script:Sys.cpu=23;$script:Sys.sampledAt=Get-Date}
$script:ThermalProbe=Join-Path $app 'YMCC-Sensors.ps1'
try {
    # Provide an isolated probe definition for the private runspace.
    $fixture=Join-Path $PSScriptRoot ("ymcc-probe-$sessionKey.ps1")
    $script:ThermalProbe=$fixture
    $body='param([switch]$Library)' + [Environment]::NewLine + 'function Get-YmccSensorSample($cache){@{cpu=61;fans=@(0,2600);state="ok";at=[datetime]::UtcNow.Ticks.ToString()}}'
    [IO.File]::WriteAllText($fixture,$body)
    Update-MediaMetrics
    Assert-True ($MetricsWorker.pending.AsyncWaitHandle.WaitOne(3000)) 'async timeout'
    Update-MediaMetrics
    $sample=Get-HomeThermal
    Assert-True ($sample.cpu -eq 61 -and ($sample.fans -join ',') -eq '0,2600' -and $Sys.cpu -eq 23 -and !$MetricsWorker.pending) ("worker state "+($sample|ConvertTo-Json -Compress)+" worker="+($Sys|ConvertTo-Json -Compress)+' error='+$MetricsWorker.shell.Streams.Error)
    $Sys.thermal.at=[datetime]::UtcNow.AddSeconds(-20).Ticks.ToString()
    $sample=Get-HomeThermal
    Assert-True ($sample.state -eq 'stale' -and $null -eq $sample.cpu -and !$sample.fans.Count) 'stale status'
}finally{
    if($MetricsWorker){$MetricsWorker.shell.Dispose()}
    if($fixture -and [IO.File]::Exists($fixture)){[IO.File]::Delete($fixture)}
}
'PASS non-blocking home telemetry and expiry'
