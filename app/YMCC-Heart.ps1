# AA16250: x/y are measured in key pitches. The last column is the apparent height
# of the cap on a pair of rounded lobes. The numbers have no effect on HID addresses.
$reliefCaps=@(
    @( 3,-4,0,.16),@( 4,-3,0,.73),@( 5,-2,0,.82),
    @( 9, 2,0,.82),@(10, 3,0,.73),@(11, 4,0,.16),
    @(22,-4.5,1,0),@(23,-3.5,1,.59),@(24,-2.5,1,1),@(25,-1.5,1,.85),@(26,-.5,1,.2),
    @(27,.5,1,.2),@(28,1.5,1,.85),@(29,2.5,1,1),@(30,3.5,1,.59),@(31,4.5,1,0),
    @(44,-3,2,.13),@(45,-2,2,.66),@(46,-1,2,.93),@(47,0,2,1),
    @(48,1,2,.93),@(49,2,2,.66),@(50,3,2,.13),
    @(65,-2,3,.10),@(66,-1,3,.66),@(67,0,3,.81),@(68,1,3,.66),@(69,2,3,.10),
    @(87,0,4,.45),@(88,0,4,.45)
)
function New-ReliefFrame([int]$Index) {
    $out=@{}
    $t=$Index/72.0
    foreach($cap in $reliefCaps){
        $id,$x,$y,$z=$cap
        # The centre leads by up to 4 frames. A faster attack and a longer
        # release on the second beat give the eye time to see the shape settle.
        $phase=$t-.054*(1-$z)-.005*[math]::Abs($x)
        $a=$phase-.165
        $b=$phase-.39
        $a=($a-[math]::Round($a))/.074
        $b=$b-[math]::Round($b)
        $b=if($b -lt 0){$b/.078}else{$b/.135}
        $beat=[math]::Min(1.0,([math]::Exp(-$a*$a)+.67*[math]::Exp(-$b*$b)))
        # At rest the perimeter nearly merges with the violet ground.
        $swell=[math]::Pow($beat,1.36-.53*$z)
        $low=8+54*$z*$z
        $high=255-29*[math]::Max(0,($y-1.5)/2.5)-18*[math]::Max(0,($x/4.5))
        if($id -in 87,88){$high=248;$low=33}
        $red=$low+($high-$low)*$swell
        # A narrow moving reflection above each lobe, weaker on the right.
        $dx=($x+1.94+.81*$swell)/1.04
        $dy=($y-1.15+.65*$swell)/.96
        $dx2=($x-1.69-.55*$swell)/.95
        $shine=([math]::Exp(-$dx*$dx-$dy*$dy)+.40*[math]::Exp(-$dx2*$dx2-$dy*$dy))*$swell
        $shadow=[math]::Max(0, .085*$x+.14*($y-1))
        $green=95*$shine
        $blue=14*(1-$z)*(1-$swell)+$red*(.055+.48*$shadow)+83*$shine
        if($id -in 26,27){
            # Keep the cleft just above the violet background, even at the peak.
            $red=8+17*$swell
            $green=0
            $blue=13-5*$swell
        }elseif($x -lt -1 -and $y -lt 2){
            $green=143*$shine
            $blue+=88*$shine
        }elseif($x -gt 0 -and $y -ge 2){
            $shade=[math]::Min(1.0,.20*$x+.45*($y-2))
            $red=8+($red-8)*(1-.36*$shade)
            $blue*=1-.65*$shade
        }
        $out[$id]=@([byte]$red,[byte]$green,[byte]$blue)
    }
    return $out
}

function Test-ReliefLoop($Loop) {
    if($Loop.Count -ne 72){throw 'missing relief frame'}
    $maxStep=0
    $avg=@()
    for($i=0;$i -lt 72;$i++){
        $now=$Loop[$i]
        $prev=$Loop[($i+71)%72]
        $sum=0
        foreach($id in $now.Keys){
            $sum+=$now[$id][0]
            for($c=0;$c -lt 3;$c++){
                $delta=[math]::Abs([int]$now[$id][$c]-[int]$prev[$id][$c])
                $maxStep=[math]::Max([int]$maxStep,[int]$delta)
            }
        }
        $avg+=[int]($sum/30)
        if(($now[87] -join ',') -ne ($now[88] -join ',')){throw 'B and N must pulse together'}
    }
    $peaks=@(1..70|Where-Object {$avg[$_] -gt $avg[$_-1] -and $avg[$_] -ge $avg[$_+1] -and $avg[$_] -gt 100})
    if($peaks.Count -ne 2 -or $avg[$peaks[0]] -lt 190 -or $avg[$peaks[1]] -gt 176 -or $avg[0] -gt 46 -or $maxStep -gt 52){throw "invalid relief envelope: peaks=$peaks step=$maxStep levels=$avg"}
    if($Loop[12][47][0] -lt 245 -or $Loop[12][22][0] -gt 135 -or $Loop[17][22][0] -lt 230 -or
       $Loop[14][24][1] -lt 45 -or $Loop[14][29][1] -ge $Loop[14][24][1]){throw 'missing expansion or highlight'}
    "Relief: mean red $($avg[0]) -> $($avg[$peaks[0]]) / $($avg[$peaks[1]]), max channel step $maxStep. B+N $($Loop[0][87][0]) -> $($Loop[14][87][0])."
}

# Smooth the B/N envelope across five samples before applying the pad spill.
function New-VioletPadFrame($Loop,[int]$Index,[byte[]]$Background) {
    $total=0
    foreach($offset in -2..2){
        $tip=$Loop[($Index+$offset+72)%72][87][0]
        $total+=$tip*(3-[math]::Abs($offset))
    }
    $level=[math]::Max(0.0,[math]::Min(1.0,($total/9.0-33)/215))
    $centre=[byte[]]@((16+28*$level),0,3)
    $frame=[byte[]]::new(30)
    foreach($i in 0..9){
        if($i -in 4,5){$centre.CopyTo($frame,3*$i)}
        else{$Background.CopyTo($frame,3*$i)}
    }
    return ,$frame
}

function New-RubyPadFrame($Loop,[int]$Index) {
    # The shoulder lamps trail the centre by five frames (~164 ms).
    # Average across the pulse tail to keep a soft afterglow on slower hardware.
    $frame=New-VioletPadFrame $Loop $Index @(4,0,11)
    $sum=0
    foreach($lag in 1..9){$sum+=$Loop[($Index+72-$lag)%72][87][0]}
    $spill=[math]::Max(0.0,[math]::Min(1.0,($sum/9.0-33)/215))
    foreach($j in 9,18){
        $frame[$j]=[byte](6+17*$spill)
        $frame[$j+2]=[byte](11-7*$spill)
    }
    return ,$frame
}


# One period, prepared once. No paths, credentials, live frames or configuration in the cache.
function New-HeartPattern {
    $ids=@($KbdIds | Where-Object {$_ -notin 33,54,59,73,82,105,107,110})
    if($ids.Count -ne 84 -or ($ZoneLights.touchpad.Count -ne 10)){throw '灯位表不匹配'}
    $loop=@(0..71 | ForEach-Object {New-ReliefFrame $_})
    $null=Test-ReliefLoop $loop
    $result=@()
    for($i=0;$i -lt 72;$i++){
        $surface=$loop[$i]
        if($surface.Count -ne 30 -or @($surface.Keys | Where-Object {$_ -notin $ids}).Count){throw '爱心键位不匹配'}
        $keys=@{}
        $items=@(foreach($id in $ids){
            $rgb=$surface[[int]$id]
            if(!$rgb){$rgb=@(6,0,16)}
            $keys["1:$id"]=$rgb
            ,@(1,[int]$id,$rgb[0],$rgb[1],$rgb[2])
        })
        $reports=New-GameKeyReports $items
        $p=New-RubyPadFrame $loop $i
        $leds=@{};$pad=@{}
        $groups=@(foreach($set in @((31,32,33,38,39,40),(34,37),(35,36))){
            $offset=3*($set[0]-31)
            $rgb=@($p[$offset],$p[$offset+1],$p[$offset+2])
            foreach($id in $set){
                $pad["0:$id"]=$rgb
                $leds["$id"]=ConvertTo-Hex $rgb
            }
            @{Leds=$set;Rgb=$rgb}
        })
        $group=Get-RainbowChassisReports -RainbowZones @() -Speed '' -Static $groups
        $packets=@($group.Upload.ToArray())+@(,$group.Play)
        Test-RainbowChassisReports $packets (31..40)
        if($pad.Count -ne 10 -or $packets.Count -ne 8 -or $group.Anim){throw '触摸板灯位不匹配'}
        $result+=@{keys=$keys;items=$items;reports=[byte[][]]$reports;pad=$pad;leds=$leds;packets=[byte[][]]$packets}
    }
    return ,$result
}

function New-HeartSession {
    if(!(Test-HeartAvailable) -or (Get-RainbowTestHid)){throw '怦然心动仅支持已识别的 A51 16 寸键盘和触摸板'}
    if($script:RainbowStarted -or $script:DeathRun -or $script:NativePreview.builtin){throw '请先退出原厂灯效或等待游戏提示结束'}
    $resume=$null
    if($script:Mode -eq 'music'){
        $st=$script:ModeState
        if($st.micSession -or $st.waveKeys){
            throw '请先关闭麦克风或快捷键叠加，避免打断当前会话'
        }
        # Snapshot selected devices only. Live workers and microphone permissions never carry over.
        $links=@{}
        foreach($name in 'body','aw510k','aw610m','aw620m','aw520h'){$links[$name]=[bool]$st.links[$name]}
        $resume=@{mode='music';variant=$script:ModeOpts.variant;color=$st.color;links=$links}
    }elseif($script:Mode -ne 'idle'){throw '请先停止正在运行的模式，再启动怦然心动'}
    if(!$script:HeartPattern){$script:HeartPattern=New-HeartPattern}
    $key=Resolve-RainbowKeyboard
    $pad=Resolve-RainbowChassis
    if(!$key.Supported -or !$pad.Supported -or $key.Index -ne $script:KbdDev -or $pad.Index -ne $script:AA16250ChassisDev -or
       $key.Path -notlike '*vid_0d62&pid_2bbc*' -or $pad.Path -notlike '*vid_187c&pid_0551*'){throw '无法确认 A51 键盘与触摸板，未切换灯效'}
    return @{key=$key;pad=$pad;rebinds=$script:DeviceRebinds;resume=$resume;original=(Copy-Frame $script:Frame)
        preset=$script:ActivePreset;clock=[Diagnostics.Stopwatch]::new();packet=0;nextKey=0;nextPad=0;lag=185;started=$false}
}

function Complete-HeartUpload($st) {
    # Close only a pad frame already opened by this session, never start another one.
    if(!$st.packet -or $script:DeviceBindLocked -or $script:DryRun -or $st.rebinds -ne $script:DeviceRebinds -or
       $st.pad.Index -ne $script:AA16250ChassisDev){return}
    $f=$script:HeartPattern[$st.px]
    while($st.packet -lt $f.packets.Length){
        [Threading.Thread]::Sleep(10)
        if(![YmccRainbowHid]::SendOutput($st.pad.Path,$f.packets[$st.packet])){return}
        $st.packet++
    }
    $st.packet=0
    foreach($k in $f.pad.Keys){$script:Frame[$k]=$script:Sent[$k]=$f.pad[$k]}
}

function Step-Heart {
    $st=$script:ModeState
    if($script:DeviceBindLocked -or $script:DryRun -or $script:DeviceRebinds -ne $st.rebinds -or
       $script:KbdDev -ne $st.key.Index -or $script:AA16250ChassisDev -ne $st.pad.Index){throw '设备已变化，请重新确认连接'}
    $clock=$st.clock
    $now=$clock.ElapsedMilliseconds
    if($now -ge $st.nextKey){
        $ix=[int][math]::Floor(($now%2360)*72/2360)
        $f=$script:HeartPattern[$ix]
        if(!$st.started){
            $play=@{device=$st.key;strictFrame=$true}
            $r=Invoke-GameLights $f.items $play $false
            if($r.ExitCode -or !$play.started){throw '键盘初始化失败'}
            $st.started=$true
            $clock.Start()
        }elseif(![YmccRainbowHid]::SendKeyFrame($st.key.Path,$f.reports)){throw '键盘帧未送达'}
        foreach($k in $f.keys.Keys){$script:Frame[$k]=$script:Sent[$k]=$f.keys[$k]}
        $st.nextKey=[math]::Max(($now+23),([math]::Floor($now*72/2360)+1)*2360/72)
        $script:ModeInfo.phase=$ix
    }
    # One ELC packet per due tick, no sleep in the server and no replays of late frames.
    $now=$clock.ElapsedMilliseconds
    if($now -ge $st.nextPad){
        if(!$st.packet){
            $st.uploadAt=$now
            $st.px=[int][math]::Floor((($now+$st.lag)%2360)*72/2360)
        }
        $f=$script:HeartPattern[$st.px]
        if(![YmccRainbowHid]::SendOutput($st.pad.Path,$f.packets[$st.packet])){throw '触摸板帧未送达'}
        $st.packet++
        $st.nextPad=$clock.ElapsedMilliseconds+10
        if($st.packet -eq $f.packets.Length){
            $st.packet=0
            $st.lag=[math]::Min(390.0,.6*$st.lag+.4*($clock.ElapsedMilliseconds-$st.uploadAt))
            $st.nextPad=[math]::Max([long]$st.nextPad,[long]($st.uploadAt+165))
            foreach($k in $f.pad.Keys){$script:Frame[$k]=$script:Sent[$k]=$f.pad[$k]}
            $script:ModeInfo.bodyLeds=$f.leds
        }
    }
}
