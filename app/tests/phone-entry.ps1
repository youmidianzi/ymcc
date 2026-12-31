# Exercise only the desktop request handler, with no listener, companion or device calls.
$ErrorActionPreference='Stop'
$root=Split-Path $PSScriptRoot
foreach($n in 'AlienFX-Studio.ps1','YMCC-Runtime.ps1','mobile\Start-Remote.ps1'){
    $errors=$null
    $ast=[Management.Automation.Language.Parser]::ParseFile((Join-Path $root $n),[ref]$null,[ref]$errors)
    if($errors.Count){throw $errors[0].Message}
    $ast.FindAll({param($a) $a -is [Management.Automation.Language.FunctionDefinitionAst] -and
        $a.Name -in 'Test-YmccRequest','Handle-Request','Test-VoiceLocalRequest'},$false) | ForEach-Object {
        . ([scriptblock]::Create($_.Extent.Text))
    }
}
function Reset-WriteReport {}
function Write-StudioLog($text){throw $text}
function Send-Json($ctx,$obj,$code=200){$ctx.Response.code=$code;$ctx.Response.result=$obj}
$Port=18752
$InstanceId=[guid]::NewGuid().ToString('N')
$trayHost=[pscustomobject]@{calls=0}
$trayHost | Add-Member ScriptMethod OpenMobile {$this.calls++;return 'restore'}
$trayHost | Add-Member ScriptMethod OpenFans {$this.calls++;return 'restore'}
function Test-PairEntry($label,$change,$expected){
    $request=@{
        Url=[uri]"http://127.0.0.1:$Port/api/mobile/open";HttpMethod='POST';IsLocal=$true
        RemoteEndPoint=[Net.IPEndPoint]::new([Net.IPAddress]::Loopback,12121)
        LocalEndPoint=@{Port=$Port};ContentType='application/json'
        Headers=@{'X-YMCC-Instance'=$InstanceId;Host="127.0.0.1:$Port";Origin="http://127.0.0.1:$Port"}
    }
    $context=@{Request=$request;Response=@{Headers=@{}}}
    $body='{}'
    . $change
    if(Test-YmccRequest $context){Handle-Request $context $body}
    if($context.Response.code -ne $expected){throw "$label returned $($context.Response.code)"}
    if($expected -eq 200 -and $context.Response.result.action -ne 'restore'){throw 'Unexpected response'}
    "PASS $label"
}
Test-PairEntry desktop {} 200
$fans=[uri]"http://127.0.0.1:$Port/api/fans/open"
Test-PairEntry fans {$request.Url=$fans} 200
Test-PairEntry fansOutside {$request.Url=$fans;$request.IsLocal=$false} 403
Test-PairEntry fansBlocked {$request.Url=$fans;$body='{"kind":"fans"}'} 400
$script:Platform=@{limited=$true}
function Send-Response($ctx,$code){$ctx.Response.code=$code}
Test-PairEntry fansMonitor {$request.Url=$fans} 403
$script:Platform.code='DA15260'
Test-PairEntry fansA15 {$request.Url=$fans} 200
$script:Platform.code='AC16250'
Test-PairEntry fansA16 {$request.Url=$fans} 403
Test-PairEntry monitor {} 200
Test-PairEntry stale {$request.Headers['X-YMCC-Instance']='old'} 409
Test-PairEntry origin {$request.Headers.Origin='https://example.invalid'} 403
Test-PairEntry remote {$request.RemoteEndPoint=[Net.IPEndPoint]::new([Net.IPAddress]::Parse('192.0.2.15'),13500)} 403
Test-PairEntry noOrigin {$request.Headers.Remove('Origin')} 403
Test-PairEntry noSession {$request.Headers.Remove('Origin');$request.Headers.Remove('X-YMCC-Instance')} 403
Test-PairEntry method {$request.HttpMethod='GET'} 403
Test-PairEntry data {$body='{"argument":"unavailable"}'} 400
Test-PairEntry type {$request.ContentType='text/plain'} 400
Test-PairEntry headless {$trayHost=$null} 503
if($trayHost.calls -ne 4){throw 'Unexpected launch'}
