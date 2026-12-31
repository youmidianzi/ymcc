# Exercise the real renderer and mode transitions without HID, CLI or audio devices.
$ErrorActionPreference='Stop'
$root=Split-Path $PSScriptRoot
$ShortcutFile=Join-Path $root 'shortcut_profiles.json'
$tokens=$errors=$null
$tree=[Management.Automation.Language.Parser]::ParseFile((Join-Path $root 'AlienFX-Studio.ps1'),[ref]$tokens,[ref]$errors)
if($errors.Count){throw $errors[0]}
$names=('Get-Prop Get-PropNames Read-JsonFile Read-ShortcutDoc Test-ShortcutDoc Get-ShortcutApp Get-ShortcutKeyIds '+
 'Get-ShortcutModifierIds Get-ShortcutGroupColor Get-ShortcutModifierColor Get-ModifierName ConvertTo-ModifierMask '+
 'Build-ShortcutLayout ConvertTo-Rgb ConvertTo-Hex Copy-Frame Set-FrameZone Set-FrameLight Get-Aw510Keys '+
 'New-WaveShortcut Get-WaveShortcutLayer Set-WaveShortcutFrame Set-WaveShortcut Get-ShortcutsResponse Invoke-Shortcuts '+
 'Step-Shortcuts Step-Music Start-Mode Set-SpectrumFrame New-MediaGrid New-MediaLinks Get-LinkedColors Set-MediaBody Stop-PlaybackMeter') -split ' '
foreach($fn in $tree.FindAll({param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -in $names},$true)){
    . ([scriptblock]::Create($fn.Extent.Text))
}
Add-Type -Path (Join-Path $root 'MediaSurface.cs')
Add-Type -TypeDefinition @'
namespace Ymcc {
 public class PlaybackMeter {
   public PlaybackMeter(bool spectrum) { if(!spectrum) throw new System.Exception(); }
   public int[] TakeWave(){ int[] a=new int[22];a[0]=950;a[6]=1100;return a; }
   public void Stop(){}
 }
}
'@
function Resolve-RainbowKeyboard { @{Supported=$true;Index=3} }
function Get-ModifierMask { $script:held }
function Write-StudioLog {}
function Add-EventLog {}
function Update-DeviceBinding {}
function Send-Frame($f,[switch]$KeyboardOnly,[switch]$AllKeyboard,[switch]$Force,$GamePlay){
    if(!$AllKeyboard){throw 'expected one full keyboard frame'}
    $script:Frame=$f
    $script:writes++
    @{ExitCode=0}
}
$zones=(Get-Content (Join-Path $root 'aa16250_zones.json') -Encoding UTF8 -Raw|ConvertFrom-Json).zones
$ZoneLights=@{}
foreach($name in 'rear_bar','fans','touchpad','power','head','keyboard_all'){
    $ZoneLights[$name]=@(foreach($x in $zones.$name.lights){, @([int]($name -eq 'keyboard_all'),[int]$x.id)})
}
$KbdLights=$ZoneLights.keyboard_all
$KbdIds=$zones.keyboard_all.lights.id
$AllLights=@($ZoneLights.Values|ForEach-Object {$_})
$FxQueue=New-Object System.Collections.Queue
$DeviceProfileId='a51';$KbdDev=3;$ValidModes='music','shortcuts','idle'
$HasChassis=$true;$AA16250ChassisDev=2
$Mode='idle';$Frame=@{};$held=0;$writes=0
$opts=@{variant='waveform';color='#FF0000';links=@{body=$true;aw510k=$true;aw610m=$true;aw620m=$true}}
$apply=@{action='apply';id='yysls'}
Read-ShortcutDoc
if($ShortcutError){throw $ShortcutError}
Start-Mode 'music' $opts
Step-Music
$clock=$ModeState.phaseClock
$meter=$PlaybackMeter
$status=Invoke-Shortcuts $apply
if(!$status.active -or !$status.waveOverlay -or $status.mode -ne 'music' -or $status.current.missing.Count -or
   $status.layers.Count -ne 8 -or $writes -ne 1 -or $ModeState.phaseClock -ne $clock){throw 'music was interrupted'}
if((Build-ShortcutLayout (Get-ShortcutApp 'yysls') 0 'aw510k').missing.Count){throw 'unmapped external key'}
foreach($mask in 0,4,2,0){
    $held=$mask
    $prior=$writes
    Step-Music
    $overlay=$ModeState.waveKeys
    $external=Get-LinkedColors 'aw510k' $ModeState.surface $overlay
    $mouse=Get-LinkedColors 'aw610m' $ModeState.surface $overlay
    $expected=if($mask -eq 4){'#FF38BC'}else{'#A17CFF'}
    if($writes -ne $prior+1 -or $ModeInfo.app -ne 'yysls' -or !$ModeInfo.waveOverlay -or
       $ModeInfo.variant -ne 'waveform' -or $PlaybackMeter -ne $meter -or $ModeState.phaseClock -ne $clock){throw 'extra write or reset'}
    if((ConvertTo-Hex $Frame['1:44']) -ne '#FFE000' -or $external['146'] -ne '#FFE000' -or
       (ConvertTo-Hex $Frame['1:43']) -ne '#39D8BC' -or $external['154'] -ne '#39D8BC' -or
       (ConvertTo-Hex $Frame['1:21']) -ne $expected -or $external['161'] -ne $expected){throw "wrong key color mask $mask"}
    $pos=$ModeState.grid[47]
    if((ConvertTo-Hex $Frame['1:47']) -ne (ConvertTo-Hex ($ModeState.surface.At($pos[0],$pos[1]))) -or
       $external['122'] -ne $ModeState.surface.External(122) -or $mouse['0'] -ne (ConvertTo-Hex ($ModeState.surface.Mouse()))){throw 'wave background changed'}
    if($mask -eq 4 -and ($status.layers.alt.legend|Where-Object key -eq '1').label -ne '奇术5'){throw 'wrong alt layer'}
}
$status=Invoke-Shortcuts @{action='stop'}
Step-Music
if($status.active -or $ModeInfo.waveOverlay -or $Mode -ne 'music' -or $PlaybackMeter -ne $meter -or $ModeState.waveKeys){throw 'stop removed music'}
$status=Invoke-Shortcuts $apply
$status=Invoke-Shortcuts @{action='solo';id='yysls'}
if($Mode -ne 'shortcuts' -or $PlaybackMeter -or $status.waveOverlay -or !$status.active){throw 'solo did not keep shortcuts'}
Start-Mode 'music' $opts
Step-Music
if(!$ModeInfo.waveOverlay){throw 'shortcut first'}
Start-Mode 'music' $opts
Step-Music
if(!$ModeInfo.waveOverlay){throw 'lost on links refresh'}
$status=Invoke-Shortcuts @{action='apply';id='wukong'}
if($Mode -ne 'shortcuts' -or $status.waveOverlay){throw 'other profile changed'}
Start-Mode 'music' $opts
Step-Music
if($ModeInfo.waveOverlay -or $ModeState.waveKeys){throw 'unexpected overlay'}
'PASS waveform and shortcuts in either order, independent stop, 2 layouts, Alt, one write per frame, mouse and other profiles'
