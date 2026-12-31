# Hidden STA message loop. No browser, device, notification area icon or service.
$ErrorActionPreference='Stop'
$base=Split-Path $PSScriptRoot
$code=[IO.File]::ReadAllText((Join-Path $base 'YMCC-Tray.cs'))
if (!$code.Contains('tray.Visible = true;')) { throw 'Check tray test fixture' }
$src=$code.Replace('tray.Visible = true;','tray.Visible = false;').Replace('"Start-Remote.ps1"', '"not-installed-'+[guid]::NewGuid().ToString('N')+'.ps1"')
Add-Type -TypeDefinition $src -ReferencedAssemblies System.Windows.Forms,System.Drawing
$icon=Join-Path $base 'YMCC.ico'
Add-Type -AssemblyName PresentationCore
$ico=[Windows.Media.Imaging.IconBitmapDecoder]::new([uri]$icon,'PreservePixelFormat','OnLoad')
if (($ico.Frames.PixelWidth -join ',') -ne '16,24,32,48,64,128,256') { throw 'Unexpected ICO frames' }
# GDI+ counts the 256px PNG's encoded width as 0. Test the small tray sizes with GDI+.
foreach ($size in 16,24,32,48,64,128) {
    $i=[Drawing.Icon]::new($icon,[Drawing.Size]::new($size,$size))
    if ($i.Width -ne $size -or $i.Height -ne $size) { throw "Missing frame $size" }
    $i.Dispose()
}
foreach ($iteration in 1,2,3) {
    $channel=if($iteration -eq 1){''}else{[guid]::NewGuid().ToString('N')}
    $tray=if($iteration -eq 3){[YmccTray]::new($icon,$channel,$true)}else{[YmccTray]::new($icon,$channel)}
    $tray.SetSummary('音乐联动')
    try {
        if ($tray.Take() -ne 0) { throw 'Unexpected tray action' }
        if ($channel) {
            $pulse=[Threading.EventWaitHandle]::new($false,'AutoReset',('Local\YMCC-Mobile-Show-'+$channel))
            try {
                if ($tray.OpenMobile() -ne 'restore' -or !$pulse.WaitOne(0) -or $pulse.WaitOne(0)) { throw 'Expected one restore signal' }
                if ($tray.Take() -ne 0) { throw 'Window restore must not trigger any other tray action' }
            } finally { $pulse.Dispose() }
            $pulse=[Threading.EventWaitHandle]::new($false,'AutoReset',('Local\YMCC-Fan-Show-'+$channel))
            try {
                if ($iteration -eq 3) {
                    try {$tray.OpenFans()}catch{}
                    if ($pulse.WaitOne(0)) {throw 'monitor-only fan access'}
                } elseif ($tray.OpenFans() -ne 'restore' -or !$pulse.WaitOne(0)) {throw 'fan signal missing'}
            } finally { $pulse.Dispose() }
        }
    } finally { $tray.Dispose() }
    if ($tray.GetType().GetField('thread','NonPublic,Instance').GetValue($tray).IsAlive) { throw 'Tray thread leak' }
}
'PASS icon frames, hidden tray startup and cleanup'
