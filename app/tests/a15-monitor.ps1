# Sanitized observations from DA15260 / BIOS 1.5.0 / 2026-12-29.
# Mock the firmware calls, then exercise the actual sensor, desktop and phone paths.
$ErrorActionPreference='Stop'
$app=Split-Path $PSScriptRoot
. (Join-Path $app 'YMCC-Models.ps1')
. (Join-Path $app 'YMCC-Sensors.ps1') -Library
. (Join-Path $app 'mobile\Mobile.ps1')
$ast=[Management.Automation.Language.Parser]::ParseFile((Join-Path $app 'AlienFX-Studio.ps1'),[ref]$null,[ref]$null)
$fn=$ast.Find({param($a) $a -is [Management.Automation.Language.FunctionDefinitionAst] -and $a.Name -eq 'Get-HomeThermal'},$false)
. ([scriptblock]::Create($fn.Extent.Text))
function Check($ok,$msg){if(!$ok){throw $msg}}
$pc=@{Manufacturer='Alienware';Model='Alienware 15 DA15260'}
$script:Platform=Resolve-YmccPlatform $pc
$script:ThermalProbe='mock';$script:Sys=@{sampledAt=[datetime]::Now;thermal=@{state='denied'}}
$script:HomeFanSlots=0
$script:methods=@('Thermal_Information','GetFanSensors')|ForEach-Object {@{Name=$_}}
$script:unexpected=0;$script:variant='normal'
function Get-CimInstance($ClassName,$Namespace,$Property,$OperationTimeoutSec,$ErrorAction){
    if($ClassName -eq 'Win32_ComputerSystem'){return $pc}
    if($ClassName -eq 'AWCCWmiMethodFunction'){
        if($variant -eq 'denied'){throw [UnauthorizedAccessException]::new()}
        return @{fake=$true;CimClass=@{CimClassMethods=$methods}}
    }
    $script:unexpected++;throw 'Unrecognized device'
}
function Invoke-CimMethod($InputObject,$MethodName,$Arguments,$OperationTimeoutSec,$ErrorAction){
    if(!$InputObject.fake){$script:unexpected++;throw 'No real device permitted'}
    $op=$Arguments.arg2 -band 255;$id=($Arguments.arg2 -shr 8) -band 255
    if($MethodName -eq 'GetFanSensors'){
        if($variant -eq 'unknown'){throw 'No mapping'}
        if($op -eq 1){return @{argr=1}}
        if($op -eq 2){return @{argr=$(if($id -eq 50){257}else{6})}}
    }
    if($MethodName -eq 'Thermal_Information'){
        switch($op){
            2 {return @{argr=0x03000202}}
            3 {return @{argr=@(50,51,257,262)[$id]}}
            4 {return @{argr=$(if($id -eq 1){[int]$row.cpu}else{[int]$row.gpu})}}
            5 {return @{argr=$(if($variant -eq 'missing' -and $id -eq 50){[uint32]::MaxValue}else{[int]$row."rpm$id"})}}
            11 {if($variant -eq 'missing'){throw 'Mode unavailable'};return @{argr=[int]$row.mode}}
        }
    }
    $script:unexpected++;throw 'Unrecognized hardware request'
}
$map=[IO.MemoryMappedFiles.MemoryMappedFile]::CreateNew(('Local\YMCC-DA15260-Test-'+[guid]::NewGuid().ToString('N')),96)
$script:SensorView=$map.CreateViewAccessor(0,96)
$writer=$map.CreateViewAccessor(0,0)
try{
    $cache=@{}
    $rows=@(Import-Csv -LiteralPath (Join-Path $PSScriptRoot 'a15-readings.csv'))
    Check ($rows.Count -eq 9 -and $Platform.limited) 'invalid fixture or platform'
    $results=@(foreach($row in $rows){
        $sample=Get-YmccSensorSample $cache
        Publish-YmccSensorSample $writer $sample
        $t=Get-HomeThermal
        $s=@{platform=$Platform;pcModel=$pc.Model;mode='idle';gpu=@{temp=88};thermal=$t}
        $m=Get-MobileSnapshot ($s|ConvertTo-Json -Compress -Depth 6|ConvertFrom-Json)
        $expected=$row.rpm50+','+$row.rpm51
        Check ($t.state -eq 'ok' -and $t.mode -eq [int]$row.mode -and $t.cpu -eq [int]$row.cpu -and $t.gpu -eq [int]$row.gpu) 'desktop data'
        Check (($t.fans -join ',') -eq $expected -and ($m.rpm -join ',') -eq $expected) 'RPM changed'
        Check ($m.platform.limited -and $m.mode -eq $t.mode -and $m.game -eq ($t.mode -eq 171) -and $m.cpu -eq $t.cpu -and $m.gpu -eq $t.gpu) 'mobile data'
        Check (($m.fanIds -join ',') -eq '50,51' -and ($m.roles -join ',') -eq 'cpu,gpu' -and !$m.cooling) 'channel association'
        "PASS $($m.mode) G=$($m.game) $expected RPM $($m.cpu)/$($m.gpu) C"
    })
    $results
    Check (@($results|Where-Object {$_ -like '*G=True*'}).Count -eq 3) 'G phase'
    $script:variant='unknown'
    $s=Get-YmccSensorSample @{}
    Check (($s.roles -join ',') -eq 'unknown,unknown' -and ($s.fans -join ',') -eq '0,0') 'unknown roles'
    $script:variant='missing'
    Publish-YmccSensorSample $writer (Get-YmccSensorSample $cache)
    $t=Get-HomeThermal
    Check ($null -eq $t.mode -and $null -eq $t.fans[0] -and $t.fans[1] -eq 0) 'missing sample must not retain mode or invent zero'
    $script:variant='denied'
    Publish-YmccSensorSample $writer (Get-YmccSensorSample @{})
    $t=Get-HomeThermal
    Check ($t.state -eq 'denied' -and !$t.fans.Count -and $null -eq $t.mode) 'denied state'
    $script:variant='normal'
    Publish-YmccSensorSample $writer (Get-YmccSensorSample $cache)
    $writer.Write(8,[long][datetime]::UtcNow.AddSeconds(-9).Ticks)
    Check ($null -eq (Get-HomeThermal).mode) 'expired sample'
    $pc.Model='Alienware 16 Aurora AC16250'
    $t=Get-YmccSensorSample @{}
    Check ($null -eq $t.mode -and !$t.roles) 'other models'
    Check (!$unexpected) 'unexpected opcode'
    'PASS unknown roles, missing vs zero, permissions, stale samples and model isolation'
}finally{$writer.Dispose();$SensorView.Dispose();$map.Dispose();$random.Dispose()}