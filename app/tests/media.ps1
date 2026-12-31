# In-memory signal and image fixtures only. No capture, hardware or audio devices.
$ErrorActionPreference='Stop'
$root=Split-Path $PSScriptRoot
Add-Type -Path "$root\MediaSurface.cs"
Add-Type -Path "$root\PlaybackMeter.cs"
Add-Type -Path "$root\Cinema.cs" -ReferencedAssemblies System.Drawing
$errors=$null
$ast=[Management.Automation.Language.Parser]::ParseFile("$root\AlienFX-Studio.ps1",[ref]$null,[ref]$errors)
if($errors.Count){throw $errors[0]}
$names='Close-DellStream Step-DellStream Close-MusicProcess Stop-NumberedMusicWrites Get-MusicKeyboardPath New-GameKeyReports New-RainbowReport Test-RainbowKeyboardReports Read-MusicDevices Close-MusicScan Test-MusicSample Update-MediaMetrics Step-MusicBody Stop-MusicBody Stop-LinkedWrites Test-HardwareStatusText Complete-LinkedWrite New-MediaLinks Get-Prop Get-MusicLevel Set-MediaBody Get-LinkedColors Send-LinkedAccessories Get-Aw510Keys Get-AccessoryTargets Get-HardwareDeviceList ConvertTo-Rgb New-MediaGrid Set-SpectrumFrame Set-CinemaFrame Set-FrameLight Set-FrameZone Scale-Rgb ConvertTo-Hex Copy-Frame Step-Music' -split ' '
foreach($fn in $ast.FindAll({param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -in $names},$true)){. ([scriptblock]::Create($fn.Extent.Text))}
$zones=(Get-Content "$root\aa16250_zones.json" -Encoding UTF8 -Raw|ConvertFrom-Json).zones
$ZoneLights=@{}
foreach($name in 'rear_bar','fans','touchpad','power','head','keyboard_all'){
    $ZoneLights[$name]=@(foreach($x in $zones.$name.lights){, @([int]($name -eq 'keyboard_all'),[int]$x.id)})
}
$KbdLights=$ZoneLights.keyboard_all
$map=New-MediaGrid
# Different clocks, a bass tone from playback and a high tone from the mic.
$musicFft=[Ymcc.Bands]::new(48000)
$voiceFft=[Ymcc.Bands]::new(44100)
for($j=0;$j -lt 2048;$j++){
    $musicFft.Push(.12*[math]::Sin(2*[math]::PI*$j*70/48000))
    $voiceFft.Push(.08*[math]::Sin(2*[math]::PI*$j*3600/44100))
}
foreach($wave in $false,$true){
    $a=$musicFft.TakeLatest(20,$wave)
    $b=$voiceFft.TakeLatest(20,$wave)
    $mix=[Ymcc.PlaybackMeter]::Combine($a.Clone(),$b)
    if($mix[0] -lt 400 -or $mix[4] -lt 400 -or $mix[0] -ne $a[0] -or $mix[4] -ne $b[4]){throw '双路低音和高音没有同时保留'}
    if($wave -and ($mix[6] -lt 100 -or $mix[17] -lt 100)){throw "纵向频谱遗漏音源 $mix"}
    $same=[Ymcc.PlaybackMeter]::Combine($a.Clone(),$a)
    if("$same" -ne "$a"){throw '回声不应重复增亮'}
}
$quiet=$voiceFft.TakeLatest(450,$true)
$musicOnly=[Ymcc.PlaybackMeter]::Combine($a.Clone(),$quiet)
if("$musicOnly" -ne "$a"){throw '麦克风静音时不应衰减系统播放声'}
'PASS simultaneous 48/44.1 kHz frequency analysis, dual frequency peaks, bleed and silence'
foreach($l in $KbdLights){if(!$map.ContainsKey($l[1])){throw "Missing key $($l[1])"}}
$i=0
foreach($hz in 70,210,510,1400,3600,9000){
    $fft=[Ymcc.Bands]::new(48000)
    for($j=0;$j -lt 2048;$j++){$fft.Push(0.12*[math]::Sin(2*[math]::PI*$j*$hz/48000))}
    $peaks=$fft.Take()
    if($peaks[$i] -lt 400 -or ($peaks|Measure-Object -Maximum).Maximum -ne $peaks[$i]){throw "FFT $hz $peaks"}
    if(($fft.Take()|Measure-Object -Sum).Sum){throw 'Peak did not reset'}
    $i++
}
$PlaybackMeter=[pscustomobject]@{Age=1;Error=$null}
$PlaybackMeter|Add-Member ScriptMethod TakeBands {return [int[]]@(1000,0,0,0,0,0)}
$ModeState=@{spectrum=$true;phaseClock=@{Elapsed=@{TotalSeconds=0}};grid=$map;play=@{first=$true}}
$Frame=@{}
$KbdDev=1
function Send-Frame($f,[switch]$KeyboardOnly,[switch]$AllKeyboard,$GamePlay){
    if(!$KeyboardOnly -or !$AllKeyboard -or $f.Count -ne $KbdLights.Count -or (ConvertTo-Hex $f['1:0']) -ne '#FF0000' -or !$f['1:15'][2]){throw 'Wrong FFT lighting'}
    return @{ExitCode=0}
}
Step-Music
if($ModeInfo.bands.Count -ne 6 -or $ModeInfo.bandColors[0] -ne '#FF0000' -or $ModeInfo.beat -ne 100){throw 'No beat or preview'}
$bmp=[Drawing.Bitmap]::new(120,72)
$g=[Drawing.Graphics]::FromImage($bmp)
try {
    $g.Clear([Drawing.Color]::Black)
    $g.FillRectangle([Drawing.Brushes]::Red,0,12,60,48)
    $g.FillRectangle([Drawing.Brushes]::Blue,60,12,60,48)
    $grid=[Ymcc.Cinema]::Palette($bmp,$null)
    if($grid[0][0] -ne 230 -or $grid[17][2] -ne 230){throw 'Letterbox'}
    $surface=[Ymcc.Surface]::new($grid)
    if($surface.At(.5,.5)[0] -ne 115 -or $surface.At(.5,.5)[2] -ne 115){throw 'No horizontal blend'}
    $packet=[Ymcc.KeyBatch]::Pack(@{'154'='#12AB45'})
    if($packet[0][2] -ne 1 -or $packet[1][5] -ne 154 -or $packet[1][12] -ne 171){throw 'V8 RGB'}
    $f=@{}
    Set-CinemaFrame $f $surface $map
    if($f.Count -ne 133 -or $f['0:0'][0] -ne 230 -or $f['0:26'][2] -ne 230 -or $f['1:43'][0] -ne 230 -or $f['1:135'][2] -ne 230 -or $f['0:30'][2] -ne 230){throw "Position mapping $($f.Count)"}
    $g.Clear([Drawing.Color]::Black)
    $dim=[Ymcc.Cinema]::Palette($bmp,$grid)
    if($dim[0][0] -ge 230 -or $dim[0][0] -le 0){throw 'No smoothing'}
    1..10|ForEach-Object {$dim=[Ymcc.Cinema]::Palette($bmp,$dim)}
    if($dim[0][0]){throw 'Black should fade to zero'}
}finally{$g.Dispose();$bmp.Dispose()}
'PASS 6-band FFT, 92 keys, letterbox, 18 screen cells, 133 lights, scene fades'
function Test-DellStreams {
    function Write-StudioLog {}
    $script:AccessoryColors=@{}
    $links=New-MediaLinks @{links=@{body=$false;aw510k=$false;aw610m=$false;aw620m=$true;aw520h=$true}} $false
    $state=@{links=$links;workers=@{};surface=[Ymcc.Surface]::new([int[][]]((,@(255,0,68))*18))}
    foreach($k in 'aw620m','aw520h'){
        $p=[pscustomobject]@{HasExited=$false;StandardInput=[IO.StringWriter]::new();StandardOutput=[IO.StringReader]::new("OK FF0044`n");ExitCode=0}
        $p|Add-Member ScriptMethod Dispose {}
        $state.workers[$k]=@{sent=0;pipe=@{process=$p;clock=@{ElapsedMilliseconds=100};start=0;next=0;expected='READY';read=[Threading.Tasks.Task]::FromResult('READY')}}
    }
    Send-LinkedAccessories $state
    foreach($k in 'aw620m','aw520h'){
        $w=$state.workers[$k]
        if($w.sent -or $w.pipe.process.StandardInput.ToString().Trim() -cne 'FF0044'){throw "未等确认或颜色错误 $k $($w.problem)"}
    }
    Send-LinkedAccessories $state
    if($script:AccessoryColors.aw620m.Count -ne 3 -or $script:AccessoryColors.aw520h.Count -ne 1 -or $links.progress.aw520h.sent -ne 1){throw '外设校验或分区错误'}
    $state.workers.aw620m.pipe.process.HasExited=$true
    $state.workers.aw620m.pipe.process.ExitCode=11
    Send-LinkedAccessories $state
    if($links.aw620m -or !$links.aw520h -or $links.notice -notmatch '唤醒'){throw "睡眠未隔离 $($links.notice)"}
    $w=$state.workers.aw520h
    $w.pipe.clock.ElapsedMilliseconds=2000
    $w.pipe.read=@{IsCompleted=$false}
    Send-LinkedAccessories $state
    if($links.aw520h -or $w.pipe -or $links.notice -notmatch '响应超时'){throw '超时未关闭'}
    'PASS 620M + 520H one in flight, RGB confirmation, standby isolation and timeout'
}
$plan=New-MediaLinks @{links=@{body=$true;aw510k=$true;aw610m=$true}} $false
if($plan.aw520h -or $plan.aw620m){throw '旧版应用不得启动新外设'}
Test-DellStreams
if(!$plan.body -or !$plan.aw510k -or !$plan.aw610m){throw 'Scope lost'}
if((New-MediaLinks @{} $false).body -or !(New-MediaLinks @{} $true).body){throw 'Legacy defaults'}
$ModeState.links=$plan
$chassis=@{}
Set-MediaBody $chassis $ModeState.surface
if($chassis.Count -ne 41 -or $chassis['0:0'][0] -ne 255){throw 'Chassis'}
$ModeState.links.body=$false
$only=@{}
Set-CinemaFrame $only $surface $map
if($only.Count -ne 92){throw 'Keyboard only'}
$Community=@{}
$AccessoryColors=@{aw510k=@{};aw610m=@{}}
$NativeExternal=@{}
$NativePreview=@{}
$sample="Device #2 - 610M, VID#1121, PID#20160, APIv7, 0 lights`nDevice #3 - 510K, VID#1266, PID#6192, APIv8, 0 lights"
function Read-HardwareStatus { @{Ok=$true;Text=$sample} }
function Write-StudioLog {}
function Start-LinkedWrite($commands){
    $script:sent+=@($commands)
    return @{process=@{HasExited=$true;ExitCode=0};stdout=@{IsCompleted=$true;Result=''};stderr=@{IsCompleted=$true;Result=''}}
}
function Close-LinkedWrite($job){}
$sent=@()
Send-LinkedAccessories $ModeState
if($sent.Count -ne 107 -or $sent -notcontains 'setone=2,0,255,0,255'){throw "External count $($sent.Count) $($plan.notice)"}
$reports=[Ymcc.KeyBatch]::Pack($ModeState.workers.aw510k.job.colors)
if($reports.Count -ne 28 -or $reports[0][2] -ne 106 -or $reports[27][4] -ne 27){throw 'V8 batch'}
$kb=$ModeState.workers.aw510k
$mouse=$ModeState.workers.aw610m
$kb.job.process.HasExited=$false
$kb.job.clock=@{ElapsedMilliseconds=780}
$sent=@()
Send-LinkedAccessories $ModeState
if($mouse.sent -ne 1 -or $kb.sent -or $sent.Count){throw 'Slow writer blocked mouse'}
$kb.job.process.HasExited=$true
Send-LinkedAccessories $ModeState
if(!$plan.aw510k -or !$plan.aw610m -or $kb.sent -ne 1 -or $kb.ms -ne 780){throw "Slow success stopped device $($plan.notice)"}
$kb.next=$mouse.next=[datetime]::MinValue
Send-LinkedAccessories $ModeState
if($sent.Count){throw 'Static frame repeated'}
$sample+="`nDevice #4 - 510K, VID#1266, PID#6192, APIv8, 0 lights"
$ModeState.spectrum=$false
$ModeState.surface=$surface
Send-LinkedAccessories $ModeState
if($plan.aw510k -or $sent.Count -ne 1 -or $sent[0] -notlike 'setone=2,0,*'){throw "Duplicate isolation $($plan.notice)"}
'PASS 780ms delayed keyboard, independent mouse, dedup and duplicate isolation'
$ModeState.spectrum=$true
$ModeState.surface=$null
$Frame=@{}
Set-SpectrumFrame $Frame $ModeState $PlaybackMeter
if(@($Frame.Values|ForEach-Object {ConvertTo-Hex $_}|Sort-Object -Unique).Count -lt 25){throw 'Banding'}
Set-MediaBody $Frame $ModeState.surface
if($Frame.Count -ne 133){throw 'Chassis missing'}
'PASS moving continuous spectrum'
$wave=[Ymcc.RainbowSpectrum]::new()
$quiet=[int[]]::new(6)
$null=$wave.Advance($quiet,0)
$initial=ConvertTo-Hex ($wave.At(0,1))
$null=$wave.Advance($quiet,.1)
if($initial -eq (ConvertTo-Hex ($wave.At(0,1))) -or $wave.Beat){throw 'Silent drift'}
$calm=$wave.At(.45,.5)
$null=$wave.Advance(@(850,120,80,70,0,0),.2)
if($wave.Beat -lt 90 -or ($wave.At(.45,.5))[1] -le $calm[1]){throw 'Missing bass accent'}
$null=$wave.Advance(@(0,0,0,0,0,900),.4)
if($wave.Beat -ge 50 -or $wave.Bands[5] -le $wave.Bands[0]){throw 'Attack / release'}
$wave=[Ymcc.RainbowSpectrum]::new()
$null=$wave.Advance(@(0,0,210,0,0,0),0)
if(($wave.At(.4,1))[1] -le ($wave.At(.4,0))[1]){throw 'No vertical spectrum'}
$seen=@{}
for($i=1;$i -le 90;$i++){
    $inputBands=[int[]]::new(6)
    $inputBands[$i%6]=720
    $null=$wave.Advance($inputBands,$i*.1)
    $mouse=$wave.Mouse()
    $seen[(ConvertTo-Hex $mouse)]=$true
    $right=$wave.At(1,1)
    for($j=0;$j -lt 3;$j++){
        if([math]::Abs($mouse[$j]/($mouse|Measure-Object -Maximum).Maximum-$right[$j]/($right|Measure-Object -Maximum).Maximum) -gt .009){throw 'Mouse hue jumped'}
    }
    foreach($x in 0,.045,.22,.38,.52,.67,.89,1){
        $c=$wave.At($x,($i%6)/5.0)
        $range=$c|Measure-Object -Minimum -Maximum
        if($range.Minimum -ne 0 -or $range.Maximum -gt 255 -or $range.Maximum -lt 160){throw "Unsaturated wave $c"}
    }
}
if($seen.Count -lt 60){throw 'Mouse phase stuck'}
'PASS silent drift, beat, vertical spectrum, saturated RGB through hue wrap and mouse sync'

# Exercise the same complete frame and limited-rate chassis path as Step-Mode.
function Send-Frame($f,[switch]$KeyboardOnly,[switch]$AllKeyboard,$GamePlay){
    if(!$AllKeyboard -or $f.Count -ne 133){throw 'Missing lamp'}
    $script:Frame=$f
    $script:keysOnly=[bool]$KeyboardOnly
    return @{ExitCode=0}
}
$PlaybackMeter|Add-Member ScriptMethod TakePeak {return 480}
$ModeState.links=@{body=$true;aw510k=$true;aw610m=$true}
$ModeState.phaseClock.Elapsed.TotalSeconds=.2
Step-Music
$rear=$ModeState.bodyLeds['0']
if($keysOnly -or $ModeState.bodyLeds.Count -ne 41 -or $rear -ne (ConvertTo-Hex $Frame['0:0'])){throw 'Chassis preview mismatch'}
$ModeState.nextBody=(Get-Date).AddSeconds(1)
$ModeState.phaseClock.Elapsed.TotalSeconds=.3
Step-Music
if(!$keysOnly -or $ModeState.bodyLeds['0'] -ne $rear){throw 'Chassis throttle'}
$ModeState.spectrum=$false
$ModeState.rgb=@(28,80,255)
$ModeState.level=0.0
$ModeState.band=-1
Step-Music
if($keysOnly -or $ModeState.bodyLeds['0'] -ne (ConvertTo-Hex $Frame['1:43']) -or (ConvertTo-Hex ($ModeState.surface.Mouse())) -ne $ModeState.bodyLeds['0']){throw 'Single color sync'}
'PASS chassis throttle and linked single-color fallback'

$fft=[Ymcc.Bands]::new(48000)
for($j=0;$j -lt 2048;$j++){$fft.Push(0.12*[math]::Sin(2*[math]::PI*$j*70/48000))}
$low=$fft.TakeLatest(50)[0]
if($low -le 0 -or $fft.TakeLatest(90)[0] -ne $low -or $fft.TakeLatest(170)[0]){throw 'Gap between FFT windows'}
for($j=0;$j -lt 2048;$j++){$fft.Push(0.0)}
if($fft.TakeLatest(185)[0]){throw 'Silence ignored'}
'PASS interpolation between FFT windows, real silence and stale sample timeout'

# Fixed-frequency columns share the same FFT and stay linear even where
# the six-band logarithmic display clips. Verify hold and stale expiry.
$fft=[Ymcc.Bands]::new(48000)
foreach($a in .4,.8){
    for($i=0;$i -lt 2048;$i++){$fft.Push($a*[math]::Sin(2*[math]::PI*$i/32))}
    $snap=$fft.TakeLatest([long]($a*200),$true)
    if($snap.Length -ne 22 -or $snap[3] -ne 1000 -or [math]::Abs($snap[14]-7071*$a) -gt 6){throw "Column RMS $snap"}
}
if($fft.TakeLatest(198,$true)[14] -ne $snap[14] -or $fft.TakeLatest(300,$true)[14]){throw 'FFT hold timeout'}
for($i=0;$i -lt 2048;$i++){$fft.Push(0)}
if(($fft.TakeLatest(302,$true)|Measure-Object -Sum).Sum){throw 'Missing silence'}
'PASS linear column energy, clipped legacy bands, stale timeout and silence'

function Light-Max($rgb){return ($rgb|Measure-Object -Maximum).Maximum}
$none=[int[]]::new(22)
$quiet=[Ymcc.RainbowSpectrum]::new($true)
$trace=[Ymcc.RainbowSpectrum]::new($true)
$null=$trace.Advance($none,0)
$null=$quiet.Advance($none,0)
if(($trace.Heights|Measure-Object -Sum).Sum -or (ConvertTo-Hex ($trace.At(.4,0))) -ne (ConvertTo-Hex ($trace.At(.4,1)))){throw 'Fake spectrum during silence'}
$r0=$trace.Colors[0]
foreach($col in 0..15){
    $trace=[Ymcc.RainbowSpectrum]::new($true)
    $single=[int[]]::new(22)
    $single[6+$col]=1300
    $null=$trace.Advance($single,0)
    $x=$col/15.0
    $maxKey=Light-Max ($trace.At($x,0))
    if($maxKey -lt 250){throw "Column $col cannot reach top row"}
    $null=$trace.Advance($none,.085)
    $prior=0
    foreach($row in 0..5){
        $v=Light-Max ($trace.At($x,$row/5.0))
        if($v -lt $prior){throw "Inverted bar $col"}
        $prior=$v
    }
    if((Light-Max ($trace.At($x,0))) -gt 35 -or $prior -lt 200){throw "Insufficient range $col"}
    foreach($other in 0..15){
        if($other -ne $col -and (Light-Max ($trace.At($other/15.0,.8))) -gt 35){throw "Peak moved laterally $col to $other"}
    }
    $null=$trace.Advance($none,.6)
    if(($trace.Heights|Measure-Object -Sum).Sum){throw 'Stale height after stall'}
}
'PASS 16 anchored columns, full six-row attacks, bottom-up release, no lateral trail'

$trace=[Ymcc.RainbowSpectrum]::new($true)
$null=$trace.Advance($none,0)
foreach($i in 1..30){
    $inputBands=[int[]]::new(22)
    if($i%2){$inputBands[0]=1000;$inputBands[6]=1800}else{$inputBands[5]=1000;$inputBands[21]=1800}
    $null=$trace.Advance($inputBands,$i*.05)
    $null=$quiet.Advance($none,$i*.05)
    if(($trace.Colors -join ',') -ne ($quiet.Colors -join ',')){throw 'Beat shifted rainbow phase'}
    if($trace.Heights[12] -ne 0){throw 'Unrelated frequency moved'}
}
if($trace.Colors[0] -eq $r0){throw 'Rainbow stopped'}
$trace=[Ymcc.RainbowSpectrum]::new($true)
$amps=@(.36,.18,.08,.06,.04,.03,.07,.15,.10,.06,.05,.02)
$fft=[Ymcc.Bands]::new(48000)
$tops=$drops=0
foreach($i in 0..71){
    $a=$amps[$i%12]
    for($j=0;$j -lt 2048;$j++){$fft.Push($a*[math]::Sin(2*[math]::PI*$j/256))}
    $null=$trace.Advance($fft.TakeLatest([long]($i*42.667),$true),$i*2048.0/48000)
    if($trace.Heights[23] -or $trace.Heights[11]){throw 'Kick drifted to high frequency'}
    if($trace.Heights[3] -ge 95){$tops++}
    if($trace.Heights[3] -lt 20){$drops++}
}
if($tops -lt 6 -or $drops -lt 6){throw "Short stroke $tops tops $drops drops"}
"PASS independent hue clock and repeated fixed-frequency kicks, $tops full peaks and $drops troughs"

$meter=[pscustomobject]@{}
$meter|Add-Member ScriptMethod TakeWave { $v=[int[]]::new(22);$v[0]=900;$v[6]=1200;return $v }
$state=@{waveform=$true;grid=$map;phaseClock=@{Elapsed=@{TotalSeconds=.06}}}
$testFrame=@{}
Set-SpectrumFrame $testFrame $state $meter
Set-MediaBody $testFrame $state.surface
if($ModeInfo.variant -ne 'waveform' -or $ModeInfo.waveform.Count -ne 24 -or $testFrame.Count -ne 133 -or $ModeInfo.waveform[0] -ne 100 -or $ModeInfo.waveform[23] -ne 0){throw 'Spectrum routing'}
if((ConvertTo-Hex $testFrame['0:26']) -ne (ConvertTo-Hex ($state.surface.Strip(1)))){throw 'Strip preview mismatch'}
if($state.surface.External(176) -ne '#FF0000' -or (Light-Max ($state.surface.Mouse())) -lt 250){throw 'AW510K / 610M onset'}
'PASS fixed keyboard spectrum, mouse, chassis and preview'

$AA16250Cli='simulated.exe'
$AA16250ChassisDev=7
$DeviceProfileId='a51'
$DeviceRebinds=0
$script:Sent=@{}
$script:cmdLog=@()
function Register-LightResult($r){$script:lastWrite=$r}
function Start-LinkedWrite($commands){
    $script:cmdLog+=@($commands)
    $process=[pscustomobject]@{HasExited=$false;ExitCode=0;disposed=$false}
    $process|Add-Member ScriptMethod Kill {$this.HasExited=$true}
    $process|Add-Member ScriptMethod Dispose {$this.disposed=$true}
    return @{process=$process;stdout=@{IsCompleted=$true;Result=''};stderr=@{IsCompleted=$true;Result=''}}
}
$st=$ModeState
$st.spectrum=$true
$st.surface=$null
$st.play.strictFrame=$true
$st.nextBody=[datetime]::MinValue
$st.phaseClock.Elapsed.TotalSeconds=1
$before=$st.bodyLeds
Step-Music
if(!$keysOnly -or $cmdLog.Count -ne 41 -or $st.bodyLeds -ne $before -or @($cmdLog|Where-Object {$_ -notlike 'setone=7,*'}).Count){throw 'Incorrect async body frame'}
$st.phaseClock.Elapsed.TotalSeconds=1.05
$pending=$st.bodyWrite
$priorKey=ConvertTo-Hex $Frame['1:43']
Step-Music
if($pending -ne $st.bodyWrite -or $cmdLog.Count -ne 41 -or (ConvertTo-Hex $Frame['1:43']) -eq $priorKey){throw 'Slow chassis blocked keys or queued another job'}
$pending.process.HasExited=$true
$st.nextBody=(Get-Date).AddSeconds(3)
Step-Music
if($st.bodyWrite -or $lastWrite.Count -ne 41 -or $st.bodyLeds -ne $pending.leds -or (ConvertTo-Hex $Frame['0:0']) -ne $pending.leds['0']){throw 'Chassis did not commit'}
$st.phaseClock.Elapsed.TotalSeconds=1.15
$st.nextBody=[datetime]::MinValue
Step-Music
$st.bodyWrite.clock=@{ElapsedMilliseconds=5000}
Step-Music
if($st.links.body -or !$st.links.aw510k -or !$st.links.aw610m -or !$st.links.notice -or $st.bodyWrite -or $script:Sent.Count){throw 'Timeout not isolated'}
'PASS slow chassis, latest only, confirmed preview, isolated timeout'

$cmdLog=@()
$st.links.aw510k=$false
$st.workers=@{}
$st.liveScan=$true
$st.timing=@{checks=0;late=0;maxScanMs=0}
$st.phaseClock.ElapsedMilliseconds=1000
$DeviceCheckIntervalMs=1000
$DeviceCheckClock=@{ElapsedMilliseconds=90}
$DeviceReadOk=$true
$header="2 low-level devices found`nDevice #1 - Keyboard, VID#3426, PID#11196, APIv5, 0 lights`nDevice #6 - 610M, VID#1121, PID#20160, APIv7, 0 lights"
foreach($n in 1..4){
    if(Read-MusicDevices $st){throw 'Unfinished query returned a target'}
    Send-LinkedAccessories $st
}
$probe=$st.scanJob
if($cmdLog.Count -ne 1 -or $cmdLog[0] -ne 'status'){throw 'Overlapping probes'}
$probe.process.HasExited=$true
$probe.stdout.Result=$header
$probe.clock=@{ElapsedMilliseconds=250}
if((Read-MusicDevices $st) -or $st.scanJob -or $st.deviceSample -or !$probe.process.disposed){throw 'Stale status accepted'}
$null=Read-MusicDevices $st
$probe=$st.scanJob
$probe.process.HasExited=$true
$probe.clock=@{ElapsedMilliseconds=40}
$probe.stdout.Result=$header
$st.deviceSample=Read-MusicDevices $st
$st.deviceSample.rebinds=$DeviceRebinds
Send-LinkedAccessories $st
if($cmdLog.Count -ne 3 -or $cmdLog[2] -notlike 'setone=6,0,*'){throw "Mouse write $cmdLog $($st.links.notice)"}
$st.workers=@{}
Send-LinkedAccessories $st
if($cmdLog.Count -ne 3){throw 'Mouse used same check twice'}
$st.phaseClock.ElapsedMilliseconds=1200
$null=Read-MusicDevices $st
$probe=$st.scanJob
$probe.process.HasExited=$true
$probe.clock=@{ElapsedMilliseconds=40}
$probe.stdout.Result=$header.Replace('2 low-level','3 low-level')+"`nDevice #5 - 610M, VID#1121, PID#20160"
$st.deviceSample=Read-MusicDevices $st
$st.deviceSample.rebinds=$DeviceRebinds
Send-LinkedAccessories $st
if($cmdLog.Count -ne 4 -or $st.links.aw610m){throw 'Duplicate mouse received light'}
$st.deviceSample.clock.ElapsedMilliseconds=230
$st.nextBody=[datetime]::MinValue
Step-MusicBody $st
if($cmdLog.Count -ne 4){throw 'Stale sample reached chassis'}
$st.phaseClock.ElapsedMilliseconds=1600
$null=Read-MusicDevices $st
$pending=$st.scanJob.process
Stop-LinkedWrites $st
if(!$pending.HasExited -or !$pending.disposed -or $st.scanJob){throw 'Scan leaked on switch'}
$st.liveScan=$false
'PASS one shared pending scan, fresh-only mouse/chassis, duplicate mouse and cancellation'
function Update-Gpu {$script:Gpu.util=36;$script:Gpu.name=$smi}
function Update-Sys {$script:Sys.cpu=14}
$smi='simulated'
try{
  foreach($k in 1,2){
    Update-MediaMetrics
    if(!$MetricsWorker.pending.AsyncWaitHandle.WaitOne(3000)){throw 'Telemetry timeout'}
    Update-MediaMetrics
    if($Gpu.util -ne 36 -or $Gpu.name -ne 'simulated' -or $Sys.cpu -ne 14){throw "Metrics missing $($Gpu.error)"}
    $MetricsWorker.at=[datetime]::MinValue
  }
}finally{if($MetricsWorker){$MetricsWorker.shell.Dispose()}}
'PASS non-blocking telemetry refresh'

# Read failures invalidate IDs immediately. Never write with a stale device number.
$bindingFns='Update-DeviceBinding','Send-Frame','Resolve-HardwareProfile','Test-ExternalPeripheral'
foreach($fn in $ast.FindAll({param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -in $bindingFns},$true)){. ([scriptblock]::Create($fn.Extent.Text))}
$script:DeviceCheckClock=@{ElapsedMilliseconds=1001}
$script:DeviceCheckClock|Add-Member ScriptMethod Restart {}
$script:DeviceCheckIntervalMs=1000
$script:Mode='music'
$script:DeviceReadOk=$true
$script:HwProfile=@{}
$script:KbdDev=$script:AA16250KbdDev=1
$script:ChassisDev=$script:AA16250ChassisDev=7
$script:AllLights=$KbdLights
$script:WriteReport=@{}
$st.play.targets=@{}
foreach($key in $KbdLights){$st.play.targets["1:$($key[1])"]=$true}
$st.links.body=$false
$st.links.aw510k=$true
$st.deviceSample=$null
$st.play.first=$false
$script:bindingWrites=0
function Register-WriteOutcome {}
function Invoke-GameLights($items,$play,$clear){
    if(!$script:DeviceReadOk -or $script:KbdDev -ne 3 -or $play.device -or $items.Count -ne 92){throw 'Stale binding'}
    $script:bindingWrites++
    return @{ExitCode=0;Count=$items.Count}
}
function Read-HardwareStatus {return @{Ok=$false;Error='timeout'}}
Step-Music
if(!$st.bindWait -or $script:KbdDev -ne -1 -or $bindingWrites -or $st.workers.Count){throw 'No guard on lookup failure'}
Step-Music
if($bindingWrites){throw 'Wrote during retry'}
function Read-HardwareStatus {return @{Ok=$true;Text='Device #3 - Keyboard, VID#3426, PID#11196, APIv5, 0 lights'}}
Step-Music
if($st.bindWait -or $script:KbdDev -ne 3 -or $bindingWrites -ne 1){throw 'Verified rebind did not recover'}
function Read-HardwareStatus {return @{Ok=$false;Error='timeout'}}
Step-Music
$st.bindWait=@{ElapsedMilliseconds=5001}
$stopped=$false
try{Step-Music}catch{if("$_" -like '*多次读取失败*'){$stopped=$true}else{throw}}
if(!$stopped -or $bindingWrites -ne 1){throw 'Recovery must be bounded'}
'PASS pause, full revalidation, renumbered keyboard and bounded recovery'

# Simulate hundreds of milliseconds in a native status query. No wall-clock
# sleeps or real hardware. A verified direct keyboard frame must still pass.
$cmdLog=@()
$st.liveScan=$true
$st.links.aw510k=$false
$st.play.first=$false
$st.play.device=@{Index=3;Supported=$true;Path='fake'}
$st.bindWait=$null
$st.scanDue=0
$script:DeviceReadOk=$true
$script:AA16250KbdGlobalCleared=$true
$script:KbdDev=$script:AA16250KbdDev=3
$script:DeviceCheckClock.ElapsedMilliseconds=0
$script:bindingWrites=0
function Read-HardwareStatus {throw 'Unexpected synchronous device scan'}
function Invoke-GameLights($items,$play,$clear){
    if(!$script:DeviceReadOk -or !$play.device -or $items.Count -ne 92){throw 'Missing validated HID path'}
    $script:bindingWrites++
    return @{ExitCode=0;Count=92}
}
foreach($i in 1..14){
    $script:DeviceCheckClock.ElapsedMilliseconds=$i*50
    $st.phaseClock.ElapsedMilliseconds=1700+$i*50
    $st.phaseClock.Elapsed.TotalSeconds=$st.phaseClock.ElapsedMilliseconds*.001
    Step-Music
}
if($bindingWrites -ne 14 -or $cmdLog.Count -ne 1 -or !$st.scanJob){throw "Pending check blocked keyboard $bindingWrites/$($cmdLog.Count)"}
$script:DeviceCheckClock.ElapsedMilliseconds=1002
Step-Music
if(!$st.bindWait -or $st.scanJob -or $DeviceReadOk -or $bindingWrites -ne 14){throw 'Unbounded query or expired binding used'}
$script:DeviceCheckClock.ElapsedMilliseconds=150
Step-Music
if(!$st.scanJob -or $bindingWrites -ne 14){throw 'Invalid binding wrote on retry'}
$st.scanJob.process.HasExited=$true
$st.scanJob.stdout.Result='bad status'
Step-Music
if($st.scanJob -or $DeviceReadOk -or $bindingWrites -ne 14){throw 'Corrupted response was accepted'}
Step-Music
$st.scanJob.process.HasExited=$true
$st.scanJob.stdout.Result=$header.Replace('Device #1','Device #4')
function Invoke-GameLights($items,$play,$clear){
    if(!$script:DeviceReadOk -or $script:KbdDev -ne 4 -or $play.device -or $items.Count -ne 92){throw 'Reused old identity'}
    $script:bindingWrites++
    return @{ExitCode=0;Count=92}
}
Step-Music
if($bindingWrites -ne 15 -or $st.bindWait -or !$DeviceReadOk -or $st.deviceSample.rebinds -ne $DeviceRebinds){throw 'Rebinding did not resume'}
'PASS 700 ms slow query without skipped key frames, expiry, malformed status, verified rebind'
# Simulate the real five-second stall. No driver access: the only HID class here is a fixture.
if ('YmccRainbowHid' -as [type]) {throw 'Run in a clean test process'}
Add-Type -TypeDefinition @'
public static class YmccRainbowHid {
    public class Dev {
        public string Path="fixture-a51";
        public int Vid=3426, Pid=11196, Usage=204, FeatureLen=64, OutputLen=0;
    }
    public static int Frames=0;
    public static Dev[] Found=new Dev[]{new Dev()};
    public static System.Threading.Tasks.Task<Dev[]> FindA51Async(){
        return System.Threading.Tasks.Task.FromResult(Found);
    }
    public static bool SendKeyFrame(string path,byte[][] packets){
        if(path!="fixture-a51" || packets.Length!=11 || packets[10][1]!=139) return false;
        Frames++;
        return true;
    }
}
'@
function Get-RainbowTestHid {return $null}
$KbdIds=@($KbdLights|ForEach-Object{[int]$_[1]})
$script:AA16250KbdGlobalCleared=$true
$st.play.device=@{Index=4;Supported=$true;Path='fixture-a51'}
$st.play.started=$true
$st.play.first=$false
$st.guardHid=$true
$st.links.aw610m=$true
$st.links.aw510k=$false
$st.workers=@{}
$st.scanDue=0
$st.deviceSample=$null
$cmdLog=@()
$script:Sent=@{}
$st.bodyWrite=Start-LinkedWrite @()
$st.workers.aw610m=@{job=(Start-LinkedWrite @());next=[datetime]::MinValue}
$prevBody=$st.bodyWrite.process
$prevMouse=$st.workers.aw610m.job.process
function Invoke-GameLights($items,$play,$clear){ throw 'No fallback or numbered writes during HID-only period' }
foreach($i in 1..95){
    $script:DeviceCheckClock.ElapsedMilliseconds=500+$i*50
    $st.phaseClock.ElapsedMilliseconds=3200+$i*50
    $st.phaseClock.Elapsed.TotalSeconds=$st.phaseClock.ElapsedMilliseconds*.001
    if($i -lt 10){$null=Read-MusicDevices $st;continue}
    Step-Music
    Send-LinkedAccessories $st
    if(!$st.hidOnly -or $st.deviceSample -or $st.bindWait){throw "Direct frame not isolated at $i"}
}
if(!$prevBody.disposed -or !$prevMouse.disposed -or !$prevBody.HasExited -or !$prevMouse.HasExited -or !$st.workers.aw610m.resend){throw 'Stale numeric request survived'}
if([YmccRainbowHid]::Frames -ne 86 -or $st.timing.directFrames -ne 86 -or $cmdLog.Count -ne 1 -or $cmdLog[0] -ne 'status'){throw "Direct frame count or unexpected CLI call: $cmdLog"}
$st.scanJob.process.HasExited=$true
$st.scanJob.stdout.Result=$header.Replace('Device #1','Device #4')
# A repeat HID check may extend only the already verified AW510K path.
function Test-DirectExternal {
    function Get-LinkedColors {return @{}}
    $st.links.aw510k=$true
    $script:NativeExternal=@{}
    $dev510=@{Vid=1266;Pid=6192;Usage=1;FeatureLen=65;OutputLen=65;Path='fixture-510'}
    $w=$st.workers.aw510k=@{path='fixture-510';next=[datetime]::MinValue;verifiedUntil=[datetime]::MinValue;hidClock=@{ElapsedMilliseconds=55};hidJob=@{IsCompleted=$true;Result=@($dev510)}}
    Send-LinkedAccessories $st
    if($w.verifiedUntil -lt (Get-Date) -or $w.path -ne 'fixture-510'){throw '510K did not renew'}
    $dev510.Path='other-path'
    $w.hidJob=@{IsCompleted=$true;Result=@($dev510)}
    Send-LinkedAccessories $st
    if($w.path -or $cmdLog.Count -ne 1){throw '510K switched to another path'}
    $st.links.aw510k=$false
}
Test-DirectExternal
$st.scanJob.clock=@{ElapsedMilliseconds=5200}
$st.phaseClock.ElapsedMilliseconds+=50
$late=Read-MusicDevices $st
if(!$late.DirectPath -or $late.Ok -or (Test-MusicSample $st)){throw 'Late result authorised CLI write'}
$null=Read-MusicDevices $st
$st.scanJob.process.HasExited=$true
$st.scanJob.stdout.Result=$header.Replace('Device #1','Device #4')
$fresh=Read-MusicDevices $st
if(!$fresh.Ok -or $st.hidOnly -or $st.links.notice -ne [string]$st.links.bodyNotice){throw "Fresh scan did not restore normal path: $($fresh.Error), $($st.links.notice)"}
foreach($fault in 'absent','duplicate','changed','caps'){
    $a=[YmccRainbowHid+Dev]::new()
    if($fault -eq 'changed'){$a.Path='other'}
    if($fault -eq 'caps'){$a.FeatureLen=65}
    [YmccRainbowHid]::Found=@($a)
    if($fault -eq 'absent'){[YmccRainbowHid]::Found=@()}
    if($fault -eq 'duplicate'){[YmccRainbowHid]::Found=@($a,$a)}
    $st.keyCheck=$null
    $st.checkedPath=$null
    $script:DeviceCheckClock.ElapsedMilliseconds=720
    $null=Read-MusicDevices $st
    $script:DeviceCheckClock.ElapsedMilliseconds=1100
    $bad=Read-MusicDevices $st
    if($bad.Ok -or $bad.DirectPath -or !$bad.Error -or $st.scanJob){throw "Unsafe HID match: $fault"}
}
$script:DeviceCheckClock.ElapsedMilliseconds=6501
if(!(Read-MusicDevices $st).Error){throw 'Missing hard expiry'}
'PASS 5.2 s delayed CLI, 86 verified HID frames, zero numbered commands, recovery and identity rejection'

$st.links.aw510k=$true
$st.hidOnly=$true
$batch=[pscustomobject]@{Done=$false;Ok=$false;cancelCount=0}
$batch|Add-Member ScriptMethod Cancel {$this.cancelCount++}
$w=@{sent=10;failures=0;path='fixture-510';job=@{clock=@{ElapsedMilliseconds=1650};batch=$batch}}
Complete-LinkedWrite $st 'aw510k' $w
Complete-LinkedWrite $st 'aw510k' $w
if($w.compat -or !$w.job -or $batch.cancelCount -ne 1){throw 'AW510K concurrent or blocking fallback'}
$batch.Done=$true
$st.hidOnly=$false
Complete-LinkedWrite $st 'aw510k' $w
if($w.job -or $w.path -or $w.compat -or !$w.resend -or $w.sent -ne 10){throw 'Stale 510K frame accepted'}
$w.job=@{batch=@{Done=$true;Ok=$true};clock=@{ElapsedMilliseconds=70};colors=@{}}
Complete-LinkedWrite $st 'aw510k' $w
if($w.resend -or $w.failures -or $w.problem -or $w.sent -ne 11){throw 'AW510K recovery failed'}
$w.job=@{batch=@{Done=$true;Ok=$false};clock=@{ElapsedMilliseconds=120}}
Complete-LinkedWrite $st 'aw510k' $w
if($w.compat -or !$w.resend -or $w.sent -ne 11){throw 'Previously working batch mode permanently downgraded'}
'PASS AW510K cancellation, no parallel fallback, stale frame discarded, batch recovery'

