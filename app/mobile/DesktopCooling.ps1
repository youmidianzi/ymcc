# Normal-privilege desktop host. Application windows share one UI thread,
# not a new socket or an additional endpoint for hardware commands.
function New-YmccFanModule($hub) {
    $path=Join-Path $PSScriptRoot 'FanPanel.ps1'
    New-Module -Name YmccNativePanel -ArgumentList $path,$hub -ScriptBlock {
        param($file,$shared)
        . $file -SharedHub $shared
        Export-ModuleMember -Function @()
    }
}
function Place-YmccFanWindows {
    $panel=$thermalHub.window
    if(!$form.Visible -or !$panel.Visible -or $form.WindowState -ne 'Normal' -or $panel.WindowState -ne 'Normal'){return}
    if(!$panel.Bounds.IntersectsWith($form.Bounds)){return}
    $area=[Windows.Forms.Screen]::FromControl($form).WorkingArea
    $width=$panel.Width+$form.Width+12
    if($width -gt $area.Width){return}
    $panel.Left=$area.Left+[int](($area.Width-$width)/2)
    $form.Left=$panel.Right+12
}
function Show-YmccFanWindow {
    if($limited -and !$a15){throw '此机型仅提供监测'}
    if(!$thermalHub.panel){$thermalHub.panel=New-YmccFanModule $thermalHub}
    & $thermalHub.panel {
        $thermalHub.window=$form
        if(!$form.Visible){
            $gate.optOut=$false
            Poll-FanPanel
            $form.Show()
            $timer.Start()
        }
        if($form.WindowState -eq 'Minimized'){$form.WindowState='Normal'}
        $form.BringToFront()
        $form.Activate()
    }
    Place-YmccFanWindows
}
function Close-YmccFanHost {
    if($thermalHub.panel){
        & $thermalHub.panel {
            $gate.closing=$true
            $timer.Stop();$timer.Dispose()
            Stop-ThermalBridge
            $form.Dispose()
        }
        $thermalHub.panel=$null
    }
    if($thermalHub.telemetry){$thermalHub.telemetry.Dispose()}
    if($thermalHub.map){$thermalHub.map.Dispose()}
}
# A separate readout block carries only validated numeric data to Studio.
# Channel labels are numeric. No tokens, command mailbox or keys cross this boundary.
function Publish-YmccDesktopCooling($hub){
    if(!$hub.telemetry -or !$hub.thermal){return}
    $r=Read-BridgeReply $hub.thermal
    $c=$r.info
    if($c.state -ne 'ready' -or $c.rpm.Count -gt 8){$hub.telemetry.Write(8,[long]0);return}
    $v=$hub.telemetry
    if($v.ReadInt64(8) -eq $r.sampledAt){return}
    $v.Write(8,[long]0)
    $v.Write(0,[int]$(if($null -ne $c.mode){$c.mode}else{-1}))
    $v.Write(4,[int]$(if($null -ne $c.gpu){$c.gpu}else{-1}))
    $bits=0
    for($i=0;$i -lt $c.rpm.Count;$i++){
        $role=switch($c.roles[$i]){'cpu'{1}'gpu'{2}'shared'{3}default{0}}
        $bits=$bits -bor ($role -shl ($i*2))
    }
    if($c.manual){$bits=$bits -bor 65536}
    $v.Write(60,[int]$bits)
    Publish-YmccSensorSample $v @{at=$r.sampledAt;state='ok';cpu=$c.cpu;fans=$c.rpm;
        fanIds=$c.fanIds;roles=$c.roles;mode=$c.mode;gpu=$c.gpu}
}