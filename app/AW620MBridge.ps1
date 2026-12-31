# AW620M / AW520H 独立任务。每个进程仅加载所选型号的本机灯光插件。
# 不加载临时可执行文件，不使用 AlienFX 数字设备号，不保存配置、不重试写灯。
param(
    [ValidateSet('inspect','apply','stream')][string]$Action = 'inspect',
    [string]$Zone, [string]$Color, [string]$Effect,
    [ValidateSet('aw620m','aw520h')][string]$Model='aw620m'
)
$ErrorActionPreference='Stop'
if ($PSVersionTable.PSVersion -lt [version]'7.6' -or [Environment]::Version.Major -lt 10 -or
    $ExecutionContext.SessionState.LanguageMode -ne 'FullLanguage') { exit 15 }
if ($Action -ceq 'apply') {
    if (($Model -eq 'aw520h' -and $Zone -cne 'all') -or $Zone -cnotin 'all','1','2','3' -or $Color -cnotmatch '\A[0-9a-fA-F]{6}\z' -or
        $Effect -cnotin 'Color','Pulse','Breathing','Spectrum') { exit 10 }
} elseif ($Action -cnotin 'inspect','stream') { exit 10 }

function Invoke-DellLighting($device,[string]$target='aw620m') {
    $headset=$target -ceq 'aw520h'
    if(!$device -or $device.VID -cne '0x413C'){return 12}
    if($headset){
        if($device.Model -cne '0xA519_AW520H' -or $device.PID -cne '0xA519'){return 12}
    }elseif($target -cne 'aw620m' -or $device.Model -cne '0x302D_AW620MDongle' -or $device.PID -cne '0x302D'){return 12}
    if (!$device.IsConnected) { return 11 }
    $manager=$device.LightingManager
    $leds=$null
    $animations=$null
    if ([string]$manager.GetLeds([ref]$leds) -ne 'Success') { return 12 }
    if($headset){
        if(($leds.ID -join ',') -cne '1' -or ($leds.Name -join ',') -cne 'HeadSet LED'){return 12}
    }elseif(($leds.ID -join ',') -ne '1,2,3' -or ($leds.Name -join ',') -cne 'Logo Head,Strip LED,Mouse Scroll'){return 12}
    if ([string]$manager.GetPredefinedAnimations([ref]$animations) -ne 'Success') { return 12 }
    $supported=@{Color=4; Breathing=7; Pulse=2; Spectrum=8}
    $choices=@{}
    foreach ($fx in $animations) {
        if (!$supported.ContainsKey($fx.Name)) { continue }
        if ($choices.ContainsKey($fx.Name) -or $supported[$fx.Name] -ne $fx.ID) { return 12 }
        $choices[$fx.Name]=$fx
    }
    if ($choices.Count -ne 4) { return 12 }
    if ($Action -ceq 'inspect') { return 0 }
    if($Action -ceq 'stream'){
        $fx=$choices.Color
        $fx.LEDs=[Collections.Generic.List[int]]::new([int[]]@($leds.ID))
        $fx.Brightness=80
        [Console]::Out.WriteLine('READY')
        [Console]::Out.Flush()
        $previous=''
        while($null -ne ($line=[Console]::In.ReadLine())){
            if($line -cnotmatch '\A[0-9A-F]{6}\z'){return 10}
            $now=@($repo.Devices)
            if($now.Count -gt 1){return 16}
            if($now.Count -ne 1 -or ![object]::ReferenceEquals($device,$now[0]) -or !$device.IsConnected){return 11}
            if($previous -cne $line){
                $fx.Colors=[uint32[]]@([Convert]::ToUInt32(('FF'+$line),16))
                if([string]$manager.PlayCustomizedPredifinedAnimation($fx) -ne 'Success'){return 13}
                $previous=$line
            }
            [Console]::Out.WriteLine("OK $line")
            [Console]::Out.Flush()
        }
        return 0
    }
    if ($Action -cne 'apply' -or !$device.IsConnected) { return 11 }
    if(($headset -and $Zone -cne 'all') -or !$choices.ContainsKey($Effect)){return 10}
    $fx=$choices[$Effect]
    $ids=if ($Zone -ceq 'all') {$leds.ID} else {[int]$Zone}
    $fx.LEDs=[Collections.Generic.List[int]]::new([int[]]@($ids))
    if ($Effect -cne 'Spectrum') { $fx.Colors=[uint32[]]@([Convert]::ToUInt32(('FF'+$Color),16)) }
    $fx.Brightness=80
    # 此版本 Play 使用 isSave=false。只发一次，不调用 SetDefault。
    if ([string]$manager.PlayCustomizedPredifinedAnimation($fx) -ne 'Success') { return 13 }
    Start-Sleep -Milliseconds 800
    return 0
}

$repo=$null
$code=14
try {
    $base=Join-Path ([Environment]::GetFolderPath('ProgramFiles')) 'Alienware'
    $plugins=Join-Path $base 'AWCCPlugins\FXSubSystem\FXDevicePlugins\Dell.Gaming.Peripherals'
    $helper=Join-Path $base 'Alienware Command Center\Subsystems\FX\SubAgent\AWCC.Win32.Helper.dll'
    if($Model -ceq 'aw520h'){
        $dll=Join-Path $plugins 'AW520H_VID_413C_PID_A519.dll'
        $expected='0CBD52EAF7E98F763AB1C7BF1410D79EF32864955BDA85F99AFF01280F6670E8'
    }elseif($Model -ceq 'aw620m'){
        $dll=Join-Path $plugins 'AW620M_VID_413C_PID_302D.dll'
        $expected='B8499AA531AA34DE8C735B54ADDDED98AAC5DF7F8656B33F24FB079DA319BB2F'
    }else{exit 10}
    $core=Join-Path $plugins 'AWCC.FX.Core.dll'
    $hash=[Convert]::ToHexString([Security.Cryptography.SHA256]::HashData([IO.File]::ReadAllBytes($dll)))
    if ($hash -cne $expected) { exit 12 }
    $dependencies=@{
        $helper='6DA6515AA2D9A98EF0785A158E02A1B903B0846D3BCBA3BD8CB2AA4BFA9C744D'
        $core='C48BCF1D58CA3E55F775E5C011CAC670A9A5C91C194951684AE28AECCDAF5950'
        (Join-Path $plugins 'LoggerUtility.dll')='3FBCD16D079EC6E90055BC98902D255B075FFA8A2C4AD97C2048675DFA3CC710'
        (Join-Path $plugins 'Alienware_Peripherals_Common.dll')='0BC3AA8AF3744C2F2F65898EE9353E50D1FB61ACF76A3B45C23DF889428A2ADD'
    }
    foreach($file in $dependencies.Keys){
        if([Convert]::ToHexString([Security.Cryptography.SHA256]::HashData([IO.File]::ReadAllBytes($file))) -cne $dependencies[$file]){exit 12}
    }
    [void][Reflection.Assembly]::LoadFrom($helper)
    [void][Reflection.Assembly]::LoadFrom($core)
    $lib=[Reflection.Assembly]::LoadFrom($dll)

# The vendor's public LoggerFactory requests an optional host log before device discovery.
# This standalone worker has no AWCC log. No service or device-management operations are provided.
Add-Type -TypeDefinition @'
public class LightingLogHost : System.Reflection.DispatchProxy {
    protected override object Invoke(System.Reflection.MethodInfo method, object[] args){
        if(method.Name=="CreateLog")return null;
        throw new System.NotSupportedException(method.Name);
    }
}
'@
$logType=[Reflection.Assembly]::LoadFrom("$plugins\LoggerUtility.dll").GetType('LoggerUtility.Factories.LoggerFactory',$true)
$logAgent=$logType.GetProperty('Agent')
if(!$logAgent.GetValue($null)){
    $logAgent.SetValue($null,[Reflection.DispatchProxy]::Create($logAgent.PropertyType,[LightingLogHost]))
}

    $repo=[Activator]::CreateInstance($lib.GetType('Alienware_Peripherals.Core.Common.DeviceRepository',$true))
    $devices=@($repo.Devices)
    if ($devices.Count -gt 1) { $code=16 }
    elseif ($devices.Count -eq 0) { $code=11 }
    else { $code=Invoke-DellLighting $devices[0] $Model }
} catch {
    [Console]::Error.WriteLine($_.Exception.GetBaseException().Message)
    $code=14
} finally {
    if ($repo) { $repo.Dispose() }
}
exit $code
