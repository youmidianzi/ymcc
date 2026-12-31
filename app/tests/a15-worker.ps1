# Real numeric mailbox and worker loop, private mutex, fake firmware and AC.
$ErrorActionPreference='Stop'
$mobile=Join-Path $PSScriptRoot '..\mobile'
. (Join-Path $mobile 'ThermalBridge.ps1')
$key=[guid]::NewGuid().ToString('N')
$map=[IO.MemoryMappedFiles.MemoryMappedFile]::CreateNew("Local\YMCC-Cooling-$key",4096)
$v=$map.CreateViewAccessor(0,4096)
$watch=[Diagnostics.Stopwatch]::StartNew()
$t=@{shared=$true;view=$v;sequence=0}
$gate=@{thermal=$t;localPanel=$true}
$shared=[hashtable]::Synchronized(@{})
$runner=[PowerShell]::Create()
$null=$runner.AddScript({
    param($dir,$name,$ownerId,$s)
    $ErrorActionPreference='Stop'
    . (Join-Path $dir 'test-board.ps1') -Definitions
    $global:dummy=New-Fixture A15
    $s.mock=$dummy.device.mockState
    $s.mock.tach=@(1400,1600);$s.mock.after=@(1850,2100)
    function Get-CimInstance($ClassName,$Namespace,$Property,$OperationTimeoutSec,$ErrorAction){
        switch($ClassName){
            'Win32_ComputerSystem'{return @{Manufacturer='Alienware';Model='Alienware 15 DA15260';PCSystemType=2}}
            'Win32_BaseBoard'{return @{Product='0N99DK'}}
            'Win32_BIOS'{return @{SMBIOSBIOSVersion='1.5.0'}}
            'AWCCWmiMethodFunction'{return $global:dummy.device}
            default{throw 'no hardware'}
        }
    }
    $src=[IO.File]::ReadAllText((Join-Path $dir 'ThermalWorker.ps1'))
    $src=$src.Replace('YMCC-Thermal-Controller-v1','YMCC-Test-'+$name)
    $src=$src.Replace(". (Join-Path `$PSScriptRoot 'Board.ps1')",'function Get-YmccSupply {return @{ac="Online"}}')
    $src=$src.Replace('[void][Windows.Forms.MessageBox]::Show','throw ')
    & ([scriptblock]::Create($src)) -Channel $name -Owner $ownerId
}).AddArgument($mobile).AddArgument($key).AddArgument($PID).AddArgument($shared)
function Wait-Sample([scriptblock]$condition,[int]$ms=7000){
    $until=$watch.ElapsedMilliseconds+$ms
    do{
        Update-ThermalPulse $t
        if($job.IsCompleted){throw "unexpected end $($runner.Streams.Error)"}
        $reply=Read-BridgeReply $t
        if($reply -and $reply.ack -eq $t.sequence -and (& $condition $reply.info)){return $reply}
        Start-Sleep -Milliseconds 90
    }while($watch.ElapsedMilliseconds -lt $until)
    throw ('timeout '+($reply|ConvertTo-Json -Compress -Depth 5))
}
try{
    Update-ThermalPulse $t
    $job=$runner.BeginInvoke()
    $r=Wait-Sample {param($c) $c.trial.ready}
    Start-ThermalRequest @{action=[pscustomobject]@{kind='checkFans';slot=0;value=0;rev=$r.info.rev}}
    $r=Wait-Sample {param($c) $c.trial.fans}
    Start-Sleep -Milliseconds 1300
    $request=@{action=[pscustomobject]@{kind='twin';slot=0;value='35,46,62,81,100,35,47,64,83,100';rev=$r.info.rev}}
    $gate.localPanel=$false
    $denied=$false;try{Start-ThermalRequest $request}catch{$denied=$true}
    if(!$denied -or $t.sequence -ne 1){throw 'phone was able to submit a curve'}
    $gate.localPanel=$true
    Start-ThermalRequest $request
    $r=Wait-Sample {param($c) $c.trial.curve -and $c.trial.confirmed}
    if($r.info.canBoost -or $r.info.canGame -or !$r.info.manual){throw 'concurrent command allowed'}
    'PASS PC-only startup and RPM proof'
    $shared.mock.gpu=70
    $r=Wait-Sample {param($c) $c.boost[0] -gt 40 -and $c.boost[0] -eq $c.boost[1]}
    'PASS GPU demand raises both fans'
    $shared.mock.after=@(2600,2800)
    $r=Wait-Sample {param($c) $c.trial.confirmed}
    $shared.mock.cpu=90
    $r=Wait-Sample {param($c) !$c.manual -and $c.mode -eq 160}
    'PASS CPU guard confirms balance'
    $shared.mock.cpu=44;$shared.mock.gpu=39
    $r=Wait-Sample {param($c) $c.trial.ready}
    $request.action.rev=$r.info.rev
    Start-ThermalRequest $request
    $r=Wait-Sample {param($c) $c.trial.confirmed}
    $gate.localPanel=$false
    $v.Write(4072,[long]-1)
    $r=Wait-Sample {param($c) !$c.manual -and $c.mode -eq 160}
    'PASS phone pulse cannot retain PC curve'
}finally{
    $v.Write(0,[long]-1)
    if($job -and $job.AsyncWaitHandle.WaitOne(4000)){$null=$runner.EndInvoke($job)}
    $runner.Dispose();$v.Dispose();$map.Dispose()
}
