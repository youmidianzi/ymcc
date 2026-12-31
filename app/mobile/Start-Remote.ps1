# Desktop companion. Loading this file never opens a LAN port.
param([switch]$CheckOnly,[switch]$CheckStudio,[switch]$Fans,[switch]$ObserveFans)
$ErrorActionPreference='Stop'
Add-Type -AssemblyName System.Windows.Forms,System.Drawing
[Windows.Forms.Application]::EnableVisualStyles()
$base=Split-Path -Parent $PSScriptRoot
function Set-MobileDisplay([string]$mode,[string]$message=''){
    $script:stage=$mode
    $thermalButton.Visible=$false
    $micButton.Visible=$false
    $thermalButton.Width=382
    $trust.Visible=$true
    if($art.Image){$art.Image.Dispose();$art.Image=$null}
    $art.Visible=$false;$scene.Visible=$true
    $network.Enabled=$mode -eq 'idle'
    $accept.Enabled=$true
    $decline.Enabled=$true
    switch($mode){
        'idle' {
            $headline.Text=if($message){$message}else{'手机和电脑连接同一网络'}
            $network.Items.Clear()
            $script:nets=@(Get-MobileNetworks)
            foreach($n in $nets){[void]$network.Items.Add($n.Name)}
            if($nets.Count){$network.SelectedIndex=0}
            $clock.Text='未开启  ·  仅限本地网络'
            $pin.Text='手机扫码，无需安装'
            $url.Text='未开放手机访问'
            $guide.Text=if($nets.Count){"选择可信的家庭网络，点击「生成配对码」。"+[Environment]::NewLine+"此操作才会开启本地接收。"}else{'未找到可用的局域网，请连接 Wi-Fi 或有线网络。'}
            $trust.Text=if(Test-Path -LiteralPath (Join-Path $env:LOCALAPPDATA 'YMCC\mobile-https.json')){'已配置专用域名 · 开启时将检查证书和局域网地址。'}else{"临时证书可能触发手机的隐私警告。"+[Environment]::NewLine+'无法核对证书时请停止连接。仅在可信局域网使用。'}
            $accept.Text=if($nets.Count){'生成配对码'}else{'刷新网络'}
            $decline.Text='关闭'
            $timer.Interval=750
        }
        'pair' {
            $clock.Text='等待手机连接'
            $pairAddress=Get-MobilePairAddress $gate
            $art.Image=New-PairCode $pairAddress
            $scene.Visible=$false;$art.Visible=$true
            $pin.Text=$gate.code.Insert(4,'  ')
            $url.Text=$gate.url
            $headline.Text=if($pairAddress.Contains('#')){'用手机相机扫码'}else{'扫码后输入下方配对码'}
            $guide.Text=if($gate.managed){"已验证电脑端证书，请核对域名。"+[Environment]::NewLine+'手机仍提示不受信任时，请停止配对。'}else{"临时 HTTPS 证书 · 请核对地址和下方指纹。"+[Environment]::NewLine+'无法核对时停止配对，请勿关闭浏览器安全检查。'}
            $trust.Text='SHA-256'+[Environment]::NewLine+$gate.thumb.Substring(0,32)+[Environment]::NewLine+$gate.thumb.Substring(32)
            $accept.Text='等待扫码';$decline.Text='停止配对'
            $accept.Enabled=$false
            $timer.Interval=45
        }
        'confirm' {
            $headline.Text='确认是你的手机'
            $clock.Text='等待你确认';$pin.Text='核对码   '+$gate.pending.check
            $url.Text=$gate.pending.peer
            $guide.Text='请核对两端四位数字，仅允许你自己的手机连接。'
            $trust.Text=if($limited){'此手机仅可查看设备读数。'}else{'此手机可以查看读数、调色和启停影音联动。'}
            if($m16){$trust.Text='允许查看本机读数和操作匹配的键盘灯光。调节风扇和 G 模式需要另行授权。'}
            $accept.Text='允许连接';$decline.Text='拒绝'
            $form.WindowState='Normal';$form.Activate()
        }
        'connected' {
            $headline.Text='手机已连接'
            $clock.Text='15 分钟无访问自动断开';$pin.Text=if($a15){'只读监测'}else{'允许监测和灯光操作'}
            $url.Text=$gate.peer
            $guide.Text='可以最小化此窗口。关闭窗口即断开手机。'
            $trust.Visible=$false
            $thermalButton.Visible=$true;$thermalButton.Enabled=$true
            $thermalButton.Text='允许这部手机调节散热与性能'
            $guide.Text='默认仅监测和灯光。按需授权性能控制，可随时撤销。'
            if($m16){$guide.Text='m16 R1 内测 · 接通电源，切回原厂平衡档。授权后按固件实际能力显示调节项。'}
            if($limited){
                $thermalButton.Visible=$a15;$thermalButton.Enabled=$a15
                $pin.Text='只读监测'
                $guide.Text=if($a15){'请先在电脑「风扇控制」验证 G 或双风扇，再单独授权手机。'}else{'本机仅开放监测。关闭此窗口即可断开手机。'}
            }
            $accept.Text='最小化';$decline.Text='断开连接'
        }
    }
    $scene.Invalidate()
}
function Add-MobileControl($type,$x,$y,$w,$h,$text,$size,$color,$bold=$false){
    $item=New-Object ('System.Windows.Forms.'+$type)
    $item.SetBounds($x,$y,$w,$h)
    $item.ForeColor=$color;$item.Text=$text
    $style=if($bold){[Drawing.FontStyle]::Bold}else{[Drawing.FontStyle]::Regular}
    $item.Font=[Drawing.Font]::new('Microsoft YaHei UI',$size,$style,[Drawing.GraphicsUnit]::Pixel)
    if($type -eq 'Label'){$item.TextAlign='MiddleCenter'}
    if($type -eq 'Button'){
        $item.FlatStyle='Flat';$item.FlatAppearance.BorderSize=0;$item.Cursor='Hand'
    }
    $form.Controls.Add($item)
    return $item
}
function Close-MobileConnection([string]$reason){
    Stop-MobileGate
    Set-MobileDisplay idle $reason
}
try{
    . (Join-Path $PSScriptRoot 'Mobile.ps1')
    . (Join-Path $base 'YMCC-Models.ps1')
    . (Join-Path $base 'YMCC-Sensors.ps1') -Library
    . (Join-Path $PSScriptRoot 'DesktopCooling.ps1')
    $script:thermalHub=@{watch=$watch;thermal=$null;panel=$null}
    $pc=if(!$CheckOnly){Get-YmccLocalComputer}
    $platform=if(!$CheckOnly){Resolve-YmccPlatform $pc}
    $script:m16=Test-YmccM16R1 $pc
    $thermalHub.isA51=($platform.code -eq 'AA16250')
    $script:limited=[bool]$platform.limited
    $script:a15=$platform.code -eq 'DA15260'
    $thermalHub.isA15=$script:a15
    . (Join-Path $PSScriptRoot 'PairCode.ps1')
    if(!$CheckOnly -or $CheckStudio){
        try{
            $identity=[IO.File]::ReadAllText((Join-Path $base 'studio.instance')).Trim()
            $ownerId=[int][IO.File]::ReadAllText((Join-Path $base 'studio.pid'))
            $owner=[Diagnostics.Process]::GetProcessById($ownerId)
            New-LocalClient 18752 $ownerId $identity
            Confirm-LocalClient
        }catch{throw '请先启动 YMCC 2.0 测试版，再打开手机遥控。'}
        if(!$CheckOnly){
            $created=$false
            $mutex=[Threading.Mutex]::new($true,('Local\YMCC-Mobile-'+$identity),[ref]$created)
            $showName='Local\YMCC-Mobile-Show-'+$identity
            $fanName='Local\YMCC-Fan-Show-'+$identity
            if($Fans -and $limited -and !$a15){throw '当前机型仅支持监测'}
            if(!$created){
                if($Fans){$showName=$fanName}
                # The .cmd entry can also be used when a connected window is minimized.
                try{$showRequest=[Threading.EventWaitHandle]::OpenExisting($showName)}
                catch{throw '请重开手机遥控窗口以使用新版入口。'}
                [void]$showRequest.Set()
                return
            }
            $showRequest=[Threading.EventWaitHandle]::new($false,'AutoReset',$showName)
            if(!$limited -or $a15){
                # Reuse the session-bound loopback client for the native read-only view.
                $thermalHub.studio=$studio
                $thermalHub.identity=$identity
                $thermalHub.ownerId=$ownerId
                if($ObserveFans -and $Fans){
                    $thermalHub.receiptMap=[IO.MemoryMappedFiles.MemoryMappedFile]::CreateNew("Local\YMCC-FanReceipt-$identity",8192)
                    $thermalHub.receiptView=$thermalHub.receiptMap.CreateViewAccessor(0,8192)
                }
                $fanRequest=[Threading.EventWaitHandle]::new($false,'AutoReset',$fanName)
                try{
                    $thermalHub.map=[IO.MemoryMappedFiles.MemoryMappedFile]::OpenExisting("Local\YMCC-Cooling-Status-$identity")
                    $bytes=if($a15){96}else{64}
                    $thermalHub.telemetry=$thermalHub.map.CreateViewAccessor(0,$bytes)
                }catch{}
            }
        }
    }
    $timer=[Windows.Forms.Timer]::new()
    $form=[Windows.Forms.Form]::new()
    $form.Text='YMCC  ·  手机遥控'
    $form.Icon=[Drawing.Icon]::new((Join-Path $base 'YMCC.ico'),32,32)
    $form.ClientSize=[Drawing.Size]::new(438,646)
    $form.AutoScroll=$true;$form.AutoScrollMinSize=$form.ClientSize
    $form.StartPosition='CenterScreen';$form.FormBorderStyle='FixedSingle';$form.MaximizeBox=$false
    $form.BackColor=[Drawing.Color]::FromArgb(10,20,36)
    $mint=[Drawing.Color]::FromArgb(96,231,208)
    $white=[Drawing.Color]::FromArgb(230,243,255)
    $soft=[Drawing.Color]::FromArgb(152,178,206)
    $panel=[Drawing.Color]::FromArgb(27,49,73)
    $null=Add-MobileControl Label 20 14 398 30 'Y M C C    /    手机遥控' 15 $mint $true
    $headline=Add-MobileControl Label 15 45 408 42 '' 21 $white $true
    $network=Add-MobileControl ComboBox 28 97 382 34 '' 14 $white
    $network.DropDownStyle='DropDownList';$network.FlatStyle='Flat';$network.BackColor=$panel
    $clock=Add-MobileControl Label 20 130 398 30 '' 13 $soft
    $art=Add-MobileControl PictureBox 108 162 222 222 '' 14 $white
    $art.SizeMode='Zoom'
    $scene=Add-MobileControl Panel 108 162 222 222 '' 14 $white
    $scene.Add_Paint({
        param($sender,$evt)
        $g=$evt.Graphics;$g.SmoothingMode='AntiAlias'
        $g.ScaleTransform(($sender.Width/222),($sender.Height/222))
        $line=[Drawing.Pen]::new($mint,3);$dim=[Drawing.Pen]::new($panel,1)
        $ink=[Drawing.SolidBrush]::new($mint);$violet=[Drawing.SolidBrush]::new([Drawing.Color]::FromArgb(142,159,255))
        $shape=[Drawing.Drawing2D.GraphicsPath]::new()
        try{
            for($i=0;$i -lt 3;$i++){$g.DrawEllipse($dim,4+15*$i,4+15*$i,214-30*$i,214-30*$i)}
            $shape.AddArc(69,34,26,26,180,90);$shape.AddArc(127,34,26,26,270,90)
            $shape.AddArc(127,162,26,26,0,90);$shape.AddArc(69,162,26,26,90,90);$shape.CloseFigure()
            $g.FillPath($dim.Brush,$shape);$g.DrawPath($line,$shape)
            $g.DrawLine($line,104,43,118,43);$g.DrawLine($line,99,178,123,178)
            if($stage -eq 'connected'){
                $g.DrawEllipse($line,87,87,48,48)
                $g.DrawLine($line,99,111,108,120);$g.DrawLine($line,108,120,124,102)
            }elseif($stage -eq 'confirm'){
                for($i=0;$i -lt 4;$i++){$g.FillEllipse($ink,83+16*$i,105,8,8)}
            }else{
                $bars=@(10,19,29,20,8,14,24,36,18,8,15,21,12)
                for($i=0;$i -lt $bars.Length;$i++){
                    $brush=if($i -lt 7){$ink}else{$violet}
                    $g.FillRectangle($brush,80+$i*5,103-$bars[$i]/2,3,$bars[$i])
                }
                $g.FillRectangle($violet,82,143,27,4);$g.FillRectangle($ink,113,143,27,4)
            }
        } finally {foreach($part in $shape,$line,$dim,$ink,$violet){$part.Dispose()}}
    })
    $pin=Add-MobileControl Label 18 386 402 34 '' 22 $white $true
    $url=Add-MobileControl Label 20 422 398 28 '' 13 $mint
    $guide=Add-MobileControl Label 28 450 382 58 '' 13 $soft
    $trust=Add-MobileControl Label 24 509 390 61 '' 11 $soft
    $thermalButton=Add-MobileControl Button 28 515 382 44 '' 14 $mint $true
    $thermalButton.BackColor=$panel;$thermalButton.Visible=$false
    $micButton=Add-MobileControl Button 262 515 148 44 '授权麦克风联动' 13 $mint $true
    $micButton.BackColor=$panel;$micButton.Visible=$false
    $micButton.Add_Click({
        if($limited -or $stage -ne 'connected' -or !$gate.token -or $gate.closing -or !$gate.micAvailable){return}
        if($gate.micAllowed){
            $gate.micAllowed=$false
            Close-MobileMic
            return
        }
        $note='允许本次配对的手机开关电脑内置麦克风联动？授权后仍需在手机上点开。声音只在电脑上用于灯光，不录音或传到手机。可随时在这里撤销。'
        if([Windows.Forms.MessageBox]::Show($form,$note,'YMCC · 麦克风联动','YesNo','Question','Button2') -eq 'Yes' -and $gate -and $gate.token -and !$gate.closing -and $gate.micAvailable){
            $gate.micAllowed=$true
        }
    })
    $thermalButton.Add_Click({
        if(($limited -and !$a15) -or $stage -ne 'connected' -or !$gate.token -or $gate.closing){return}
        if($a15 -and !$gate.thermal -and !(Test-YmccA15Session $thermalHub.thermal)){
            Show-YmccFanWindow
            $guide.Text='电脑验收通过后，请再点此处授权。'
            return
        }
        if($gate.thermal){
            Write-MobileEvent 'thermal-revoked'
            Stop-ThermalBridge
            $pin.Text=if($a15){'只读监测'}else{'允许监测和灯光操作'}
            $guide.Text='手机调节权限已撤销。手机设置的手动增强将尝试恢复自动。'
            $thermalButton.Text='允许这部手机调节散热与性能'
            return
        }
        $text='仅允许本次连接的手机调节原厂档位、G 模式、风扇增强和 CPU 温控点。与电脑共用控制，档位与温控点在断开后保留。手机停止刷新后，按实测转速验证的增强约 5 秒、普通手动增强约 20 秒后尝试恢复自动。请避免与 AWCC 同时调节。是否继续？'
        if($a15){$text='仅允许这部手机使用本次在电脑验证通过的 G 散热档和双风扇增强。G 档在断开后保留，手机手动增强在断开后尝试恢复自动。是否授权？'}
        if($m16){$text="m16 R1 内测 · 尚未完成此机型实机验证。请接电、关闭游戏、在 AWCC 切回平衡。授权后由手机单独确认切换 G 模式或调节风扇。断开时会尝试恢复手动风扇，G 模式需要主动关闭。`n`n如恢复未确认，请在 AWCC 切回平衡并核对实际转速。是否授权？"}
        if([Windows.Forms.MessageBox]::Show($form,$text,'YMCC · 授权性能控制','YesNo','Question','Button2') -ne 'Yes'){return}
        if($stage -ne 'connected' -or !$gate.token -or $gate.closing){return}
        try{
            if($a15 -and !(Test-YmccA15Session $thermalHub.thermal)){throw 'session'}
            Start-ThermalBridge
            $gate.a15Access=$a15
            Write-MobileEvent 'thermal-granted'
            $pin.Text='已授权本次性能控制'
            $thermalButton.Text='撤销性能控制'
            $guide.Text=if($a15){'仅开放本次验证通过的功能。关闭 G 或恢复自动可回到平衡档。'}else{'手机停止刷新后，实测验证的增强约 5 秒、普通增强约 20 秒后尝试恢复自动。档位与温控点保留。'}
            if($m16){$guide.Text='仅显示固件支持的项目。结束前先恢复自动、关闭 G 模式并核对转速，再断开手机。'}
        }catch{
            $guide.Text=if($a15){'请在电脑完成验证，再授权手机。'}else{'授权未完成。仍可使用监测和灯光。'}
        }
    })
    $accept=Add-MobileControl Button 28 580 235 42 '' 14 $form.BackColor $true
    $accept.BackColor=$mint
    $decline=Add-MobileControl Button 275 580 135 42 '' 14 $white $true
    $decline.BackColor=$panel
    $form.Add_Load({
        $area=[Windows.Forms.Screen]::FromControl($form).WorkingArea
        if($form.Height -gt $area.Height){$form.Width+=[Windows.Forms.SystemInformation]::VerticalScrollBarWidth;$form.Height=$area.Height;$form.Top=$area.Top}
    })
    $accept.Add_Click({
        try{
            switch($stage){
                'idle' {
                    if($network.SelectedIndex -lt 0){Set-MobileDisplay idle;return}
                    $accept.Enabled=$false
                    New-MobileGate $nets[$network.SelectedIndex] 18753
                    Set-MobileDisplay pair
                }
                'confirm' {
                    Confirm-MobilePair $true
                    if($gate.token){Set-MobileDisplay connected}else{Close-MobileConnection '配对已过期'}
                }
                'connected' {$form.WindowState='Minimized'}
            }
        }catch{
            if($_.Exception.Message -like 'YMCC TLS:*'){Close-MobileConnection '请检查域名解析和证书配置'}
            else{Close-MobileConnection '开启失败，请检查网络和端口'}
        }
    })
    $decline.Add_Click({
        if(!$gate){$form.Close();return}
        Close-MobileConnection '已停止手机遥控'
    })
    $script:lastOwnerCheck=-1000
    $timer.Add_Tick({
        try{
            if($fanRequest -and $fanRequest.WaitOne(0)){
                try{Show-YmccFanWindow}catch{[void][Windows.Forms.MessageBox]::Show('请检查风扇控制文件或重启 YMCC。','YMCC · 风扇控制')}
            }
            if($showRequest -and $showRequest.WaitOne(0)){
                if(!$form.Visible){$form.Show()}
                if($form.WindowState -eq 'Minimized'){$form.WindowState='Normal'}
                Place-YmccFanWindows
                $form.BringToFront()
                $form.Activate()
            }
            if($watch.ElapsedMilliseconds-$lastOwnerCheck -ge 750){
                $script:lastOwnerCheck=$watch.ElapsedMilliseconds
                if($owner.HasExited -or (!$form.Visible -and !$thermalHub.window.Visible)){$context.ExitThread();return}
                try{Publish-YmccDesktopCooling $thermalHub}catch{if($thermalHub.telemetry){$thermalHub.telemetry.Write(8,[long]0)}}
                if($gate.thermal -and $stage -eq 'connected'){
                    try{$info=(Read-BridgeReply $gate.thermal).info}
                    catch{$info=$null;Write-MobileEvent 'telemetry-unavailable'}
                    if($info.state -eq 'ready'){
                        $label=@{0='自定义';150='安静';151='平衡';152='平衡性能';153='高性能';160='平衡';161='平衡性能';162='凉爽';163='安静';164='性能';165='低功耗';171='G 模式'}
                        $name=if($null -ne $info.mode){$label[[int]$info.mode]}
                        if(!$name){$name='档位待测'}
                        $rpm=@($info.rpm|ForEach-Object {if($null -ne $_){[string]$_}else{'—'}})
                        $guide.Text='固件回读 · '+$name+[Environment]::NewLine+($rpm -join ' / ')+' RPM'
                    }else{$guide.Text='正在等待有效的固件回读'}
                }
            }
            if(!$gate){return}
            Step-MobileGate
            if($gate.thermal -and $gate.thermal.proc.HasExited){
                Write-MobileEvent 'worker-ended'
                Stop-ThermalBridge
                $pin.Text=if($a15){'只读监测'}else{'允许监测和灯光操作'}
                $guide.Text='性能控制已停止，请检查电脑散热设置。'
                $thermalButton.Text='重新授权性能控制'
            }
            if(!$gate){Set-MobileDisplay idle '配对或连接已结束';return}
            if($gate.pending -and $stage -ne 'confirm'){Set-MobileDisplay confirm}
            if($stage -eq 'connected' -and $a15 -and !$gate.thermal){
                $thermalButton.Text=if(Test-YmccA15Session $thermalHub.thermal){'允许手机使用已验证的调节项'}else{'打开电脑风扇控制与验证'}
            }
            if($stage -eq 'connected' -and !$limited){
                $micButton.Visible=[bool]$gate.micAvailable
                $thermalButton.Width=if($gate.micAvailable){224}else{382}
                $micButton.Text=if($gate.micKey){'联动中 · 停止并撤销'}elseif($gate.micAllowed){'撤销麦克风授权'}else{'授权麦克风联动'}
                $micButton.ForeColor=if($gate.micKey){$white}else{$mint}
            }
            if($stage -eq 'pair'){$clock.Text='配对码剩余 '+[Math]::Max(0,[Math]::Ceiling(($gate.deadline-$watch.ElapsedMilliseconds)/1000))+' 秒'}
        }catch{Write-MobileEvent 'session-error';Close-MobileConnection '连接已结束，请重新配对'}
    })
    Set-MobileDisplay idle
    if($CheckOnly){
        $raster=[Drawing.Bitmap]::new(438,646)
        try{
            if($form.Controls.Count -lt 12 -or $stage -ne 'idle'){throw 'Incomplete pairing view'}
            $canvas=[Drawing.Graphics]::FromImage($raster)
            try{
                $canvas.Clear($form.BackColor)
                foreach($ctrl in $form.Controls){
                    if($ctrl -eq $art -or $ctrl -eq $thermalButton -or $ctrl -eq $micButton){continue}
                    $b=[Drawing.Bitmap]::new($ctrl.Width,$ctrl.Height)
                    try{
                        $ctrl.DrawToBitmap($b,$ctrl.ClientRectangle)
                        $canvas.DrawImageUnscaled($b,$ctrl.Left,$ctrl.Top)
                    }finally{$b.Dispose()}
                }
            }finally{$canvas.Dispose()}
            if($env:YMCC_TEST_PREVIEW){$raster.Save($env:YMCC_TEST_PREVIEW,[Drawing.Imaging.ImageFormat]::Png)}
        }finally{$raster.Dispose()}
        if($gate){throw 'Unexpected listener'}
        'PASS native desktop window, no listener, available networks: '+$nets.Count
    }else{
        $context=[Windows.Forms.ApplicationContext]::new()
        $form.Add_FormClosing({
            param($sender,$evt)
            if($evt.CloseReason -eq 'UserClosing' -and $thermalHub.window.Visible){
                $evt.Cancel=$true
                $form.Hide()
                Close-MobileConnection ''
            }else{$context.ExitThread()}
        })
        if($Fans){Show-YmccFanWindow}else{$form.Show()}
        $timer.Start()
        [Windows.Forms.Application]::Run($context)
    }
}catch{
    if($CheckOnly){throw}
    [void][Windows.Forms.MessageBox]::Show($_.Exception.Message,'YMCC · 手机遥控')
}finally{
    if($timer){$timer.Stop();$timer.Dispose()}
    if($gate){Stop-MobileGate}
    if($thermalHub){Close-YmccFanHost}
    if($thermalHub.receiptView){$thermalHub.receiptView.Dispose()}
    if($thermalHub.receiptMap){$thermalHub.receiptMap.Dispose()}
    if($context){$context.Dispose()}
    if($fanRequest){$fanRequest.Dispose()}
    if($art.Image){$art.Image.Dispose()}
    if($form){$form.Dispose()}
    if($showRequest){$showRequest.Dispose()}
    if($mutex){$mutex.Dispose()}
    if($studio){$studio.Dispose()}
    if($random){$random.Dispose()}
}
