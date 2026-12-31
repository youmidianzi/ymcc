# 从服务脚本读取纯键位和颜色函数，离线验证三个机型，不调用灯控。
$ErrorActionPreference = 'Stop'
$dir = Split-Path $PSScriptRoot
$ShortcutFile = Join-Path $dir 'shortcut_profiles.json'
$errors = $tokens = $null
$tree = [Management.Automation.Language.Parser]::ParseFile((Join-Path $dir 'AlienFX-Studio.ps1'),[ref]$tokens,[ref]$errors)
if ($errors.Count) { throw $errors[0] }
$names = 'Read-CommunityKeyboards Resolve-HardwareProfile Test-ExternalPeripheral ConvertTo-Hex Get-HardwareDeviceList Get-Aw510Keys Get-AccessoryTargets Get-InventoryStatus Get-PresentAccessoryUsb Get-AccessoryInfo New-Aw620Plan Test-Aw620Plugin Get-Aw620Host Get-Aw620Setup Step-Aw620Request Close-Aw620Request New-AccessoryColors Set-AccessoryColor Get-Prop Read-JsonFile Read-ShortcutDoc Test-ShortcutDoc Get-ShortcutApp Get-ShortcutKeyIds Get-ShortcutModifierIds Get-ShortcutGroupColor Get-ShortcutModifierColor Get-ModifierName ConvertTo-ModifierMask Build-ShortcutLayout ConvertTo-Rgb Set-FrameZone Apply-ZoneMap Get-PropNames New-Frame Send-Frame' -split ' '
foreach ($fn in $tree.FindAll({param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $names -contains $n.Name},$true)) {
    . ([scriptblock]::Create($fn.Extent.Text))
}
Read-ShortcutDoc
if ($ShortcutError) { throw $ShortcutError }
$Community=@{}
$here=$dir
$script:AA16250Cli='simulation.ps1'
if(Get-Aw620Setup){throw '模拟灯控不应打开 AW620M 设备'}
$fixture=[IO.Path]::GetTempFileName()
try {
    [IO.File]::WriteAllText($fixture, 'abc', [Text.Encoding]::ASCII)
    $expected='BA7816BF8F01CFEA414140DE5DAE2223B00361A396177A9CB410FF61F20015AD'
    if(!(Test-Aw620Plugin $fixture $expected)){throw '后台组件校验失败'}
    [IO.File]::AppendAllText($fixture,'!')
    if(Test-Aw620Plugin $fixture $expected){throw '文件改变未拒绝'}
} finally { [IO.File]::Delete($fixture) }
if(Test-Aw620Plugin $fixture $expected){throw '文件缺失未拒绝'}
"PASS AW620M 后台组件完整性校验，拒绝缺失或更改的文件"
# 只提取设备处理函数，以假对象核对实际提交的颜色、分区、次数，不加载任何戴尔 DLL。
function Test-Aw620Mock {
    $worker=[Management.Automation.Language.Parser]::ParseFile((Join-Path $dir 'AW620MBridge.ps1'),[ref]$tokens,[ref]$errors)
    if ($errors.Count) { throw $errors[0] }
    $operation=$worker.Find({param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Invoke-DellLighting'}, $true)
    . ([scriptblock]::Create($operation.Extent.Text))
    function Start-Sleep([int]$Milliseconds) {}
    $manager=[pscustomobject]@{calls=0;last=$null}
    $manager|Add-Member -MemberType ScriptMethod -Name GetLeds -Value {
        param($list)
        $list.Value=@([pscustomobject]@{ID=1;Name='Logo Head'},[pscustomobject]@{ID=2;Name='Strip LED'},[pscustomobject]@{ID=3;Name='Mouse Scroll'})
        'Success'
    }
    $manager|Add-Member -MemberType ScriptMethod -Name GetPredefinedAnimations -Value {
        param($list)
        $effects=@{Color=4;Breathing=7;Pulse=2;Spectrum=8}
        $list.Value=@(foreach($name in $effects.Keys){[pscustomobject]@{Name=$name;ID=$effects[$name];LEDs=$null;Colors=$null;Brightness=0}})
        'Success'
    }
    $manager|Add-Member -MemberType ScriptMethod -Name PlayCustomizedPredifinedAnimation -Value {
        param($which)
        $this.calls++
        $this.last=$which
        'Success'
    }
    $dev=[pscustomobject]@{VID='0x413C';PID='0x302D';Model='0x302D_AW620MDongle';IsConnected=$true;LightingManager=$manager}
    $Action='inspect'
    if((Invoke-DellLighting $dev) -ne 0 -or $manager.calls){throw '620M 只读误写'}
    $Action='apply'
    $Color='ff00AB'
    $expectedCalls=0
    foreach($Zone in 'all','1','2','3'){
        $want=if($Zone -eq 'all'){'1,2,3'}else{$Zone}
        foreach($Effect in 'Color','Breathing','Pulse','Spectrum'){
            $expectedCalls++
            if((Invoke-DellLighting $dev) -ne 0 -or $manager.calls -ne $expectedCalls){throw '620M 提交次数异常'}
            $fx=$manager.last
            if(($fx.LEDs -join ',') -ne $want -or $fx.Name -ne $Effect -or $fx.Brightness -ne 80){throw '620M 分区或效果错误'}
            if($Effect -eq 'Spectrum'){ if($null -ne $fx.Colors){throw '光谱循环不应覆盖预设色'} }
            elseif($fx.Colors.Count -ne 1 -or $fx.Colors[0].ToString('X8') -cne 'FFFF00AB'){throw '620M 颜色错误'}
        }
    }
    $dev.IsConnected=$false
    if((Invoke-DellLighting $dev) -ne 11 -or $manager.calls -ne 16){throw '620M 离线误写'}
    $dev.IsConnected=$true
    $dev.PID='0x4EC0'
    if((Invoke-DellLighting $dev) -ne 12 -or $manager.calls -ne 16){throw '620M 型号串写'}
    $dev.PID='0xA519';$dev.Model='0xA519_AW520H'
    if((Invoke-DellLighting $dev aw520h) -ne 12){throw '错误灯区未拒绝'}
    $manager|Add-Member ScriptMethod GetLeds {param($list) $list.Value=@([pscustomobject]@{ID=1;Name='HeadSet LED'});'Success'} -Force
    $Action='inspect'
    if((Invoke-DellLighting $dev aw520h) -ne 0 -or $manager.calls -ne 16){throw '520H 检测误写'}
    $Action='apply';$Zone='all'
    foreach($Effect in 'Color','Pulse','Breathing','Spectrum'){
        if((Invoke-DellLighting $dev aw520h) -ne 0 -or ($manager.last.LEDs -join ',') -ne '1' -or $manager.last.Name -ne $Effect){throw '520H 灯区或灯效'}
    }
    $Zone='2'
    if((Invoke-DellLighting $dev aw520h) -ne 10 -or $manager.calls -ne 20){throw '520H 分区隔离失败'}
    if((Invoke-DellLighting $dev aw620m) -ne 12){throw '520H 被误识别为 620M'}
    $repo=@{Devices=@($dev)}
    $Action='stream'
    $oldIn=[Console]::In;$oldOut=[Console]::Out
    $buffer=[IO.StringWriter]::new()
    try{
        [Console]::SetIn([IO.StringReader]::new("FF0000`nFF0000`n0000FF`nBAD INPUT`n"))
        [Console]::SetOut($buffer)
        $result=Invoke-DellLighting $dev aw520h
    }finally{[Console]::SetIn($oldIn);[Console]::SetOut($oldOut)}
    if($result -ne 10 -or $manager.calls -ne 22 -or ($buffer.ToString().Trim() -replace '\r?\n',',') -cne 'READY,OK FF0000,OK FF0000,OK 0000FF'){throw "灯光流去重或应答失败 $result $($manager.calls) $buffer"}
    'PASS 520H 型号、单灯区、四组灯效、流式变色及无效输入拒绝'
}
Test-Aw620Mock
"PASS AW620M 实际调用函数模拟整鼠及三个灯区 × 四种效果，检查颜色、次数和离线保护"
foreach($z in 'all','1','2','3'){
    foreach($fx in 'Color','Spectrum','Pulse','Breathing'){
        $plan=New-Aw620Plan @{model='aw620m';zone=$z;color='#00ffAb';effect=$fx}
        if($plan.args -cne "apply $z 00ffAb $fx"){throw 'AW620M 参数错误'}
    }
}
foreach($bad in @(
    @{model='aw610m';zone='all';color='#000000';effect='Color'},
    @{model='aw520h';zone='2';color='#CC0000';effect='Color'},
    @{model='aw620m';zone='4';color='#111111';effect='Color'},
    @{model='aw620m';zone='all';color='#000000';effect='Save'},
    @{model='aw620m';zone='1';color='#00FF00 X';effect='Color'}
)){
    $denied=$false
    try{[void](New-Aw620Plan $bad)}catch{$denied=$true}
    if(!$denied){throw 'AW620M 参数校验失败'}
}
function Write-StudioLog {}
function Send-Json($ctx,$result){$script:response620=$result}
function Test-Aw620Result($which,$resultCode){
    $proc=[pscustomobject]@{HasExited=$true;ExitCode=$resultCode}
    $proc|Add-Member -MemberType ScriptMethod -Name Dispose -Value {}
    $script:Aw620Request=@{process=$proc;plan=$which;file=$null}
    Step-Aw620Request
    if($script:Aw620Request -or $script:response620.ok -ne ($resultCode -eq 0)){throw "AW620M 响应不匹配 $($which.args) $resultCode $(ConvertTo-Json $script:response620 -Compress)"}
}
$AccessoryColors=@{aw610m=@{0='#135790'}}
Test-Aw620Result (New-Aw620Plan @{model='aw620m';zone='inspect'}) 0
if(!$response620.inspected -or $AccessoryColors.ContainsKey('aw620m')){throw '只读检测有副作用'}
Test-Aw620Result (New-Aw620Plan @{model='aw620m';zone='all';color='#123456';effect='Color'}) 0
Test-Aw620Result (New-Aw620Plan @{model='aw620m';zone='1';color='#abcdef';effect='Pulse'}) 0
Test-Aw620Result (New-Aw620Plan @{model='aw620m';zone='2';color='#FF0000';effect='Color'}) 11
if(!$response620.offline){throw '620M 需提示离线'}
Test-Aw620Result (New-Aw620Plan @{model='aw620m';zone='inspect'}) 14
if($response620.offline){throw '620M 不能把接口故障标成休眠'}
Test-Aw620Result (New-Aw620Plan @{model='aw620m';zone='3';color='#000000';effect='Spectrum'}) 0
if($AccessoryColors.aw620m['1'] -cne '#ABCDEF' -or $AccessoryColors.aw620m['2'] -ne '#123456' -or $AccessoryColors.aw620m.ContainsKey('3') -or $AccessoryColors.aw610m[0] -ne '#135790'){throw 'AW620M 记录串区'}
Test-Aw620Result (New-Aw620Plan @{model='aw520h';zone='all';color='#771100';effect='Color'}) 0
if($AccessoryColors.aw520h.Count -ne 1 -or $AccessoryColors.aw520h['1'] -ne '#771100' -or $AccessoryColors.aw620m['1'] -ne '#ABCDEF'){throw '520H 与 620M 记录串色'}
"PASS AW620M 和 AW520H 模拟成功、离线与只读响应，分区颜色记录隔离"
$AccessoryColors=@{aw510k=@{};aw610m=@{}}
$mode='shortcuts'
$sample = @"
Device #0 - Alienware AW-ELC, VID#6268, PID#1361, APIv4, 0 lights
Device #1 - DELL Technologies Keyboard, VID#3426, PID#11196, APIv5, 0 lights
Device #2 - DELL Alienware 610M, VID#1121, PID#20160, APIv7, 0 lights
Device #3 - DELL Alienware 510K, VID#1266, PID#6192, APIv6, 0 lights
Device #4 - AW520H, VID#16700, PID#42265, APIv7, 0 lights
"@
function Read-HardwareStatus { @{Ok=$true;Text=$sample} }
function Get-CimInstance { @() }
function Invoke-TestAccessory { $script:sent=@($args);$script:LASTEXITCODE=0; 'Dell API not found, 5 low-level devices found.' }
$AA16250Cli='Invoke-TestAccessory'
$info = Get-AccessoryInfo
if (!$info.keyboard -or !$info.mouse -or !$info.headset) { throw '设备检测' }
function Test-AccessoryUsb {
    function Get-PresentAccessoryUsb {'USB\VID_413C&PID_302D\fixture';'USB\VID_413C&PID_A519\fixture'}
    $sample=''
    $pair=Get-AccessoryInfo
    if(!$pair.mouse620 -or !$pair.headset -or !$pair.known -or !$pair.dellMedia){throw 'USB 设备未加入联动列表'}
}
Test-AccessoryUsb
function Test-InventoryReadOnly {
    function Read-HardwareStatus { throw '联动时不能在设备页阻塞查询' }
    $script:ModeState=@{liveScan=$true;deviceSample=@{Ok=$true;Text=$sample;clock=@{ElapsedMilliseconds=120};rebinds=3}}
    $script:DeviceReadOk=$true
    $script:DeviceRebinds=3
    $script:DeviceCheckIntervalMs=1000
    if(!(Get-AccessoryInfo).mouse){throw '未使用后台设备列表'}
    $script:ModeState.deviceSample.clock.ElapsedMilliseconds=1001
    if((Get-InventoryStatus).Ok){throw '显示过期设备列表'}
    $script:ModeState.deviceSample.clock.ElapsedMilliseconds=100
    $script:DeviceRebinds=4
    if((Get-InventoryStatus).Ok){throw '显示已换号设备列表'}
    $script:ModeState=$null
}
Test-InventoryReadOnly
"PASS 联动中复用只读设备表，过期或设备变化不展示旧记录"
foreach ($app in $ShortcutDoc.apps) {
    $ShortcutApp=$app.id
    $colors=New-AccessoryColors aw510k shortcuts ''
    if ($colors.Count -ne 106 -or $colors.ContainsKey(21)) { throw '键位数量' }
    foreach ($v in $colors.Values) { [void](ConvertTo-Rgb $v) }
}
if ((Get-ShortcutKeyIds W aw510k)[0] -ne 154 -or (Get-ShortcutKeyIds Ctrl aw510k).Count -ne 2) {throw '键位错误'}
$body=@{model='aw610m';zone='all';color='#010203';index=0}
$r=Set-AccessoryColor $body
if (!$r.ok -or $sent.Count -ne 1 -or $sent[0] -ne 'setone=2,0,1,2,3') { throw "鼠标 $($r.error) $sent" }
foreach ($case in @(@{model='aw610m';zone='body';color='#ff0000'},@{model='aw510k';zone='keys';keys=@(154);color='#ff0000'})) {
    $expected=if($case.model -eq 'aw510k'){'setone=3,154,255,0,0'}else{'setone=2,0,255,0,0'}
    $r=Set-AccessoryColor $case
    if (!$r.ok -or $sent.Count -ne 1 -or $sent[0] -ne $expected) {throw "纯红异常 $sent"}
}
foreach ($pair in @(@('#ffff00','255,255,0'),@('#8000ff','128,0,255'),@('#ff00ff','255,0,255'),@('#fbe201','251,226,1'))) {
    $r=Set-AccessoryColor @{model='aw610m';zone='body';color=$pair[0]}
    if (!$r.ok -or $sent.Count -ne 1 -or $sent[0] -ne "setone=2,0,$($pair[1])" -or $r.colors.aw610m['0'] -ne $pair[0]) {throw "610M 色值不一致 $sent"}
}
'PASS AW610M 整鼠黄色、紫色、品红与自定义色，命令与发送记录一致'
$sample=$sample.Replace('Device #2','Device #7')
$sent=@()
$body.zone='logo'
if ((Set-AccessoryColor $body).ok -or $sent.Count) {throw '禁止单独设置标志'}
$body.zone='body'
$r=Set-AccessoryColor $body
if (!$r.ok -or $sent.Count -ne 1 -or $sent[0] -ne 'setone=7,0,1,2,3') {throw "插拔 $sent $($r.error)"}
$body.model='aw510k'
$body.zone='shortcuts'
$r=Set-AccessoryColor $body
if (!$r.ok -or $sent.Count -ne 106 -or ($sent -notmatch '^setone=3,')) {throw '快捷键'}
$body='{"model":"aw510k","zone":"keys","keys":[154],"color":"#010203"}' | ConvertFrom-Json
$r=Set-AccessoryColor $body
if (!$r.ok -or $sent.Count -ne 1 -or $sent[0] -ne 'setone=3,154,1,2,3') {throw "W $($r.error)"}
if ($r.colors.aw510k['154'] -ne '#010203') {throw '颜色记录'}
$mode='idle'
$r=Set-AccessoryColor @{model='aw510k';zone='profile';app='wow'}
if (!$r.ok -or $r.colors.aw510k.Count -ne 106 -or $mode -ne 'idle') {throw '独立预设'}
$body.keys=@(154,163,155,147)
$r=Set-AccessoryColor $body
if (!$r.ok -or $sent.Count -ne 4) {throw 'WASD'}
$sent=@()
$body.keys=@(154,21)
if ((Set-AccessoryColor $body).ok -or $sent.Count) {throw '不得部分发送'}
$sample += "`nDevice #8 - mouse, VID#1121, PID#20160"
foreach ($model in 'aw520h','aw610m','other') {
    if ((Set-AccessoryColor @{model=$model;zone='all';color='#010203'}).ok -or $sent.Count) {throw '不应写灯'}
}
"PASS 外设识别、123 套键盘基础层、整鼠单指令、插拔、拒绝重复设备与未适配设备"
$Community=Read-CommunityKeyboards (Join-Path $dir 'mappings\community-keyboards.json')
if ($Community.Count -ne 9) {throw "映射数量"}
foreach ($entry in $Community.Values) {
    $d=$entry.data
    $sample="Device #0 - AW-ELC, VID#6268, PID#1361, APIv4, 0 lights`nDevice #6 - Keyboard, VID#$($d.vid), PID#$($d.pid), APIv5, 0 lights"
    $found=Get-AccessoryInfo
    if ($found.keyboards.Count -ne 1 -or $found.keyboards[0].id -ne $d.id) {throw "设备匹配 $($d.id)"}
    $hw=Resolve-HardwareProfile $sample
    if ($d.vid -eq 3426 -and ($hw.chassis_dev -ne -1 -or $hw.kbd_dev -ne -1 -or $hw.profile -ne 'community')) {throw "旧机型误写"}
    $wid=if($d.vid -eq 3426){43}else{154}
    $r=Set-AccessoryColor @{model=$d.id;zone='keys';keys=@($wid);color='#010203'}
    if (!$r.ok -or $sent.Count -ne 1 -or $sent[0] -ne "setone=6,$wid,1,2,3") {throw "W $($d.id) $($r.error)"}
    foreach ($app in $ShortcutDoc.apps) {
        $colors=New-AccessoryColors $d.id 'profile' '' $null $app.id
        if ($colors.Count -ne $entry.ids.Count -or @($colors.Keys|Where-Object {$_ -notin $entry.ids}).Count){throw "预设越界 $($d.id)"}
    }
    $sent=@()
    $sample+="`nDevice #7 - Same, VID#$($d.vid), PID#$($d.pid)"
    if ((Set-AccessoryColor @{model=$d.id;zone='all';color='#010203'}).ok -or $sent.Count){throw '重复设备'}
}
'PASS 9 套社区键位 × 123 个基础预设、设备匹配和重复拒写'

# 使用正式帧逻辑和命令构建器，强制 DryRun，检查 A51 全键和触摸板各灯位。
$driver=[Management.Automation.Language.Parser]::ParseFile((Join-Path $dir 'AlienFX-AA16250.ps1'),[ref]$tokens,[ref]$errors)
$fn=$driver.Find({param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Invoke-AA16250Lights'},$true)
. ([scriptblock]::Create($fn.Extent.Text))
function Update-DeviceBinding { $false }
function Register-LightResult($r) { $script:captured=$r }
function Register-WriteOutcome {}
$AA16250Cli='Invoke-TestAccessory'
$AA16250Log=$null
$AA16250KbdDev=$KbdDev=1
$AA16250ChassisDev=0
$DryRun=$true
$Sent=@{}
$AllLights=New-Object System.Collections.ArrayList
$ZoneLights=@{}
$z=(Get-Content -Raw -Encoding UTF8 (Join-Path $dir 'aa16250_zones.json')|ConvertFrom-Json).zones
foreach($name in 'keyboard_all','touchpad'){
    $dev=if($name -eq 'keyboard_all'){1}else{0}
    $ZoneLights[$name]=New-Object System.Collections.ArrayList
    foreach($id in $z.$name.lights.id){
        [void]$ZoneLights[$name].Add(@($dev,$id))
        [void]$AllLights.Add(@($dev,$id))
    }
}
foreach($name in 'keyboard_all','touchpad'){
    $f=New-Frame
    Apply-ZoneMap @{$name='#FF0000'} $f
    $captured=$null
    [void](Send-Frame $f -Force)
    $result=$captured
    if(!$result.DryRun -or $result.Count -ne $AllLights.Count -or !$ZoneLights[$name].Count){throw "DryRun失败 $name $($result|Select-Object DryRun,ExitCode,Count,Output|ConvertTo-Json -Compress) / $($AllLights.Count) $($ZoneLights[$name].Count) $AA16250KeyboardOnly"}
    $cmd=$result.Command.Split(' ')
    foreach($light in $AllLights){
        $rgb=if(($name -eq 'keyboard_all') -eq ($light[0] -eq 1)){'255,0,0'}else{'0,0,0'}
        if($cmd -notcontains "setone=$($light[0]),$($light[1]),$rgb"){throw "错误分区或 RGB $light"}
    }
    "PASS $name 纯红 $($ZoneLights[$name].Count) 灯位，其他区域无串色"
}
