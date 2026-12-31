# Test only. Uses a mock studio and the IPv4 loopback interface, with OS-assigned ports.
param([Parameter(Mandatory=$true)][int]$TestPort,[switch]$MockCooling,[switch]$MockDesktopMic,[switch]$Definitions)
$ErrorActionPreference='Stop'
if ($TestPort -lt 20000 -or $TestPort -gt 65535){throw 'Invalid fixture port'}
. (Join-Path $PSScriptRoot 'Mobile.ps1')
function Start-MockCooling([int]$OwnerId=$PID) {
    $key=[guid]::NewGuid().ToString('N')
    $map=[IO.MemoryMappedFiles.MemoryMappedFile]::CreateNew("Local\YMCC-Cooling-$key",4096)
    $view=$map.CreateViewAccessor(0,4096)
    $view.Write(0,[long][datetime]::UtcNow.Ticks)
    $gate.thermal=@{map=$map;view=$view;sequence=0}
    $script:mockRun=[PowerShell]::Create()
    $script:record=[hashtable]::Synchronized(@{})
    $null=$mockRun.AddScript({
        param($directory,$name,$shared,$ownerPid)
        $ErrorActionPreference='Stop'
        . (Join-Path $directory 'test-board.ps1') -Definitions
        # Real worker, fake hardware. Neither actual CIM access nor elevation.
        $global:dummy=New-Fixture
        $global:fixture=$script:fixture
        $shared.firmware=$global:fixture
        function Get-CimInstance($ClassName,$Namespace,$Property,$OperationTimeoutSec,$ErrorAction){
            if($ClassName -eq 'Win32_ComputerSystem'){return @{Manufacturer='Dell Inc.';Model='Alienware 16 Area-51 AA16250'}}
            if($ClassName -eq 'AWCCWmiMethodFunction'){return $global:dummy.device}
            throw 'CIM unavailable in fixture'
        }
        # Keep simulated firmware separate from any real controller already running.
        $worker=[IO.File]::ReadAllText((Join-Path $directory 'ThermalWorker.ps1'))
        $lockName='Local\YMCC-Thermal-Controller-v1'
        if(!$worker.Contains($lockName)){throw 'Fixture needs the worker mutex name'}
        $worker=$worker.Replace($lockName,('Local\YMCC-Test-'+$name))
        $worker=$worker.Replace('$PSScriptRoot','$directory')
        & ([scriptblock]::Create($worker)) -Channel $name -Owner $ownerPid
    }).AddArgument($PSScriptRoot).AddArgument($key).AddArgument($record).AddArgument($OwnerId)
    $script:mockJob=$mockRun.BeginInvoke()
}
if($Definitions){return}
$script:testing=$true
New-LocalClient $TestPort 23 ('a'*32)
Confirm-LocalClient
$net=@{IP=[Net.IPAddress]::Loopback;Mask=[Net.IPAddress]::Parse('255.255.255.255')}
try {
    New-MobileGate $net 0
    $p=$gate.listener.LocalEndpoint.Port
    $gate.authority="127.0.0.1:$p";$gate.url="https://127.0.0.1:$p"
    [Console]::WriteLine( (@{url=$gate.url;code=$gate.code;cert=[Convert]::ToBase64String($gate.cert.RawData)} | ConvertTo-Json -Compress) )
    while($gate -and $watch.ElapsedMilliseconds -lt 90000){
        Step-MobileGate
        # Stand in for the PC grant after the test phone first opens its device list.
        if($MockDesktopMic -and $gate -and $gate.token -and $gate.inventory -and $gate.micAvailable){$gate.micAllowed=$true}
        if($MockCooling -and $gate -and $gate.lastWrite -gt 0 -and !$mockRun){Start-MockCooling}
        if($mockJob -and $mockJob.IsCompleted -and $gate -and !$gate.closing){
            $null=$mockRun.EndInvoke($mockJob)
            throw 'mock worker exited'
        }
        if ($gate.pending){Confirm-MobilePair ($gate.pending.check -eq '5831')}
        Start-Sleep -Milliseconds 12
    }
 }finally{
    Stop-MobileGate;$studio.Dispose();$random.Dispose()
    if($mockRun){
        try{
            if(!$mockJob.AsyncWaitHandle.WaitOne(4500)){throw 'worker did not exit'}
            $null=$mockRun.EndInvoke($mockJob)
            if($mockRun.HadErrors){throw $mockRun.Streams.Error[0]}
            if($record.firmware.mode -ne 160 -or $record.firmware.offset -ne 8){throw 'unexpected mode or TCC after disconnect'}
            [Console]::WriteLine('PASS worker restored automatic profile on disconnect and retained TCC')
        }finally{$mockRun.Dispose()}
    }
}
