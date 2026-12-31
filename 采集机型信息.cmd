@echo off
"%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -NonInteractive -File "%~dp0app\Collect-Ymcc.ps1" -ShowBacklight -RevealReport
pause
