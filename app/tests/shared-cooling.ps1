# Real UI logic + simulated firmware. Run in the isolated worker fixture
# when the production controller is active. No elevation, network listener or hardware.
$ErrorActionPreference='Stop'
$app=Split-Path $PSScriptRoot
$mobile=Join-Path $app 'mobile'
. (Join-Path $mobile 'test-board.ps1') -Definitions
. (Join-Path $mobile 'Fixture.ps1') -TestPort 20000 -Definitions
. (Join-Path $mobile 'DesktopCooling.ps1')
. (Join-Path $app 'YMCC-Sensors.ps1') -Library
$ast=[Management.Automation.Language.Parser]::ParseFile((Join-Path $app 'AlienFX-Studio.ps1'),[ref]$null,[ref]$null)
$fn=$ast.Find({param($a) $a -is [Management.Automation.Language.FunctionDefinitionAst] -and $a.Name -eq 'Get-HomeThermal'},$false)
. ([scriptblock]::Create($fn.Extent.Text))
$script:gate=@{thermal=$null;token='mock';closing=$false;lastWrite=-5000}
$script:thermalHub=@{watch=$watch;thermal=$null}
$script:ThermalProbe='mock'
$script:Sys=@{sampledAt=[datetime]::Now;thermal=@{state='denied'}}
$script:CoolingMap=[IO.MemoryMappedFiles.MemoryMappedFile]::CreateNew(('Local\YMCC-ReadoutTest-'+[guid]::NewGuid().ToString('N')),64)
$script:CoolingView=$CoolingMap.CreateViewAccessor(0,64,[IO.MemoryMappedFiles.MemoryMappedFileAccess]::Read)
$thermalHub.telemetry=$CoolingMap.CreateViewAccessor(0,64)
function Wait-CoolingData($predicate){
    $until=$watch.ElapsedMilliseconds+5500
    do{
        if($mockJob.IsCompleted){$null=$mockRun.EndInvoke($mockJob);throw 'mock ended'}
        $d=Read-BridgeReply $thermalHub.thermal
        if($d -and (& $predicate $d)){return $d}
        Start-Sleep -Milliseconds 90
    }while($watch.ElapsedMilliseconds -lt $until)
    throw 'Missing mock acknowledgement'
}
function New-FanCommand($c,$values){
    return @{action=[pscustomobject]@{kind='fans';value=$values;slot=0;rev=$c.rev}}
}
try{
    Start-MockCooling
    $t=$gate.thermal;$gate.thermal=$null
    $t.shared=$true;$thermalHub.thermal=$t
    $panel=New-YmccFanModule $thermalHub
    $thermalHub.panel=$panel
    $initial=Wait-CoolingData {param($d) $d.info.state -eq 'ready'}
    & $panel {Poll-FanPanel}
    $snap=@{};Add-ThermalSnapshot $snap
    Assert-Board ($snap.cooling.state -eq 'locked' -and !$gate.thermal -and $t.panel) 'PC connection alone grants no phone control'
    Publish-YmccDesktopCooling $thermalHub
    $desktop=Get-HomeThermal
    Assert-Board ($desktop.shared -and $desktop.cpu -eq 76 -and $desktop.gpu -eq 64 -and ($desktop.fans -join ',') -eq '0,2400,2400,2400') 'desktop reads all four RPM including zero, no separate elevation'
    Assert-Board (($desktop.roles -join ',') -eq ($initial.info.roles -join ',')) 'desktop sensor roles follow real channel order'
    Start-ThermalBridge
    Add-ThermalSnapshot $snap
    Assert-Board ($gate.thermal -eq $t -and $t.phone -and $t.panel -and $snap.cooling.rev -eq $initial.info.rev) 'explicit phone grant attaches to same worker'
    $phoneCmd=New-FanCommand $initial.info '51,54,58,60'
    Start-ThermalRequest $phoneCmd
    $old=New-FanCommand $initial.info '12,13,14,15'
    $rejected=& $panel {param($cmd) try{Start-ThermalRequest $cmd;return $false}catch{return $true}} $old
    Assert-Board ($rejected -and $t.sequence -eq 1) 'simultaneous second command rejected'
    $applied=Wait-CoolingData {param($d) $d.ack -eq 1}
    & $panel {Poll-FanPanel}
    $txt=& $panel {$consoleState.draft -join ','}
    Assert-Board ($phoneCmd.receipt.result -eq 'ok' -and $applied.info.manualSide -eq 1 -and $txt -eq '51,54,58,60') 'phone feedback updates PC controls'
    Start-Sleep -Milliseconds 1200
    $rejected=& $panel {param($cmd) try{Start-ThermalRequest $cmd;return $false}catch{return $true}} $old
    Assert-Board ($rejected -and $t.sequence -eq 1) 'old draft cannot overwrite newer values'
    $t.view.Write(4064,[long][datetime]::UtcNow.AddSeconds(-22).Ticks)
    & $panel {Poll-FanPanel}
    $idle=Wait-CoolingData {param($d) !$d.info.manual -and $d.info.mode -eq 163}
    Assert-Board ($idle.info.canBoost -and $t.panel) 'PC polling cannot renew a phone boost'
    $pcCmd=New-FanCommand $idle.info '23,31,27,65'
    & $panel {param($cmd) Start-ThermalRequest $cmd} $pcCmd
    $applied=Wait-CoolingData {param($d) $d.ack -eq 2}
    Add-ThermalSnapshot $snap
    Assert-Board ($applied.info.manualSide -eq 2 -and ($snap.cooling.boost -join ',') -eq '23,31,27,65') 'PC changes reflected on phone'
    Assert-Board ($applied.checks[-1].levels -eq '23,31,27,65' -and !$snap.cooling.PSObject.Properties['checks']) 'local firmware checks stay out of phone snapshot'
    Stop-ThermalBridge
    Assert-Board (!$gate.thermal -and !$t.phone -and $t.panel -and $record.firmware.mode -eq 0) 'revocation leaves an active PC lease intact'
    Start-ThermalBridge
    & $panel {Close-FanPanelSession}
    $idle=Wait-CoolingData {param($d) !$d.info.manual -and $d.info.mode -eq 163}
    Assert-Board ($t.phone -and !$t.panel -and $idle.info.canBoost) 'phone polling cannot renew PC manual control after desktop closes'
    & $panel {Poll-FanPanel}
    Assert-Board ($t.panel -and $t.phone -and $gate.thermal.sequence -eq 2) 'desktop rejoins phone worker without a second grant or hardware write'
    $thermalHub.telemetry.Write(8,[long][datetime]::UtcNow.AddSeconds(-20).Ticks)
    Assert-Board ((Get-HomeThermal).state -eq 'denied') 'expired data never shown as live'
}finally{
    if($gate.thermal){Stop-ThermalBridge}
    Close-YmccFanHost
    if($t -and !$t.panel -and !$t.phone -and !$t.view.SafeMemoryMappedViewHandle.IsClosed){$t.view.Write(0,[long]-1)}
    if($mockRun){$mockRun.Dispose()}
    $CoolingView.Dispose();$CoolingMap.Dispose();$random.Dispose()
}