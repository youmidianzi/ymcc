# Read-only Alienware sampler. No command pipe, web server or file output.
# Thermal_Information opcodes: https://docs.kernel.org/wmi/devices/alienware-wmi.html
param(
    [ValidatePattern('^[a-f0-9]{32}$')][string]$Session,
    [int]$ParentId,
    [switch]$Library
)
# Fan channels are independent from the two lighting zones. Do not infer positions.
function Get-YmccFanSlots([string]$Model) {
    $key=($Model.ToUpperInvariant() -replace '[^A-Z0-9]','') -replace '^ALIENWARE',''
    if($key -match '^(?:(?:16AREA51)?AA16250|(?:18AREA51)?AA18250|(?:16|18)AREA51|AREA51(?:16|18)|X1[56](?:R[12])?|M16R1|M18R[12])(?:AMD|INTEL)?$'){return 4}
    return 0
}

function Read-ThermalInfo($device,[ValidateSet(2,3,4,5,11)][int]$op,[byte]$index=0) {
    $arg=[uint32]($op -bor ([int]$index -shl 8))
    $v=Invoke-CimMethod -InputObject $device -MethodName Thermal_Information -Arguments @{arg2=$arg} -OperationTimeoutSec 2 -ErrorAction Stop
    if ($null -eq $v.argr -or $v.argr -eq [uint32]::MaxValue) { return $null }
    return [long]$v.argr
}

function Get-YmccSensorSample($cache) {
    $result=[ordered]@{state='unavailable';cpu=$null;fans=@();at=[datetime]::UtcNow.Ticks.ToString()}
    if ($cache.pause -gt [datetime]::UtcNow) { $result.state=$cache.reason;return $result }
    try {
        if (!$cache.device) {
            . (Join-Path $PSScriptRoot 'YMCC-Models.ps1')
            $pc=Get-CimInstance Win32_ComputerSystem -Property Model,Manufacturer,PCSystemType -OperationTimeoutSec 3 -ErrorAction Stop
            $identity=Resolve-YmccPlatform $pc
            $cache.a15=$identity.code -eq 'DA15260'
            if(!$identity.probe){$result.state='unsupported';return $result}
            $dev=@(Get-CimInstance -Namespace root\wmi -ClassName AWCCWmiMethodFunction -OperationTimeoutSec 3 -ErrorAction Stop)
            if ($dev.Count -ne 1) {
                $result.state=if($dev.Count){'ambiguous'}else{'absent'}
                $cache.reason=$result.state;$cache.pause=[datetime]::UtcNow.AddSeconds(60)
                return $result
            }
            $info=Read-ThermalInfo $dev[0] 2
            if($null -eq $info -or $info -lt 0 -or $info -gt [uint32]::MaxValue){throw 'Invalid firmware table'}
            $nfan=$info -band 255
            $ntemp=($info -shr 8) -band 255
            if ($nfan -gt 8 -or $ntemp -gt 16 -or ($nfan+$ntemp) -eq 0) { throw 'Invalid sensor table' }
            $ids=@()
            $cpuId=$null
            $sensors=@()
            for ($i=0;$i -lt ($nfan+$ntemp);$i++) {
                $id=Read-ThermalInfo $dev[0] 3 $i
                if ($i -lt $nfan) {
                    if ($null -eq $id -or $id -lt 1 -or $id -gt 255 -or $id -in $ids) { throw 'Invalid fan ID' }
                    $ids+=[int]$id
                } else {
                    if($null -eq $id -or $id -le 256 -or $id -gt 511 -or ($id -band 255) -in $sensors){throw 'Invalid temperature channel'}
                    $sensors+=[int]($id -band 255)
                    if($id -eq 0x101){$cpuId=1}
                }
            }
            if($cache.a15){
                $board=@{device=$dev[0];methods=@($dev[0].CimClass.CimClassMethods.Name);sensors=$sensors}
                $cache.roles=@(foreach($id in $ids){Get-YmccFanRole $board $id})
                $cache.gpuSensor=(6 -in $sensors)
            }
            $cache.ids=$ids
            $cache.cpuId=$cpuId
            $cache.device=$dev[0]
        }
        if ($null -ne $cache.cpuId) {
            $value=Read-ThermalInfo $cache.device 4 $cache.cpuId
            if ($value -ge 1 -and $value -le 125) { $result.cpu=[int]$value }
        }
        foreach ($id in $cache.ids) {
            $rpm=Read-ThermalInfo $cache.device 5 $id
            if ($null -eq $rpm -or $rpm -lt 0 -or $rpm -gt 20000) { $rpm=$null }
            $result.fans+=@($rpm)
        }
        if($cache.a15){
            # 171 is observable even when the enum and GameShiftStatus omit it.
            $result.fanIds=$cache.ids
            $result.roles=$cache.roles
            $result.mode=$null;$result.gpu=$null
            try{
                $mode=Read-ThermalInfo $cache.device 11
                if($mode -ge 1 -and $mode -lt 255){$result.mode=[int]$mode}
            }catch{}
            if($cache.gpuSensor){
                try{
                    $temp=Read-ThermalInfo $cache.device 4 6
                    if($temp -ge 1 -and $temp -le 125){$result.gpu=[int]$temp}
                }catch{}
            }
        }
        if ($null -ne $result.mode -or $null -ne $result.gpu -or $null -ne $result.cpu -or @($result.fans | Where-Object {$null -ne $_}).Count) { $result.state='ok' }
    } catch {
        $cache.device=$null
        # Do not retain a partial frame after failure on a later channel.
        $failure=$_
        . (Join-Path $PSScriptRoot 'YMCC-Models.ps1')
        $result.state=Resolve-YmccProbeError $failure
        $result.cpu=$null;$result.fans=@()
        $cache.reason=$result.state
        $cache.pause=[datetime]::UtcNow.AddSeconds(60)
    }
    return $result
}

# Fixed-size local block. Only a timestamp flows from the UI to the reader.
# The timestamp is also the commit marker, so mixed frames are discarded.
function Publish-YmccSensorSample($view,$data) {
    $view.Write(8,[long]0)
    $view.Write(16,[int]$data.fans.Count)
    $view.Write(20,[int]$(if($null -eq $data.cpu){-1}else{$data.cpu}))
    for($i=0;$i -lt $data.fans.Count;$i++){
        $view.Write((24+4*$i),[int]$(if($null -eq $data.fans[$i]){-1}else{$data.fans[$i]}))
    }
    $status=@{ok=1;denied=2;absent=3;ambiguous=4;timeout=5;unsupported=6}[[string]$data.state]
    $view.Write(56,[int]$status)
    # Optional 32-byte extension for A15. Commit under the same timestamp as RPM.
    # Bytes 0..63 also serve the separate, legacy desktop control readout.
    if($view.Capacity -ge 96){
        $view.Write(64,[int]0)
        if($status -eq 1 -and $null -ne $data.fanIds -and $data.fanIds.Count -eq $data.fans.Count -and $data.roles.Count -eq $data.fans.Count){
            $view.Write(68,[int]$data.mode)
            $view.Write(72,[int]$data.gpu)
            for($i=0;$i -lt $data.fans.Count;$i++){
                $view.Write((76+$i),[byte]$data.fanIds[$i])
                $view.Write((84+$i),[byte](@{cpu=1;gpu=2;shared=3;unknown=0}[$data.roles[$i]]))
            }
            $view.Write(64,[int]1)
        }
    }
    $view.Write(8,[long]$data.at)
}
function Receive-YmccSensorSample($view) {
    $at=$view.ReadInt64(8)
    if ($at -le 0) { return $null }
    $age=[datetime]::UtcNow.Ticks-$at
    if ($age -lt 0 -or $age -gt 8*[timespan]::TicksPerSecond) { return $null }
    $n=$view.ReadInt32(16)
    if ($n -lt 0 -or $n -gt 8) { return $null }
    $data=[ordered]@{state='unavailable';cpu=$null;fans=@();at=$at.ToString()}
    $value=$view.ReadInt32(20)
    if($value -gt 0 -and $value -le 125){$data.cpu=$value}
    for($i=0;$i -lt $n;$i++){
        $rpm=$view.ReadInt32(24+4*$i)
        if($rpm -lt 0 -or $rpm -gt 20000){$rpm=$null}
        $data.fans+=@($rpm)
    }
    $status=$view.ReadInt32(56)
    if($status -ge 1 -and $status -le 6){$data.state=@('unavailable','ok','denied','absent','ambiguous','timeout','unsupported')[$status]}
    if($status -eq 1 -and $view.Capacity -ge 96 -and $view.ReadInt32(64) -eq 1){
        $mode=$view.ReadInt32(68);$gpu=$view.ReadInt32(72)
        if($mode -ge 1 -and $mode -lt 255){$data.mode=$mode}
        if($gpu -ge 1 -and $gpu -le 125){$data.gpu=$gpu}
        $data.fanIds=@();$data.roles=@()
        for($i=0;$i -lt $n;$i++){
            $id=[int]$view.ReadByte(76+$i)
            $role=[int]$view.ReadByte(84+$i)
            if(!$id -or $id -in $data.fanIds -or $role -gt 3){return $null}
            $data.fanIds+=,$id
            $data.roles+=,('unknown','cpu','gpu','shared')[$role]
        }
    }
    if($view.ReadInt64(8) -eq $at){return $data}
}
if ($Library) {return}
if (!$Session -or $ParentId -le 0) { throw 'Start the reader from the YMCC tray.' }
$ErrorActionPreference='Stop'
# The native panel and the tray can request the same session. Only one reader polls WMI.
$created=$false
$guard=[Threading.Mutex]::new($false,("Local\YMCC-Reader-"+$Session),[ref]$created)
if(!$created){$guard.Dispose();return}
$owner=[Diagnostics.Process]::GetProcessById($ParentId)
$map=[IO.MemoryMappedFiles.MemoryMappedFile]::OpenExisting("Local\YMCC-Sensors-$Session")
$view=$map.CreateViewAccessor(0,0)
try {
    $cache=@{}
    $last=0L
    while(!$owner.HasExited) {
        $pulse=$view.ReadInt64(0)
        if($pulse -lt 0){break}
        if($pulse -gt $last -and ([datetime]::UtcNow.Ticks-$pulse) -lt 5*[timespan]::TicksPerSecond) {
            $last=$pulse
            $data=Get-YmccSensorSample $cache
            Publish-YmccSensorSample $view $data
        }
        Start-Sleep -Milliseconds 400
    }
} finally {
    $view.Dispose()
    $map.Dispose()
    $owner.Dispose()
    $guard.Dispose()
}
