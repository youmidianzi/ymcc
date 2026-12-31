# Windows PowerShell 5.1. Uses only the framework installed with Windows.
# Local gateway: one selected private IPv4, one approved phone, one operation at a time.
$ErrorActionPreference='Stop'
Add-Type -AssemblyName System.Net.Http,System.Windows.Forms,System.Drawing
. (Join-Path $PSScriptRoot 'ThermalBridge.ps1')
$script:watch=[Diagnostics.Stopwatch]::StartNew()
$script:random=[Security.Cryptography.RandomNumberGenerator]::Create()
$script:connections=[Collections.ArrayList]::new()
$script:scope=@('body','aw510k','aw610m','aw620m','aw520h')
$script:waveZones=@('keyboard','touchpad','rear','alienhead','fans')
$script:paintZones=@('keyboard_all','head','touchpad','fans','rear_bar')
$script:browser=$null
$script:previousLinks=$null
$script:gate=$null
$script:running=$false
function Get-MobileRandom([int]$bytes){
    $b=New-Object byte[] $bytes
    $script:random.GetBytes($b)
    return [BitConverter]::ToString($b).Replace('-','')
}
function Test-PrivateV4([Net.IPAddress]$ip){
    $a=$ip.GetAddressBytes()
    return $a.Length -eq 4 -and ($a[0] -eq 10 -or ($a[0] -eq 192 -and $a[1] -eq 168) -or ($a[0] -eq 172 -and $a[1] -ge 16 -and $a[1] -le 31))
}
function Get-MobileNetworks {
    foreach($card in [Net.NetworkInformation.NetworkInterface]::GetAllNetworkInterfaces()){
        if($card.OperationalStatus -ne 'Up' -or $card.NetworkInterfaceType -notin 'Ethernet','Wireless80211'){continue}
        $props=$card.GetIPProperties()
        if(!$props.GatewayAddresses.Count){continue}
        foreach($a in $props.UnicastAddresses){
            if(!(Test-PrivateV4 $a.Address) -or $a.IPv4Mask.ToString() -in '0.0.0.0','255.255.255.255'){continue}
            [pscustomobject]@{Name=$card.Name+'  ·  '+$a.Address;IP=$a.Address;Mask=$a.IPv4Mask}
        }
    }
}
function Test-MobilePeer([Net.IPAddress]$ip){
    $a=$ip.GetAddressBytes();$b=$gate.net.IP.GetAddressBytes();$m=$gate.net.Mask.GetAddressBytes()
    if(!(Test-PrivateV4 $ip) -and !([Net.IPAddress]::IsLoopback($gate.net.IP) -and [Net.IPAddress]::IsLoopback($ip))){return $false}
    for($i=0;$i -lt 4;$i++){if(($a[$i] -band $m[$i]) -ne ($b[$i] -band $m[$i])){return $false}}
    return $true
}
function New-LocalClient([int]$port,[int]$ownerId,[string]$instance){
    if($instance -cnotmatch '\A[a-f0-9]{32}\z'){throw '请先启动 YMCC 2.0'}
    $h=[Net.Http.HttpClientHandler]::new()
    $h.UseProxy=$false;$h.AllowAutoRedirect=$false;$h.UseCookies=$false
    $script:studio=[Net.Http.HttpClient]::new($h)
    $studio.BaseAddress=[uri]"http://127.0.0.1:$port/api/"
    $studio.Timeout=[TimeSpan]::FromSeconds(9)
    $studio.MaxResponseContentBufferSize=2097152
    $studio.DefaultRequestHeaders.Add('X-YMCC-Instance',$instance)
    $studio.DefaultRequestHeaders.Add('Origin',"http://127.0.0.1:$port")
    $script:session=$instance
    $script:studioPid=$ownerId
}
function Confirm-LocalClient {
    $r=$studio.GetStringAsync('instance').GetAwaiter().GetResult()|ConvertFrom-Json
    if($r.app -cne 'YMCC' -or $r.role -cne 'control' -or $r.instance -cne $session -or $r.pid -ne $studioPid){throw 'YMCC 会话已更换'}
}
function Get-MobileReading($n,$maximum){
    if($null -ne $n -and $n -is [ValueType] -and $n -ge 0 -and $n -le $maximum){return [int][Math]::Round([double]$n)}
    return $null
}
function Test-MobileM16Keyboard($s){
    # Older Studio builds send {} on other models. Never let it replace their capabilities.
    return (!$s.platform.limited -and $s.device_profile -ceq 'community' -and $s.m16Keyboard.available -is [bool])
}
function Get-MobileSnapshot($s){
    $t=$s.thermal;$rb=$s.rainbow;$m=$s.modeInfo
    if($t.state -ne 'ok'){$t=[pscustomobject]@{state=$t.state;fanSlots=[Math]::Max([int]$t.fanSlots,[int]$t.fans.Count);cpu=$null;fans=@()}}
    $fx='other'
    if($s.mode -eq 'music'){$fx=if($m.variant -in 'waveform','spectrum'){$m.variant}else{'level'}}
    if($s.mode -eq 'ambilight'){$fx='ambilight'}
    if($s.mode -eq 'idle'){$fx=if($rb.active){'rainbow'}else{'idle'}}
    $fans=@()
    $slots=[Math]::Min(8,[Math]::Max([int]$t.fanSlots,[int]$t.fans.Count))
    for($i=0;$i -lt $slots;$i++){
        $v=$null
        if($i -lt $t.fans.Count){$v=Get-MobileReading $t.fans[$i] 20000}
        $fans+=,$v
    }
    $colors=@{}
    foreach($k in $paintZones){
        $colors[$k]=if($s.frame.$k -match '\A#[a-f0-9]{6}\z'){$s.frame.$k}
    }
    # The first key alone cannot identify a dark or a multicolour keyboard.
    $keys=@()
    if($s.frame.keys){$keys=@($s.frame.keys.PSObject.Properties | ForEach-Object {$_.Value})}
    $lit=@($keys | Where-Object {$_ -match '\A#[a-f0-9]{6}\z' -and $_ -ne '#000000'})
    if($lit.Count){$colors.keyboard_all=$lit[0]}
    $dark=($fx -eq 'idle' -and $keys.Count -gt 0 -and !$lit.Count -and $colors.keyboard_all -eq '#000000')
    if($s.has_chassis -and ($colors.head -ne '#000000' -or $colors.fans -ne '#000000' -or
       $colors.rear_bar -ne '#000000' -or $s.frame.power -ne '#000000')){$dark=$false}
    if($s.has_touchpad -and $colors.touchpad -ne '#000000'){$dark=$false}
    $model=[string]$s.pcModel
    $out=@{
        effect=$fx;model=$model.Substring(0,[Math]::Min($model.Length,64));rpm=$fans;colors=$colors
        cpu=(Get-MobileReading $t.cpu 125);gpu=$(if($t.shared -and $null -ne $t.gpu){Get-MobileReading $t.gpu 130}else{Get-MobileReading $s.gpu.temp 130})
        watts=(Get-MobileReading $s.gpu.power 1500);ram=(Get-MobileReading $s.ram 100);load=(Get-MobileReading $s.cpu 100)
        sensor=$(if($t.state -in 'ok','denied','loading','stale','absent','ambiguous','timeout','unsupported'){$t.state}else{'unavailable'})
        media=($s.device_profile -eq 'a51');chassis=[bool]$s.has_chassis;pad=[bool]$s.has_touchpad
        micCapable=(!$s.platform.limited -and $s.device_profile -eq 'a51' -and $s.musicMix -is [bool] -and $s.musicMix)
        bodyLinked=($m.links.body -eq $true);mic=[bool]$m.micActive;linked=@($scope|Where-Object {$_ -ne 'body' -and $m.links.$_ -eq $true})
        speed=$(if($rb.speedChoice -in 'fast','slow'){$rb.speedChoice}else{'medium'})
        wave=@($waveZones|Where-Object {$rb.available.$_ -eq $true})
        activeZones=@($waveZones|Where-Object {$rb.available.$_ -eq $true -and $rb.zones.$_ -eq $true})
        dark=$dark
    }
    if(Test-MobileM16Keyboard $s){
        $k=$s.m16Keyboard
        $out.m16=@{available=$k.available;effect='unknown'}
        $out.media=$false;$out.micCapable=$false;$out.pad=$false;$out.chassis=$false
        $out.wave=@();$out.activeZones=@();$out.colors=@{};$out.effect='idle';$out.dark=$false
        if($out.m16.available -and $k.effect -cin 'solid','wave','breath' -and $k.color -match '\A#[a-fA-F0-9]{6}\z'){
            $out.colors.keyboard_all=$k.color
            $out.m16.effect=$k.effect
            $out.dark=($k.effect -eq 'solid' -and $k.color -eq '#000000')
        }
    }
    if($s.platform.limited){
        if($s.platform.code -eq 'DA15260' -and $t.state -eq 'ok'){
            $out.mode=Get-MobileReading $t.mode 254
            if($out.mode -eq 0 -and !$t.manual){$out.mode=$null}
            if($null -ne $out.mode){$out.game=($out.mode -eq 171)}
            $gpu=Get-MobileReading $t.gpu 125
            if($gpu -gt 0){$out.gpu=$gpu}
            if($t.fanIds.Count -eq $fans.Count -and $t.roles.Count -eq $fans.Count){
                $out.fanIds=@();$out.roles=@()
                for($i=0;$i -lt $fans.Count;$i++){
                    $out.fanIds+=,(Get-MobileReading $t.fanIds[$i] 255)
                    $out.roles+=,$(if($t.roles[$i] -cin 'cpu','gpu','shared'){$t.roles[$i]}else{'unknown'})
                }
            }
        }
        $out.platform=@{code=$s.platform.code;label=$out.model;family=$s.platform.family;limited=$true}
        if($s.platform.match -in 'unknown','conflict','nonMobile','exact'){$out.platform.match=$s.platform.match}
        $out.power=@{}
        foreach($key in 'ac','percent','health','brightness','scheme','boost','epp','discharge'){$out.power[$key]=$s.power.$key}
    }
    return $out
}
function Get-MobileLinkState($s){
    return @($scope |Where-Object {$s.modeInfo.links.$_ -eq $true}) -join ','
}
function Get-MobileLinks($d,$s){
    if($d.devices -isnot [string] -or $d.previous -isnot [string] -or $d.previous -cne (Get-MobileLinkState $s) -or
        !$gate.inventory -or ($watch.ElapsedMilliseconds-$gate.inventory.at) -gt 60000){throw '刷新可用设备'}
    $wanted=@()
    if($d.devices.Length){$wanted=@($d.devices.Split(','))}
    $links=@{}
    foreach($k in $scope){
        $links[$k]=($k -cin $wanted)
        if($links[$k]){
            if($k -eq 'body'){if(!$s.has_chassis){throw '机身不可用'}}
            elseif($k -cnotin $gate.inventory.models -and $s.modeInfo.links.$k -ne $true){throw '外设不可用'}
        }
    }
    $validated=@($scope |Where-Object {$links[$_]}) -join ','
    if($validated -cne $d.devices -or ($d.devices -ceq $d.previous -and $d.action -ceq $d.expected)){throw '联动范围无效'}
    return $links
}
function Get-MobileAction($d,$s){
    if($s.deathActive){throw '游戏特效播放中，请稍后重试'}
    if($s.modeInfo.micActive -and !($d.endMic -is [bool] -and $d.endMic)){throw '请先确认停止麦克风叠加'}
    foreach($key in $d.PSObject.Properties.Name){
        if($key -cnotin 'action','zone','color','speed','endMic','expected','devices','previous','enabled'){throw '请求参数不正确'}
    }
    if($d.action -isnot [string]){throw '请选择灯光操作'}
    if($null -ne $d.expected -and ($d.expected -isnot [string] -or $d.expected -cne (Get-MobileSnapshot $s).effect)){
        throw '当前灯效已变化'
    }
    if(($null -ne $d.devices -or $null -ne $d.previous) -and $d.action -cnotin 'waveform','spectrum','ambilight'){throw '操作无效'}
    if($null -ne $d.enabled -and $d.action -cne 'rainbowZone'){throw '操作无效'}
    if($s.device_profile -eq 'community' -and $null -ne $s.m16Keyboard){
        # No device number, hardware opcode or target list comes from the phone.
        if(!(Test-MobileM16Keyboard $s) -or
           !$s.m16Keyboard.available -or $s.mode -ne 'idle' -or $s.modeInfo.micActive){throw '请刷新键盘状态'}
        if($d.action -ceq 'off'){
            return @{path='accessories';body=@{model='darfon53936';zone='all';color='#000000'}}
        }
        if($d.zone -cne 'keyboard_all' -or $d.zone -isnot [string] -or $d.color -isnot [string] -or
           $d.color -notmatch '\A#[a-f0-9]{6}\z'){throw '仅支持已匹配的内置键盘'}
        if($d.action -ceq 'paint'){
            return @{path='accessories';body=@{model='darfon53936';zone='all';color=$d.color}}
        }
        if($d.action -cin 'breath','wave'){
            return @{path='native-effect';body=@{model='darfon53936';effect=$d.action;color=$d.color}}
        }
        throw '不支持此灯效'
    }
    switch -CaseSensitive ($d.action){
        {$_ -cin 'waveform','spectrum','ambilight'} {
            if($s.device_profile -ne 'a51'){throw '本机暂不支持该联动'}
            $links=$previousLinks
            if($null -ne $d.devices -or $null -ne $d.previous){
                if($d.expected -isnot [string]){throw '缺少状态'}
                $links=Get-MobileLinks $d $s
            }
            if(!$links){
                $links=@{}
                foreach($k in $scope){$links[$k]=($k -eq 'body' -and [bool]$s.has_chassis)}
            }
            $mode='music';$variant=$d.action
            if($variant -eq 'ambilight'){$mode='ambilight';$variant='level'}
            return @{path='mode';body=@{mode=$mode;variant=$variant;links=$links;color='#00E5FF'}}
        }
        'rainbow' {
            $zones=@{}
            foreach($k in $waveZones){if($s.rainbow.available.$k){$zones[$k]=$true}}
            if(!$zones.Count -or $d.speed -isnot [string] -or $d.speed -cnotin 'fast','medium','slow'){throw '请检查彩虹分区和速度'}
            return @{path='rainbow-wave';body=@{zones=$zones;speed=$d.speed}}
        }
        {$_ -cin 'rainbowZone','rainbowSync'} {
            if($d.expected -cne 'rainbow' -or $s.mode -ne 'idle' -or !$s.rainbow.active){throw '当前没有彩虹波动'}
            if($d.action -ceq 'rainbowSync'){
                if(!@($waveZones|Where-Object {$s.rainbow.available.$_ -and $s.rainbow.zones.$_}).Count){throw '没有开启的分区'}
                return @{path='rainbow-wave';body=@{sync=$true}}
            }
            $z=$d.zone
            if($z -isnot [string] -or $z -cnotin $waveZones -or !$s.rainbow.available.$z -or $d.enabled -isnot [bool] -or
                ([bool]$s.rainbow.zones.$z) -eq $d.enabled){throw '分区已变更'}
            return @{path='rainbow-wave';body=@{zones=@{$z=$d.enabled}}}
        }
        {$_ -cin 'rainbowSpeed','stopRainbow'} {
            if($s.mode -ne 'idle' -or !$s.rainbow.active){throw '当前没有彩虹波动'}
            $speedOnly=($d.action -ceq 'rainbowSpeed')
            $zones=@{}
            foreach($k in $waveZones){
                if($s.rainbow.available.$k -and $s.rainbow.zones.$k){$zones[$k]=$speedOnly}
            }
            if(!$zones.Count){throw '没有活动的彩虹分区'}
            $payload=@{zones=$zones}
            if($speedOnly){
                if($d.speed -isnot [string] -or $d.speed -cnotin 'fast','medium','slow'){throw '请检查速度'}
                $payload.speed=$d.speed
            }
            return @{path='rainbow-wave';body=$payload}
        }
        'paint' {
            $z=$d.zone
            if($z -isnot [string] -or $z -cnotin ($paintZones+'all') -or $d.color -isnot [string] -or $d.color -notmatch '\A#[a-f0-9]{6}\z' -or
               ($z -eq 'touchpad' -and !$s.has_touchpad) -or ($z -in 'fans','rear_bar','head' -and !$s.has_chassis)){throw '分区或颜色不可用'}
            return @{path='paint';body=@{zones=@{$z=$d.color};force=$true}}
        }
        'off' {return @{path='off';body=@{}}}
        'stop' {
            if($s.mode -notin 'music','ambilight'){throw '当前未运行影音联动'}
            return @{path='mode';body=@{mode='idle'}}
        }
        default {throw '仅支持灯光操作'}
    }
}
# Optional operator-provisioned identity. No key files, root installation or public listener.
function Test-MobileDnsName([string]$name){
    return $name.Length -le 27 -and $name -cmatch '\A(?:[a-z0-9](?:[a-z0-9-]*[a-z0-9])?\.)+[a-z]{2,}\z'
}
function Assert-MobileDnsAddress([Net.IPAddress]$ip,$answers){
    if(!(Test-PrivateV4 $ip) -or !@($answers).Count){throw 'YMCC TLS: address'}
    foreach($address in $answers){
        if(!$ip.Equals($address)){throw 'YMCC TLS: address'}
    }
}
function Resolve-MobileHost($dns){
    $query=[Net.Dns]::GetHostAddressesAsync($dns)
    if(!$query.Wait(3000)){throw 'YMCC TLS: timeout'}
    return $query.Result
}
function Read-MobileIdentity($net){
    if([Net.IPAddress]::IsLoopback($net.IP)){return $null}
    $file=Join-Path $env:LOCALAPPDATA 'YMCC\mobile-https.json'
    if(!(Test-Path -LiteralPath $file -ErrorAction Stop)){return $null}
    $cfg=[IO.File]::ReadAllText($file)|ConvertFrom-Json -ErrorAction Stop
    if($cfg.name -isnot [string] -or !(Test-MobileDnsName $cfg.name) -or $cfg.thumbprint -isnot [string] -or
       $cfg.thumbprint -notmatch '\A[0-9a-f]{40}\z'){throw 'YMCC TLS: config'}
    $dns=$cfg.name
    Assert-MobileDnsAddress $net.IP @(Resolve-MobileHost $dns)
    $leaf=Get-Item -LiteralPath ('Cert:\CurrentUser\My\'+$cfg.thumbprint) -ErrorAction Stop
    try{
        if(!$leaf.HasPrivateKey -or $leaf.NotAfter -lt (Get-Date).AddHours(8) -or
            '2.5.29.17' -notin $leaf.Extensions.Oid.Value -or
            '1.3.6.1.5.5.7.3.1' -notin $leaf.EnhancedKeyUsageList.ObjectId -or
            $dns -notin @($leaf.DnsNameList |ForEach-Object {$_.Unicode}) -or
            !(Test-Certificate -Cert $leaf -Policy SSL -DNSName ('dns='+$dns) -ErrorAction Stop)){
            throw 'YMCC TLS: invalid server certificate'
        }
        return @{name=$dns;cert=$leaf}
    }catch{$leaf.Dispose();throw}
}
function Get-MobilePairAddress($gate){
    $url=$gate.url+'/'
    if($url.Length+9 -le 42){return ($url+'#'+$gate.code)}
    return $url
}
function New-MobileGate($net,[int]$port){
    if(!(Test-PrivateV4 $net.IP) -and ![Net.IPAddress]::IsLoopback($net.IP)){throw '仅允许局域网 IPv4 网卡'}
    $script:browser=[IO.File]::ReadAllBytes((Join-Path $PSScriptRoot 'phone.html'))
    $script:previousLinks=$null
    try{$identity=Read-MobileIdentity $net}catch{throw 'YMCC TLS: 检查专用域名、局域网解析与证书'}
    if($identity){
        $name=$identity.name;$cert=$identity.cert
    }else{
        $name=$net.IP.ToString()
        $rsa=[Security.Cryptography.RSACng]::new(2048)
        $req=[Security.Cryptography.X509Certificates.CertificateRequest]::new("CN=$name",$rsa,[Security.Cryptography.HashAlgorithmName]::SHA256,[Security.Cryptography.RSASignaturePadding]::Pkcs1)
        $san=[Security.Cryptography.X509Certificates.SubjectAlternativeNameBuilder]::new()
        $san.AddIpAddress($net.IP)
        $req.CertificateExtensions.Add($san.Build())
        $req.CertificateExtensions.Add([Security.Cryptography.X509Certificates.X509BasicConstraintsExtension]::new($false,$false,0,$true))
        $oids=[Security.Cryptography.OidCollection]::new()
        [void]$oids.Add([Security.Cryptography.Oid]::new('1.3.6.1.5.5.7.3.1'))
        $req.CertificateExtensions.Add([Security.Cryptography.X509Certificates.X509EnhancedKeyUsageExtension]::new($oids,$false))
        $raw=$req.CreateSelfSigned([DateTimeOffset]::UtcNow.AddMinutes(-5),[DateTimeOffset]::UtcNow.AddHours(9))
        try{
            $cert=[Security.Cryptography.X509Certificates.X509Certificate2]::new($raw.Export([Security.Cryptography.X509Certificates.X509ContentType]::Pfx),'',[Security.Cryptography.X509Certificates.X509KeyStorageFlags]::UserKeySet)
        }finally{$raw.Dispose();$rsa.Dispose()}
    }
    $sha=[Security.Cryptography.SHA256]::Create()
    try{$thumb=[BitConverter]::ToString($sha.ComputeHash($cert.RawData)).Replace('-','')}finally{$sha.Dispose()}
    $listener=[Net.Sockets.TcpListener]::new($net.IP,$port)
    $listener.ExclusiveAddressUse=$true
    try{$listener.Start(10)}catch{$cert.Dispose();throw}
    $code=([Convert]::ToUInt32((Get-MobileRandom 4),16) % 100000000).ToString('D8')
    $script:gate=@{managed=[bool]$identity;listener=$listener;net=$net;cert=$cert;thumb=$thumb;authority="$name"+":$port";url="https://"+$name+":$port"
        code=$code;attempts=0;pending=$null;token='';peer='';deadline=$watch.ElapsedMilliseconds+120000
        micAllowed=$false;micKey='';micPage='';micRenew=0
        last=0;busy=$null;lastWrite=-1000;max=$watch.ElapsedMilliseconds+28800000;closing=$false}
}
function Write-MobileEvent([string]$event){
    # Local diagnostic only. Never record the URL, cookie, code, peer or payload.
    if($script:testing -or !$gate -or $event -cnotmatch '\A[a-z-]{3,40}\z'){return}
    try{
        $now=$watch.ElapsedMilliseconds
        if(!$gate.eventTimes){$gate.eventTimes=@{}}
        if($gate.eventTimes.ContainsKey($event) -and $now-$gate.eventTimes[$event] -lt 5000){return}
        $gate.eventTimes[$event]=$now
        $dir=Join-Path ([Environment]::GetFolderPath('LocalApplicationData')) 'YMCC'
        [void][IO.Directory]::CreateDirectory($dir)
        $file=Join-Path $dir 'mobile-events.log'
        $line=[datetime]::Now.ToString('yyyy-MM-dd HH:mm:ss')+' '+$event+[Environment]::NewLine
        if([IO.File]::Exists($file) -and ([IO.FileInfo]$file).Length -gt 65536){[IO.File]::WriteAllText($file,$line)}
        else{[IO.File]::AppendAllText($file,$line)}
    }catch{}
}
function Remove-MobileClient($c){
    if($c.phase -eq 'micOn'){Close-MobileMic}
    if($gate.busy -eq $c){$gate.busy=$null}
    if($gate.pending -eq $c){$gate.pending=$null;$gate.closing=$true}
    $connections.Remove($c)
    # A browser can close a speculative TLS socket at any point. A failed
    # dispose belongs to that socket, not to the whole paired phone.
    if($c.cancel){try{$c.cancel.Cancel()}catch{};try{$c.cancel.Dispose()}catch{}}
    if($c.content){try{$c.content.Dispose()}catch{}}
    try{$c.client.Close()}catch{}
    if($c.ssl){try{$c.ssl.Dispose()}catch{}}
}
# The desktop grants this capability to one pairing. A fresh, local-only studio
# key owns the input. Only the initiating page may renew it while polling.
function Clear-MobileMic {
    $gate.micKey='';$gate.micPage='';$gate.micRenew=0
}
function Close-MobileMic {
    if(!$gate.micKey){return}
    $key=$gate.micKey
    Clear-MobileMic
    # Best effort on revoke/exit. The meter also has its own 15-second lease.
    $timeout=[Threading.CancellationTokenSource]::new(900)
    $body=[Net.Http.StringContent]::new('{"action":"close"}',[Text.Encoding]::UTF8,'application/json')
    try{
        $body.Headers.Add('X-YMCC-Mic',$key)
        $reply=$studio.PostAsync('mic',$body,$timeout.Token).GetAwaiter().GetResult()
        $reply.Dispose()
    }catch{}finally{$body.Dispose();$timeout.Dispose()}
}
function Start-MobileMicRequest($c,$path,$data,$phase){
    $c.phase=$phase;$c.until=$watch.ElapsedMilliseconds+10000
    $c.content=[Net.Http.StringContent]::new(($data|ConvertTo-Json -Depth 4 -Compress),[Text.Encoding]::UTF8,'application/json')
    $c.content.Headers.Add('X-YMCC-Mic',$gate.micKey)
    $c.task=$studio.PostAsync($path,$c.content,$c.cancel.Token)
}
function Invoke-MobileMic($c,$s){
    $d=$c.action
    $snap=Get-MobileSnapshot $s
    $keys=@($d.PSObject.Properties.Name)
    if(!$gate.micAllowed -or !$snap.micCapable -or $gate.closing -or !$gate.token){
        Send-MobileReply $c 409 '请先在电脑的「手机遥控」窗口允许麦克风联动';return
    }
    if($keys.Count -ne 4 -or @($keys|Where-Object {$_ -cnotin 'action','enabled','page','expected'}).Count -or
       $d.enabled -isnot [bool] -or $d.page -isnot [string] -or $d.page -cnotmatch '\A[a-f0-9]{32}\z' -or
       $d.expected -isnot [string] -or $d.expected -cne $snap.effect -or $s.mode -ne 'music' -or $d.enabled -eq $snap.mic){
        Send-MobileReply $c 409 '音乐或麦克风状态已变化，请刷新后重试';return
    }
    if(!$d.enabled){
        if(!$gate.micKey -or $gate.micPage -cne $d.page){Send-MobileReply $c 409 '请在开启联动的页面关闭麦克风';return}
        Start-MobileMicRequest $c 'mic' @{action='close'} 'micOff'
        return
    }
    if($s.deathActive -or !$s.modeInfo.links -or $gate.micKey){Send-MobileReply $c 409 '请稍候，等待电脑刷新音乐状态';return}
    $color=if($snap.effect -eq 'level'){$s.modeInfo.color}else{'#00E5FF'}
    if($color -isnot [string] -or $color -notmatch '\A#[0-9a-f]{6}\z'){Send-MobileReply $c 409 '请在电脑确认当前音乐颜色';return}
    $gate.micKey=(Get-MobileRandom 16).ToLowerInvariant()
    $gate.micPage=$d.page
    $gate.lastWrite=$watch.ElapsedMilliseconds
    Start-MobileMicRequest $c 'mode' @{mode='music';source='builtinMic';variant=$snap.effect;color=$color;links=$previousLinks} 'micOn'
}
function Send-MobileSnapshot($c,$snap){
    $snap.micAllowed=($snap.micCapable -and [bool]$gate.micAllowed)
    $snap.micOwner=($snap.mic -and $snap.micAllowed -and !!$gate.micKey -and $c.action.page -is [string] -and $c.action.page -ceq $gate.micPage)
    Send-MobileReply $c 200 $snap
}
function Stop-MobileGate {
    if(!$gate){return}
    if($gate.token){Write-MobileEvent 'session-ended'}
    Close-MobileMic
    Stop-ThermalBridge
    $gate.listener.Stop()
    foreach($c in $connections.ToArray()){Remove-MobileClient $c}
    $gate.cert.Dispose()
    $script:gate=$null
    $script:previousLinks=$null
}
function Send-MobileReply($c,$status,$value,$extra=''){
    if($value -is [byte[]]){$bytes=$value;$type='text/html'}else{
        $type='application/json'
        if($value -is [string]){$value=@{message=$value}}
        $bytes=[Text.Encoding]::UTF8.GetBytes(($value|ConvertTo-Json -Depth 5 -Compress))
    }
    $headers=@(
        "HTTP/1.1 $status "+$(if($status -eq 200){'OK'}else{'Error'})
        "Content-Type: $type; charset=utf-8"
        "Content-Length: $($bytes.Length)"
        'Connection: close'
        'Cache-Control: no-store'
        'X-Content-Type-Options: nosniff'
        'Referrer-Policy: no-referrer'
        'Permissions-Policy: camera=(), microphone=(), geolocation=()'
        "Content-Security-Policy: default-src 'none'; connect-src 'self'; style-src 'unsafe-inline'; script-src 'unsafe-inline'; img-src data:; frame-ancestors 'none'; base-uri 'none'; form-action 'none'"
    )
    if($extra){$headers+=$extra}
    $h=[Text.Encoding]::ASCII.GetBytes(($headers -join [Environment]::NewLine)+[Environment]::NewLine+[Environment]::NewLine)
    $out=New-Object byte[] ($h.Length+$bytes.Length)
    $h.CopyTo($out,0);$bytes.CopyTo($out,$h.Length)
    $c.phase='reply';$c.until=$watch.ElapsedMilliseconds+3000
    $c.task=$c.ssl.WriteAsync($out,0,$out.Length)
    if($gate.busy -eq $c){$gate.busy=$null}
}
function Confirm-MobilePair([bool]$allow){
    $c=$gate.pending
    if(!$c){return}
    $gate.pending=$null
    if(!$allow -or $watch.ElapsedMilliseconds -ge $c.until -or $watch.ElapsedMilliseconds -ge $gate.deadline){
        $gate.closing=$true;Send-MobileReply $c 403 '电脑未确认，请重新配对';return
    }
    $gate.token=Get-MobileRandom 32
    $gate.peer=$c.peer;$gate.last=$watch.ElapsedMilliseconds;$gate.code=''
    Write-MobileEvent 'paired'
    Send-MobileReply $c 200 @{ok=$true} "Set-Cookie: __Host-YMCC=$($gate.token); HttpOnly; Secure; SameSite=Strict; Path=/"
}
function Invoke-MobileRequest($c){
    $now=$watch.ElapsedMilliseconds
    $all=[Text.Encoding]::ASCII.GetString($c.buffer,0,$c.count)
    $nl=[Environment]::NewLine
    $pos=$all.IndexOf($nl+$nl)
    if($pos -lt 0){if($c.count -gt 8192){throw 'headers'};return}
    if($pos -gt 8192){throw 'headers'}
    $lines=$all.Substring(0,$pos).Split([string[]]@($nl),[StringSplitOptions]::None)
    if($lines[0] -cnotmatch '\A(GET /|POST /(?:pair|state|control|devices|thermal|leave)) HTTP/1\.1\z'){Send-MobileReply $c 403 '无效请求';return}
    $route=$Matches[1].Split('/')[1]
    $headers=@{}
    for($i=1;$i -lt $lines.Count;$i++){
        $line=$lines[$i];$colon=$line.IndexOf(':')
        if($colon -lt 1 -or $line -match '[\x00-\x08\x0a-\x1f]'){throw 'header'}
        $key=$line.Substring(0,$colon)
        if($key -notmatch '\A[a-z0-9_-]+\z' -or $headers.ContainsKey($key)){throw 'header'}
        $headers[$key]=$line.Substring($colon+1).Trim()
    }
    if($headers.Host -cne $gate.authority -or $headers.ContainsKey('Transfer-Encoding') -or $headers.ContainsKey('Expect')){throw 'host'}
    if(!$route){Send-MobileReply $c 200 $browser;return}
    if($headers.Origin -cne $gate.url -or $headers['X-YMCC-Remote'] -cne '1' -or
       $headers['Content-Type'] -notmatch '\Aapplication/json(?:;\s*charset=utf-8)?\z' -or $headers['Content-Length'] -notmatch '\A[0-9]{1,4}\z'){
        Send-MobileReply $c 403 '无效来源';return
    }
    $len=[int]$headers['Content-Length']
    if($len -lt 2 -or $len -gt 1024){throw 'length'}
    if($c.count -lt ($pos+4+$len)){return}
    if($c.count -ne ($pos+4+$len)){throw 'trailing input'}
    # Commands from this page are flat JSON objects containing ASCII strings and booleans only.
    $body=$all.Substring($pos+4)
    if($body -cnotmatch '\A\{[A-Za-z0-9_:#", ]*\}\z'){Send-MobileReply $c 400 '请求参数不正确';return}
    $d=$body|ConvertFrom-Json
    if($route -eq 'pair'){
        if($gate.token -or $gate.pending){Send-MobileReply $c 409 '已有配对手机';return}
        if($d.code -isnot [string] -or $d.code -cne $gate.code -or $d.check -isnot [string] -or $d.check -cnotmatch '\A[0-9]{4}\z'){
            $gate.attempts++
            Send-MobileReply $c 403 '配对码不正确或已失效'
            if($gate.attempts -ge 5){$gate.closing=$true}
            return
        }
        $c.check=$d.check;$c.phase='confirm';$c.until=[Math]::Min([long]$gate.deadline,[long]($now+45000))
        $gate.pending=$c;return
    }
    if(!$gate.token -or $gate.peer -ne $c.peer -or ((''+$headers.Cookie) -split ';\s*') -cnotcontains ('__Host-YMCC='+$gate.token)){
        if($gate.token){
            if($gate.peer -ne $c.peer){Write-MobileEvent 'peer-rejected'}else{Write-MobileEvent 'cookie-rejected'}
        }
        Send-MobileReply $c 401 '尚未配对或已断开';return
    }
    $gate.last=$now
    if($route -eq 'leave'){Write-MobileEvent 'phone-left';$gate.closing=$true;Send-MobileReply $c 200 @{ok=$true};return}
    if($route -eq 'thermal' -and !$gate.thermal){Send-MobileReply $c 409 '请先在电脑端授权性能控制';return}
    $micStop=($route -eq 'control' -and $d.action -ceq 'microphone' -and $d.enabled -is [bool] -and !$d.enabled)
    if($gate.busy -or ($route -eq 'thermal' -and $now-$gate.lastWrite -lt 1100) -or ($route -eq 'control' -and !$micStop -and $now-$gate.lastWrite -lt 450)){Send-MobileReply $c 429 '正在处理上一项操作';return}
    $gate.busy=$c
    $c.phase='state';$c.action=$d;$c.route=$route;$c.until=$now+10000
    $c.cancel=[Threading.CancellationTokenSource]::new()
    $c.task=$studio.GetAsync('status',$c.cancel.Token)
}
function Complete-MobileStudio($c){
    try{
        $resp=$c.task.GetAwaiter().GetResult()
        try{
            if(!$resp.IsSuccessStatusCode){throw 'request'}
            $s=$resp.Content.ReadAsStringAsync().GetAwaiter().GetResult()|ConvertFrom-Json
        }finally{$resp.Dispose()}
        if($c.phase -eq 'micRenew'){
            if(!$s.ok -or !$s.owner){Clear-MobileMic}
            Send-MobileSnapshot $c $c.snapshot;return
        }
        if($c.phase -eq 'micOn'){
            if(!$gate.micAllowed -or !$gate.micKey -or !$s.ok -or !$s.modeInfo.micActive -or ($null -ne $s.exitCode -and $s.exitCode -ne 0)){
                Close-MobileMic
                Send-MobileReply $c 409 '未能开启，请检查电脑内置麦克风、静音和隐私设置';return
            }
            $gate.micRenew=$watch.ElapsedMilliseconds
            Send-MobileReply $c 200 @{ok=$true};return
        }
        if($c.phase -eq 'micOff' -and $s.ok){Clear-MobileMic;Send-MobileReply $c 200 @{ok=$true};return}
        if($s.ok -ne $true -or ($null -ne $s.exitCode -and $s.exitCode -ne 0)){Send-MobileReply $c 409 '电脑未确认，请检查灯效状态';return}
        if($c.phase -eq 'devices'){
            $models=@()
            if($s.statusOk -and $s.keyboard){$models+='aw510k'}
            if($s.statusOk -and $s.mouse){$models+='aw610m'}
            if($s.mouse620 -and $s.aw620Bridge){$models+='aw620m'}
            if($s.headset -and $s.aw520Bridge){$models+='aw520h'}
            $gate.inventory=@{models=$models;at=$watch.ElapsedMilliseconds}
            Send-MobileReply $c 200 @{ok=$true;models=$models};return
        }
        if($c.phase -eq 'write'){Send-MobileReply $c 200 @{ok=$true};return}
        if($s.instance -cne $session){throw 'session'}
        if($s.modeInfo.links){
            $script:previousLinks=@{}
            foreach($k in $scope){$previousLinks[$k]=[bool]$s.modeInfo.links.$k}
        }
        $a15Control=($s.platform.code -eq 'DA15260' -and $gate.a15Access -and (Test-YmccA15Session $gate.thermal))
        if($c.route -eq 'state'){
            $snap=Get-MobileSnapshot $s
            if(!$s.platform.limited -or $a15Control){Add-ThermalSnapshot $snap}
            if($a15Control -and $snap.cooling.state -eq 'ready'){
                foreach($key in 'mode','game','roles','fanIds','cpu','gpu'){$snap[$key]=$snap.cooling.$key}
            }
            $gate.micAvailable=$snap.micCapable
            if(!$snap.micCapable){$gate.micAllowed=$false}
            # Even a read-only or incomplete snapshot can omit micActive.
            # Release our key before forgetting it. Never close another page's input.
            if($gate.micKey -and (!$snap.mic -or !$gate.micAllowed)){Close-MobileMic}
            if($gate.micKey -and $c.action.page -is [string] -and $c.action.page -ceq $gate.micPage -and
               $watch.ElapsedMilliseconds-$gate.micRenew -ge 4000){
                $gate.micRenew=$watch.ElapsedMilliseconds
                $c.snapshot=$snap
                Start-MobileMicRequest $c 'mic' @{action='renew'} 'micRenew'
                return
            }
            Send-MobileSnapshot $c $snap;return
        }
        if($s.platform.limited -and !($a15Control -and $c.route -eq 'thermal' -and $c.action.kind -cin 'game','auto','fans','balance')){
            Write-MobileEvent 'action-denied'
            Send-MobileReply $c 403 '本机未授权此操作';return
        }
        if($c.route -eq 'devices'){
            if($s.device_profile -ne 'a51' -or $gate.closing -or !$gate.token){Send-MobileReply $c 403 '本机不支持外设联动';return}
            if($gate.inventory -and ($watch.ElapsedMilliseconds-$gate.inventory.at) -lt 5000){
                Send-MobileReply $c 200 @{ok=$true;models=$gate.inventory.models};return
            }
            $c.phase='devices'
            $c.task=$studio.GetAsync('accessories',$c.cancel.Token)
            return
        }
        if($c.route -eq 'thermal'){
            if($gate.closing -or !$gate.token){return}
            try{Start-ThermalRequest $c}catch{Send-MobileReply $c 409 '性能状态有变化、未授权或超出本机可用范围'}
            return
        }
        if($c.action.action -is [string] -and $c.action.action -ceq 'microphone'){
            Invoke-MobileMic $c $s;return
        }
        try{$plan=Get-MobileAction $c.action $s}catch{Send-MobileReply $c 409 '当前模式或可用分区已变化，请检查电脑状态和麦克风叠加';return}
        if($gate.closing -or !$gate.token){return}
        $gate.lastWrite=$watch.ElapsedMilliseconds
        $c.phase='write';$c.until=$watch.ElapsedMilliseconds+10000
        $c.content=[Net.Http.StringContent]::new(($plan.body|ConvertTo-Json -Depth 4 -Compress),[Text.Encoding]::UTF8,'application/json')
        $c.task=$studio.PostAsync($plan.path,$c.content,$c.cancel.Token)
    }catch{
        if($c.phase -eq 'micOn'){Close-MobileMic;Send-MobileReply $c 409 '请检查电脑内置麦克风、静音和隐私设置';return}
        Write-MobileEvent 'studio-unavailable'
        Send-MobileReply $c 503 '请检查电脑端 YMCC 状态'
    }
}
function Step-MobileGate {
    if(!$gate){return}
    $now=$watch.ElapsedMilliseconds
    if(($gate.token -and ($now-$gate.last -ge 900000 -or $now -ge $gate.max)) -or (!$gate.token -and $now -ge $gate.deadline)){
        if($gate.token){
            if($now -ge $gate.max){Write-MobileEvent 'session-timeout'}else{Write-MobileEvent 'idle-timeout'}
        }
        $gate.closing=$true
    }
    # Normal state requests refresh the lease only for the originating page.
    # Clear the desktop indicator too if the page vanished without a leave request.
    if($gate.micKey -and $gate.micRenew -gt 0 -and $now-$gate.micRenew -ge 15000){
        Close-MobileMic
    }
    if(!$gate.closing -and $connections.Count -lt 12 -and $gate.listener.Pending()){
        $client=$null
        try{
            $client=$gate.listener.AcceptTcpClient()
            $remote=$client.Client.RemoteEndPoint.Address
            if(!$remote -or !(Test-MobilePeer $remote)){$client.Close();$client=$null}
        }catch{
            if($client){try{$client.Close()}catch{}}
            $client=$null
        }
        if($client){
            $c=@{client=$client;peer=$remote.ToString();until=$now+7000;phase='tls';count=0}
            [void]$connections.Add($c)
            try{
                $client.NoDelay=$true
                $c.ssl=[Net.Security.SslStream]::new($client.GetStream(),$false)
                $c.task=$c.ssl.AuthenticateAsServerAsync($gate.cert,$false,[Security.Authentication.SslProtocols]::Tls12,$false)
            }catch{Remove-MobileClient $c}
        }
    }
    foreach($c in $connections.ToArray()){
        try{
            if($now -ge $c.until -or ($gate.closing -and $c.phase -ne 'reply')){
                if($gate.busy -eq $c){Write-MobileEvent 'request-timeout'}
                Remove-MobileClient $c;continue
            }
            if($c.phase -eq 'confirm'){
                if($c.client.Client.Poll(0,[Net.Sockets.SelectMode]::SelectRead) -and !$c.client.Available){Remove-MobileClient $c}
                continue
            }
            if($c.phase -eq 'thermal'){Complete-ThermalRequest $c;continue}
            if(!$c.task.IsCompleted){continue}
            switch($c.phase){
                'tls' {
                    [void]$c.task.GetAwaiter().GetResult()
                    $c.phase='read'
                    $c.buffer=New-Object byte[] 9220
                }
                'read' {
                    $n=$c.task.GetAwaiter().GetResult()
                    if(!$n){throw 'closed'}
                    $c.count+=$n
                    Invoke-MobileRequest $c
                }
                'state' {Complete-MobileStudio $c}
                'devices' {Complete-MobileStudio $c}
                'write' {Complete-MobileStudio $c}
                {$_ -in 'micOn','micOff','micRenew'} {Complete-MobileStudio $c}
                'reply' {Remove-MobileClient $c;continue}
            }
            if($c.phase -eq 'read'){$c.task=$c.ssl.ReadAsync($c.buffer,$c.count,$c.buffer.Length-$c.count)}
        }catch{
            if($script:testing){Write-Warning ($_.Exception.Message+' at '+$_.InvocationInfo.ScriptLineNumber)}
            if($gate.busy -eq $c -or $c.phase -eq 'reply'){Write-MobileEvent 'request-interrupted'}
            Remove-MobileClient $c
        }
    }
    if($gate.closing -and !$connections.Count){Stop-MobileGate}
}
