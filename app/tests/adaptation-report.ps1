# Run a private copy of the collector against the production Board with
# in-memory substitutes for CIM, power, registry and application lookup.
$ErrorActionPreference='Stop'
$app=Split-Path $PSScriptRoot
$fixtureFile=Join-Path $app 'mobile\test-board.ps1'
. $fixtureFile -Definitions
$root=Join-Path ([IO.Path]::GetTempPath()) ('ymcc-inventory-'+[guid]::NewGuid().ToString('N'))
$runner=Join-Path $root 'Collect-Ymcc.ps1'
$shim=Join-Path $root 'mobile\Board.ps1'
$reports=[Collections.Generic.List[string]]::new()
$hw=(New-Fixture A15).device
$hw.mockState.mode=171
$hw.mockState.tach=@(0,6811)
$hw.CimClass.CimClassMethods.Name+='PrivateMethod'
$hw.serial='PRIVATE'
$pcMock=@{Manufacturer='Alienware';Model='Alienware 15 DA15260';PCSystemType=2}
function Read-TestReport($scenario='ok'){
    $path=& $runner -Folder $root
    if([IO.Path]::GetDirectoryName($path) -ne $root){throw 'unexpected output path'}
    $reports.Add($path)
    $raw=[IO.File]::ReadAllText($path)
    if($raw -match 'PRIVATE|PrivateMethod|mockState|canBoost|canGame|canProfile' -or $hw.mockState.writes.Count){throw 'private data or write'}
    $raw | ConvertFrom-Json
}
try{
    $null=[IO.Directory]::CreateDirectory((Split-Path $shim))
    [IO.File]::Copy((Join-Path $app 'Collect-Ymcc.ps1'),$runner)
    [IO.File]::WriteAllText($shim,@'
. $fixtureFile -Definitions
$readMock=(Get-Item Function:\Invoke-CimMethod).ScriptBlock
function Invoke-CimMethod {
    if($scenario -eq 'timeout'){throw [TimeoutException]::new('PRIVATE')}
    if($scenario -eq 'denied'){throw [UnauthorizedAccessException]::new('PRIVATE')}
    & $readMock @args
}
function Get-ItemProperty {}
function Get-Command {}
function Get-YmccLaptopSample { @{ac='Online'} }
function Get-CimInstance($ClassName,$Namespace,$Property,$OperationTimeoutSec,$ErrorAction){
    switch($ClassName){
        'Win32_ComputerSystem' {return $pcMock}
        'Win32_BaseBoard' {return @{Product='0N99DK';SerialNumber='PRIVATE'}}
        'Win32_BIOS' {return @{SMBIOSBIOSVersion='1.5.0'}}
        'Win32_OperatingSystem' {return @{Version='10.0'}}
        'AWCCWmiMethodFunction' {
            if($scenario -eq 'absent'){return}
            if($scenario -eq 'ambiguous'){return @($hw,$hw)}
            return $hw
        }
    }
}
'@)
    $r=Read-TestReport
    $a=$r.adaptation
    Assert-Board ($a.version -eq 1 -and $a.match -eq 'exact' -and $a.thermalPolicy -eq 'a15-trial' -and
        $a.firmwareState -eq 'enumerated' -and $a.writeTest -eq 'not-run' -and $r.readOnly -and
        $r.boardProduct -eq '0N99DK' -and $r.bios -eq '1.5.0' -and $r.windows -eq '10.0') 'read-only report metadata'
    Assert-Board ($a.declaredModes -eq 3 -and ($a.modeIds -join ',') -eq '160,161,163' -and $a.listsG -eq $false -and
        ($a.observedModes -join ',') -eq '171' -and $r.samples[0].profile -eq 171 -and $null -eq $r.samples[0].gameShift) 'A15 live 171 independent of enumeration and GameShiftStatus'
    Assert-Board (($a.rpmSamples -join ',') -eq '1,1' -and ($a.fanIds -join ',') -eq '50,51' -and
        ($r.samples[0].rpm -join ',') -eq '0,6811' -and $a.temperatureSamples.gpu -eq 1) 'stopped fan and above-reference RPM preserved'
    $pcMock.Model='Dell Latitude 7450';$pcMock.Manufacturer='Dell Inc.'
    $hw.mockState.tach=@([uint32]::MaxValue,0)
    $hw.mockState.ids[6]=171
    $a=(Read-TestReport).adaptation
    Assert-Board ($a.thermalPolicy -eq 'read-only' -and $a.family -eq 'mobile' -and $a.listsG -and
        ($a.rpmSamples -join ',') -eq '0,1') 'advertised G is evidence only and missing RPM is not zero'
    $hw.mockState.ids[6]=[uint32]::MaxValue
    $a=(Read-TestReport).adaptation
    Assert-Board ($null -eq $a.listsG -and $a.declaredModes -eq 3 -and $a.modeIds.Count -eq 2) 'partial mode list stays inconclusive'
    foreach($reason in 'absent','ambiguous','denied','timeout','unrecognized'){
        if($reason -eq 'unrecognized'){$hw.mockState.ids[3]=257}
        $r=Read-TestReport $reason
        Assert-Board ($r.adaptation.firmwareState -eq $reason -and !$r.adaptation.fanIds.Count -and
            $null -eq $r.samples[0].rpm -and $null -eq $r.adaptation.listsG) "inventory $reason"
    }
    $hw.mockState.desc=0x100
    $hw.mockState.ids=@(257)
    $a=(Read-TestReport).adaptation
    Assert-Board (!$a.fanIds.Count -and !$a.rpmSamples.Count -and $a.temperatureSamples.cpu -eq 1) 'temperature-only inventory invents no fan channels'
    $pcMock.Model='Alienware 16 Area-51 AA16250 AC16251'
    $a=(Read-TestReport).adaptation
    Assert-Board ($a.match -eq 'conflict' -and $a.firmwareState -eq 'not-probed' -and !$a.interfaces.Count) 'conflicting model skips firmware'
}finally{
    foreach($file in @($reports.ToArray())+@($runner,$shim)){[IO.File]::Delete($file)}
    [IO.Directory]::Delete((Split-Path $shim))
    [IO.Directory]::Delete($root)
}
