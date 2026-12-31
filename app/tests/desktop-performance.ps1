# Native UI and original command contract; never open a real control session or UAC.
param([string]$Preview)
$ErrorActionPreference='Stop'
$app=Split-Path $PSScriptRoot
. (Join-Path $app 'mobile\DesktopCooling.ps1')
$thermalHub=@{identity='test';ownerId=101;watch=[Diagnostics.Stopwatch]::StartNew()}
function Start-Process {throw 'unexpected launch'}
try{
    $thermalHub.panel=New-YmccFanModule $thermalHub
    & $thermalHub.panel {
        param($dir)
        function Check($ok,$msg){if(!$ok){throw $msg};"PASS $msg"}
        $CheckOnly=$true
        $s=@{pid=101;instance='test';thermal=@{state='denied';fans=@()};gpu=@{temp=60}}
        Update-DesktopMonitor $s
        Check ($status.Text.Contains('授权读取') -and $readBtn.Enabled -and !$gate.thermal) 'explicit reader choice'
        if($dir){Export-FanPreview (Join-Path $dir 'denied.png')}
        $now=[datetime]::UtcNow
        for($j=0;$j -le 30;$j++){
            $data=@(for($i=0;$i -lt 4;$i++){[int](2270+80*$i+90*[math]::Sin($j*.5+$i)+26*[math]::Cos($j*2.2+$i))})
            $s.thermal=@{state='ok';at=$now.AddSeconds(2*($j-30)).Ticks.ToString();fans=$data;cpu=[int](74+6*[math]::Sin($j*.7)+[math]::Cos($j*1.6))}
            $s.gpu.temp=[int](61+2*[math]::Cos($j*.3))
            Update-DesktopMonitor $s
        }
        Update-DesktopMonitor $s
        Check ($trends.Samples -eq 31 -and $trends.MonitorOnly -and $consoleState.grid -and !$apply.Enabled -and !$setFactory.Enabled -and !$gAction.Enabled -and !$setPoint.Enabled) 'read-only charts with repeated sample excluded'
        if($dir){Export-FanPreview (Join-Path $dir 'monitor.png')}
        $s.thermal.shared=$true
        $s.thermal.roles=@('cpu','cpu','gpu','gpu')
        Update-DesktopMonitor $s
        Check ($consoleState.current.monitor -and !$gate.thermal -and $consoleState.grid -and $consoleState.current.roles[2] -eq 'gpu') 'shared readout available without starting control'
        $trends.ToggleSpan()
        Check ($trends.Minutes -eq 5) 'time window'
        $s.instance='other';$blocked=$false
        try{Update-DesktopMonitor $s}catch{$blocked=$true}
        Check $blocked 'wrong session rejected'
        $s.instance='test';$s.thermal.state='denied'
        Update-DesktopMonitor $s
        Check ($trends.Samples -eq 0 -and !$consoleState.grid) 'expired readings cleared'
        $c=@{state='ready';layout='fixture';mode=160;balanced=160;modes=@(160,161,162,163,164)
             baseline=@(0,0,0,0);canBoost=$true;canBalance=$true;canGame=$true;canOffset=$true;offset=5;max=105;cpuLimit=105;range=15
             canProfile=$true;cpu=70;gpu=54;rpm=@(0,2300,2600,2360);boost=@(0,0,0,0);roles=@('cpu','gpu','cpu','gpu')
             maxRpm=@(5000,5000,5000,5000);rev=8}
        Update-FanPanel $c
        Check ($gAction.Enabled -and $gAction.Text -eq '开启 G 模式' -and $factory.Items.Count -eq 5 -and $point.Text -eq '100 °C') 'G and detected profile / CPU point capabilities'
        $factory.SelectedIndex=1;$point.SelectedIndex=7
        Check ($setFactory.Enabled -and $setPoint.Enabled -and !$gate.thermal -and !$consoleState.pending) 'preview is not a write'
        Check ((Get-PerformancePlan $c game 1).value -eq 1 -and (Get-PerformancePlan $c profile 163).value -eq 163 -and (Get-PerformancePlan $c offset 7).message.Contains('98°C')) 'existing commands and target conversion'
        Check (!(Get-PerformancePlan $c game 0) -and !(Get-PerformancePlan $c profile 171) -and !(Get-PerformancePlan $c profile 150) -and !(Get-PerformancePlan $c offset 16) -and !(Get-PerformancePlan $c offset 5)) 'invalid and unchanged commands rejected'
        Update-FanLevel 2 61
        Check ($factory.SelectedIndex -eq 0 -and $trends.AccessibleDescription.Contains('风噪')) 'fan draft replaces profile comparison'
        Check (!(Test-ShowRpmAction $c) -and !$strict.Enabled) 'no RPM action on unverified systems'
        $c=$c.Clone();$c.rpmCheck=@{ready=$true;active=$false};$c.rev++
        $c.roles=@('cpu','cpu','gpu','gpu');$c.rpm=@(2123,2016,2179,2016)
        Update-FanPanel $c
        Check ((Test-ShowRpmAction $c) -and !$apply.Enabled -and !$strict.Enabled) 'compatible desktop, no write without changes'
        $first=$c.Clone();$first.rev=6;$first.mode=161;$first.rpmCheck=@{ready=$false;guard='profile'}
        Update-FanPanel $first
        $link.SelectedIndex=2
        Update-FanLevel 2 100;Update-FanPanel $first
        Check ($apply.Enabled -and $apply.Text.Contains('先切回平衡') -and $strict.Enabled -and $strict.Text.Contains('固件回读')) '161 and strict action are clearly separate'
        if($dir){Export-FanPreview (Join-Path $dir 'rpm-161.png')}
        $cmd=@{action=@{kind='balance'};layout=$first.layout;keepDraft=@($consoleState.draft);receipt=@{result='ok';info=$c}}
        Update-FanPanel $c
        Restore-RpmDraft $cmd $c
        Check (($consoleState.draft -join ',') -eq '100,100,100,100' -and !$consoleState.pending -and $apply.Enabled -and $status.Text.Contains('尚未调节')) 'balance keeps four values for separate user confirmation'
        if($dir){Export-FanPreview (Join-Path $dir 'rpm-160.png')}
        foreach($case in 'failed','stale','layout','other'){
            Update-FanPanel $first;Update-FanPanel $c
            $copy=$cmd.Clone()
            switch($case){
                'failed' {$copy.receipt=@{result='restore';info=$c}}
                'stale' {$copy.receipt=@{result='ok';info=$first}}
                'layout' {$copy.layout='other'}
                'other' {$copy.action=@{kind='game'}}
            }
            Restore-RpmDraft $copy $c
            Check (($consoleState.draft -join ',') -eq '0,0,0,0' -and !$consoleState.pending) "discard stale preview $case"
        }
        $link.SelectedIndex=0
        Update-FanLevel 2 48;Update-FanPanel $c
        Check ($apply.Enabled -and $apply.Text -eq '应用并验证转速' -and !$gate.thermal) 'explicit speed verification preview only'
        if($dir){Export-FanPreview (Join-Path $dir 'rpm.png')}
        $pc=$c.Clone();$pc.manual=$true;$pc.mode=0;$pc.rev++;$pc.canBoost=$pc.canOffset=$pc.canProfile=$pc.canGame=$false
        $pc.rpmCheck=@{active=$true;ready=$false;targets=@(0,0,48,0)}
        Update-FanPanel $pc
        Check (!$apply.Enabled -and $auto.Enabled -and $balance.Enabled -and !$strict.Enabled -and ($consoleState.draft -join ',') -eq '0,0,48,0' -and $pc.boost[2] -eq 0) 'locked targets, both recovery controls available'
        Update-FanPanel $c
        $consoleState.feedback=@{before=@(2123,2016,2179,2016);request='0,0,48,0';started=$watch.ElapsedMilliseconds;reads=@()
            checks=@(@{levels='0,0,0,0';rpm=@(2180,2030,2760,2033)})}
        Update-FanReceipt $c 'fanReadback'
        Check ($feedback.Text.Contains('0,0,48,0') -and $feedback.Text.Contains('0,0,0,0') -and $feedback.Text.Contains('2760') -and $feedback.Text.Contains('2179')) 'differentiate request, zero feedback, and tachometers before recovery'
        if($dir){Export-FanPreview (Join-Path $dir 'receipt.png')}
        $consoleState.feedback.checks=@()
        Update-FanReceipt $c 'fanReadback'
        Check ($feedback.Text.Contains('不完整') -and !$feedback.Text.Contains('回退前')) 'missing pre-recovery samples are not replaced with old or post-recovery RPM'
        $consoleState.feedback=$null
        $c=$c.Clone();$c.mode=171;$c.rev++;$c.canProfile=$false;$c.game=$true;$c.canBoost=$false
        Update-FanPanel $c
        Check ($gAction.Text -eq '关闭 G 模式' -and (Get-PerformancePlan $c game 0) -and !$factory.Enabled -and !$setPoint.Enabled -and !$apply.Enabled) 'updated G mode discards stale preview'
        $c.readOnly=$true
        Check (!(Get-PerformancePlan $c game 0) -and !(Get-PerformancePlan $c offset 3)) 'read-only blocks writes'
        $c.readOnly=$false;$c.trial=@{ready=$true}
        Check (!(Get-PerformancePlan $c game 0) -and !(Get-PerformancePlan $c offset 3)) 'A15 remains on verified controls'
        $twin=@{state='ready';layout='ALIENWARE15DA15260/50.51/cpu.gpu';roles=@('cpu','gpu');rpm=@(2410,2450)
            boost=@(0,0);baseline=@(0,0);balanced=160;mode=160;modes=@(160,161);maxRpm=@(6726,6726)
            cpu=46;gpu=39;stamp=[DateTime]::UtcNow.Ticks;trial=@{ready=$true;fans=$true};canBoost=$true;rev=50}
        Update-FanPanel $twin
        $slider=$rows[0].slider
        Check ($deck.SharedPair -and $slider.Vertical -and $rows[1].slider.Vertical -and $rows[0].slider.Right -lt $rows[1].slider.Left -and $pairChart.Left -ge $apply.Right) 'shared vertical faders and curve fit side by side'
        Check ($slider.LevelAt(0,0) -eq 100 -and $slider.LevelAt(0,$slider.Height) -eq 0 -and [math]::Abs($slider.LevelAt(0,($slider.Height/2))-50) -le 1) 'up means more boost'
        $flags=[Reflection.BindingFlags]'NonPublic,Instance'
        $hit=$pairChart.GetType().GetMethod('Hit',$flags)
        Check ($hit.Invoke($pairChart,@(214,396)) -eq 2 -and $hit.Invoke($pairChart,@(214,476)) -eq -1) 'curve matches its painted position'
        $down=[Windows.Forms.MouseEventArgs]::new('Left',1,41,12,0)
        $slider.GetType().GetMethod('OnMouseDown',$flags).Invoke($slider,@($down))
        $slider.Capture=$false
        Check (($consoleState.draft -join ',') -eq '100,0' -and $trends.Comparable -and $trends.Effect[5] -eq 1 -and $trends.Effect[4] -eq 1 -and !$consoleState.pending) 'one shared fan affects both estimates without writing'
        $twin=$twin.Clone();$twin.rev++;$twin.baseline=$null
        Update-FanPanel $twin
        Update-FanLevel 1 30
        Check (!$trends.Comparable) 'no guessed boost baseline'
        $thermalHub.isA15=$true
        Update-FanPanel @{state='off'}
        Check (!$pairStart.Enabled -and !$apply.Enabled -and !$trends.Comparable -and $deck.Operation -eq '等待连接') 'disconnect clears pair state'
        $thermalHub.isA15=$false
        $c=$c.Clone();$c.trial=$null;$c.rev++;$c.mode=160;$c.game=$false;$c.canBoost=$true;$c.rpmCheck=$null
        Update-FanPanel $c
        Check (!$deck.SharedPair -and $rows[3].slider.Vertical -and $rows[3].slider.Right -lt $trends.Left -and $connect.Right -le 678) 'four-fan dashboard restores its own layout'
        Check (!$gate.thermal -and !$thermalHub.thermal) 'no helper or device commands'
    } $Preview
}finally{Close-YmccFanHost}
