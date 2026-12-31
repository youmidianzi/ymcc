# Build the offline quick-entry pair in a fresh directory. Never copy a live
# Studio directory: it can contain local preferences and connection data.
param([Parameter(Mandatory=$true)][string]$Destination)
$ErrorActionPreference='Stop'
$root=Split-Path (Split-Path $PSScriptRoot)
$dir=$ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Destination)
if(Test-Path -LiteralPath $dir){throw 'Use a new destination'}
$assets=Join-Path $dir 'YMCC-Quick'
[void][IO.Directory]::CreateDirectory($assets)
$files=@('LICENSE','THIRD_PARTY_NOTICES.md','app/YMCC.ico','app/YMCC-Models.ps1')
$files+=@('FanPanel.ps1','ThermalBridge.ps1','ThermalWorker.ps1','Board.ps1',
    'A15-Guide.ps1','A15-Control.ps1','A51-Rpm.ps1','A51-Curve.ps1',
    'DesktopPerformance.ps1','DesktopCurve.ps1','FanSurface.cs','CurveDesk.cs') |
    ForEach-Object {"app/mobile/$_"}
Add-Type -AssemblyName System.IO.Compression.FileSystem
$archive=Join-Path $assets 'A15.zip'
$zip=[IO.Compression.ZipFile]::Open($archive,'Create')
try{
    foreach($file in $files){
        [void][IO.Compression.ZipFileExtensions]::CreateEntryFromFile($zip,(Join-Path $root $file),$file)
    }
}finally{$zip.Dispose()}
$digest=(Get-FileHash -LiteralPath $archive -Algorithm SHA256).Hash
$source=[IO.File]::ReadAllText((Join-Path $PSScriptRoot 'Start-A15Quick.ps1'))
[IO.File]::WriteAllText((Join-Path $assets 'Start.ps1'),$source.Replace('__ARCHIVE_DIGEST__',$digest),[Text.Encoding]::UTF8)
$lines=@('@echo off','setlocal','title YMCC - A15',
    '"%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -STA -File "%~dp0YMCC-Quick\Start.ps1"',
    'if errorlevel 1 (','  echo YMCC could not start. Please check the files and Windows permissions.','  pause','  exit /b 1',')','exit /b 0')
[IO.File]::WriteAllLines((Join-Path $dir '双击适配 YMCC.cmd'),$lines,[Text.Encoding]::ASCII)
"Created $dir (SHA256 $digest)"
