@echo off
start "" "%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -WindowStyle Hidden -File "%~dp0app\mobile\Start-Remote.ps1"
exit /b %errorlevel%
