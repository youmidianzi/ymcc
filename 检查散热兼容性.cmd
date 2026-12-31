@echo off
start "" "%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -WindowStyle Hidden -File "%~dp0app\mobile\Check-Cooling.ps1"
exit /b %errorlevel%
