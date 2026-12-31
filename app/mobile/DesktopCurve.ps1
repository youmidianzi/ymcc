# Native AA16250 editor. Saving or loading a curve never sends a command.
. (Join-Path $PSScriptRoot 'A51-Curve.ps1')
$power=@{cpu=[double]::NaN;gpu=[double]::NaN;gpuAt=-10000L;next=0L;fetch=0L}
$curveUI=@{isOpen=$false;signal='';note='';until=0L;intent=$false;confirmation=$false}
$curveEntry=New-FanWidget Button 155 309 204 39 '智能曲线  ·  功耗' 14 $mint $baseColor $true
$curveEntry.Visible=$false
$curveDesk=[Ymcc.Cooling.CurveDesk]::new()
$curveDesk.Visible=$false
$deck.Controls.Add($curveDesk)
function Add-CurveButton($label,$x,$y,$w,$color){
    $b=New-FanWidget Button $x $y $w 38 $label 14 $color $baseColor $true
    $curveDesk.Controls.Add($b)
    return $b
}
$cvBack=Add-CurveButton '‹  散热与性能' 24 26 124 $ice
$cvOffice=Add-CurveButton '办公' 500 26 76 $ice
$cvDefault=Add-CurveButton '均衡' 584 26 76 $ice
$cvGame=Add-CurveButton '游戏' 668 26 76 $ice
$cvMine=Add-CurveButton '我的曲线' 752 26 112 $azure
$cvSave=Add-CurveButton '保存为我的曲线' 872 26 198 $mint
$cvPair=Add-CurveButton '同组编辑' 497 625 185 $azure
$cvAction=Add-CurveButton '仅预览' 701 625 370 $baseColor
$cvAction.Primary=$true
$cvInfo=New-FanWidget Label 723 508 325 82 '' 13 $muted $surface
$curveDesk.Controls.Add($cvInfo)
function Set-CurveNote([string]$text,[int]$seconds=5){
    $curveUI.note=$text
    $curveUI.until=$watch.ElapsedMilliseconds+1000*$seconds
    $cvInfo.Text=$text
}
function Set-DesktopGpuWatts($s){
    $w=$s.gpu.power
    if($s.instance -ceq $thermalHub.identity -and $s.pid -eq $thermalHub.ownerId -and !$s.gpu.error -and
       $w -is [ValueType] -and $w -isnot [bool] -and $w -ge 0 -and $w -le 600){
        $power.gpu=[double]$w;$power.gpuAt=$watch.ElapsedMilliseconds
    }else{$power.gpu=[double]::NaN}
}
function Poll-DeskPower {
    if($CheckOnly -or !$thermalHub.isA51){return}
    $now=$watch.ElapsedMilliseconds
    if($power.request -and $power.request.IsCompleted){
        try{if($now-$power.sent -lt 5000){Set-DesktopGpuWatts ($power.request.GetAwaiter().GetResult()|ConvertFrom-Json)}}catch{}
        $power.request=$null
    }
    if($gate.thermal -and $thermalHub.studio -and !$power.request -and $now -ge $power.fetch){
        $power.fetch=$now+2500;$power.sent=$now
        try{$power.request=$thermalHub.studio.GetStringAsync('status')}catch{}
    }
    if($now -lt $power.next){return}
    $power.next=$now+1100
    if(!$power.meter){$power.meter=[Ymcc.Cooling.PackageMeter]::new()}
    $power.cpu=$power.meter.Watts
    $power.meter.Sample()
    if($now-$power.gpuAt -gt 6500){$power.gpu=[double]::NaN}
    $curveDesk.Energy($now,$power.cpu,$power.gpu)
    if($consoleState.current.state -eq 'ready'){Update-FanGauges $consoleState.current}
}
function Set-CurveDeckSize{
    $screen=[Windows.Forms.Screen]::FromControl($form).WorkingArea
    $height=[math]::Min(681,$screen.Height-70)
    $width=if($height -lt 681){1096+[Windows.Forms.SystemInformation]::VerticalScrollBarWidth}else{1096}
    $deck.Size=[Drawing.Size]::new(1096,681)
    $form.ClientSize=[Drawing.Size]::new([math]::Min($width,$screen.Width-22),$height)
    $curveDesk.BringToFront()
}
function Show-CurveDesk{
    $curveUI.isOpen=$true
    $curveDesk.Visible=$true
    Set-CurveDeckSize
    $form.AutoScrollPosition=[Drawing.Point]::Empty
    Update-CurveDesk
    [void]$cvBack.Focus()
}
function Update-CurveDesk{
    $c=$consoleState.current
    $ready=$c.state -eq 'ready'
    $supported=($c.rpmCheck -or ($thermalHub.isA51 -and $c.monitor))
    $curveEntry.Visible=($ready -and $supported -and $c.rpm.Count -eq 4)
    $live=[bool]$c.rpmCheck.curve
    $curveEntry.Text=if($live){'曲线运行中  ·  查看'}else{'智能曲线  ·  功耗'}
    if(!$curveUI.isOpen){return}
    $busy=[bool]($gate.thermal.pending -or $consoleState.pending -or $curveUI.confirmation)
    $ok=!$busy -and $watch.ElapsedMilliseconds-$gate.lastWrite -ge 1200 -and
        (!$gate.thermal.lastSend -or $watch.ElapsedMilliseconds-$gate.thermal.lastSend -ge 1200)
    $level=@()
    if($live){$level=@($c.rpmCheck.targets)}
    elseif($ready -and $c.cpu -and $c.gpu){$level=@(Get-YmccCurveLevels $curveDesk.Points $c.cpu $c.gpu)}
    $curveDesk.RpmMapped=(($c.roles -join ',') -ceq 'cpu,cpu,gpu,gpu')
    $curveDesk.Observe([int]$c.cpu,[int]$c.gpu,[int[]]@($c.rpm),[int[]]$level,$live,$busy)
    foreach($widget in @($cvOffice,$cvDefault,$cvGame,$cvMine,$cvPair,$cvSave)){$widget.Enabled=!$live -and !$busy}
    $signal='';$btn='仅预览';$info='当前仅预览。请先返回散热面板，检查本机授权和风扇读数。'
    if($busy){
        $btn='正在核对…';$info='请保持面板打开，等待四路转速验证。'
    }elseif($ready -and $c.monitor -and !$gate.thermal){
        $signal='auth';$btn='授权调节';$info='当前只读。授权后将核对风扇分组，仍需单独确认曲线才会开始调节。'
    }elseif($live){
        $signal='stop';$btn='停止曲线并恢复平衡'
        $info="四路增强中  ·  已更新 $($c.rpmCheck.changes) 次。交给原厂前请核对实际转速。"
    }elseif($c.manual){$info='请先返回散热面板结束手动增强。'}
    elseif($ready -and $c.rpmCheck -and $gate.thermal.shared){
        if($c.mode -ne 160 -and $c.canBalance){
            $signal='balance';$btn='先恢复原厂平衡'
            $info='此步仅切回平衡档。请等转速稳定后再启用曲线。'
        }elseif($c.rpmCheck.ready -and $c.canBoost -and $c.mode -eq 160){
            $signal='start';$btn='启用智能曲线'
            $info='预览不会写入。进入手动增强后将按温度自动调节，异常时尝试恢复平衡。'
        }else{$info=Get-RpmHint $c}
    }elseif($ready){$info='当前会话未通过 AA16250 曲线验证条件，保持只读。'}
    if(!$ready -and !$busy -and $status.Text){$info=$status.Text}
    $curveUI.live=$live
    $curveUI.signal=$signal;$cvAction.Text=$btn;$cvAction.Enabled=($ok -and !!$signal)
    if($curveUI.until -gt $watch.ElapsedMilliseconds -and !$busy -and !$live){$info=$curveUI.note}
    $cvInfo.Text=$info
}
function Invoke-CurveAction {
    if(!$curveUI.isOpen -or !$cvAction.Enabled -or $CheckOnly){return}
    $curveUI.until=0
    $curveUI.intent=$true
    try{
        switch($curveUI.signal){
            'auth' {if(!$gate.thermal){$connect.PerformClick()}}
            'balance' {Submit-FanPanel $false -Balanced}
            'start' {Submit-FanPanel $false -CurveDraft $curveDesk.Points}
            'stop' {if($consoleState.current.rpmCheck.curve){Submit-FanPanel $false -Balanced}}
        }
    }finally{$curveUI.intent=$false}
}
function Get-CurveFile {
    Join-Path ([Environment]::GetFolderPath('LocalApplicationData')) 'YMCC\FanModes\AA16250-0XMYXD-2.9.0-curve-v1.json'
}
function Save-CurveFile([string]$file,[int[]]$values){
    if(!(Test-YmccCurve $values)){throw 'points'}
    [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($file))
    $tmp=$file+'.'+[guid]::NewGuid().ToString('N')+'.tmp'
    try{
        [IO.File]::WriteAllText($tmp,(@{version=1;points=$values}|ConvertTo-Json -Compress),[Text.Encoding]::UTF8)
        if([IO.File]::Exists($file)){[IO.File]::Replace($tmp,$file,[NullString]::Value)}else{[IO.File]::Move($tmp,$file)}
    }finally{if([IO.File]::Exists($tmp)){[IO.File]::Delete($tmp)}}
}
function Read-CurveFile([string]$file){
    if(![IO.File]::Exists($file) -or ([IO.FileInfo]$file).Length -gt 2048){throw 'invalid size'}
    $cfg=[IO.File]::ReadAllText($file)|ConvertFrom-Json
    if($cfg.version -ne 1 -or $cfg.points.Count -ne 20){throw 'format'}
    foreach($v in $cfg.points){if($v -isnot [int] -and $v -isnot [long]){throw 'non integer'}}
    if(!(Test-YmccCurve $cfg.points)){throw 'points'}
    return $cfg.points
}
$cvSave.Add_Click({
    if($CheckOnly){return}
    try{Save-CurveFile (Get-CurveFile) $curveDesk.Points;Set-CurveNote '已保存到本机。下次点「我的曲线」载入，不会自动启用。'}
    catch{Set-CurveNote '保存未完成，请检查本机写入权限。'}
})
$cvMine.Add_Click({
    if($CheckOnly){return}
    try{$curveDesk.LoadPoints([int[]]@(Read-CurveFile (Get-CurveFile)),'我的曲线');Set-CurveNote '已载入本机曲线，仍处于预览。'}
    catch{Set-CurveNote '未找到可用曲线。可先调整圆点，再保存到本机。'}
})
$cvBack.Add_Click({
    $curveUI.isOpen=$false;$curveDesk.Visible=$false
    Set-FanLayout $consoleState.current $consoleState.current.rpm.Count
    Update-FanPanel $consoleState.current
    [void]$curveEntry.Focus()
})
$cvPair.Add_Click({
    $curveDesk.Together=!$curveDesk.Together
    $cvPair.Text=if($curveDesk.Together){'同组编辑'}else{'逐路编辑'}
    Set-CurveNote $(if($curveDesk.Together){'同组编辑时，同一组的两路锚点一起调整。'}else{'点击通道编号，即可单独调整该路。'})
})
$cvOffice.Add_Click({$curveDesk.LoadPoints([int[]](@(35,35,40,55,80)*2+@(35,35,40,55,80)*2),'办公');Update-CurveDesk})
$cvDefault.Add_Click({$curveDesk.LoadPoints([int[]](@(35,40,50,67,86)*2+@(35,40,50,67,86)*2),'均衡');Update-CurveDesk})
$cvGame.Add_Click({$curveDesk.LoadPoints([int[]](@(40,51,65,82,100)*2+@(40,50,65,82,100)*2),'游戏');Update-CurveDesk})
$curveDesk.Add_Edited({$curveUI.until=0;Update-CurveDesk})
$curveEntry.Add_Click({Show-CurveDesk})
$cvAction.Add_Click({Invoke-CurveAction})
$form.Add_Disposed({if($power.meter){$power.meter.Dispose()}})
