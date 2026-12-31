# Windows PowerShell, local fixtures only. No LAN listener or physical controller.
$ErrorActionPreference='Stop'
$mobile=Join-Path $PSScriptRoot '..\mobile'
. (Join-Path $mobile 'test-board.ps1') -Definitions
. (Join-Path $mobile 'Fixture.ps1') -TestPort 20000 -Definitions
foreach($id in 'DA15260','AC16250','AC16251','DX13260'){
    $pc=@{Manufacturer='Dell Inc.';Model='Dell '+$id;PCSystemType=2}
    $p=Resolve-YmccPlatform $pc
    Assert-Board ($p.code -eq $id -and $p.limited -and (($p.family -eq 'mobile') -eq ($id -eq 'DX13260'))) "model $id"
    $fake=New-Fixture
    $b=New-YmccBoard $pc $fake.device
    $s=Get-YmccBoardState $b
    Assert-Board ($s.readOnly -and !$s.canBalance -and !$s.canGame -and !$s.canProfile -and !$s.canBoost -and !$s.canOffset) "$id no inherited control flags"
    foreach($kind in 1..7){
        if((Invoke-YmccAdjustment $b $kind 0 0 $s.rev) -ne 'invalid'){throw "unexpected write $id"}
    }
    try{Set-YmccFirmware $b profile 160;throw 'write'}catch{if($_.Exception.Message -ne 'read only'){throw}}
    Assert-Board (!$fixture.writes.Count) "$id firmware blocked"
}
foreach($model in 'Alienware 16X Aurora AC16250','AC16251 AC16250','Alienware 16 Aurora','XPS 13','Alienware 15','AC162500'){
    $p=Resolve-YmccPlatform @{Model=$model;Manufacturer='Dell Inc.'}
    Assert-Board ($p.code -eq 'unconfirmed' -and $p.limited) "ambiguous $model"
}
$p=Resolve-YmccPlatform @{Model='Alienware 16 Area-51 AA16250';Manufacturer='Alienware'}
Assert-Board ($p.code -eq 'AA16250' -and !$p.limited) 'classic A51'
$d=@(@{InstanceName='a';DesignedCapacity=60000})
$f=@(@{InstanceName='a';FullChargedCapacity=54000})
Assert-Board ((Get-YmccBatteryHealth $d $f) -eq 90) 'battery match'
$f[0].InstanceName='b'
Assert-Board ($null -eq (Get-YmccBatteryHealth $d $f)) 'unmatched packs ignored'
Assert-Board ($null -eq (Get-YmccBatteryHealth @() @())) 'empty packs ignored'
Assert-Board (!(Test-PrivateV4 ([Net.IPAddress]::Any)) -and !(Test-PrivateV4 ([Net.IPAddress]::Parse('203.0.113.10')))) 'no public or wildcard adapter'
$b=New-Fixture
$s=Get-YmccBoardState $b
Assert-Board ($s.canBalance -and !$s.baseline -and $s.mode -eq 163) 'quiet is not balanced'
Assert-Board ((Invoke-YmccAdjustment $b 7 0 0 $s.rev) -eq 'ok' -and $fixture.mode -eq 160) 'balanced restore'
Assert-Board ((Invoke-YmccAdjustment $b 7 0 0 $s.rev) -eq 'changed') 'reject stale reset'
$s=Get-YmccBoardState $b
Assert-Board ($s.baseline.Count -eq 4 -and (Invoke-YmccAdjustment $b 7 0 0 $s.rev) -eq 'ok' -and $fixture.writes.Count -eq 1) 'no redundant writes'
$fixture.mode=0;$s=Get-YmccBoardState $b
Assert-Board (!$s.canBalance -and (Invoke-YmccAdjustment $b 7 0 0 $s.rev) -eq 'invalid') 'do not claim external custom mode'
$b=New-Fixture G15
$fixture.mode=153;$s=Get-YmccBoardState $b
Assert-Board ((Invoke-YmccAdjustment $b 7 0 0 $s.rev) -eq 'ok' -and $fixture.mode -eq 151) 'legacy balance ID'
# Simulate unexpected loss of the owner, without signaling Stop-ThermalBridge.
$info=New-Object Diagnostics.ProcessStartInfo
$info.FileName=Join-Path $PSHOME 'powershell.exe'
$info.Arguments='-NoProfile -NonInteractive -Command "[void][Console]::ReadLine()"'
$info.UseShellExecute=$false;$info.CreateNoWindow=$true;$info.RedirectStandardInput=$true
$child=[Diagnostics.Process]::Start($info)
$script:gate=@{thermal=$null;closing=$false;lastWrite=-5000}
try{
    Start-MockCooling $child.Id
    $limit=$watch.ElapsedMilliseconds+6000
    do{
        Start-Sleep -Milliseconds 100
        $ctrl=(Read-BridgeReply $gate.thermal).info
    }until($ctrl.state -eq 'ready' -or $watch.ElapsedMilliseconds -gt $limit)
    if(!$ctrl.canBoost){throw 'no mock feedback'}
    Start-ThermalRequest @{action=[pscustomobject]@{kind='boost';slot=0;value=53;rev=$ctrl.rev}}
    do{
        Start-Sleep -Milliseconds 100
        $state=(Read-BridgeReply $gate.thermal).info
    }until($state.manual -or $watch.ElapsedMilliseconds -gt $limit)
    if(!$state.manual){throw 'manual not confirmed'}
    $child.StandardInput.Close()
    if(!$mockJob.AsyncWaitHandle.WaitOne(4500)){throw 'worker stayed alive'}
    $null=$mockRun.EndInvoke($mockJob)
    if($mockRun.HadErrors){throw $mockRun.Streams.Error[0]}
    Assert-Board ($record.firmware.mode -eq 163 -and $record.firmware.offset -eq 3) 'owner lost, firmware auto restored, TCC retained'
}finally{
    $child.StandardInput.Close();$child.Dispose()
    Stop-ThermalBridge
    if($mockRun){$mockRun.Dispose()}
    $random.Dispose()
}
