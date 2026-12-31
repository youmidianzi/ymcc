# Optional local check. Does not load the lamp controller or request administrator rights.
$ErrorActionPreference='Stop'
$app=Split-Path $PSScriptRoot
$ast=[Management.Automation.Language.Parser]::ParseFile((Join-Path $app 'AlienFX-Studio.ps1'),[ref]$null,[ref]$null)
$ast.FindAll({param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -in @('Update-Gpu','Update-Sys','Update-MediaMetrics','Get-HomeThermal')},$true) | ForEach-Object{. ([scriptblock]::Create($_.Extent.Text))}
$smi=Join-Path $env:SystemRoot 'System32\nvidia-smi.exe'
$script:ThermalProbe=Join-Path $app 'YMCC-Sensors.ps1'
try{
    Update-MediaMetrics
    if(!$MetricsWorker.pending.AsyncWaitHandle.WaitOne(12000)){throw 'Timed out sampling'}
    Update-MediaMetrics
    $reading=Get-HomeThermal
    [pscustomobject]@{thermal=$reading;gpu=$Gpu.temp;cpuUtil=$Sys.cpu;memory=$Sys.ram;gpuPower=$Gpu.power} | ConvertTo-Json -Compress
    if($reading.state -notin 'ok','unsupported','denied','unavailable' -or $Sys.thermal.reason){throw 'Unexpected probe result'}
}finally{if($MetricsWorker){$MetricsWorker.shell.Dispose()}}
