# 只运行函数，模拟音量和灯控，不打开音频设备或灯控程序
$ErrorActionPreference='Stop'
$root=Split-Path $PSScriptRoot
$errors=$null
$ast=[Management.Automation.Language.Parser]::ParseFile((Join-Path $root 'AlienFX-Studio.ps1'),[ref]$null,[ref]$errors)
if($errors.Count){throw $errors[0]}
$names='Stop-MusicMic Update-MusicSources Select-InternalArray Get-MicSession Test-VoiceLocalRequest ConvertFrom-Body Handle-Request New-MediaLinks Get-Prop Get-PropNames Get-MusicLevel New-NativeEffectCommand ConvertTo-Rgb ConvertTo-Hex Step-Music Step-Mode Start-Mode Stop-PlaybackMeter Copy-Frame Set-FrameZone Scale-Rgb Get-HardwareDeviceList Get-AccessoryTargets Set-NativeEffect Test-ExternalPeripheral Resolve-HardwareProfile' -split ' '
foreach($fn in $ast.FindAll({param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -in $names},$true)){. ([scriptblock]::Create($fn.Extent.Text))}
foreach($v in 5,8) {
    $effects=if($v -eq 5){'breath wave dual pulse mixed rider laser off'}else{'breath morph back pulse spectrum wave rainbow circle off'}
    foreach($effect in $effects.Split(' ')){
        $cmd=New-NativeEffectCommand 2 $v $effect '#010203' '#0456ff'
        if($cmd -notmatch '^setglobal=2,\d+,1(,1,2,3(,4,86,255)?)?$'){throw $cmd}
    }
}
function Write-StudioLog {}
function Update-RainbowStarted {}
function Read-HardwareStatus { @{Ok=$true;Text=$sample} }
$sample="Device #1 - Keyboard, VID#3426, PID#11196, APIv5, 0 lights`nDevice #3 - AW510K, VID#1266, PID#6192, APIv8, 0 lights"
$AA16250Cli='Fake-Command'
$NativeExternal=@{};$NativePreview=@{};$AccessoryColors=@{};$Community=@{}
$DeviceProfileId='a51';$Mode='idle';$ValidModes=@('idle','music');$FxQueue=New-Object System.Collections.Queue
$RainbowOn=@{keyboard=$true;rear=$true};$Sent=@{}
function Fake-Command { $script:command=$args[0]; $script:LASTEXITCODE=0 }
$r=Set-NativeEffect @{model='builtin';effect='breath';color='#010203'}
if(!$r.ok -or $command -ne 'setglobal=1,2,1,1,2,3' -or !$RainbowOn.rear -or $RainbowOn.keyboard){throw "V5 $($r.error) $command"}
$r=Set-NativeEffect @{model='aw510k';effect='breath';color='#010203'}
if(!$r.ok -or $command -ne 'setglobal=3,7,1,1,2,3'){throw "V8 $($r.error) $command"}
if($NativePreview.builtin.color -ne '#010203' -or !$NativePreview.aw510k.at){throw 'native preview'}
$sample=$sample.Replace('APIv8','APIv7')
if((Set-NativeEffect @{model='aw510k';effect='breath';color='#010203'}).ok){throw '接口误匹配'}
$meter=[pscustomobject]@{peak=0;Age=10;Error=$null;closed=$false}
$meter|Add-Member ScriptMethod TakePeak {return $this.peak}
$meter|Add-Member ScriptMethod Stop {$this.closed=$true}
$PlaybackMeter=$meter
$Mode='music';$ModeIntervalMs=@{idle=1000;music=115};$ModeDirty=$true;$KbdDev=1
$ModeState=@{rgb=@(30,155,230);color='#1e9be6';band=-1;level=0.0;slow=0;play=@{first=$true;strictFrame=$true}}
$Frame=@{'1:43'=@(0,0,0);'0:1'=@(1,2,3)}
$ZoneLights=@{keyboard_all=,@(1,43)}
$writes=0
function Send-Frame($f,[switch]$KeyboardOnly,[switch]$AllKeyboard,$GamePlay){
    if(!$KeyboardOnly -or !$AllKeyboard -or !$GamePlay.strictFrame -or $f['0:1'][2] -ne 3){throw '范围错误'}
    $script:writes++;$script:blue=$f['1:43'][2]
    return @{ExitCode=0}
}
Step-Music
$ModeDirty=$false
Step-Music
if($writes -ne 1){throw '静音重复下发'}
$meter.peak=800;Step-Music
if($blue -lt 150 -or $blue -gt 230){throw '峰值响应'}
$meter.peak=0;1..15|ForEach-Object {Step-Music}
if($blue -gt 10){throw '衰减错误'}
$meter.Age=2000;$NextTick=[datetime]::MinValue
Step-Mode
if(!$meter.closed -or $Mode -ne 'idle' -or !$ModeInfo.error){throw '超时停止失败'}
'PASS V5/V8 硬件灯效、独立分区、静音去重、音量响应、衰减及超时停机'

# No real audio or hardware. Exercise the production route and state machine with a fake meter.
$arr=@{state=1;form=4;id='{11111111-2222-3333-4444-555555555555}';name='Microphone Array on SoundWire Device';bus='SOUNDWIRE';path='{1}.SOUNDWIRE\SDCA'}
$other=$arr.Clone();$other.bus='USB'
$headset=$arr.Clone();$headset.form=5
$absent=$arr.Clone();$absent.state=4
if((Select-InternalArray @($arr,$other,$headset,$absent)) -ne "{0.0.1.00000000}.$($arr.id)"){throw '阵列选错'}
foreach($case in @(@($arr,$arr),@($other,$headset,$absent))){
    try{$result=Select-InternalArray $case;throw "误用 $result"}catch{if("$_" -notmatch '唯一确认'){throw}}
}
Add-Type -TypeDefinition @'
namespace Ymcc {
    public class Surface {}
    public class PlaybackMeter {
        public bool Closed,Mic;
        public string Error;
        public static bool Block;
        public static void CheckInput(string id){if(Block)throw new System.Exception("模拟静音");}
        public PlaybackMeter(bool spectrum){}
        public int InputLevel=35,SystemLevel=71;
        public string InputError;
        public void EnableInput(string id){Mic=true;InputError=null;}
        public void DisableInput(){Mic=false;}
        public bool RenewInput(){return Mic&&!Closed&&Error==null&&InputError==null;}
        public void Stop(){Closed=true;Mic=false;}
    }
}
'@
function Reset-WriteReport {}
function Test-TargetsAvailable {}
function New-MediaGrid {return @{}}
function Resolve-RainbowKeyboard {return @{Supported=$true;Index=1}}
function Get-InternalArray {return 'test'}
function Step-Music {
    if($script:PlaybackMeter.Error){throw $script:PlaybackMeter.Error}
    $script:ModeInfo=@{variant=$script:ModeOpts.variant}
}
function Send-LightResponse($ctx,$data,$before){$script:reply=$data}
function Send-Json($ctx,$data,$code=200){$script:reply=$data;$script:replyCode=$code}
function Add-EventLog {}
function Send-LinkedAccessories {}
$Port=18751;$key='a'*32;$site="http://127.0.0.1:$Port"
function Invoke-TestRequest($route,$payload,$session=$key,$origin=$site){
    $script:reply=$null;$script:replyCode=0
    $q=@{HttpMethod='POST';ContentType='application/json';Url=[uri]"$site/api/$route";Headers=@{Host="127.0.0.1:$Port";Origin=$origin;'X-YMCC-Mic'=$session}}
    Handle-Request @{Request=$q} ($payload|ConvertTo-Json -Compress -Depth 4)
    if(!$script:reply){throw '无响应'}
}
$HasChassis=$true;$AA16250ChassisDev=0
$body=@{mode='music';color='#12BEEF';variant='waveform';links=@{body=$true;aw510k=$true;aw610m=$true}}
Invoke-TestRequest mode $body
if(!$reply.ok -or $PlaybackMeter.Mic){throw "默认播放失败 $($reply.error)"}
$original=$PlaybackMeter;$originalClock=$ModeState.phaseClock
$body.source='builtinMic'
Invoke-TestRequest mode $body '' 
if($replyCode -ne 403){throw '缺少会话'}
Invoke-TestRequest mode $body $key 'https://example.org'
if($replyCode -ne 403){throw '非本机网页'}
Invoke-TestRequest mode $body $key ''
if($replyCode -ne 403){throw '缺少来源'}
[Ymcc.PlaybackMeter]::Block=$true
Invoke-TestRequest mode $body
if($reply.error -notmatch '模拟静音' -or $original.Closed -or $PlaybackMeter.Mic){throw "静音不应影响原模式 $($reply.error)"}
[Ymcc.PlaybackMeter]::Block=$false
Invoke-TestRequest mode $body
if(!$reply.ok -or !$PlaybackMeter.Mic -or $original.Closed -or !$reply.modeInfo.micActive){throw "叠加失败 $($reply.error)"}
if($PlaybackMeter -ne $original -or $ModeState.phaseClock -ne $originalClock -or $reply.modeInfo.systemLevel -ne 71 -or $reply.modeInfo.inputLevel -ne 35){throw '叠加时不应重启播放设备或重置相位'}
$active=$PlaybackMeter
Invoke-TestRequest mic @{action='renew'}
if(!$reply.owner){throw '续期失败'}
Invoke-TestRequest mic @{action='close'} ('b'*32)
if($active.Closed -or !$active.Mic){throw '旧页面不应关闭新会话'}
$body.source='keepMic'
Invoke-TestRequest mode $body
if(!$reply.ok -or $active.Closed){throw '更新不应重开相同音源'}
Invoke-TestRequest mic @{action='playback'}
if(!$reply.ok -or $active.Closed -or $active -ne $PlaybackMeter -or $PlaybackMeter.Mic -or $Mode -ne 'music' -or !$ModeInfo.links.aw610m -or !$ModeInfo.links.aw510k -or !$ModeInfo.links.body -or $ModeInfo.variant -ne 'waveform'){throw "回到系统播放失败 $($reply.error)"}
Invoke-TestRequest mode $body
if($replyCode -ne 409 -or $PlaybackMeter.Mic){throw '过期页面不应重开麦克风'}
$body.source='builtinMic'
Invoke-TestRequest mode $body
$active=$PlaybackMeter
Invoke-TestRequest mic @{action='close'}
if($active.Closed -or $active.Mic -or $Mode -ne 'music' -or $ModeInfo.micActive){throw '关页时应仅释放麦克风'}
Invoke-TestRequest mode $body
$PlaybackMeter.InputError='模拟静音或租期超时';$NextTick=[datetime]::MinValue
Step-Mode
if($PlaybackMeter.Closed -or $PlaybackMeter.Mic -or $Mode -ne 'music' -or $ModeInfo.micActive -or $ModeInfo.micNotice -notmatch '继续跟随' -or !$ModeInfo.links.aw510k){throw '麦克风异常应继续联动系统声'}
Invoke-TestRequest mode $body
if(!$PlaybackMeter.Mic -or $ModeInfo.micNotice){throw '手动重新叠加'} 
Invoke-TestRequest mode $body
$active=$PlaybackMeter;$active.Error='超时';$NextTick=[datetime]::MinValue
Step-Mode
if(!$active.Closed -or $Mode -ne 'idle' -or $ModeInfo.error -notmatch '超时'){throw '中断未释放设备'}
'PASS 内置阵列筛选、默认关闭、来源校验、静音保护、联动保留、续期、跨页隔离、关页和异常释放'

