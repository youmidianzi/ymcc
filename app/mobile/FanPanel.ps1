# The standalone console stays offline. When Studio is running both native
# windows live on the same UI thread, in separate PowerShell scopes.
param([switch]$CheckOnly,[hashtable]$SharedHub,[switch]$QuickSetup)
$ErrorActionPreference='Stop'
$script:thermalHub=$SharedHub
$script:guide=$null
if($QuickSetup){
    if($SharedHub){throw 'Quick setup needs its own local session'}
    . (Join-Path $PSScriptRoot '..\YMCC-Models.ps1')
    . (Join-Path $PSScriptRoot 'A15-Guide.ps1')
    $computer=if($CheckOnly){@{Manufacturer='Alienware';Model='Alienware 15 DA15260';PCSystemType=2}}
    else{Get-CimInstance Win32_ComputerSystem -Property Manufacturer,Model,PCSystemType -OperationTimeoutSec 4 -ErrorAction Stop}
    $script:guide=New-A15Guide $computer
    if(!$CheckOnly -and $guide.eligible){
        $guide.report=Join-Path ([Environment]::GetFolderPath('LocalApplicationData')) ('YMCC\QuickReports\A15-'+[datetime]::Now.ToString('yyyyMMdd-HHmmss-fff')+'.txt')
        Write-A15GuideRecord $guide $null '星刃 A15 · DA15260  仅记录本次检测，不保存授权。'
    }
}
if(!$CheckOnly -and !$SharedHub -and !$QuickSetup){
    $folder=Split-Path $PSScriptRoot
    $running=$false
    try{
        $mainPid=[int][IO.File]::ReadAllText((Join-Path $folder 'studio.pid'))
        $running=([Diagnostics.Process]::GetProcessById($mainPid).ProcessName -eq 'powershell' -and [IO.File]::Exists((Join-Path $folder 'studio.instance')))
    }catch{}
    if($running){& (Join-Path $PSScriptRoot 'Start-Remote.ps1') -Fans;return}
}
Add-Type -AssemblyName System.Windows.Forms,System.Drawing
[Windows.Forms.Application]::EnableVisualStyles()
. (Join-Path $PSScriptRoot 'ThermalBridge.ps1')
$script:watch=if($SharedHub){$SharedHub.watch}else{[Diagnostics.Stopwatch]::StartNew()}
$script:gate=@{thermal=$null;localPanel=$true;closing=$false;lastWrite=-3000;optOut=$false}
$script:consoleState=@{current=$null;draft=@();pending=$null;key='';entries=@();loading=$false;lastReply=0}
$script:rows=@()
$names=@{cpu='CPU';gpu='GPU';shared='共用';unknown='风扇'}
$baseColor=[Drawing.Color]::FromArgb(11,15,23)
$night=[Drawing.Color]::FromArgb(17,26,41)
$surface=[Drawing.Color]::FromArgb(22,30,43)
$muted=[Drawing.Color]::FromArgb(166,188,212)
$ice=[Drawing.Color]::FromArgb(236,244,255)
$azure=[Drawing.Color]::FromArgb(120,206,255)
$mint=[Drawing.Color]::FromArgb(107,233,205)
$purple=[Drawing.Color]::FromArgb(192,167,255)
if(!('Ymcc.Cooling.Deck' -as [type])){
    Add-Type -Path @((Join-Path $PSScriptRoot 'FanSurface.cs'),(Join-Path $PSScriptRoot 'CurveDesk.cs')) -ReferencedAssemblies System.Windows.Forms,System.Drawing
}
$form=[Windows.Forms.Form]::new()
$deck=[Ymcc.Cooling.Deck]::new()
$form.Controls.Add($deck)
$form.Text='YMCC · 散热与性能'
if($guide){$form.Text='YMCC · 星刃 A15 快速适配'}
$iconPath=Join-Path $PSScriptRoot '..\YMCC.ico'
$form.Icon=[Drawing.Icon]::new($iconPath,32,32)
$deck.LoadPortrait($iconPath)
$form.StartPosition='CenterScreen';$form.BackColor=$baseColor
$form.FormBorderStyle='FixedSingle';$form.MaximizeBox=$false;$form.AutoScroll=$true
$zoom=1.0
if($CheckOnly -and $env:YMCC_TEST_A15 -and $env:YMCC_TEST_DPI -in '120','144','168','192'){
    $zoom=[int]$env:YMCC_TEST_DPI/96.0
}elseif(!$CheckOnly -and ($thermalHub.isA15 -or $guide.eligible)){
    $zoom=[Ymcc.Cooling.Deck]::NativeScale($form)
}
$deck.Zoom=$zoom
function Set-FanBounds($item,$x,$y,$w,$h){
    $item.SetBounds([int]($zoom*$x),[int]($zoom*$y),[int]($zoom*$w),[int]($zoom*$h))
}
$timer=[Windows.Forms.Timer]::new()
$timer.Interval=480
function New-FanWidget($type,$x,$y,$width,$height,$text,$size,$fg,$bg,$bold=$false) {
    $item=switch($type){
        'TrackBar' {[Ymcc.Cooling.Fader]::new()}
        'Button' {[Ymcc.Cooling.ActionButton]::new()}
        'Label' {[Ymcc.Cooling.DisplayLabel]::new()}
        'ComboBox' {[Ymcc.Cooling.Picker]::new()}
        default {New-Object ('Windows.Forms.'+$type)}
    }
    Set-FanBounds $item $x $y $width $height
    $item.ForeColor=$fg;$item.BackColor=$bg
    $style=if($bold){[Drawing.FontStyle]::Bold}else{[Drawing.FontStyle]::Regular}
    $item.Font=[Drawing.Font]::new('Microsoft YaHei UI',([single]($size*$zoom)),$style,[Drawing.GraphicsUnit]::Pixel)
    $item.Text=$text
    if($type -eq 'Label'){$item.TextAlign='MiddleLeft';$item.AutoEllipsis=$true}
    if($type -eq 'Button'){
        $item.FlatStyle='Flat';$item.FlatAppearance.BorderSize=0
        $item.Cursor='Hand'
    }
    if($type -eq 'ComboBox'){
        $item.DrawMode='OwnerDrawFixed';$item.ItemHeight=[int](28*$zoom)
        $item.Tag={
            param($sender,$evt)
            if($evt.Index -lt 0){return}
            $bgColor=if($evt.State -band [Windows.Forms.DrawItemState]::Selected){[Drawing.Color]::FromArgb(27,71,93)}else{$surface}
            $fgColor=if($sender.Enabled){$ice}else{$muted}
            $fill=[Drawing.SolidBrush]::new($bgColor)
            try{$evt.Graphics.FillRectangle($fill,$evt.Bounds)}finally{$fill.Dispose()}
            $flags=[Windows.Forms.TextFormatFlags]'Left, VerticalCenter, SingleLine, EndEllipsis, NoPrefix'
            [Windows.Forms.TextRenderer]::DrawText($evt.Graphics, [string]$sender.Items[$evt.Index],$sender.Font,$evt.Bounds,$fgColor,$bgColor,$flags)
        }
        $item.Add_DrawItem($item.Tag)
    }
    $deck.Controls.Add($item)
    return $item
}
function Get-ModePath($layout) {
    if(!$layout -or $layout.Length -gt 210){throw 'invalid layout'}
    $leaf=($layout -replace '[^a-zA-Z0-9.]','_')+'.json'
    $folder=Join-Path ([Environment]::GetFolderPath('LocalApplicationData')) 'YMCC\FanModes'
    return Join-Path $folder $leaf
}
function Read-FanModes($c){
    if($CheckOnly){return}
    try{
        $path=Get-ModePath $c.layout
        if(![IO.File]::Exists($path) -or ([IO.FileInfo]$path).Length -gt 65536){return}
        $d=[IO.File]::ReadAllText($path)|ConvertFrom-Json
        if($d.layout -cne $c.layout){return}
        foreach($p in @($d.entries|Select-Object -First 24)){
            if($p.name -isnot [string] -or !$p.name.Trim() -or $p.name.Length -gt 24 -or $p.levels -isnot [array] -or $p.levels.Count -ne $c.rpm.Count){continue}
            $valid=$true
            foreach($n in $p.levels){if(($n -isnot [int] -and $n -isnot [long]) -or $n -lt 0 -or $n -gt 100){$valid=$false}}
            if($valid){$p}
        }
    }catch{}
}
function Update-ModeMenu([int]$index=0){
    $consoleState.loading=$true
    try{
        $modes.Items.Clear();[void]$modes.Items.Add('当前设置')
        foreach($p in $consoleState.entries){[void]$modes.Items.Add($p.name)}
        $modes.SelectedIndex=$index;$remove.Enabled=$index -gt 0
    }finally{$consoleState.loading=$false}
}
function Save-FanModes($entries,[int]$select) {
    if($entries.Count -gt 24){$status.Text='请先删除不用的模式。';return}
    try{
        if(!$CheckOnly){
            $path=Get-ModePath $consoleState.key
            [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($path))
            $tmp=$path+'.'+[guid]::NewGuid().ToString('N')+'.tmp'
            $payload=@{layout=$consoleState.key;entries=@($entries)}|ConvertTo-Json -Compress -Depth 5
            [IO.File]::WriteAllText($tmp,$payload,[Text.UTF8Encoding]::new($false))
            if([IO.File]::Exists($path)){[IO.File]::Replace($tmp,$path,[NullString]::Value)}else{[IO.File]::Move($tmp,$path)}
        }
        $consoleState.entries=@($entries)
        Update-ModeMenu $select
        $status.Text=if($select){'已保存个人模式。选择后仍需点「应用风扇」。'}else{'已删除个人模式。'}
    }catch{$status.Text='无法保存，请检查本机用户目录的写入权限。'}
}
function Render-FanLevels {
    if($consoleState.wide -and !$consoleState.loading){$factory.SelectedIndex=0;Show-DesktopComparison}
    elseif($deck.SharedPair -and !$consoleState.loading){Show-DesktopComparison}
    for($i=0;$i -lt $consoleState.draft.Count;$i++){
        $r=$rows[$i];$v=[int]$consoleState.draft[$i]
        $r.value.Text="$v%"
        if($r.slider.Value -ne $v){$r.slider.Value=$v}
    }
}
function Update-FanLevel($idx,[int]$v) {
    $c=$consoleState.current
    if(!$c.canBoost -or $idx -lt 0 -or $idx -ge $c.rpm.Count -or $v -lt 0 -or $v -gt 100){return}
    $group=$c.roles[$idx]
    for($i=0;$i -lt $c.rpm.Count;$i++){
        if($i -eq $idx -or $link.SelectedIndex -eq 2 -or ($link.SelectedIndex -eq 1 -and ($deck.SharedPair -or ($group -in 'cpu','gpu' -and $c.roles[$i] -eq $group)))){
            $consoleState.draft[$i]=$v
        }
    }
    if($modes.SelectedIndex -ne 0){Update-ModeMenu}
    $status.Text=if(Test-ShowRpmAction $c){Get-RpmHint $c}elseif($deck.SharedPair){'待应用 · 短白线是原设置。拖动只预览，点应用并确认后才会调节。'}else{'待应用 · 拖动和保存都不会改变实际转速。'}
    Render-FanLevels
}
function Export-FanPreview($file){
    if(!$CheckOnly){return}
    $bitmap=[Drawing.Bitmap]::new($deck.Width,$deck.Height)
    $form.Controls.Remove($deck)
    try{
        $deck.CreateControl()
        if($trends.Visible){$trends.CreateControl();$period.CreateControl()}
        if($curveUI.isOpen){
            $curveDesk.CreateControl()
            $curveDesk.DrawToBitmap($bitmap,$curveDesk.ClientRectangle)
        }else{$deck.DrawToBitmap($bitmap,$deck.ClientRectangle)}
        $bitmap.Save($file,[Drawing.Imaging.ImageFormat]::Png)
    }finally{$bitmap.Dispose();$form.Controls.Add($deck)}
}
function Set-TwinLayout($adjust,$verify,$running,$compact){
    $deck.Adjusting=$adjust;$deck.Verifying=$verify;$deck.Running=$running;$deck.Compact=$compact
    $deck.EditTop=if($adjust -and !$running){567}else{0}
    $deck.Impact=$trends
    $mode.Visible=$false
    $dx=if($compact){0}else{430}
    Set-FanBounds $connect (550+$dx) 18 128 41
    Set-FanBounds $sync (218+$dx) 21 175 33
    Set-FanBounds $readBtn (402+$dx) 18 133 41
    if($guide){Set-FanBounds $recordButton (402+$dx) 18 133 41}
    Set-FanBounds $gAction 47 220 160 43
    $gAction.Surround=[Drawing.Color]::FromArgb(16,36,56)
    Set-FanBounds $fanCheck 47 481 253 48
    Set-FanBounds $link 177 315 128 36
    foreach($button in $link,$auto,$apply,$save,$remove,$modes,$fanCheck){$button.Surround=$night}
    for($i=0;$i -lt 2;$i++){
        $r=$rows[$i]
        $r.slider.Vertical=$true
        $r.slider.BackColor=$r.title.BackColor=$night
        $r.value.Visible=$false
        Set-FanBounds $r.title (74+139*$i) 355 91 30
        Set-FanBounds $r.slider (42+139*$i) 385 125 159
    }
    Set-FanBounds $modes 45 567 186 36
    Set-FanBounds $edit 303 575 123 24
    Set-FanBounds $save 446 567 130 36
    Set-FanBounds $remove 585 567 70 36
    Set-FanBounds $auto 45 610 188 39
    Set-FanBounds $apply 242 610 413 39
    $pairHelp.Visible=(!$adjust -or $running)
    $pairHelp.BackColor=$night
    if($running){
        $modes.Visible=$save.Visible=$edit.Visible=$remove.Visible=$false
        Set-FanBounds $pairHelp 30 564 628 87
    }else{Set-FanBounds $pairHelp 30 355 285 120}
    Set-FanBounds $status 24 667 (652+$dx) 33
    if($compact){
        Set-FanBounds $foot 24 699 652 23
        Set-FanBounds $attr 24 723 652 23
        Set-FanBounds $pairChart 140 755 422 585
    }else{
        Set-FanBounds $foot 24 702 641 23
        Set-FanBounds $attr 667 702 454 23
        Set-FanBounds $pairChart 688 80 422 585
    }
}
function Reset-TwinLayout {
    $mode.Visible=$true
    Set-FanBounds $connect 550 18 128 41
    Set-FanBounds $sync 218 21 175 33
    Set-FanBounds $readBtn 402 18 133 41
    if($guide){Set-FanBounds $recordButton 402 18 133 41}
    Set-FanBounds $link 487 311 191 36
    foreach($button in $link,$auto,$apply,$save,$remove,$modes,$fanCheck,$gAction){$button.Surround=$baseColor}
    Set-FanBounds $modes 26 0 198 36
    Set-FanBounds $edit 299 0 120 24
    Set-FanBounds $save 444 0 144 37
    Set-FanBounds $remove 600 0 78 37
    Set-FanBounds $auto 26 0 230 46
    Set-FanBounds $apply 270 0 408 46
    Set-FanBounds $status 27 0 650 46
    Set-FanBounds $foot 27 0 650 23
    Set-FanBounds $attr 27 0 650 23
}
function Set-FanLayout($c,[int]$n){
    # Keep a fixed drawing surface and let the window scroll on short displays.
    $deck.SuspendLayout()
    $ready=$c.state -eq 'ready'
    Reset-DesktopPerformance $c
    $pair=($n -eq 2 -and ($c.trial -or $c.layout -like 'ALIENWARE15DA15260/*' -or ($c.monitor -and $thermalHub.isA15))) -or
          (!$ready -and ($thermalHub.isA15 -or $guide.eligible))
    if($pair -ne $deck.SharedPair){
        if(!$pair){Reset-TwinLayout}
        $link.Items.Clear()
        if($pair){$link.Items.AddRange([object[]]@('独立调节','双扇同步'))}
        else{$link.Items.AddRange([object[]]@('独立调节','同组联调 CPU / GPU','全部同步'))}
        $link.SelectedIndex=0
        $pairChart.ClearHistory()
    }
    $deck.SharedPair=$pair
    $pairChart.Visible=$pair
    if($pair){
        $trends.Visible=$period.Visible=$false
        $consoleState.wide=$false
    }
    $dual=$pair -or ($n -eq 2 -and 'cpu' -in $c.roles -and 'gpu' -in $c.roles)
    $adjust=$ready -and ($c.canBoost -or $c.manual)
    $verify=$ready -and $c.trial -and !$c.trial.fans -and !$c.trial.fault
    $showRows=$ready -and ($adjust -or !$dual)
    $deck.Section=if($c.rpmCheck.active){'增强目标'}elseif($verify){'功能验证'}elseif($adjust){'风扇增强'}elseif($showRows){'风扇转速'}else{''}
    $deck.EditTop=0
    if($pair -and $adjust){$deck.Section=if($c.trial.curve){'曲线增强量'}else{'共享双风扇'}}
    $link.Visible=($adjust -and $n -gt 1)
    $fanCheck.Visible=$verify
    $gAction.Visible=($ready -and !$c.trial.fault -and ($c.trial -or ($c.canGame -and !$c.readOnly)))
    if($verify){
        Set-FanBounds $gAction 26 358 318 48
        Set-FanBounds $fanCheck 360 358 318 48
        if($guide){$deck.Section='快速适配'}
    }elseif($c.trial){Set-FanBounds $gAction 531 87 147 40}
    else{Set-FanBounds $gAction 383 87 141 40}
    $start=if($verify){426}elseif($showRows){361}else{310}
    foreach($w in @($modes,$save,$edit,$remove,$auto,$apply)){$w.Visible=$adjust}
    for($i=0;$i -lt $rows.Count;$i++){
        $r=$rows[$i];$show=$showRows -and !$consoleState.grid -and $i -lt $n
        $r.slider.Zoom=$zoom
        $r.slider.Vertical=$false;$r.slider.Missing=$false
        $r.slider.BackColor=$r.title.BackColor=$baseColor
        $r.title.Visible=$show
        $r.rpm.Visible=$r.ratio.Visible=($show -and !$dual)
        $r.slider.Visible=$r.value.Visible=($show -and $adjust)
        if(!$show){continue}
        $top=$start+45*$i
        $r.title.Top=$r.rpm.Top=$r.ratio.Top=$r.slider.Top=$r.value.Top=[int]($top*$zoom)
        $left=if($dual){122}else{307}
        Set-FanBounds $r.slider $left $top (610-$left) 37
        Set-FanBounds $r.title 27 $top 91 37
        Set-FanBounds $r.rpm 120 $top 113 37
        Set-FanBounds $r.ratio 238 $top 64 37
        if($adjust -and $n -eq 4){
            $x=25+167*$i
            $r.slider.Vertical=$true;$r.value.Visible=$false
            Set-FanBounds $r.title ($x+43) 350 101 30
            Set-FanBounds $r.slider $x 380 151 131
            Set-FanBounds $r.rpm ($x+5) 512 98 32
            Set-FanBounds $r.ratio ($x+106) 512 48 32
        }
    }
    $bottom=if($showRows){$start+45*$n}else{$start}
    if($consoleState.grid){$bottom=551}
    if($adjust){
        $deck.EditTop=$bottom+6
        $modes.Top=$save.Top=$remove.Top=[int](($bottom+6)*$zoom)
        $edit.Top=[int](($bottom+14)*$zoom)
        $auto.Top=$strict.Top=$apply.Top=[int](($bottom+63)*$zoom)
        $bottom+=119
    }
    $status.Top=[int](($bottom+3)*$zoom)
    $height=$bottom+126
    if($consoleState.wide){$height=[math]::Max($(if($c.monitor){520}else{705}),$height)}
    $pairHelp.Visible=$false
    $foot.Top=[int](($height-62)*$zoom);$attr.Top=[int](($height-36)*$zoom)
    $width=if($consoleState.wide){1096}else{704}
    $area=[Windows.Forms.Screen]::FromControl($form).WorkingArea
    if($pair){
        $compact=(!$CheckOnly -and $area.Width -lt 1132*$zoom+40)
        $height=if($compact){1350}else{738}
        if(!$compact){$width=1132}
        Set-TwinLayout $adjust $verify ([bool]$c.trial.curve) $compact
    }
    $width=[int]($width*$zoom);$height=[int]($height*$zoom)
    $deck.Size=[Drawing.Size]::new($width,$height)
    $limit=[math]::Max(310,$area.Height-70)
    if($height -gt $limit){$width+=[Windows.Forms.SystemInformation]::VerticalScrollBarWidth}
    $form.ClientSize=[Drawing.Size]::new([math]::Min($width,$area.Width-22),[math]::Min($height,$limit))
    if($form.Visible -and $form.WindowState -eq 'Normal'){
        $form.Top=[math]::Max($area.Top,[math]::Min($form.Top,$area.Bottom-$form.Height))
        $form.Left=[math]::Max($area.Left,[math]::Min($form.Left,$area.Right-$form.Width))
    }
    if($curveUI.isOpen){Set-CurveDeckSize}
    $deck.ResumeLayout()
    $deck.Invalidate()
}
function Update-FanGauges($c){
    $j=0
    foreach($key in 'cpu','gpu'){
        $ids=@(for($i=0;$i -lt $c.rpm.Count;$i++){if($c.roles[$i] -eq $key){$i}})
        if($deck.SharedPair -and $c.rpm.Count -eq 2){$ids=@($j)}
        $temp=if($null -eq $c.$key){'—'}else{[string]$c.$key}
        $reading=if($ids.Count -eq 1 -and $null -ne $c.rpm[$ids[0]]){'{0:N0} RPM' -f $c.rpm[$ids[0]]}
        elseif($ids.Count -gt 1){"$($ids.Count) 路风扇"}else{'— RPM'}
        if($c.monitor -and !$ids.Count){$reading=if($j -eq 0){'处理器温度'}else{'显卡温度'}}
        if($thermalHub.isA51 -and $c.rpm.Count -eq 4){
            $w=$power[$key]
            $reading=if($null -ne $w -and ![double]::IsNaN($w)){'{0:0.0} W' -f $w}else{'— W'}
            if($ids.Count -eq 2){$reading+='  ·  2 路'}
        }
        $deck.Readout($j,$temp,$reading);$j++
    }
}
function Update-FanPanel($c) {
    $prev=$consoleState.current
    if($prev.state -eq 'ready' -and $c.state -ne 'ready'){$trends.ClearHistory();$channels.ClearHistory()}
    if($c.state -eq 'ready' -and $c.stamp){$trends.Observe([long]$c.stamp,[int]$c.cpu,[int]$c.gpu)}
    $consoleState.current=$c
    $ready=$c.state -eq 'ready'
    $n=if($ready){[int]$c.rpm.Count}else{0}
    if($c.rpmCheck.curve){$consoleState.draft=@($c.rpmCheck.targets)}
    $changed=($prev.rev -ne $c.rev -or $prev.layout -cne $c.layout -or $prev.state -ne $c.state)
    if($changed){
        $consoleState.draft=if($c.rpmCheck.active){[int[]]$c.rpmCheck.targets}elseif($ready){[int[]]@($c.boost|ForEach-Object {[int]$_})}else{@()}
        # A single fan must remain an array for independent control.
        $consoleState.draft=@($consoleState.draft|Where-Object {$null -ne $_})
        if($consoleState.key -cne $c.layout){
            $consoleState.key=$c.layout
            $consoleState.entries=if($ready){@(Read-FanModes $c)}else{@()}
            $consoleState.entries=@($consoleState.entries|Where-Object {$null -ne $_})
            $edit.Text='';$link.SelectedIndex=0
        }
        Update-ModeMenu
        Set-FanLayout $c $n
        $status.Text=switch($c.state){
            'busy' {'其他窗口正在控制散热，请先在原窗口撤销授权。'}
            'unsupported' {'未找到可用的 Dell 散热接口。没有修改硬件。'}
            'loading' {'正在核对固件通道和反馈，请稍候。'}
            'ready' {if($c.manual){if($c.manualSide -eq 1){'手机已调节风扇，当前为固件回读值。'}else{'手动增强已生效。关闭窗口将尝试恢复原厂档位。'}}elseif($c.canBoost){'拖动调节增强量，点应用后才写入。'}elseif($c.fanGuard -eq 'limit'){'已到温控点，交给原厂自动调节。'}elseif($c.game){'G 模式正在运行，请先退出 G 模式。'}else{'当前仅监测。请检查温度反馈、固件能力和原厂档位。'}}
            default {'点击「授权调节」后确认 Windows 提示。连接时只读取数据。'}
        }
        if($c.trial){
            $status.Text=if($c.trial.fault){'未确认恢复，请立即在原厂软件检查风扇并切回平衡。调节已锁定。'}
            elseif($c.game){if($c.canGame){'G 散热档运行中。关闭 G 后可验证或调节风扇。'}else{'请先用原厂快捷键或 AWCC 回到平衡档，再验证。'}}
            elseif($c.manual){'手动增强已生效。切换到 G 前请先恢复自动。'}
            elseif($c.mode -ne 160){'请先在原厂软件切换到平衡档，YMCC 不会接管其他档位。'}
            elseif($c.fanGuard -eq 'battery'){'请接通电源再操作。'}
            elseif($c.fanGuard){'温度或风扇反馈未满足保护条件，当前暂停调节。'}
            elseif($c.canBoost){'风扇增强已验证。拖动后点应用，转速以 RPM 读数为准。'}
            elseif(!$c.trial.ready){'请在平衡档空闲时验证。CPU 低于 70°C、GPU 低于 65°C，增强量均为 0。'}
            else{'两项独立验证。选一项查看步骤，确认后才会短暂切换并尝试恢复平衡。'}
        }elseif($ready -and $c.layout -like '*DA15260/*'){
            $status.Text='仅监测。当前主板、BIOS 或通道与 DA15260 样机不匹配。'
        }
        if($c.monitor){$status.Text='正在只读监测。需要切换档位或调整风扇时，点右上方「授权调节」。'}
        if($guide -and $ready -and !$c.trial.fans){
            $guideHint=Get-A15GuideHint $c
            if($guideHint){$status.Text=$guideHint}
        }
        if($c.state -ne 'off'){$readBtn.Visible=$false}
        $connect.Primary=!$gate.thermal
    }
    $both=($gate.thermal.phone -and $gate.thermal.panel)
    $busy=($null -ne $consoleState.pending -or !!$gate.thermal.pending)
    if($SharedHub){
        $foot.Text=if($both){'电脑与手机共用实测值。由最后实际调节的一端维持增强，断开该端将尝试恢复自动。'}else{'与 YMCC 首页同步。退出 YMCC 或断开本机控制时，将尝试恢复本机设置的手动增强。'}
    }
    $can=($ready -and $c.canBoost -and !$busy)
    $connect.Text=if($CheckOnly){'模拟连接'}elseif($gate.thermal){'断开调节'}else{'授权调节'}
    $sync.Text=if($CheckOnly){'模拟预览'}elseif($both){'已连接手机'}elseif($gate.thermal){'本机已连接'}elseif($c.monitor){'实时监测'}else{''}
    if($c.monitor){$foot.Text='各路按传感器顺序编号，转速以 RPM 为准。请勿同时使用多个程序调节风扇。'}
    $mode.Text=if(!$ready){''}elseif($c.manual){'手动增强'}elseif($c.game){'G 模式'}elseif($c.mode -eq $c.balanced -and $null -ne $c.mode){'原厂平衡'}elseif($c.canBoost){'原厂自动'}else{'只读监测'}
    if($c.monitor){$mode.Text='只读监测'}
    elseif($c.trial){$mode.Text="星刃 A15   /   "+$mode.Text}
    elseif($ready -and !$c.manual -and $profileNames[[int]$c.mode]){$mode.Text='原厂 · '+$profileNames[[int]$c.mode]}
    Enable-DesktopActions
    Update-FanGauges $c
    # The native panel has a dedicated explicit action. No automatic fallback to RPM.
    $bySpeed=Test-ShowRpmAction $c
    if($c.rpmCheck.active){
        $mode.Text='实测增强 · 监测中'
        if(!$busy){$status.Text='已确认所选风扇提速。百分比为请求值，重新调节请先恢复平衡。'}
    }
    $link.Enabled=$can -and $n -gt 1
    foreach($w in @($modes,$edit,$save)){$w.Enabled=$can}
    $remove.Enabled=$can -and $modes.SelectedIndex -gt 0
    $ok=($watch.ElapsedMilliseconds-$gate.lastWrite -ge 1200 -and (!$gate.thermal.lastSend -or $watch.ElapsedMilliseconds-$gate.thermal.lastSend -ge 1200))
    $gAction.Text=if($c.trial -and !$c.trial.game){'验证 G 模式'}elseif($c.game){'关闭 G 模式'}else{'开启 G 模式'}
    $fanCheck.Text=if($c.trial.fans){'双风扇已验证'}else{'验证双风扇'}
    $gAction.Enabled=($ready -and !$busy -and $ok -and ($c.canGame -or ($c.trial.ready -and !$c.trial.game)))
    $fanCheck.Enabled=($ready -and !$busy -and $ok -and $c.trial.ready -and !$c.trial.fans)
    if($guide){
        $connect.Enabled=($guide.eligible -and !$busy)
        $recordButton.Enabled=!!$guide.report
        $foot.Text='授权和验证仅在本次连接有效。验证的是固件回读，实际转速请看 RPM。'
        if($c.state -eq 'off'){
            $mode.Text=$guide.label
            $connect.Text=if($guide.eligible){'开始适配'}else{'机型不匹配'}
            $sync.Text=if($guide.eligible){'已识别机型'}else{'未接管'}
            $status.Text=if($guide.eligible){'接上电源，关闭游戏，在 AWCC 选择平衡。点「开始适配」并允许 Windows 授权，先读取、再逐项确认。'}
                else{'这个入口仅用于星刃 A15（DA15260）。其他机型请使用原版 YMCC。没有申请权限或修改散热。'}
        }elseif($ready -and $c.trial -and !$c.trial.fans){
            $sync.Text=if($c.trial.fault){'调节已锁定'}elseif($c.trial.game){'已通过 1 / 2'}else{'待验证 2 项'}
            if(!$c.trial.game){$gAction.Text='01   验证 G 模式'}
            $fanCheck.Text='02   验证双风扇'
        }elseif($ready -and $c.trial.game -and $c.trial.fans){$sync.Text='两项已通过'}
        $gAction.Primary=($gAction.Enabled -and !$c.trial.game)
        $fanCheck.Primary=($fanCheck.Enabled -and $c.trial.game)
        if($CheckOnly){$sync.Text='模拟预览'}
    }
    $changedLevels=(($consoleState.draft -join ',') -ne ($c.boost -join ','))
    $strict.Visible=$bySpeed
    $strict.Enabled=$bySpeed -and $can -and $ok -and $changedLevels
    $auto.Visible=$ready -and ($c.canBoost -or $c.manual) -and !$bySpeed
    $apply.Enabled=$can -and $ok -and $changedLevels
    if($bySpeed){
        $needBalance=($c.mode -ne 160)
        $apply.Text=if($needBalance){'先切回平衡 · 保留选值'}else{'应用并验证转速'}
        if($needBalance){$apply.Enabled=$can -and $ok -and $c.canBalance}
        else{$apply.Enabled=$apply.Enabled -and $c.rpmCheck.ready}
        $hint=Get-RpmHint $c
        if(!$busy -and ($changed -or $consoleState.rpmHint -ne $hint)){$status.Text=$hint}
        $consoleState.rpmHint=$hint
    }else{
        $consoleState.rpmHint=''
        $apply.Text=if($c.rpmCheck.active){'转速已验证'}elseif($apply.Enabled){'应用风扇增强'}else{'应用风扇'}
        if($changed -and $can -and !$c.rpmCheck -and $c.layout -like 'ALIENWARE16AREA51AA16250/*'){
            $status.Text='当前会话未通过实测验证条件，仅按固件回读核对。'
        }
    }
    $balance.Visible=$ready -and $c.canBalance -and !$c.trial
    if($balance.Visible -or $c.canBalance){$balance.Left=[int](536*$zoom)}
    $balance.Enabled=$ready -and $c.canBalance -and $c.mode -ne $c.balanced -and !$busy -and $ok
    $auto.Enabled=$ready -and $c.manual -and !$busy -and $ok
    for($i=0;$i -lt 8;$i++){
        $r=$rows[$i]
        if($i -ge $n){continue}
        $role=$c.roles[$i];$v=$c.rpm[$i];$cap=$c.maxRpm[$i]
        $r.title.Text='{0}  {1:D2}' -f $names[$role],($i+1)
        $r.title.ForeColor=switch($role){'cpu'{$azure}'gpu'{$purple}'shared'{$mint}default{$muted}}
        $r.slider.ForeColor=$r.value.ForeColor=$r.title.ForeColor
        $r.slider.Enabled=$can
        $r.slider.Missing=($null -eq $c.boost[$i])
        $r.slider.Previous=if($r.slider.Missing){-1}else{[int]$c.boost[$i]}
        $r.rpm.Text=if($null -eq $v){'— RPM'}else{"$v RPM"}
        $r.ratio.Text=if($null -ne $v -and $cap -and $v -le $cap){[string][Math]::Round(100*$v/$cap)+'%'}else{'—'}
    }
    if($changed -or $c.rpmCheck.curve){Render-FanLevels}
    if($c.rpmCheck.curve){
        $mode.Text='智能曲线 · 运行中'
        $status.Text='按 CPU 和 GPU 温度分别调节。点击「恢复原厂平衡」可结束曲线。'
    }
    Update-CurveDesk
    if($deck.SharedPair){Update-TwinPanel $c $busy $ok}
    for($i=0;$i -lt $n;$i++){if($null -eq $c.boost[$i]){$rows[$i].value.Text='—'}}
}
function Update-TwinPanel($c,$busy,$ok){
    $running=[bool]$c.trial.curve
    if(!$c.stamp){$pairChart.ClearHistory()}
    else{$pairChart.Observe([long]$c.stamp,[int]$c.cpu,[int]$c.gpu)}
    $pairChart.Locked=$running -or $busy
    $pairDefault.Enabled=$pairSave.Enabled=!$pairChart.Locked
    $pairStart.Enabled=(!$busy -and $ok -and ($running -or ($c.trial.fans -and $c.canBoost -and $c.trial.ready)))
    $pairStart.Text=if($running){'停止曲线并恢复平衡'}elseif($c.trial.fault){'调节已锁定'}
        elseif(!$c.trial -and $c.state -eq 'ready' -and !$c.monitor){'当前配置仅监测'}
        elseif(!$c.trial.fans){'验证双风扇后可用'}
        elseif($c.manual){'请先恢复自动'}elseif($c.game){'请先退出 G 模式'}elseif(!$c.trial.ready){'等待空闲平衡档'}else{'启用智能曲线'}
    $pairHelp.Text=if($c.trial.fault){'请检查原厂档位，本次连接的调节功能已锁定。'}
        elseif(!$c.trial){'可以先编辑曲线草稿。'+[Environment]::NewLine+'连接后会读取温度和转速，调节前还需授权和验证。'}
        elseif($c.game){'G 模式正在运行。退出 G 并确认已恢复平衡后，可以调节共享双风扇。'}
        elseif($c.trial.fans){'风扇调节暂不可用。请检查供电、温度、档位及两路转速。'}
        else{'验证后可单独调节两颗风扇，也可以让它们同步。'+[Environment]::NewLine+[Environment]::NewLine+'智能曲线只需通过双风扇验证。'}
    for($i=0;$i -lt 2;$i++){
        $r=$rows[$i];$r.title.Text='风扇 0'+($i+1)
        $r.title.ForeColor=$r.value.ForeColor=$r.slider.ForeColor=if($i -eq 0){$azure}else{$purple}
    }
    if($running){
        $mode.Text='星刃 A15   /   智能曲线'
        $auto.Visible=$apply.Visible=$link.Visible=$false
        $pairHelp.Text='双扇同步    /    当前增强量  '+$c.boost[0]+'%'+[Environment]::NewLine+'接管条件    /    供电、温度及转速反馈正常。停止曲线可交还原厂控制。'
        $status.Text=if($c.trial.confirmed){'已确认双风扇提速。按两路温度联动，降速前会等待持续降温。'}else{'核对两颗风扇的实际转速中，未通过将尝试恢复原厂平衡。'}
    }elseif($c.trial.stopped -and !$c.manual -and !$c.game -and !$busy){
        if($pairStart.Enabled){$pairStart.Text='重新启用曲线'}
        $msg=switch($c.trial.stopped){
            'noResponse' {'未确认双扇提速'}
            'rpm' {'转速反馈异常'}
            'external' {'外部档位或增强量已变化'}
            'heartbeat' {'桌面控制中断'}
            default {'触发保护，曲线已停止'}
        }
        $foot.Text=if($c.mode -eq 160){"$msg，已确认原厂平衡。"}else{"$msg，请核对实际散热档位。"}
    }
    $deck.Operation=if($c.state -eq 'ready'){$mode.Text -replace '^星刃 A15\s*/\s*',''}elseif($c.state -eq 'loading'){'正在读取'}else{'等待连接'}
}
function Test-ShowRpmAction($c){
    return ($null -ne $script:thermalHub -and $c.state -eq 'ready' -and $c.rpmCheck -and !$c.manual -and
            !$c.rpmCheck.active -and !$c.trial -and !$c.readOnly -and $c.canBoost -and $c.balanced -eq 160)
}
function Get-RpmHint($c){
    if($c.mode -ne 160){return '实测需原厂平衡。先切档保留选值，再点「应用并验证转速」。'}
    if($c.rpmCheck.ready){return '建议点「应用并验证转速」。仅确认实际提速，异常时尝试恢复平衡。'}
    switch($c.rpmCheck.guard){
        'battery' {'请接通电源，再按实测转速验证。'}
        'limit' {'CPU 温度较高，请等温度下降后再验证。'}
        'gpuLimit' {'GPU 温度较高，请等温度下降后再验证。'}
        'feedback' {'固件增强量未归零，请检查当前档位。'}
        default {'需要四路稳定转速、完整温度和原厂平衡档。'}
    }
}
function Submit-PrimaryFanAction {
    $c=$consoleState.current
    if(!$apply.Enabled){return}
    if(!(Test-ShowRpmAction $c)){Submit-FanPanel $false;return}
    if($c.mode -ne 160){Submit-FanPanel $false -Balanced -ByRpm;return}
    Submit-FanPanel $false -ByRpm
}
function Restore-RpmDraft($cmd,$c){
    if(!$cmd.keepDraft -or $cmd.action.kind -ne 'balance' -or $cmd.receipt.result -ne 'ok' -or
       $cmd.receipt.info.rev -ne $c.rev -or $cmd.layout -cne $c.layout -or $c.mode -ne 160 -or
       !(Test-ShowRpmAction $c) -or $c.rpm.Count -ne 4 -or $cmd.keepDraft.Count -ne 4){return}
    $consoleState.draft=@($cmd.keepDraft)
    Render-FanLevels
    Update-FanPanel $c
    $status.Text=if($c.rpmCheck.ready){'已确认平衡，尚未调节风扇。请核对选值后点「应用并验证转速」。'}else{Get-RpmHint $c}
}
function Submit-FanPanel([bool]$automatic,[switch]$Balanced,[switch]$ByRpm,[string]$TrialAction='',[string]$Performance='',[int]$Target=-1,[int[]]$CurveDraft=$null,[switch]$Twin){
    $c=$consoleState.current
    if($CheckOnly -or !$gate.thermal -or $consoleState.pending -or $c.state -ne 'ready'){return}
    if($curveUI.isOpen -and !$curveUI.intent){return}
    $argsBody=[pscustomobject]@{kind='auto';value=0;slot=0;rev=$c.rev}
    if($Twin){
        if(!$deck.SharedPair -or !$c.trial.fans -or !$c.trial.ready -or !$c.canBoost -or $c.manual -or $c.mode -ne 160){return}
        $argsBody.kind='twin';$argsBody.value=$pairChart.Points -join ','
        $msg='启用共享双风扇曲线？'+[Environment]::NewLine+
             '两颗风扇将按 CPU、GPU 中较高的需求持续调节，可能增加风噪。请保持本窗口开启。'+[Environment]::NewLine+
             '关闭窗口、供电中断、温度或转速异常时会尝试恢复原厂平衡。未确认恢复时请在 AWCC 检查。'
        if([Windows.Forms.MessageBox]::Show($form,$msg,'YMCC · 星刃 A15','YesNo','Question','Button2') -ne 'Yes'){return}
    }elseif($CurveDraft){
        if(!$curveUI.intent -or !$gate.thermal.shared -or !$c.rpmCheck.ready -or $c.mode -ne 160 -or !(Test-YmccCurve $CurveDraft)){return}
        $argsBody.kind='curve'
        $argsBody.value=$CurveDraft -join ','
        $curveUI.confirmation=$true
        try{
            $msg='启用「'+$curveDesk.Draft+'」四路风扇曲线？'+[Environment]::NewLine+
              '将进入手动增强，按实时温度持续调节，风噪可能升高。请保持窗口开启。'+[Environment]::NewLine+
              '关闭窗口、断电或读数异常时会尝试恢复原厂平衡。未确认恢复请在 AWCC 检查。'
            if([Windows.Forms.MessageBox]::Show($form,$msg,'YMCC · 启用智能曲线','YesNo','Question','Button2') -ne 'Yes'){
                Set-CurveNote '已取消，未下发风扇设置。';return
            }
        }finally{$curveUI.confirmation=$false}
    }elseif($Performance){
        $plan=Get-PerformancePlan $c $Performance $Target
        if(!$plan -or $gate.thermal.pending){return}
        $argsBody.kind=$plan.kind;$argsBody.value=[int]$plan.value
        if([Windows.Forms.MessageBox]::Show($form,$plan.message,'YMCC · 确认调节','YesNo','Question','Button2') -ne 'Yes'){return}
    }elseif($TrialAction){
        if(!$c.trial -or $c.trial.fault){return}
        $argsBody.kind=$TrialAction
        $msg=switch($TrialAction){
            'checkG' {'将尝试从原厂平衡切到 G 散热档，核对档位后立即尝试恢复平衡。可能短暂卡顿或提高风噪。'}
            'checkFans' {'将短暂进入手动档，设置共享风扇 1 增强 25%、风扇 2 增强 30%。核对两路回读后立即尝试恢复平衡。'}
            'game' {
                if(!$c.canGame){return}
                $argsBody.value=[int](!$c.game)
                if($c.game){'退出 G 散热档，回到平衡。'}else{'开启 G 散热档。功耗和风噪可能上升，断开后仍保留，需手动关闭。'}
            }
            default{return}
        }
        if($TrialAction -ne 'game'){
            if(!$c.trial.ready){return}
            if($guide -and ($c.layout -cne 'ALIENWARE15DA15260/50.51/cpu.gpu' -or !$guide.eligible)){return}
            $msg+="`n`n这是实机写入测试。请接电、关闭重负载，避免其他工具同时调节。若恢复未确认，请立即在 AWCC 选择平衡。"
        }
        $caption='星刃 A15 · 本次连接'
        if($guide){
            $guide.next=''
            $guide.prompting=$true
            if($TrialAction -eq 'checkG'){$caption='星刃 A15 · 验证 G 模式'}
            if($TrialAction -eq 'checkFans'){$caption='星刃 A15 · 验证双风扇'}
        }
        try{$answer=[Windows.Forms.MessageBox]::Show($form,$msg+"`n`n确认继续？",$caption,'YesNo','Question','Button2')}
        finally{if($guide){$guide.prompting=$false}}
        if($answer -ne 'Yes'){
            if($guide -and $gate.thermal -and $consoleState.current.state -eq 'ready' -and !$consoleState.current.trial.fault){
                $status.Text='已取消本项，未发送指令。需要时可单独选择要验证的功能。'
                Write-A15GuideRecord $guide $consoleState.current "$TrialAction 已取消"
            }
            return
        }
    }elseif($Balanced){
        if(!$c.canBalance -or $c.mode -eq $c.balanced){return}
        if($ByRpm -and !(Test-ShowRpmAction $c)){return}
        $argsBody.kind='balance'
    }elseif(!$automatic){
        if($ByRpm -and (!(Test-ShowRpmAction $c) -or !$c.rpmCheck.ready -or $c.mode -ne 160)){return}
        $argsBody.kind=if($ByRpm){'rpmFans'}else{'fans'}
        $argsBody.value=$consoleState.draft -join ','
        $summary=for($i=0;$i -lt $c.rpm.Count;$i++){
            $name=if($deck.SharedPair){'共享风扇'}else{$names[$c.roles[$i]]}
            '{0} {1:D2}　{2}%' -f $name,($i+1),$consoleState.draft[$i]
        }
        $consoleState.feedback=@{viaRpm=[bool]$ByRpm;before=@($c.rpm);request=$argsBody.value;started=$watch.ElapsedMilliseconds;last=0;reads=@()}
        Update-FanReceipt $c 'confirm'
        $text="以下为风扇增强量，实际转速以 RPM 为准。"+[Environment]::NewLine+($summary -join [Environment]::NewLine)
        if($ByRpm){
            $text+=[Environment]::NewLine+[Environment]::NewLine+'按实测转速验证，仅确认提速。未通过、掉电、温度或反馈异常时将尝试恢复平衡。'
        }
        if(!$ByRpm -and (Test-ShowRpmAction $c)){
            $text+=[Environment]::NewLine+'当前选择固件回读。若增强量返回 0，将回退。要验证实际转速，请取消后使用右侧按钮。'
        }
        if([Windows.Forms.MessageBox]::Show($form,$text,'应用风扇增强量？','YesNo','Question','Button2') -ne 'Yes'){
            $status.Text='已取消，没有发送风扇设置。'
            Update-FanReceipt $consoleState.current 'cancel'
            return
        }
    }
    try{
        if(!$gate.thermal -or $consoleState.pending -or $gate.thermal.pending -or $consoleState.current.state -ne 'ready' -or
           $watch.ElapsedMilliseconds-$gate.lastWrite -lt 1200 -or $consoleState.current.rev -ne $argsBody.rev -or $consoleState.current.layout -cne $c.layout){throw 'changed'}
        if($argsBody.kind -notin 'fans','rpmFans'){$consoleState.feedback=$null;$feedback.Visible=$false}
        $cmd=@{action=$argsBody}
        if($Balanced -and (Test-ShowRpmAction $c)){
            $cmd.keepDraft=@($consoleState.draft);$cmd.layout=$c.layout
        }
        Start-ThermalRequest $cmd
        $consoleState.pending=$cmd
        if($argsBody.kind -in 'fans','rpmFans'){
            $consoleState.feedback.started=$watch.ElapsedMilliseconds
            Update-FanReceipt $c 'sent'
        }
        Update-FanPanel $c
        $status.Text=if($argsBody.kind -eq 'rpmFans'){'正在连续测量每路转速，请稍候…'}else{'正在核对固件回读…'}
    }catch{
        if($argsBody.kind -in 'fans','rpmFans' -and !$consoleState.pending){Update-FanReceipt $consoleState.current 'local'}
        $status.Text='电脑状态已变化，请核对后重新选择。'
        if($curveUI.isOpen){Set-CurveNote $status.Text}
    }
}
function Close-FanPanelSession {
    if($guide){
        $guide.next=''
        if($consoleState.pending){Write-A15GuideRecord $guide $null '连接中断，结果未确认，请在 AWCC 核对实际档位。'}
    }
    Stop-ThermalBridge
    $consoleState.pending=$null
    $consoleState.feedback=$null;$consoleState.diagnosticReady=$false
    Update-FanPanel @{state='off'}
}
function Poll-FanPanel {
    if(!$gate.thermal -and !$gate.optOut -and $thermalHub.thermal -and !$thermalHub.thermal.proc.HasExited){
        Join-ThermalBridge $thermalHub.thermal -LocalPanel
    }
    $t=$gate.thermal
    if(!$t){Poll-DesktopMonitor;return}
    $monitor.request=$null
    if($t.proc.HasExited){Close-FanPanelSession;$status.Text='控制进程已退出，请检查实际散热情况。';return}
    Update-ThermalPulse $t
    $reply=Read-BridgeReply $t
    $pending=$consoleState.pending
    if($pending -and $watch.ElapsedMilliseconds -gt $pending.until){
        Update-FanReceipt $consoleState.current 'timeout'
        Close-FanPanelSession;$status.Text='未能确认，已断开。请在电脑核对实际散热设置。';return
    }
    if(!$reply){
        if($consoleState.current.state -ne 'ready' -or $watch.ElapsedMilliseconds-$consoleState.lastReply -gt 2000){Update-FanPanel @{state='loading'}}
        return
    }
    if($guide -and $reply.info.state -eq 'ready' -and $reply.info.layout -notlike 'ALIENWARE15DA15260/*'){
        Close-FanPanelSession
        $status.Text='两次机型识别不一致，已断开。请核对机型。'
        return
    }
    $consoleState.lastReply=$watch.ElapsedMilliseconds
    $done=($pending -and $pending.receipt -and $pending.receipt.ack -eq $pending.sequence)
    if($done){$consoleState.pending=$null}
    $reply.info|Add-Member NoteProperty stamp $reply.sampledAt -Force
    if($guide -and !$guide.recorded -and $reply.info.state -ne 'loading'){
        $guide.recorded=$true
        Write-A15GuideRecord $guide $reply.info ("检测 "+$reply.info.state+"  "+$(if($reply.info.state -eq 'ready'){Get-A15GuideHint $reply.info}))
    }
    $wasRpm=$consoleState.current.rpmCheck.active
    Update-FanPanel $reply.info
    if(!$consoleState.feedback -and $reply.info.state -eq 'ready' -and !$consoleState.diagnosticReady){
        $consoleState.diagnosticReady=$true
        Update-FanDiagnosticState $reply.info
    }
    if($done){
        $status.Text=switch($pending.receipt.result){
            'ok' {
                if($pending.action.kind -eq 'curve' -and $reply.info.rpmCheck.curve){'已确认四路提速，智能曲线运行中。'}
                elseif($pending.action.kind -eq 'checkG'){'已读回 G 和平衡档位。本次可开关 G 模式。'}
                elseif($pending.action.kind -eq 'checkFans'){'已读回两路增强量并恢复平衡。本次可分别调节，请核对实际 RPM。'}
                elseif($pending.action.kind -eq 'rpmFans' -and $reply.info.rpmCheck.active){'转速验证通过，持续监测中。百分比为请求值。'}
                elseif($pending.action.kind -eq 'fans'){'已读回风扇增强量。实际转速会逐渐变化，请看 RPM 前后对比。'}
                else{'固件已确认。'}
            }
            'rpmNoRise' {'所选风扇未全部持续提速。'}
            'rpmUnstable' {'起始转速波动较大，未发送指令。请等负载稳定。'}
            'rpmStopped' {'监测出现异常，已停止增强。'}
            'fanMode' {'未能确认进入手动档，没有继续发送风扇增强量。'}
            'fanReadback' {
                if(Test-ShowRpmAction $reply.info){'增强量未确认，已停止。'+(Get-RpmHint $reply.info)}
                elseif(!$reply.info.manual -and $null -ne $reply.info.balanced -and $reply.info.mode -eq $reply.info.balanced){
                    '增强量回读不符，已回到原厂平衡。'
                }else{'增强量回读不符，已停止调节。请核对原厂档位。'}
            }
            'fanGuard' {'温度保护或传感器异常，已停止调节。'}
            'invalid' {'当前档位或状态不允许此项调节。'}
            'changed' {'电脑状态已变化，请重新核对当前档位。'}
            'restore' {'恢复未确认。请立即在 AWCC 核对散热并切回平衡。'}
            default {'未能确认，请核对固件档位与实际转速。没有重发。'}
        }
        if($guide){
            Set-A15GuideReceipt $guide $pending $reply.info $watch.ElapsedMilliseconds
            Write-A15GuideRecord $guide $reply.info "$($pending.action.kind) $($pending.receipt.result)  $($status.Text)"
        }
        if($curveUI.isOpen){
            if($pending.action.kind -eq 'curve' -and !$reply.info.rpmCheck.curve -and $pending.receipt.result -eq 'ok'){
                $status.Text='曲线未保持，请核对原厂档位与实际转速。'
            }
            Set-CurveNote $status.Text 9
        }
        if($pending.keepDraft){Restore-RpmDraft $pending $reply.info}
        if($pending.action.kind -eq 'rpmFans'){
            if(!$reply.info.rpmCheck.active){
                if($pending.receipt.result -eq 'ok'){$status.Text='实测增强未保持。'}
                if($reply.info.mode -eq 160){$status.Text+=' 当前已确认原厂平衡。'}
                elseif($pending.receipt.result -ne 'restore'){$status.Text+=' 请核对当前档位。'}
            }
        }
        if($pending.action.kind -in 'fans','rpmFans'){
            $consoleState.feedback.checks=@($pending.receipt.checks)
            Update-FanReceipt $reply.info $pending.receipt.result
        }
    }elseif($wasRpm -and !$reply.info.rpmCheck.active){
        $why=switch($reply.info.rpmCheck.stopped){
            'noResponse' {'未检测到进一步提速'}
            'drop' {'转速回落'}
            'battery' {'供电变化'}
            'limit' {'CPU 温度保护'}
            'gpuLimit' {'GPU 温度保护'}
            'sensors' {'传感器异常'}
            'feedback' {'固件反馈变化'}
            default {'已停止实测增强'}
        }
        $status.Text=if($reply.info.mode -eq 160){"$why，已确认原厂平衡。"}else{'已退出实测增强，请检查当前档位。'}
        if($curveUI.isOpen){Set-CurveNote $status.Text 15}
        Update-FanReceipt $reply.info 'rpmStopped'
    }elseif($consoleState.feedback -and $consoleState.feedback.result -eq 'ok'){
        Update-FanReceipt $reply.info
    }
}
try{
    $site=New-FanWidget LinkLabel 86 39 129 22 'youmidianzi.com' 13 $azure $baseColor
    $site.LinkColor=$azure;$site.ActiveLinkColor=$mint;$site.LinkBehavior='HoverUnderline'
    $site.Add_LinkClicked({if(!$CheckOnly){Start-Process -FilePath 'https://youmidianzi.com/'}})
    $connect=New-FanWidget Button 550 18 128 41 '连接电脑' 14 $ice $baseColor $true
    if($guide){
        $recordButton=New-FanWidget Button 402 18 133 41 '查看检测记录' 14 $azure $baseColor
        $recordButton.Add_Click({
            if(!$CheckOnly -and $guide.report -and [IO.File]::Exists($guide.report)){
                try{Start-Process -FilePath "$env:SystemRoot\System32\notepad.exe" -ArgumentList ('"'+$guide.report+'"')}
                catch{$status.Text='无法打开检测记录，文件保存在本机 YMCC 的 QuickReports 文件夹。'}
            }
        })
    }
    $balance=New-FanWidget Button 379 87 142 40 '恢复原厂平衡' 13 $mint $baseColor $true
    $balance.Add_Click({Submit-FanPanel $false -Balanced})
    $mode=New-FanWidget Label 164 90 202 31 '' 14 $mint $baseColor
    $sync=New-FanWidget Label 218 21 175 33 '' 13 $muted $baseColor
    $sync.TextAlign='MiddleRight'
    $strict=New-FanWidget Button 26 0 230 46 '按固件回读应用' 14 $ice $baseColor $true
    $strict.Visible=$false
    $strict.Add_Click({if($strict.Enabled -and (Test-ShowRpmAction $consoleState.current)){Submit-FanPanel $false}})
    $link=New-FanWidget ComboBox 487 311 191 36 '' 14 $ice $surface
    $link.Items.AddRange([object[]]@('独立调节','同组联调 CPU / GPU','全部同步'));$link.SelectedIndex=0
    $link.AccessibleName='风扇联调方式'
    for($i=0;$i -lt 8;$i++){
        $r=@{
            title=New-FanWidget Label 27 0 91 37 '' 14 $ice $baseColor $true
            rpm=New-FanWidget Label 120 0 113 37 '' 14 $ice $baseColor
            ratio=New-FanWidget Label 238 0 64 37 '' 13 $muted $baseColor
            slider=New-FanWidget TrackBar 307 0 303 37 '' 12 $ice $baseColor
            value=New-FanWidget Label 612 0 65 37 '' 16 $ice $baseColor $true
        }
        $r.value.TextAlign='MiddleRight'
        $slider=$r.slider;$slider.Tag=$i
        $slider.AccessibleName='风扇 '+($i+1)+' 增强量'
        $slider.Add_Scroll({param($sender,$evt) Update-FanLevel ([int]$sender.Tag) $sender.Value})
        $rows+=$r
    }
    $gAction=New-FanWidget Button 26 358 318 48 '验证 G 模式' 15 $mint $baseColor $true
    $fanCheck=New-FanWidget Button 360 358 318 48 '验证双风扇' 15 $azure $baseColor $true
    $gAction.Add_Click({
        if(!$consoleState.current.trial){Submit-FanPanel $false -Performance game -Target ([int](!$consoleState.current.game))}
        elseif($consoleState.current.trial.game){Submit-FanPanel $false -TrialAction game}
        else{Submit-FanPanel $false -TrialAction checkG}
    })
    $fanCheck.Add_Click({Submit-FanPanel $false -TrialAction checkFans})
    $modes=New-FanWidget ComboBox 26 0 198 36 '' 14 $ice $surface
    $modes.AccessibleName='个人风扇模式'
    $edit=New-FanWidget TextBox 299 0 120 24 '' 14 $ice $surface
    $edit.MaxLength=24;$edit.BorderStyle='None';$edit.AccessibleName='模式名称'
    $save=New-FanWidget Button 444 0 144 37 '保存个人模式' 13 $mint $baseColor
    $remove=New-FanWidget Button 600 0 78 37 '删除' 13 $muted $baseColor
    $status=New-FanWidget Label 27 0 650 46 '' 13 $ice $baseColor
    $auto=New-FanWidget Button 26 0 230 46 '恢复原厂自动' 15 $ice $baseColor $true
    $apply=New-FanWidget Button 270 0 408 46 '应用风扇' 15 $baseColor $baseColor $true
    $apply.Primary=$true
    $foot=New-FanWidget Label 27 0 650 23 '增强量由固件调节。关闭窗口后尝试恢复原厂档位，请避免其他工具同时调节。' 12 $muted $baseColor
    $attr=New-FanWidget Label 27 0 650 23 '有米电子 · 烟台　 /　独立第三方工具，手动调节请留意温度，风险自担。' 12 $muted $baseColor
    . (Join-Path $PSScriptRoot 'DesktopPerformance.ps1')
    . (Join-Path $PSScriptRoot 'DesktopCurve.ps1')
    $pairHelp=New-FanWidget Label 27 0 648 86 '' 14 $muted $surface
    $pairHelp.Padding=[Windows.Forms.Padding]::new(16,8,12,8)
    $pairChart=[Ymcc.Cooling.TwinChart]::new()
    $pairChart.Zoom=$zoom
    $deck.Controls.Add($pairChart)
    $pairCpu=New-FanWidget Button 244 310 74 38 'CPU' 14 $azure $baseColor $true
    $pairGpu=New-FanWidget Button 326 310 74 38 'GPU' 14 $purple $baseColor $true
    $pairDefault=New-FanWidget Button 2 629 74 45 '默认' 13 $ice $baseColor
    $pairSave=New-FanWidget Button 82 629 98 45 '保存曲线' 13 $ice $baseColor
    $pairStart=New-FanWidget Button 187 629 214 45 '启用智能曲线' 15 $mint $baseColor $true
    foreach($w in $pairCpu,$pairGpu,$pairSave,$pairStart,$pairDefault){$pairChart.Controls.Add($w);$w.Surround=$night}
    Set-FanBounds $pairCpu 243 234 74 37
    Set-FanBounds $pairGpu 325 234 74 37
    Set-FanBounds $pairDefault 19 530 70 39
    Set-FanBounds $pairSave 96 530 96 39
    Set-FanBounds $pairStart 200 530 201 39
    $pairCpu.Primary=$pairStart.Primary=$true
    $pairCpu.Add_Click({$pairChart.Channel=0;$pairCpu.Primary=$true;$pairGpu.Primary=$false;$pairCpu.Invalidate();$pairGpu.Invalidate()})
    $pairGpu.Add_Click({$pairChart.Channel=1;$pairCpu.Primary=$false;$pairGpu.Primary=$true;$pairCpu.Invalidate();$pairGpu.Invalidate()})
    $pairDefault.Add_Click({
        if($pairChart.LoadPoints([int[]]@(35,46,62,81,100,35,47,64,83,100))){$status.Text='已载入默认草稿，尚未启用。'}
    })
    $pairPath=Get-ModePath 'DA15260-shared-curve-v1'
    if(!$CheckOnly -and [IO.File]::Exists($pairPath)){
        try{
            if(([IO.FileInfo]$pairPath).Length -le 64){
                $data=[IO.File]::ReadAllText($pairPath)
                if($data -cmatch '\A\[[0-9]{2,3}(,[0-9]{2,3}){9}\]\z'){$null=$pairChart.LoadPoints([int[]]($data|ConvertFrom-Json))}
            }
        }catch{}
    }
    $pairSave.Add_Click({
        if($CheckOnly -or $pairChart.Locked){return}
        try{
            [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($pairPath))
            [IO.File]::WriteAllText($pairPath,('['+($pairChart.Points -join ',')+']'),[Text.Encoding]::ASCII)
            $status.Text='已保存在本机，下次打开会载入草稿，不会自动启用。'
        }catch{$status.Text='无法保存曲线，草稿仍保留在窗口中。'}
    })
    $pairStart.Add_Click({
        if(!$pairStart.Enabled){return}
        if($consoleState.current.trial.curve){Submit-FanPanel $true}
        else{Submit-FanPanel $false -Twin}
    })
    $modes.Add_SelectedIndexChanged({
        if($consoleState.loading -or $modes.SelectedIndex -lt 0){return}
        $i=$modes.SelectedIndex-1
        $remove.Enabled=($i -ge 0)
        if($i -ge 0){
            $p=$consoleState.entries[$i]
            $consoleState.draft=@($p.levels);$edit.Text=$p.name
            $status.Text='已载入个人模式，点击应用后才会改变风扇。'
        }else{$consoleState.draft=@($consoleState.current.boost);$edit.Text='';$status.Text='已载入当前设置。'}
        Render-FanLevels
    })
    $save.Add_Click({
        $name=$edit.Text.Trim()
        if(!$name){$status.Text='请在保存按钮左侧填写模式名称。';$edit.Focus()|Out-Null;return}
        $keep=@($consoleState.entries|Where-Object {$_.name -ne $name})
        if($keep.Count -lt $consoleState.entries.Count -and [Windows.Forms.MessageBox]::Show($form,'覆盖同名风扇模式？','YMCC','YesNo') -ne 'Yes'){return}
        $item=@{name=$name;levels=@($consoleState.draft)}
        Save-FanModes (@($item)+$keep) 1
    })
    $remove.Add_Click({
        $i=$modes.SelectedIndex-1
        if($i -lt 0 -or [Windows.Forms.MessageBox]::Show($form,'删除这个个人模式？','YMCC','YesNo') -ne 'Yes'){return}
        $keep=@($consoleState.entries|Where-Object {$_.name -ne $consoleState.entries[$i].name})
        Save-FanModes $keep 0
        $consoleState.draft=@($consoleState.current.boost);$edit.Text='';Render-FanLevels
    })
    $apply.Add_Click({Submit-PrimaryFanAction})
    $auto.Add_Click({Submit-FanPanel $true})
    $connect.Add_Click({
        if($CheckOnly){return}
        if($guide -and (!$guide.eligible -or $consoleState.pending)){return}
        if($gate.thermal){$gate.optOut=$true;Close-FanPanelSession;return}
        try{
            $gate.optOut=$false
            Start-ThermalBridge -LocalPanel
            Update-FanPanel @{state='loading'}
            if($guide){
                $guide.recorded=$false;$guide.next='checkG';$guide.after=0L
                $guide.expires=$watch.ElapsedMilliseconds+20000
            }
        }catch{
            $status.Text='未能完成 Windows 授权。没有更改风扇设置。'
            if($guide){$guide.next='';Write-A15GuideRecord $guide $null $status.Text}
        }
    })
    $timer.Add_Tick({
        try{Poll-DeskPower}catch{}
        try{Poll-FanPanel;Update-CurveDesk}catch{Close-FanPanelSession;$status.Text='读取中断，已释放控制。请检查实际转速。'}
        if($guide -and $guide.next -and $gate.thermal){
            $step=Pop-A15GuidePrompt $guide $consoleState.current $watch.ElapsedMilliseconds $form.ContainsFocus ([bool]($consoleState.pending -or $gate.thermal.pending))
            if(($step -eq 'checkG' -and $gAction.Enabled) -or ($step -eq 'checkFans' -and $fanCheck.Enabled)){
                Submit-FanPanel $false -TrialAction $step
            }
        }
    })
    Update-FanPanel @{state='off'}
    if($CheckOnly){
        if($guide){
            if(!$guide.eligible -or !$connect.Enabled -or $connect.Text -ne '开始适配'){throw 'Quick detection failed'}
        }
        $c=@{state='ready';layout='test4';mode=163;balanced=160;canProfile=$true;modes=@(160,161,162,163,164)
            canGame=$true;canOffset=$true;offset=5;range=15;max=105;cpuLimit=105;baseline=@(0,0,0,0);canBalance=$true;canBoost=$true;manual=$false;rev=8;roles=@('cpu','gpu','cpu','gpu');rpm=@(2190,2600,2470,2670);boost=@(60,71,56,72);maxRpm=@(5200,5300,5500,5600);cpu=73;gpu=64}
        Update-FanPanel $c
        if(!$balance.Enabled){throw 'balanced restore disabled'}
        $link.SelectedIndex=1;Update-FanLevel 0 57
        if(($consoleState.draft -join ',') -ne '57,71,57,72'){throw 'CPU group'}
        $link.SelectedIndex=0;Update-FanLevel 2 63
        $edit.Text='夜间游戏'
        Save-FanModes @(@{name=$edit.Text;levels=@($consoleState.draft)}) 1
        $link.SelectedIndex=2;Update-FanLevel 2 43
        if(($consoleState.draft -join ',') -ne '43,43,43,43'){throw 'all'}
        $modes.SelectedIndex=1
        if(($consoleState.draft -join ',') -ne '57,71,63,72'){throw 'preset recall'}
        $link.SelectedIndex=0
        Update-FanPanel $c
        $status.Text='模拟设备 · 仅供界面预览，未连接硬件。'
        if($env:YMCC_TEST_PREVIEW -and !$env:YMCC_TEST_A15){
            $now=[DateTime]::UtcNow
            for($j=0;$j -lt 31;$j++){
                $trends.Observe($now.AddSeconds(2*($j-30)).Ticks,[int](73+6*[math]::Sin($j*.62)+3*[math]::Sin($j*1.86)),[int](62+3*[math]::Cos($j*.41)))
            }
        }
        if($env:YMCC_TEST_PREVIEW -and $env:YMCC_TEST_A15){
            $c=@{state='ready';rev=10;layout='test-a15';roles=@('cpu','gpu');rpm=@(2760,2793);boost=@(0,0);maxRpm=@(6726,6726);mode=160;cpu=44;gpu=39;readOnly=$true;trial=@{ready=$true}}
            $c.stamp=[datetime]::UtcNow.Ticks
            Update-FanPanel $c
        }
        if($env:YMCC_TEST_PREVIEW){
            Export-FanPreview $env:YMCC_TEST_PREVIEW
        }
        if($env:YMCC_TEST_EMPTY){
            Update-FanPanel @{state='off'}
            Export-FanPreview $env:YMCC_TEST_EMPTY
        }
        $trialMock=@{state='ready';rev=11;layout='test-a15';roles=@('cpu','gpu');rpm=@(2760,2793);boost=@(0,0);maxRpm=@(6726,6726);mode=160;readOnly=$true;trial=@{ready=$true}}
        Update-FanPanel $trialMock
        if(!$gAction.Enabled -or !$fanCheck.Enabled -or $apply.Enabled -or $gAction.Bottom -gt $status.Top){throw 'A15 trial layout'}
        $trialMock=$trialMock.Clone();$trialMock.rev++;$trialMock.canGame=$true;$trialMock.canBoost=$true
        $trialMock.trial=@{game=$true;fans=$true};$trialMock.readOnly=$false
        Update-FanPanel $trialMock
        if($apply.Enabled){throw 'unchanged A15 draft'}
        Update-FanLevel 0 36
        Update-FanPanel $trialMock
        if(!$apply.Enabled -or $gAction.Text -ne '开启 G 模式' -or $fanCheck.Enabled){throw 'A15 trial controls'}
        if($env:YMCC_TEST_A15 -and $env:YMCC_TEST_ACTIVE){
            $trialMock.baseline=@(0,0);$trialMock.modes=@(160,161,163)
            $trialMock.cpu=58;$trialMock.gpu=51;$trialMock.balanced=160;$trialMock.trial.ready=$true
            $trialMock.stamp=[datetime]::UtcNow.Ticks
            for($i=0;$i -lt 30;$i++){
                $pairChart.Observe([long]($trialMock.stamp-2*(30-$i)*[timespan]::TicksPerSecond),[int](62+8*[math]::Sin($i*.6)+4*[math]::Sin($i*1.3)),[int](50+4*[math]::Sin($i*.41)))
            }
            Update-FanLevel 1 52
            Update-FanPanel $trialMock
            Export-FanPreview $env:YMCC_TEST_ACTIVE
            if(!$pairStart.Enabled -or !$deck.SharedPair -or $rows[0].title.Text -ne '风扇 01'){throw 'Missing shared fan editor'}
            $link.SelectedIndex=1;Update-FanLevel 0 44
            if(($consoleState.draft -join ',') -ne '44,44'){throw 'pair sync'}
            $trialMock=$trialMock.Clone();$trialMock.trial=$trialMock.trial.Clone()
            $trialMock.rev++;$trialMock.trial.curve=$true;$trialMock.trial.confirmed=$true
            $trialMock.manual=$true;$trialMock.canBoost=$false;$trialMock.canGame=$false;$trialMock.mode=0
            $trialMock.boost=@(51,51);$trialMock.rpm=@(3562,3594)
            Update-FanPanel $trialMock
            if(!$pairChart.Locked -or $apply.Enabled -or !$pairStart.Enabled){throw 'curve controls'}
            if($env:YMCC_TEST_RUNNING){Export-FanPreview $env:YMCC_TEST_RUNNING}
        }
        $single=@{state='ready';rev=9;layout='test1';roles=@('unknown');rpm=@(0);boost=@(0);maxRpm=@($null);canBoost=$true}
        Update-FanPanel $single
        if($consoleState.entries.Count -or $rows[0].rpm.Text -ne '0 RPM' -or $rows[0].ratio.Text -ne '—'){throw 'single-channel scope'}
        Update-FanLevel 0 72
        if($consoleState.draft[0] -ne 72){throw 'single channel edit'}
        $key=[Windows.Forms.KeyEventArgs]::new([Windows.Forms.Keys]::Right)
        $flags=[Reflection.BindingFlags]'NonPublic,Instance'
        $rows[0].slider.GetType().GetMethod('OnKeyDown',$flags).Invoke($rows[0].slider,@($key))
        if($consoleState.draft[0] -ne 73 -or !$key.Handled){throw 'keyboard did not update fan draft'}
        $e=[Windows.Forms.MouseEventArgs]::new('Left',1,12,16,0)
        $rows[0].slider.GetType().GetMethod('OnMouseDown',$flags).Invoke($rows[0].slider,@($e))
        $rows[0].slider.Capture=$false
        if($consoleState.draft[0] -ne 0){throw 'pointer did not update fan draft'}
        if($gate.thermal){throw 'unexpected worker'}
        'PASS standalone UI, independent, grouped and all fans, local preset, single-channel isolation, no elevation or network'
    }elseif($SharedHub){
        $form.Add_FormClosing({
            param($sender,$evt)
            if($evt.CloseReason -ne 'UserClosing'){return}
            $evt.Cancel=$true
            $timer.Stop()
            if($power.meter){$power.meter.Dispose();$power.meter=$null}
            $power.cpu=$power.gpu=[double]::NaN
            $power.request=$null;$curveDesk.ResetHistory()
            $curveUI.isOpen=$false;$curveDesk.Visible=$false
            Close-FanPanelSession
            $form.Hide()
        })
        $script:embeddedReady=$true
    }else{
        $timer.Start()
        [void]$form.ShowDialog()
    }
}finally{
    if(!$embeddedReady){
        $gate.closing=$true
        $timer.Stop();$timer.Dispose()
        Stop-ThermalBridge
        $form.Dispose()
    }
}
