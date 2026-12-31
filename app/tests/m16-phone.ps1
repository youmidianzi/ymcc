# Only mock board operations. No real CIM, controls, programs, or listening sockets.
$ErrorActionPreference='Stop'
$app=Split-Path $PSScriptRoot
. (Join-Path $app 'mobile\test-board.ps1') -Definitions
. (Join-Path $app 'mobile\Mobile.ps1')
function Start-Sleep($Milliseconds){}
function Get-CimInstance {throw 'unexpected CIM'}
function Get-YmccSupply {@{ac=$script:ac}}
function Get-YmccCpuName {'unknown'}
$script:ac='Online'
$pc=@{Manufacturer='Alienware';Model='Alienware m16 R1';PCSystemType=2}
$isM16R1=Test-YmccM16R1 $pc
Assert-Board $isM16R1 'exact m16 R1'
foreach($model in 'Alienware m16 R1 AMD','Alienware m16 R1 Intel','Alienware m16 R2','Dell M16 R1','Alienware m16 R10'){
    $x=$pc.Clone();$x.Model=$model
    Assert-Board ((Test-YmccM16R1 $x) -eq ($model -match ' AMD$| Intel$')) "identity $model"
}
$b0=New-Fixture
$f=$b0.device.mockState
$f.mode=160;$f.max=100;$f.offset=0
$b=New-YmccBoard $pc $b0.device
$s=Get-YmccBoardState $b
Assert-Board ($b.m16 -and !$s.canBoost -and !$s.canGame -and !$s.canOffset) 'missing fan feedback blocks adjustment'
$b.maxRpm=@(4800,5000,5200,5500)
$s=Get-YmccBoardState $b
Assert-Board ($s.canBoost -and $s.canGame -and !$s.canOffset -and !$s.canProfile -and !$s.rpmCheck) 'four channels and declared G only'
Assert-Board (($s.roles -join ',') -eq 'gpu,cpu,gpu,cpu') 'use actual channel order'
foreach($kind in 1,3,5,8,9,10,11){
    Assert-Board ((Invoke-YmccAdjustment $b $kind 1 0 $s.rev) -eq 'invalid') "out of scope $kind"
}
$script:ac='Offline'
Assert-Board ((Invoke-YmccAdjustment $b 2 1 0 $s.rev) -ne 'ok' -and !$f.writes.Count) 'unplug cancels stale G action'
$script:ac='Online';$f.mode=163
$s=Get-YmccBoardState $b
Assert-Board (!$s.canBoost -and !$s.canGame -and !$s.canBalance) 'no automatic take-over of other modes'
$f.mode=160;$s=Get-YmccBoardState $b
Assert-Board ((Invoke-YmccAdjustment $b 2 1 0 $s.rev) -eq 'ok' -and $f.mode -eq 171) 'G on with readback'
$script:ac='Offline';$s=Get-YmccBoardState $b
Assert-Board (!$s.canBoost -and (Invoke-YmccAdjustment $b 2 0 0 $s.rev) -eq 'ok' -and $f.mode -eq 160) 'leave G on battery'
$script:ac='Online';$s=Get-YmccBoardState $b
Assert-Board ((Invoke-YmccAdjustment $b 6 4 0 $s.rev @(35,41,43,50)) -eq 'ok') 'four fan vector readback'
$s=Get-YmccBoardState $b
Assert-Board (!$s.canGame -and $s.manual -and ($s.boost -join ',') -eq '35,41,43,50') 'manual excludes G'
$script:ac='Offline';$s=Get-YmccBoardState $b
Assert-Board (!$s.canBoost -and (Invoke-YmccAdjustment $b 4 0 0 $s.rev) -eq 'ok' -and $f.mode -eq 160) 'restore manual on battery'
$script:ac='Online';$f.ids[-1]=165
$b=New-YmccBoard $pc $b0.device;$b.maxRpm=@(5100,5200,5300,5400)
Assert-Board (!(Get-YmccBoardState $b).canGame) 'no G without advertised 171'
$f.ids[-1]=160
Assert-Board ((New-YmccBoard $pc $b0.device).readOnly) 'partial table locks controls'
Assert-Board ((New-YmccBoard $pc (New-Fixture G16).device).readOnly) 'two-channel table read only'

$errors=$null
$ast=[Management.Automation.Language.Parser]::ParseFile((Join-Path $app 'AlienFX-Studio.ps1'),[ref]$null,[ref]$errors)
if($errors.Count){throw $errors[0]}
$names='Read-CommunityKeyboards Get-HardwareDeviceList Test-M16Keyboard Resolve-HardwareProfile Get-M16KeyboardState New-AccessoryColors New-NativeEffectCommand ConvertTo-Rgb' -split ' '
foreach($fn in $ast.FindAll({param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -in $names},$true)){. ([scriptblock]::Create($fn.Extent.Text))}
$Community=Read-CommunityKeyboards (Join-Path $app 'mappings\community-keyboards.json')
$line='Device #3 - Keyboard, VID#3426, PID#53936, APIv5, 0 lights'
foreach($bad in @('',$line.Replace('53936','53937'),$line.Replace('APIv5','APIv8'),"$line`n$line",($line+"`nDevice #3 - Other, VID#1266, PID#6192, APIv8, 0 lights"))){
    $profile=Resolve-HardwareProfile $bad
    Assert-Board (!$profile.detected -and !$profile.has_chassis -and $profile.kbd_dev -eq -1) 'reject missing, wrong, or ambiguous keyboard'
}
$HwProfile=Resolve-HardwareProfile $line
$DeviceReadOk=$true;$NativePreview=@{};$AccessoryColors=@{}
$s=@{device_profile='community';mode='idle';m16Keyboard=(Get-M16KeyboardState);thermal=@{state='ok';fans=@(0,2100,2200,2300)}}
$snap=Get-MobileSnapshot $s
Assert-Board ($snap.m16.available -and !$snap.media -and !$snap.chassis -and !$snap.wave.Count -and $snap.rpm.Count -eq 4) 'keyboard-only phone, four readouts'
foreach($act in 'paint','breath','wave','off'){
    $req=[pscustomobject]@{action=$act;zone='keyboard_all';color='#FF0000';expected='idle';endMic=$false}
    $p=Get-MobileAction $req $s
    if($act -in 'paint','off'){
        $colors=New-AccessoryColors $p.body.model $p.body.zone $p.body.color
        Assert-Board ($p.path -eq 'accessories' -and $colors.Count -eq 85 -and ($p.body.color -eq '#000000') -eq ($act -eq 'off')) "$act mapped 85 lamps"
    }else{
        $native=New-NativeEffectCommand 3 5 $p.body.effect $p.body.color ''
        Assert-Board ($p.path -eq 'native-effect' -and $p.body.model -eq 'darfon53936' -and $native -match '^setglobal=3,[23],1,255,0,0$') "$act APIv5"
    }
}
foreach($req in @(@{action='paint';zone='all';color='#FF0000'},@{action='rainbow'},@{action='waveform'},@{action='wave';zone='keyboard_all';color='junk'},@{action='off';model='aw510k'})){
    $blocked=$false
    try{$null=Get-MobileAction ([pscustomobject]$req) $s}catch{$blocked=$true}
    Assert-Board $blocked "reject unsupported $($req.action)"
}
$s.m16Keyboard.available=$false
$blocked=$false
try{$null=Get-MobileAction ([pscustomobject]@{action='off'}) $s}catch{$blocked=$true}
Assert-Board $blocked 'disconnected keyboard rejects control'
$snap=Get-MobileSnapshot $s
Assert-Board ($snap.ContainsKey('m16') -and !$snap.m16.available) 'real m16 with missing keyboard still shows unmatched'
$s.m16Keyboard=[pscustomobject]@{}
$blocked=$false
try{$null=Get-MobileAction ([pscustomobject]@{action='off'}) $s}catch{$blocked=$true}
Assert-Board $blocked 'incomplete m16 capability cannot issue commands'

# Windows PowerShell 5.1 can serialize a command with no pipeline output as {}.
$script:IsM16R1=$false
$a51=@{device_profile='a51';pcModel='Alienware 16 Area-51 AA16250';kbd_dev=3;key_count=92
    m16Keyboard=(Get-M16KeyboardState);mode='music';modeInfo=@{variant='waveform'};has_chassis=$true
    has_touchpad=$true;musicMix=$true;rainbow=@{available=@{keyboard=$true;touchpad=$true}}}
$json=$a51|ConvertTo-Json -Compress -Depth 8
Assert-Board ($json.Contains('"m16Keyboard":null')) 'A51 status uses explicit null over JSON'
foreach($field in 'null','{}','{"available":false}'){
    $wire=$json.Replace('"m16Keyboard":null',('"m16Keyboard":'+$field)) | ConvertFrom-Json
    $snap=Get-MobileSnapshot $wire
    Assert-Board (!$snap.ContainsKey('m16') -and $snap.chassis -and $snap.pad -and $snap.media -and $snap.micCapable -and $snap.effect -eq 'waveform' -and 'keyboard' -in $snap.wave) "A51 snapshot preserved with $field"
    $plan=Get-MobileAction ([pscustomobject]@{action='paint';zone='keyboard_all';color='#FF0000';expected='waveform'}) $wire
    Assert-Board ($plan.path -eq 'paint' -and $plan.body.zones.keyboard_all -eq '#FF0000') "A51 built-in keyboard route with $field"
}
