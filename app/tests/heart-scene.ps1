# New process only. No real HID implementation, status command or audio input loaded.
$ErrorActionPreference='Stop'
. (Join-Path $PSScriptRoot 'shortcut-wave.ps1')
. (Join-Path $root 'YMCC-Heart.ps1')
$names=('Test-HeartAvailable New-GameKeyReports New-RainbowReport Test-RainbowKeyboardReports New-RainbowElcReport '+
 'Get-RainbowChassisReports Test-RainbowChassisReports Step-Mode New-Frame Invoke-GameLights') -split ' '
foreach($fn in $tree.FindAll({param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -in $names},$true)){
    . ([scriptblock]::Create($fn.Extent.Text))
}
Add-Type -TypeDefinition @'
public static class YmccRainbowHid {
 public static bool fail;
 public static int keys, pads;
 public static bool SendKeyFrame(string path, byte[][] data) {
   if(path!="vid_0d62&pid_2bbc" || data.Length!=10)throw new System.Exception("Bad keyboard target");
   keys++;return !fail;
 }
 public static bool SendOutput(string path, byte[] data) {
   if(path!="vid_187c&pid_0551" || data.Length!=34)throw new System.Exception("Bad pad target");
   pads++;return !fail;
 }
}
'@
function Test-RainbowKeyboardListed {$true}
function Test-RainbowChassisListed {$true}
function Get-RainbowTestHid {$null}
function Get-PcInfo {@{model='Alienware 16 Area-51 AA16250'}}
function Resolve-RainbowKeyboard {@{Index=3;Supported=$true;Path='vid_0d62&pid_2bbc'}}
function Resolve-RainbowChassis {@{Index=2;Supported=$true;Path='vid_187c&pid_0551'}}
function Stop-LinkedWrites {}
$script:HeartLoaded=$true
$script:HasTouchpad=$true
$script:HwProfile=@{detected=$true}
$script:AA16250Cli='not-a-real-ymcc-device.exe'
$script:AA16250KbdGlobalCleared=$true
$script:RainbowOn=@{}
$script:ValidModes+='anim_heart'
$script:ModeIntervalMs=@{anim_heart=0;idle=1000}
$script:DeviceRebinds=1
$script:Sent=@{}
$script:Frame=New-Frame
$script:NativePreview=@{}
$script:Frame['0:27']=@(111,12,41)
function Expect-Refusal {
    $failed=$false
    try{Start-Mode 'anim_heart' @{}}catch{$failed=$true}
    if(!$failed -or $script:Mode -ne 'music' -or [YmccRainbowHid]::keys){throw 'guard failed'}
}
$ModeState.waveKeys=@{app='dummy'}
Expect-Refusal
$ModeState.waveKeys=$null
$ModeState.links=@{body=$true;aw510k=$true;aw610m=$true;aw620m=$false;aw520h=$false;progress=@{aw510k=@{sent=50}}}
$ModeState.micSession='dummy'
Expect-Refusal
$ModeState.micSession=$null
$DeviceProfileId='aa18250'
Expect-Refusal
$DeviceProfileId='a51'
$RainbowStarted=$true
Expect-Refusal
$RainbowStarted=$false
$AA16250ChassisDev=4
Expect-Refusal
$AA16250ChassisDev=2
Start-Mode 'anim_heart' @{}
$resume=$ModeState.resume
if($resume.links.Count -ne 5 -or !$resume.links.aw510k -or !$resume.links.aw610m -or $resume.links.aw620m -or $resume.links.aw520h){throw 'external link snapshot'}
if(!$resume.links.body -or $resume.variant -ne 'waveform' -or $PlaybackMeter){throw 'resume snapshot'}
if($HeartPattern.Count -ne 72){throw 'period'}
foreach($f in $HeartPattern){
    if($f.keys.Count -ne 84 -or $f.pad.Count -ne 10 -or $f.keys.ContainsKey('1:107')){throw 'layout'}
    if($f.keys['1:26'][0] -gt 25 -or $f.keys['1:87'][0] -ne $f.keys['1:88'][0]){throw 'outline'}
    if($f.leds['31'] -ne '#04000B' -or $f.leds['34'] -ne $f.leds['37']){throw 'pad'}
}
$session=$ModeState
Start-Mode 'anim_heart' @{}
if($ModeState -ne $session){throw 'duplicate start'}
for($n=0;$n -lt 12;$n++){
    $NextTick=[datetime]::MinValue
    $ModeState.nextKey=0;$ModeState.nextPad=0
    Step-Mode
    if($Mode -ne 'anim_heart'){throw $ModeInfo.error}
}
if(!$ModeInfo.bodyLeds -or [YmccRainbowHid]::keys -ne 12 -or [YmccRainbowHid]::pads -ne 12){throw 'incomplete playback'}
if(($Frame['0:27'] -join ',') -ne '111,12,41'){throw 'power changed'}
Start-Mode 'music' $resume
if([YmccRainbowHid]::pads -ne 16 -or $Mode -ne 'music' -or !$ModeState.waveform -or !$ModeState.links.body -or !$ModeState.links.aw510k -or !$ModeState.links.aw610m -or $ModeState.micSession){throw 'restore'}
Start-Mode 'idle' $null
Start-Mode 'anim_heart' @{}
$DeviceRebinds++
Step-Mode
if($Mode -ne 'idle' -or !$ModeInfo.error -or [YmccRainbowHid]::keys -ne 12){throw 'rebind not stopped'}
Start-Mode 'anim_heart' @{}
[YmccRainbowHid]::fail=$true
Step-Mode
if($Mode -ne 'idle' -or !$ModeInfo.error){throw 'no fail stop'}
'PASS 72 frames, 84 keys, 10 pad LEDs, guards, duplicate start, in-flight pad, music restore, rebind and failure stop'
