# Shared Dell laptop identity and read-only Windows measurements. Never infer a
# hardware channel, permission or firmware opcode from a marketing name.
# Read queries shared by the monitor and controller. No writes or elevation here.
function Read-YmccFirmware($b,[string]$query,[int]$index=0,[int]$sub=0) {
    $method='Thermal_Information'
    $op=switch($query){
        'table' {2}
        'entry' {3}
        'temp' {4}
        'maxRpm' {9}
        'relatedCount' {$method='GetFanSensors';1}
        'related' {$method='GetFanSensors';2}
        'rpm' {5}
        'balanced' {10}
        'mode' {11}
        'boost' {12}
        'shift' {$method='GameShiftStatus';2}
        'ceiling' {$method='TccControl';1}
        'range' {$method='TccControl';2}
        'offset' {$method='TccControl';3}
        default {throw 'unknown query'}
    }
    if($method -notin $b.methods -or $index -lt 0 -or $index -gt 255){return $null}
    if($sub -lt 0 -or $sub -gt 15){return $null}
    $word=[uint32]($op -bor ($index -shl 8) -bor ($sub -shl 16))
    try{
        $reply=Invoke-CimMethod -InputObject $b.device -MethodName $method -Arguments @{arg2=$word} -OperationTimeoutSec 2 -ErrorAction Stop
        if($null -ne $reply.argr -and [long]$reply.argr -ge 0 -and [long]$reply.argr -lt 4294967295){return [long]$reply.argr}
    }catch{
        # Keep a failed discovery distinct from an invalid table. Optional
        # telemetry still reports null on unsupported queries.
        if($query -in 'table','entry'){throw}
    }
    return $null
}

# A related sensor indicates a cooling zone, not a physical fan location.
# Only classify unambiguous references actually present in the sensor table.
function Get-YmccFanRole($b,[int]$id) {
    $n=Read-YmccFirmware $b relatedCount $id
    if(!$n -or $n -gt 16 -or $n -gt $b.sensors.Count){return 'unknown'}
    $seen=@()
    for($i=0;$i -lt $n;$i++){
        $raw=Read-YmccFirmware $b related $id $i
        if($null -eq $raw -or $raw -lt 1 -or $raw -gt 511){return 'unknown'}
        $sensor=[int]($raw -band 255)
        if($sensor -notin $b.sensors -or $sensor -in $seen){return 'unknown'}
        $seen+=$sensor
    }
    if(1 -in $seen -and 6 -in $seen){return 'shared'}
    if(1 -in $seen){return 'cpu'}
    if(6 -in $seen){return 'gpu'}
    return 'unknown'
}

# Pure identity and policy. No device, user profile, report or UI overrides here.
# Only the existing controller can grant a write after its own per-session checks.
function Test-YmccM16R1($pc) {
    $model=([string]$pc.Model -replace '[\s._()\-]','')
    return ($pc.PCSystemType -eq 2 -and ([string]$pc.Manufacturer).Trim() -match '^(Dell( Inc\.?)?|Alienware( Corporation)?)$' -and
        $model -match '^(?:DELL)?ALIENWAREM16R1(?:AMD|INTEL)?$')
}

function Resolve-YmccPlatform($pc) {
    $model=([string]$pc.Model).Trim()
    $vendor=([string]$pc.Manufacturer).Trim()
    $key=$model.ToUpperInvariant() -replace '[\s._()\-]',''
    $dell=$vendor -match '^(Dell( Inc\.?)?|Alienware( Corporation)?)$'
    $mobile=$pc.PCSystemType -eq 2
    $nonMobile=$null -ne $pc.PCSystemType -and $pc.PCSystemType -notin 0,2
    $id='unconfirmed'
    $match='unknown'
    $series='other'
    $name=if($model){$model}else{'未识别机型'}
    # Recognize the complete SMBIOS name. A code buried in another SKU must
    # never unlock its UI, sensor layout, A15 trial or A51 power curve.
    $short=$key -replace '^DELL',''
    $sku=$short -replace '^ALIENWARE',''
    $profiles=@(
        @('AA16250','^(?:16AREA51|AREA5116)?AA16250(?:AMD|INTEL)?$','Area-51 16'),
        @('AA18250','^(?:18AREA51|AREA5118)?AA18250(?:AMD|INTEL)?$','Area-51 18'),
        @('DA15260','^(?:15)?DA15260$','星刃 A15'),
        @('AC16250','^(?:16AURORA)?AC16250$','星舰 A16'),
        @('AC16251','^(?:16XAURORA)?AC16251$','星舰 A16X'),
        @('DX13260','^(?:XPS13)?DX13260$','XPS 13')
    )
    $looksKnown=$key -match 'AA1[68]250|DA15260|AC1625[01]|DX13260'
    if($dell -and !$nonMobile){
        foreach($row in $profiles){
            if($sku -match $row[1]){
                $id=$row[0];$name=$row[2]+' · '+$id;$match='exact'
                $series=if($id -eq 'DX13260'){'xps'}else{'alienware'}
                break
            }
        }
    }
    # Legacy families retain their existing firmware checks. A chassis type
    # alone is sufficient for a read-only query, never for controller access.
    # Keep the G identities covered by the existing controller fixtures.
    # A new four-digit suffix is not proof of the same controller.
    $g=$short -match '^(?:G3(?:15)?3590|G5(?:15)?(?:SE)?5505|G7(?:17)?7700|G155530|G167630)(?:SE|GAMING|GAMINGLAPTOP)?$'
    $branded=$short -match '^ALIENWARE' -or ($vendor -match '^Alienware' -and $mobile)
    $alien=$branded -and $sku -match '^(?:(?:X1[456]|M1[68]|AREA51M)(?:R[12])?|M1[34578]X?(?:R[1-7])?|1[357]R[1-5]|(?:16|18)AREA51|AREA51(?:16|18))(?:AMD|INTEL)?$'
    if($match -ne 'exact'){
        if($looksKnown){$match='conflict'}
        elseif(!$dell){$match='external'}
        elseif($nonMobile){$match='nonMobile'}
        elseif($g -or $alien){
            $match='legacy'
            $series=if($g){'g'}else{'alienware'}
        }elseif($short -match '^G(?:3|5|7|15|16)\d'){$series='g'}
        elseif($short -match '^XPS'){$series='xps'}
        elseif($short -match '^(?:LATITUDE|PRECISION|INSPIRON|VOSTRO|PRO|PLUS)'){$series='portable'}
        elseif($short -match '^ALIENWARE' -or $vendor -match '^Alienware'){$series='alienware'}
    }
    $legacy=$match -eq 'legacy' -or $id -in 'AA16250','AA18250'
    $knownMonitor=$id -in 'DA15260','AC16250','AC16251'
    $probe=$dell -and !$nonMobile -and !!$key -and $match -ne 'conflict' -and
        ($knownMonitor -or $legacy -or ($mobile -and $id -ne 'DX13260'))
    # A shortened alias may select a page, but cannot expand the original
    # controller's eligibility when chassis information is unavailable.
    $classicBoard=$legacy -and ($mobile -or $g -or $key -match '^ALIENWARE(?:X1[456]|M1[345678]|1[357]R[1-9]|1[68]AREA51|AREA51M|AA1[68]250)')
    $policy=if($classicBoard){'legacy'}elseif($id -eq 'DA15260'){'a15-trial'}elseif($probe){'read-only'}else{'none'}
    # Non-Dell hosts keep the peripheral UI. A claimed Dell model without
    # matching manufacturer evidence must not enable the classic controller.
    $external=$match -eq 'external' -and !!$vendor -and $key -notmatch '^(?:DELL|ALIENWARE|XPS)'
    $desktop=$match -eq 'nonMobile' -and $pc.PCSystemType -eq 1 -and $short -match '^(?:OPTIPLEX|ALIENWAREAURORAR|ALIENWAREAREA51R|XPS[89]\d{3}|G55090)'
    $limited=!($legacy -or $external -or $desktop)
    $family=if(!$limited){'classic'}elseif($series -in 'xps','portable'){'mobile'}else{'monitor'}
    return @{
        code=$id;label=$name;family=$family;limited=$limited
        match=$match;series=$series;probe=[bool]$probe;thermalPolicy=$policy
    }
}

# Evidence exported by a user-initiated inventory. Never deserialize it into a
# controller. No write flags, tokens, full CIM paths or unfiltered error text.
function Get-YmccAdaptationEvidence($platform,$board,[string]$probeState,$samples) {
    $facts=[ordered]@{
        version=1; match=$platform.match; series=$platform.series; family=$platform.family
        thermalPolicy=$platform.thermalPolicy; firmwareState=$probeState; writeTest='not-run'
        interfaces=@(); fanIds=@(); sensorIds=@(); roles=@(); maxRpm=@()
        declaredModes=$null; modeIds=@(); listsG=$null; observedModes=@()
        rpmSamples=@(); temperatureSamples=@{cpu=0;gpu=0}
    }
    if($null -ne $board){
        $facts.interfaces=@($board.methods | Where-Object {$_ -in 'Thermal_Information','GetFanSensors','Thermal_Control','GameShiftStatus','TccControl'})
        $facts.fanIds=$board.ids
        $facts.sensorIds=$board.sensors
        $facts.roles=$board.roles
        $facts.maxRpm=$board.maxRpm
        $facts.declaredModes=$board.declaredPresets
        $facts.modeIds=$board.observedPresets
        if(171 -in $board.observedPresets){$facts.listsG=$true}
        elseif($board.observedPresets.Count -eq $board.declaredPresets){$facts.listsG=$false}
        # Count valid observations per channel, including stopped fans. Do
        # not infer a G switch, physical position or fan control ability.
        $facts.rpmSamples=@(foreach($id in $board.ids){0})
        foreach($s in $samples){
            for($i=0;$i -lt $board.ids.Count;$i++){
                if($i -lt $s.rpm.Count -and $null -ne (Get-YmccValue $s.rpm[$i] 20000)){$facts.rpmSamples[$i]++}
            }
            if($null -ne (Get-YmccValue $s.cpuTemp 125 1)){$facts.temperatureSamples.cpu++}
            if($null -ne (Get-YmccValue $s.firmwareGpuTemp 125 1)){$facts.temperatureSamples.gpu++}
            if($null -ne (Get-YmccValue $s.profile 254) -and $s.profile -notin $facts.observedModes){$facts.observedModes+=$s.profile}
        }
    }
    return $facts
}

function Resolve-YmccProbeError($errorRecord) {
    $err=$errorRecord.Exception
    if($err.StatusCode -eq 'AccessDenied' -or $err.NativeErrorCode -eq 2 -or
       $err -is [UnauthorizedAccessException] -or $errorRecord.CategoryInfo.Category -eq 'PermissionDenied' -or
       $err.Message -match '拒绝访问|access.+denied|0x80041003|0x80070005'){return 'denied'}
    if($err.StatusCode -in 'InvalidClass','InvalidNamespace','NotFound'){return 'absent'}
    if($err -is [TimeoutException] -or $err.StatusCode -eq 'TimedOut'){return 'timeout'}
    if($err.Message -eq 'unsupported'){return 'unrecognized'}
    return 'unavailable'
}
function Get-YmccLocalComputer {
    try{
        $pc=Get-CimInstance -ClassName Win32_ComputerSystem -Property Model,Manufacturer,PCSystemType -OperationTimeoutSec 3 -ErrorAction Stop
        if($pc.Model){return $pc}
    }catch{}
    $bios=Get-ItemProperty -LiteralPath 'HKLM:\HARDWARE\DESCRIPTION\System\BIOS' -ErrorAction SilentlyContinue
    return @{Manufacturer=$bios.SystemManufacturer;Model=$bios.SystemProductName}
}
function Get-YmccValue($v,[double]$max,[double]$min=0){
    if($null -ne $v -and $v -is [ValueType] -and $v -isnot [bool] -and $v -ge $min -and $v -le $max){return $v}
    return $null
}
function Get-YmccBatteryHealth($design,$full){
    if($design.Count -ne 1 -or $full.Count -ne 1 -or !$design[0].InstanceName -or $design[0].InstanceName -ne $full[0].InstanceName){return $null}
    $d=Get-YmccValue $design[0].DesignedCapacity 250000 1000
    $f=Get-YmccValue $full[0].FullChargedCapacity 250000 1
    if($d -and $f -and $f -le 1.15*$d){return [int][math]::Round(100*$f/$d)}
    return $null
}
function Get-YmccSupply {
    try{
        Add-Type -AssemblyName System.Windows.Forms -ErrorAction Stop
        $p=[Windows.Forms.SystemInformation]::PowerStatus
        $soc=if(([int]$p.BatteryChargeStatus -band 128) -eq 0 -and $p.BatteryLifePercent -ge 0 -and $p.BatteryLifePercent -le 1){[int][math]::Round($p.BatteryLifePercent*100)}else{$null}
        return @{ac=$p.PowerLineStatus.ToString();percent=$soc}
    }catch{return @{ac='Unknown';percent=$null}}
}
function Get-YmccBatteryData {
    $r=@{brightness=$null;health=$null;watts=$null;flow=''}
    try{
        $br=@(Get-CimInstance -Namespace root\wmi -ClassName WmiMonitorBrightness -OperationTimeoutSec 2 -ErrorAction Stop|Where-Object {$_.Active})
        if($br.Count -eq 1){$r.brightness=Get-YmccValue $br[0].CurrentBrightness 100}
    }catch{}
    try{
        $d=@(Get-CimInstance -Namespace root\wmi -ClassName BatteryStaticData -OperationTimeoutSec 2 -ErrorAction Stop)
        $f=@(Get-CimInstance -Namespace root\wmi -ClassName BatteryFullChargedCapacity -OperationTimeoutSec 2 -ErrorAction Stop)
        $r.health=Get-YmccBatteryHealth $d $f
    }catch{}
    try{
        $b=@(Get-CimInstance -Namespace root\wmi -ClassName BatteryStatus -OperationTimeoutSec 2 -ErrorAction Stop)
        if($b.Count -eq 1 -and $b[0].Discharging -and !$b[0].Charging){
            $rate=Get-YmccValue $b[0].DischargeRate 400000 1
            if($rate){$r.watts=[math]::Round($rate/1000,1);$r.flow='discharge'}
        }
    }catch{}
    return $r
}
function Get-YmccWindowsPolicy {
    # Read the selected base plan and its AC/DC settings, not the effective OEM mode.
    $r=@{scheme=$null;boost=$null;epp=$null}
    $exe=Join-Path $env:SystemRoot 'System32\powercfg.exe'
    try{
        $line=& $exe /getactivescheme 2>$null | Out-String
        if($LASTEXITCODE -ne 0 -or $line -notmatch '([a-f0-9]{8}-(?:[a-f0-9]{4}-){3}[a-f0-9]{12})'){return $r}
        $id=$Matches[1]
        $r.scheme=switch($id){
            '381b4222-f694-41f0-9685-ff5bb260df2e' {'平衡'}
            'a1841308-3541-4fab-bc81-f71556f20b4a' {'节能'}
            '8c5e7fda-e8bf-4a96-9a85-a6e23a8c635c' {'高性能'}
            default {'其他计划'}
        }
        foreach($key in 'boost','epp'){
            $alias=if($key -eq 'boost'){'PERFBOOSTMODE'}else{'PERFEPP'}
            $text=& $exe /qh $id SUB_PROCESSOR $alias 2>$null | Out-String
            $indices=[regex]::Matches($text,'(?im)0x([0-9a-f]{8})\s*$')
            # PERFEPP includes hexadecimal minimum, maximum and step before AC/DC.
            if($key -eq 'epp' -and $indices.Count -eq 5 -and $indices[0].Groups[1].Value -eq '00000000' -and
                $indices[1].Groups[1].Value -eq '00000064' -and $indices[2].Groups[1].Value -eq '00000001'){
                $indices=@($indices[3],$indices[4])
            }
            if($LASTEXITCODE -eq 0 -and $indices.Count -eq 2){
                $pair=@($indices |ForEach-Object {[Convert]::ToInt64($_.Groups[1].Value,16)})
                $max=if($key -eq 'boost'){6}else{100}
                if($pair[0] -le $max -and $pair[1] -le $max){$r[$key]=$pair}
            }
        }
    }catch{}
    return $r
}
function Get-YmccLaptopSample($cache) {
    $now=[datetime]::UtcNow
    if(!$cache.time -or ($now-$cache.time).TotalSeconds -ge 30){
        $cache.policy=Get-YmccWindowsPolicy
        $cache.time=$now
    }
    if(!$cache.last -or ($now-$cache.last).TotalSeconds -ge 10){
        $cache.data=Get-YmccBatteryData
        $cache.last=$now
    }
    $power=Get-YmccSupply
    $ac=$power.ac
    $slot=if($ac -eq 'Online'){0}elseif($ac -eq 'Offline'){1}else{-1}
    $policy=$cache.policy
    $data=$cache.data
    return @{ac=$ac;percent=$power.percent;health=$data.health;brightness=$data.brightness;scheme=$policy.scheme
        boost=$(if($slot -ge 0 -and $policy.boost){$policy.boost[$slot]}else{$null})
        epp=$(if($slot -ge 0 -and $policy.epp){$policy.epp[$slot]}else{$null})
        discharge=$(if($slot -eq 1){$data.watts}else{$null});sampled=$now.Ticks.ToString()}
}
