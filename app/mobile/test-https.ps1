# Offline validation of name routing and configuration errors. Never opens a listener.
$ErrorActionPreference='Stop'
. (Join-Path $PSScriptRoot 'Mobile.ps1')
. (Join-Path $PSScriptRoot 'PairCode.ps1')
function Assert-Pairing($ok,$description){
    if(!$ok){throw $description}
    "PASS $description"
}
function Assert-Refused([scriptblock]$call,$description){
    $rejected=$false
    try{& $call}catch{$rejected=$true}
    Assert-Pairing $rejected $description
}
$cold=Get-MobileAction ([pscustomobject]@{action='waveform'}) ([pscustomobject]@{device_profile='a51';has_chassis=$true})
Assert-Pairing ($cold.body.links.Count -eq 5 -and $cold.body.links.body -and $cold.body.links.aw510k -eq $false -and $cold.body.links.aw610m -eq $false) 'first effect supplies complete explicit device flags'
$ip=[Net.IPAddress]::Parse('192.168.5.23')
$net=@{IP=$ip}
Assert-MobileDnsAddress $ip @($ip)
Assert-Pairing (Test-MobileDnsName 'ymcc.example.org') 'dedicated DNS name'
foreach($name in '192.168.5.23','localhost','my-pc.','x.example.org:443','a.example.org/path','too-long-for-our-qr.example.org'){
    Assert-Pairing (!(Test-MobileDnsName $name)) "reject $name"
}
Assert-Refused {Assert-MobileDnsAddress $ip @()} 'no DNS answer'
Assert-Refused {Assert-MobileDnsAddress $ip @($ip,[Net.IPAddress]::Parse('203.0.113.20'))} 'mixed or public DNS answers'
Assert-Refused {Assert-MobileDnsAddress $ip @([Net.IPAddress]::Parse('192.168.5.22'))} 'different LAN device'
foreach($domain in '192.168.5.23','ymcc.example.org','longer-name.example.org'){
    $test=@{url=('https://'+$domain+':18753');code='00112233'}
    $link=Get-MobilePairAddress $test
    $bitmap=New-PairCode $link
    try{Assert-Pairing ($link.Length -le 42 -and $bitmap.Width -eq 222 -and
         ($link.Contains('#') -eq ($domain.Length -le 18))) "QR length and manual code $domain"}
    finally{$bitmap.Dispose()}
}
# Supply fake inventory metadata only inside this fixture. No system certificate changes.
$original=$env:LOCALAPPDATA
$env:LOCALAPPDATA=Join-Path ([IO.Path]::GetTempPath()) ('YMCC-TLS-'+[guid]::NewGuid().ToString('N'))
$folder=Join-Path $env:LOCALAPPDATA 'YMCC'
$testPath=Join-Path $folder 'mobile-https.json'
$fixture=@{HasPrivateKey=$true;NotAfter=(Get-Date).AddDays(1);Extensions=@(@{Oid=@{Value='2.5.29.17'}})
    DnsNameList=@(@{Unicode='ymcc.example.org'});EnhancedKeyUsageList=@(@{ObjectId='1.3.6.1.5.5.7.3.1'})}
$fixture|Add-Member ScriptMethod Dispose {}
function Resolve-MobileHost($dns){return [Net.IPAddress]::Parse('192.168.5.23')}
function Get-Item($LiteralPath,$ErrorAction){
    if($LiteralPath -cne ('Cert:\CurrentUser\My\'+('b'*40))){throw 'unexpected lookup'}
    return $fixture
}
function Test-Certificate($Cert,$Policy,$DNSName,$ErrorAction){
    return $valid -and $Policy -eq 'SSL' -and $DNSName -eq 'dns=ymcc.example.org'
}
try{
    [void][IO.Directory]::CreateDirectory($folder)
    Assert-Pairing ($null -eq (Read-MobileIdentity $net)) 'no configuration selects temporary TLS'
    [IO.File]::WriteAllText($testPath,'{}')
    Assert-Refused {Read-MobileIdentity $net} 'malformed configuration stops pairing before bind'
    [IO.File]::WriteAllText($testPath,(@{name='ymcc.example.org';thumbprint=('b'*40)}|ConvertTo-Json))
    $valid=$false
    Assert-Refused {Read-MobileIdentity $net} 'untrusted certificate refused'
    $valid=$true
    $fixture.HasPrivateKey=$false
    Assert-Refused {Read-MobileIdentity $net} 'missing private key refused'
    $fixture.HasPrivateKey=$true
    $fixture.NotAfter=(Get-Date).AddHours(1)
    Assert-Refused {Read-MobileIdentity $net} 'short remaining lifetime refused'
    $fixture.NotAfter=(Get-Date).AddDays(1)
    Assert-Pairing ((Read-MobileIdentity $net).name -eq 'ymcc.example.org') 'approved mock identity selected'
    Assert-Pairing (!$gate) 'no listener opened'
}finally{
    $env:LOCALAPPDATA=$original
    if([IO.File]::Exists($testPath)){[IO.File]::Delete($testPath)}
    [IO.Directory]::Delete($folder)
    [IO.Directory]::Delete([IO.Path]::GetDirectoryName($folder))
    $random.Dispose()
}
