# A51 speed validation. All firmware, power and clock-delay interactions are fakes.
$ErrorActionPreference='Stop'
. (Join-Path $PSScriptRoot '..\mobile\test-board.ps1') -Definitions
function Get-CimInstance($ClassName,$Property,$OperationTimeoutSec,$ErrorAction){
    if($ClassName -eq 'Win32_BaseBoard'){return @{Product='0XMYXD'}}
    if($ClassName -eq 'Win32_BIOS'){return @{SMBIOSBIOSVersion=$script:version}}
    throw 'unexpected request'
}
function Get-YmccSupply {return @{ac=$script:power}}
function Start-Sleep($Milliseconds){
    if($Milliseconds -eq 300 -and $script:sim -eq 'unstable'){$fixture.tach[2]+=360}
    if($Milliseconds -lt 350){return}
    $script:poll++
    switch($script:sim){
        'hot' {$fixture.cpu=95}
        'gpu' {$fixture.gpu=80}
        'sensor' {$fixture.gpu=$null}
        'lost' {$fixture.after[0]=0}
        'battery' {$script:power='Offline'}
        'withdraw' {$view.Write(4072,[long]-1)}
        'stale' {$view.Write(4072,[long][datetime]::UtcNow.AddSeconds(-24).Ticks)}
        'other' {$fixture.mode=163}
        'one' {if($script:poll -gt 1){$fixture.after[2]=2200}}
        'mismatch' {$fixture.zeroReport=$false;$fixture.boost[52]=37}
    }
}
$map=[IO.MemoryMappedFiles.MemoryMappedFile]::CreateNew([guid]::NewGuid().ToString('N'),4096)
$view=$map.CreateViewAccessor()
function New-RpmFixture([string]$failure=''){
    $script:power='Online';$script:version='2.9.0';$script:sim=$failure;$script:poll=0
    $b=New-Fixture
    $f=$script:fixture
    $b.roles=@('cpu','cpu','gpu','gpu');$f.mode=160;$f.zeroReport=$true
    $f.tach=@(2123,2016,2179,2016);$f.after=@(2267,2093,2820,2067)
    $at=[datetime]::UtcNow.Ticks
    $view.Write(0,$at);$view.Write(8,[int]1);$view.Write(4072,$at);$view.Write(4088,$at)
    $b.guard=@{owner=@{HasExited=$false};view=$view;seq=1;started=$at;side=2;joined=$at}
    Initialize-YmccRpmCheck $b @{PCSystemType=2}
    return $b
}
function Send-TestVector($b,[int[]]$want=@(0,0,48,0)){
    $s=Get-YmccBoardState $b
    Invoke-YmccAdjustment $b 10 4 0 $s.rev $want
}
try{
    $b=New-RpmFixture
    Assert-Board ((Get-YmccBoardState $b).rpmCheck.ready -and !$fixture.writes.Count) 'AA16250 compatible, discovery does not write'
    $r=Send-TestVector $b
    $s=Get-YmccBoardState $b
    Assert-Board ($r -eq 'ok' -and $s.rpmCheck.active -and $s.manual -and !$s.canBoost -and $s.canBalance -and $s.mode -eq 0 -and $fixture.writes.Count -eq 2 -and $fixture.boost[52] -eq 48 -and $b.fanChecks.Count -eq 2) "one selected channel, 2 tach samples, no second send ($r)"
    Assert-Board (($s.boost -join ',') -eq '0,0,0,0' -and ($s.rpmCheck.targets -join ',') -eq '0,0,48,0') 'targets never replace real zero feedback'
    foreach($k in 1,2,3,5,6,10){
        Assert-Board ((Invoke-YmccAdjustment $b $k 4 0 $s.rev @(0,0,48,0)) -eq 'invalid' -and $fixture.writes.Count -eq 2) "held RPM mode rejects command $k"
    }
    Assert-Board ((Invoke-YmccAdjustment $b 4 0 0 $s.rev) -eq 'ok' -and !$b.lease -and $fixture.mode -eq 160) 'restore automatic'
    $b=New-RpmFixture
    $fixture.tach=@(2234,2365,2563,2065);$fixture.after=@(2576,2734,2935,2022)
    Assert-Board ((Send-TestVector $b @(48,45,48,0)) -eq 'ok' -and $fixture.writes.Count -eq 4) 'three selected channels, fourth not written'
    $s=Get-YmccBoardState $b
    Assert-Board ((Invoke-YmccAdjustment $b 7 0 0 $s.rev) -eq 'ok' -and !$b.lease -and $fixture.mode -eq 160) 'one click balanced'
    foreach($bad in 'hot','gpu','sensor','lost','battery','withdraw','stale','mismatch','one','unstable'){
        $b=New-RpmFixture $bad
        $r=Send-TestVector $b
        $n=if($bad -eq 'unstable'){0}else{3}
        Assert-Board ($r -ne 'ok' -and !$b.lease -and $fixture.mode -eq 160 -and $fixture.writes.Count -eq $n) "safe rollback / no resend on $bad ($r)"
    }
    $b=New-RpmFixture 'other'
    Assert-Board ((Send-TestVector $b) -ne 'ok' -and $fixture.mode -eq 163 -and $fixture.writes.Count -eq 2) 'do not overwrite external mode takeover'
    $b=New-RpmFixture
    $fixture.after=@(2510,2410,2590,2480)
    Assert-Board ((Send-TestVector $b) -eq 'rpmNoRise' -and $fixture.mode -eq 160) 'whole machine drift is not a single response'
    $b=New-RpmFixture
    Assert-Board ((Send-TestVector $b @(35,37,43,0)) -eq 'rpmNoRise' -and $fixture.mode -eq 160) 'require every selected channel'
    $b=New-RpmFixture
    $fixture.after=@(2650,2610,2730,2650)
    Assert-Board ((Send-TestVector $b @(45,45,45,45)) -eq 'ok' -and $fixture.writes.Count -eq 5) 'four fans require four increases'
    $b=New-RpmFixture
    $fixture.failRestore=$true;$fixture.after=@($fixture.tach)
    Assert-Board ((Send-TestVector $b) -eq 'restore' -and $b.lease.recovering -and !(Get-YmccBoardState $b).rpmCheck.ready) 'failed recovery must remain visible and locked'
    foreach($bad in 'phone','wrongModel','bios','guard','invalid','empty','low','supply','limit','mode','invalidMax','wrongRole'){
        $b=New-RpmFixture
        $want=@(0,0,48,0)
        switch($bad){
            'phone' {$b.guard.side=1}
            'wrongModel' {$b.model='ALIENWARE18AREA51AA18250'}
            'bios' {$script:version='3.0.0'}
            'guard' {$b.guard=$null}
            'invalid' {$want[0]=101}
            'empty' {$want[2]=0}
            'low' {$fixture.tach[3]=0}
            'supply' {$script:power='Unknown'}
            'limit' {$fixture.offset=15;$fixture.cpu=86}
            'mode' {$fixture.mode=163}
            'invalidMax' {$b.cpuLimit=$null}
            'wrongRole' {$b.roles[0]='unknown'}
        }
        Initialize-YmccRpmCheck $b @{PCSystemType=2}
        Assert-Board ((Send-TestVector $b $want) -eq 'invalid' -and !$fixture.writes.Count) "no writes on $bad"
    }
}finally{$view.Dispose();$map.Dispose()}
