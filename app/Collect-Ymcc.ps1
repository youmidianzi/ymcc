# Local, read-only snapshots. No automatic elevation, service, device writes or identifiers.
param(
    [string]$Folder=(Join-Path $env:LOCALAPPDATA 'YMCC\Reports'),
    [ValidateSet('unspecified','idle','office','game','render')][string]$Load='unspecified',
    [ValidateRange(1,120)][int]$Count=1,
    [switch]$ShowBacklight,
    [switch]$RevealReport
)
$ErrorActionPreference='Stop'
. (Join-Path $PSScriptRoot 'mobile\Board.ps1')
function Read-InventoryField($class,$field){
    try{
        Get-CimInstance -ClassName $class -Property $field -OperationTimeoutSec 3 -ErrorAction Stop |
            ForEach-Object {if($null -ne $_.$field){$_.$field}}
    }catch{}
}
# Firmware choices can differ from the Fn cycle and the live light state.
# Query only the keyboard setting in a manually requested A15 inventory.
function Get-A15BacklightOptions {
    $result=[ordered]@{state='unavailable';current=$null;options=@()}
    try{
        $items=@(Get-CimInstance -Namespace 'root\dcim\sysman\biosattributes' -ClassName EnumerationAttribute -Property AttributeName,CurrentValue,PossibleValue -Filter "AttributeName='KeyboardIllumination' OR AttributeName='Keyboard Illumination'" -OperationTimeoutSec 3 -ErrorAction Stop |
            Where-Object {$_.AttributeName -in 'KeyboardIllumination','Keyboard Illumination'})
        if($items.Count -ne 1){return $result}
        $field=$items[0]
        $result.options=@($field.PossibleValue | Where-Object {$_ -is [string] -and $_ -match '^[\p{L}\p{N} %._-]{1,32}$'} | Select-Object -Unique -First 12)
        if($result.options.Count){
            $result.state='listed'
            if($field.CurrentValue -in $result.options){$result.current=[string]$field.CurrentValue}
        }
    }catch{}
    return $result
}
$pc=Get-YmccLocalComputer
$platform=Resolve-YmccPlatform $pc
$apps=@(Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*','HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*' -ErrorAction SilentlyContinue |
    Where-Object {$_.DisplayName -match 'Alienware Command Center|Dell Optimizer|Alienware OC Controls|AWCC Core|MyDell|Dell Power Manager'} |
    ForEach-Object {$_.DisplayName+' '+$_.DisplayVersion} |Sort-Object -Unique)
$report=[ordered]@{
    recorded=(Get-Date).ToString('o');vendor=$pc.Manufacturer;model=$pc.Model;code=$platform.code
    cpu=@(Read-InventoryField Win32_Processor Name);graphics=@(Read-InventoryField Win32_VideoController Name)
    bios=$null;boardProduct=Read-InventoryField Win32_BaseBoard Product
    windows=Read-InventoryField Win32_OperatingSystem Version
    oemSoftware=$apps;load=$Load
    readOnly=$true;adjustmentTest='未执行';confirmation='没有切档，不判定写入通过'
    firmware='未探测';samples=@()
}
if($platform.code -eq 'DA15260' -and $ShowBacklight){
    $report.keyboardBacklight=Get-A15BacklightOptions
    if($report.keyboardBacklight.state -eq 'listed'){
        $labels=@{Disabled='关闭';Off='关闭';Dim='低亮';Bright='高亮';Auto='自动'}
        $choices=foreach($option in $report.keyboardBacklight.options){
            if($labels[$option]){$labels[$option]}else{$option}
        }
        Write-Host ('键盘背光 · BIOS 可选项　'+($choices -join ' / '))
        Write-Host '这里只列出固件设置。快捷键实际循环的档位请以键盘为准。'
    }else{
        Write-Host '没有读到键盘背光档位。可按键盘背光图标键，观察亮度循环。'
    }
}
$biosText=Read-InventoryField Win32_BIOS SMBIOSBIOSVersion
if($biosText){$report.bios=[string]$biosText}
$board=$null
$probeState='not-probed'
if($platform.probe){
    try{
        $units=@(Get-CimInstance -Namespace root\wmi -ClassName AWCCWmiMethodFunction -OperationTimeoutSec 3 -ErrorAction Stop)
        if($units.Count -eq 1){
            $board=New-YmccBoard $pc $units[0] -Inventory
            $probeState='enumerated'
        }else{$probeState=if($units.Count){'ambiguous'}else{'absent'}}
    }catch{$probeState=Resolve-YmccProbeError $_}
}
$reason=@{'not-probed'='未探测';enumerated='只读枚举完成';ambiguous='存在多个散热接口，未选择设备'
    absent='未发现散热接口';denied='权限不足，待验证';timeout='接口读取超时';unrecognized='机型或固件表未通过校验';unavailable='未取得有效固件表，待验证'}
$report.firmware=$reason[$probeState]
Write-Host ("适配检测　{0}　{1}。本次仅采集，未验证控制。" -f $platform.label,$report.firmware)
$cache=@{}
$smi=Get-Command nvidia-smi.exe -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
for($i=0;$i -lt $Count;$i++){
    if($i){Start-Sleep -Seconds 3}
    $state=if($board){Get-YmccBoardState $board}
    $power=Get-YmccLaptopSample $cache
    $loadNow=Read-InventoryField Win32_Processor LoadPercentage|Select-Object -First 1
    $entry=[ordered]@{time=(Get-Date).ToString('o');power=$power;cpuLoad=$(if($null -ne $loadNow){[int]$loadNow}else{$null});cpuTemp=$state.cpu;gpuTemp=$state.gpu
        gpuWatts=$null;gpuLoad=$null;rpm=$state.rpm;fanMaxRpm=$state.maxRpm;roles=$state.roles
        profile=$state.mode;balanced=$state.balanced;advertisedModes=$state.modes;tccOffset=$state.offset
        firmwareGpuTemp=$state.gpu;gameShift=$state.shift;boost=$state.boost}
    if($smi){
        try{
            $lines=@(& $smi.Source '--query-gpu=temperature.gpu,utilization.gpu,power.draw' '--format=csv,noheader,nounits' 2>$null)
            if($LASTEXITCODE -eq 0 -and $lines.Count -eq 1){
                $parts=$lines[0].Split(',')
                if($parts[0].Trim() -match '^\d+$'){$entry.gpuTemp=Get-YmccValue ([int]$parts[0]) 130 1}
                if($parts[1].Trim() -match '^\d+$'){$entry.gpuLoad=Get-YmccValue ([int]$parts[1]) 100}
                if($parts[2].Trim() -match '^\d+(\.\d+)?$'){$entry.gpuWatts=Get-YmccValue ([double]$parts[2]) 1500}
            }
        }catch{}
    }
    $report.samples+=,$entry
}
$report.adaptation=Get-YmccAdaptationEvidence $platform $board $probeState $report.samples
$null=[IO.Directory]::CreateDirectory($Folder)
$path=Join-Path $Folder ('YMCC-'+$platform.code+'-'+(Get-Date -Format 'yyyyMMdd-HHmmss-fff')+'.json')
$bytes=[Text.Encoding]::UTF8.GetBytes(($report|ConvertTo-Json -Depth 6))
$stream=[IO.File]::Open($path,'CreateNew','Write','None')
try{$stream.Write($bytes,0,$bytes.Length)}finally{$stream.Dispose()}
Write-Output $path
if($RevealReport){
    Write-Host '如需回传，请核对报告后右键文件，选「共享」→ 就近共享中的接收电脑。'
    try{
        Start-Process -FilePath (Join-Path $env:SystemRoot 'explorer.exe') -ArgumentList ('/select,"'+$path+'"')
    }catch{Write-Host '未能打开文件夹。报告已保存在上方路径。'}
}
